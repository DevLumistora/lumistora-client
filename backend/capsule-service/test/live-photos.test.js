"use strict";
const { test, beforeEach } = require("node:test");
const assert = require("node:assert/strict");
const crypto = require("node:crypto");
const { createFirestore } = require("./helpers/firestore");
const mock = createFirestore();
const blobs = new Map();
mock.bucket = () => ({ file: (path) => ({
  save: async (body, options) => {
    if (blobs.has(path)) { const error = new Error("exists"); error.code = 412; throw error; }
    blobs.set(path, { body, metadata: { size: String(body.length), ...options.metadata } });
  },
  getMetadata: async () => {
    if (!blobs.has(path)) throw new Error("missing blob");
    return [blobs.get(path).metadata];
  },
  download: async () => [blobs.get(path).body],
  delete: async () => blobs.delete(path),
}) });
const adminId = require.resolve("../lib/admin");
require.cache[adminId] = { id: adminId, loaded: true, exports: mock };
const live = require("../lib/live-photos");
const threadId = "10000000-0000-4000-8000-000000000001";
const photoId = "20000000-0000-4000-8000-000000000001";
const photoId2 = "20000000-0000-4000-8000-000000000002";
const path = `storyLightThreads/${threadId}`;
const wrap = { epk: Buffer.alloc(32).toString("base64url"),
  n: Buffer.alloc(12).toString("base64url"), ct: Buffer.alloc(48).toString("base64url") };
const response = () => ({ status() { return this; }, json(body) { this.body = body; },
  setHeader() {}, send(body) { this.body = body; } });
const request = (uid, id = photoId, body = null) => ({ uid, params: { threadId, photoId: id }, body, query: {} });

beforeEach(() => {
  mock.records.clear(); blobs.clear();
  mock.records.set(path, { ownerUid: "owner", photoCount: 0, photoRevision: 0 });
  for (const uid of ["owner", "receiver"]) {
    mock.records.set(`users/${uid}`, { username: uid, publicKey: Buffer.alloc(32).toString("base64url") });
    mock.records.set(`${path}/storyLightMembers/${uid}`, { uid, active: true });
  }
});

async function register(uid, id = photoId, wrappedKeys = { owner: wrap, receiver: wrap }) {
  const body = Buffer.from("encrypted photo with nonce and tag");
  await live.uploadBlob(request(uid, id, body), response());
  const sha256 = crypto.createHash("sha256").update(body).digest("hex");
  await live.createPhoto(request(uid, id, { sizeBytes: body.length, sha256, wrappedKeys }), response());
  return body;
}

test("recipient upload is globally listed and downloadable by each active member", async () => {
  const body = await register("receiver");
  for (const uid of ["owner", "receiver"]) {
    const list = response(); await live.listPhotos(request(uid), list);
    assert.equal(list.body.items[0].photoId, photoId);
    assert.deepEqual(list.body.items[0].wrappedKey, wrap);
    const download = response(); await live.downloadBlob(request(uid), download);
    assert.deepEqual(download.body, body);
  }
  assert.equal(mock.records.get(path).photoCount, 1);
  assert.equal(mock.records.get(path).photoRevision, 1);
  await assert.rejects(live.listPhotos(request("outsider"), response()), { statusCode: 403 });
});

test("registration fails if membership changes and only the owner can remove a live photo", async () => {
  const body = Buffer.from("encrypted photo with nonce and tag");
  await live.uploadBlob(request("owner", photoId, body), response());
  const sha256 = crypto.createHash("sha256").update(body).digest("hex");
  await assert.rejects(live.createPhoto(request("owner", photoId, {
    sizeBytes: body.length, sha256, wrappedKeys: { owner: wrap },
  }), response()), { statusCode: 400 });
  await live.createPhoto(request("owner", photoId, {
    sizeBytes: body.length, sha256, wrappedKeys: { owner: wrap, receiver: wrap },
  }), response());
  await assert.rejects(live.deletePhoto(request("receiver"), response()), { statusCode: 403 });
  await live.deletePhoto(request("owner"), response());
  const list = response(); await live.listPhotos(request("receiver"), list);
  assert.equal(list.body.items[0].deleted, true);
  assert.equal(mock.records.get(path).photoCount, 0);
  assert.equal(mock.records.get(path).photoRevision, 2);
  await assert.rejects(live.downloadBlob(request("receiver"), response()), { statusCode: 404 });
});

test("full Story Lights reject new photos after upload without altering the existing count", async () => {
  mock.records.set(path, { ownerUid: "owner", photoCount: 10, photoRevision: 4 });
  const body = Buffer.from("encrypted photo with nonce and tag");
  await live.uploadBlob(request("owner", photoId2, body), response());
  await assert.rejects(live.createPhoto(request("owner", photoId2, {
    sizeBytes: body.length, sha256: crypto.createHash("sha256").update(body).digest("hex"),
    wrappedKeys: { owner: wrap, receiver: wrap },
  }), response()), { statusCode: 400 });
  assert.equal(mock.records.get(path).photoCount, 10);
});

test("photo listing pages past old deletion tombstones", async () => {
  for (let i = 0; i < 101; i++) {
    const id = `20000000-0000-4000-8000-${String(i).padStart(12, "0")}`;
    mock.records.set(`${path}/photos/${id}`, { deletedAt: mock.Timestamp.now() });
  }
  const currentId = `20000000-0000-4000-8000-${String(101).padStart(12, "0")}`;
  mock.records.set(`${path}/photos/${currentId}`, { sizeBytes: 30, sha256: "a".repeat(64), wrappedKeys: { owner: wrap } });
  const first = response(); await live.listPhotos(request("owner"), first);
  assert.equal(first.body.items.length, 100);
  assert(first.body.nextCursor);
  const second = response();
  await live.listPhotos({ ...request("owner"), query: { cursor: first.body.nextCursor } }, second);
  assert(second.body.items.some((item) => item.photoId === currentId));
  assert.equal(second.body.nextCursor, null);
});
