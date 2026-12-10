"use strict";

const { test } = require("node:test");
const assert = require("node:assert/strict");
const v = require("../lib/validation");

test("downloads require explicit boolean consent", () => {
  assert.equal(v.optionalAllowsDownloads(true), true);
  for (const value of [false, null, undefined]) {
    assert.equal(v.optionalAllowsDownloads(value), false);
  }
  for (const value of ["true", "false", 1, 0, {}, []]) {
    assert.throws(() => v.optionalAllowsDownloads(value));
  }
});

// In-memory service dependencies keep this contract test independent of Firebase.
const records = new Map();
const timestamp = (ms) => ({ toMillis: () => ms, toDate: () => new Date(ms) });
const snapshot = (id) => ({ id, exists: records.has(id), data: () => records.get(id) });
function stub(name, exports) {
  const id = require.resolve(`../lib/${name}`);
  require.cache[id] = { id, filename: id, loaded: true, exports };
}
stub("admin", {
  db: {
    runTransaction: async (fn) => fn({
      get: (ref) => ref.get(), create: (ref, value) => ref.create(value), update: (ref, value) => ref.update(value),
    }),
    collection: (name) => name === "users" ? {
      doc: () => ({
        get: async () => ({ exists: true, data: () => ({ username: "sender" }) }),
        collection: () => ({ doc: () => ({ get: async () => ({ exists: false }) }) }),
      }),
    } : {
      doc: (id) => ({
        get: async () => snapshot(id),
        create: async (value) => records.set(id, value),
        update: async (value) => records.set(id, { ...records.get(id), ...value }),
      }),
      where: () => ({ limit: () => ({ get: async () => ({ docs: [...records.keys()].map(snapshot) }) }) }),
    },
  },
  bucket: () => ({ file: () => ({ getMetadata: async () => [{ size: "32" }] }) }),
  FieldValue: { serverTimestamp: () => timestamp(Date.now()) },
  Timestamp: { fromMillis: timestamp },
});
stub("profile", { resolveUsername: async () => ({ uid: "receiver" }) });
stub("tickets", { issueTicket: () => "test-ticket" });
stub("comments", {
  sharingIdentity: () => null, createDiscussion: () => {}, acceptDiscussion: async () => {},
});
const shares = require("../lib/shares");
function response() {
  return { status() { return this; }, json(body) { this.body = body; } };
}

test("permission survives create, inbox and accept; legacy shares fail closed", async () => {
  for (const [index, allowed] of [true, false, undefined].entries()) {
    const shareId = `00000000-0000-4000-8000-00000000000${index}`;
    const body = {
      shareId, recipientUsername: "receiver", sizeBytes: 32, sha256: "a".repeat(64),
      wrappedKey: {
        epk: Buffer.alloc(32).toString("base64url"),
        n: Buffer.alloc(12).toString("base64url"),
        ct: Buffer.alloc(48).toString("base64url"),
      },
      allowsDownloads: allowed,
    };
    await shares.createShare({ uid: "sender", body }, response());
    assert.equal(records.get(shareId).allowsDownloads, allowed === true);
    if (allowed === undefined) delete records.get(shareId).allowsDownloads;
    const inbox = response();
    await shares.listInbox({ uid: "receiver" }, inbox);
    assert.equal(inbox.body.items.find((item) => item.shareId === shareId).allowsDownloads, allowed === true);
    const accepted = response();
    await shares.acceptShare({ uid: "receiver", params: { shareId } }, accepted);
    assert.equal(accepted.body.allowsDownloads, allowed === true);
  }
});
