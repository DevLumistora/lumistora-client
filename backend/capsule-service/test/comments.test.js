"use strict";
const { test, beforeEach } = require("node:test");
const assert = require("node:assert/strict");
const { createFirestore } = require("./helpers/firestore");
const mock = createFirestore();
const adminId = require.resolve("../lib/admin");
require.cache[adminId] = { id: adminId, loaded: true, exports: mock };
const comments = require("../lib/comments");
const threadId = "10000000-0000-4000-8000-000000000001";
const photoId = "20000000-0000-4000-8000-000000000001";
const uuid = (i) => `30000000-0000-4000-8000-${String(i).padStart(12, "0")}`;
const result = () => ({ status() { return this; }, json(body) { this.body = body; } });
const req = (uid = "receiver", body = {}) => ({ uid, params: { threadId }, query: {}, body });
function seedComment(i, authorUid = "owner", imageId = photoId, discussionId = threadId) {
  mock.records.set(`storyLightComments/${uuid(i)}`, { threadId: discussionId, imageId,
    authorUid, authorUsername: authorUid, text: `Comment ${i}`, deleted: false,
    createdAt: mock.Timestamp.fromMillis(100000) });
}
beforeEach(() => {
  mock.records.clear(); mock.reads.length = 0;
  for (const uid of ["owner", "receiver", "other", "outsider"]) mock.records.set(`users/${uid}`, { username: uid });
  for (const uid of ["owner", "receiver", "other", "outsider"]) mock.records.set(`usernames/${uid}`, { uid });
  mock.records.set(`storyLightThreads/${threadId}`, { ownerUid: "owner" });
  mock.records.set(`storyLightThreads/${threadId}/photos/${photoId}`, { imageId: photoId });
  for (const uid of ["owner", "receiver", "other"]) mock.records.set(`storyLightThreads/${threadId}/storyLightMembers/${uid}`, { uid, active: true });
});

test("all accepted recipients and the sender see the same photo conversation", async () => {
  await comments.postComment(req("receiver", { id: uuid(1), imageId: photoId, text: "Lovely picture" }), result());
  for (const uid of ["owner", "receiver", "other"]) {
    const res = result(); await comments.listComments(req(uid), res);
    assert.equal(res.body.items[0].text, "Lovely picture");
  }
  // No temporary shares document is needed after a transfer expires.
  assert.equal(mock.records.has(`shares/${threadId}`), false);
});

test("download permission never controls commenting", async () => {
  for (const allowsDownloads of [true, false]) {
    mock.records.set(`storyLightGrants/${uuid(10)}`, { threadId, recipientUid: "receiver", status: "active", allowsDownloads });
    await comments.postComment(req("receiver", { id: uuid(allowsDownloads ? 1 : 2), imageId: photoId,
      text: "I can comment" }), result());
    mock.records.delete("storyLightCommentLimits/receiver");
  }
  const response = result(); await comments.listComments(req("owner"), response);
  assert.equal(response.body.items.length, 2);
});

test("only the owner deletes a Story Light; members see the tombstone", async () => {
  await assert.rejects(comments.deleteStoryLight({ uid: "receiver", params: { threadId } }, result()), { statusCode: 403 });
  await comments.deleteStoryLight({ uid: "owner", params: { threadId } }, result());
  const status = result(); await comments.storyLightStatus({ uid: "receiver", params: { threadId } }, status);
  assert.equal(status.body.status, "deleted");
  await assert.rejects(comments.postComment(req("receiver", { id: uuid(3), imageId: photoId, text: "Too late" }), result()), { statusCode: 403 });
});

test("non-members, unknown photos, deleted accounts and blocked members cannot post", async () => {
  const body = { id: uuid(1), imageId: photoId, text: "Hello" };
  await assert.rejects(comments.postComment(req("outsider", body), result()), { statusCode: 403 });
  await assert.rejects(comments.listComments(req("outsider"), result()), { statusCode: 403 });
  await assert.rejects(comments.postComment(req("receiver", { ...body, imageId: uuid(99) }), result()), { statusCode: 400 });
  mock.records.set(`storyLightThreads/${threadId}/photos/${photoId}`, {
    imageId: photoId, deletedAt: mock.Timestamp.now(),
  });
  await assert.rejects(comments.postComment(req("receiver", body), result()), { statusCode: 400 });
  mock.records.set(`storyLightThreads/${threadId}/photos/${photoId}`, { imageId: photoId });
  mock.records.set("users/owner/blocks/receiver", {});
  await assert.rejects(comments.postComment(req("receiver", body), result()), { statusCode: 403 });
  mock.records.delete("users/owner/blocks/receiver");
  mock.records.set("users/owner", { deleting: true });
  await assert.rejects(comments.postComment(req("receiver", body), result()), { statusCode: 403 });
});

test("retries create one comment, rate limits apply across requests, and deleted comments stay deleted", async () => {
  const request = req("receiver", { id: uuid(1), imageId: photoId, text: "Hello" });
  await comments.postComment(request, result());
  await comments.postComment(request, result());
  assert.equal([...mock.records.keys()].filter((key) => key.startsWith("storyLightComments/")).length, 1);
  await assert.rejects(comments.postComment(req("receiver", { ...request.body, id: uuid(2) }), result()), { statusCode: 429 });
  await assert.rejects(comments.postComment(req("receiver", { ...request.body, text: "Changed" }), result()), { statusCode: 400 });
  await comments.deleteComment({ ...req("receiver"), params: { threadId, commentId: uuid(1) } }, result());
  const retried = result(); await comments.postComment(request, retried);
  assert.equal(retried.body.deleted, true);
});

test("only the author or folder owner can delete; block filtering works in both directions", async () => {
  seedComment(1, "receiver"); seedComment(2, "other");
  await assert.rejects(comments.deleteComment({ ...req("other"), params: { threadId, commentId: uuid(1) } }, result()), { statusCode: 403 });
  mock.records.set("users/other/blocks/receiver", {});
  const res = result(); await comments.listComments(req("receiver"), res);
  assert.deepEqual(res.body.items.map((item) => item.id), [uuid(1)]);
  await comments.deleteComment({ ...req("owner"), params: { threadId, commentId: uuid(1) } }, result());
  assert.equal(mock.records.get(`storyLightComments/${uuid(1)}`).deleted, true);
});

test("cursor pagination handles equal timestamps without duplicate or missing comments", async () => {
  for (let i = 1; i <= 65; i++) seedComment(i);
  const ids = []; let cursor = null;
  do {
    const res = result(); await comments.listComments({ ...req(), query: { cursor } }, res);
    ids.push(...res.body.items.map((item) => item.id)); cursor = res.body.nextCursor;
  } while (cursor);
  assert.equal(ids.length, 65); assert.equal(new Set(ids).size, 65);
  assert(mock.reads.filter((read) => read.path === "storyLightComments").every((read) => read.maximum === 31));
  await assert.rejects(comments.listComments({ ...req(), query: { cursor: "invalid" } }, result()), { statusCode: 400 });
});

test("photo filter and focused comment cannot leak a different photo or Story Light", async () => {
  for (let i = 1; i <= 40; i++) seedComment(i);
  seedComment(41, "owner", uuid(80)); seedComment(42, "owner", photoId, uuid(81));
  const res = result(); await comments.listComments({ ...req(), query: { imageId: photoId, focusId: uuid(1) } }, res);
  assert.equal(res.body.focusedComment.id, uuid(1));
  assert(res.body.items.every((item) => item.imageId === photoId && item.threadId === threadId));
  const denied = result(); await comments.listComments({ ...req(), query: { imageId: photoId, focusId: uuid(42) } }, denied);
  assert.equal(denied.body.focusedComment, null);
});

test("accept grants membership; revoking one copy preserves another active grant", async () => {
  mock.records.delete(`storyLightThreads/${threadId}/storyLightMembers/receiver`);
  mock.records.set(`storyLightGrants/${uuid(1)}`, { threadId, recipientUid: "receiver", status: "pending" });
  await mock.db.runTransaction((tx) => comments.acceptDiscussion(tx, uuid(1), { discussionId: threadId, senderUid: "owner", recipientUid: "receiver" }));
  assert(mock.records.has(`storyLightThreads/${threadId}/storyLightMembers/receiver`));
  mock.records.set(`storyLightGrants/${uuid(2)}`, { threadId, recipientUid: "receiver", status: "active" });
  await comments.revokeDiscussion(uuid(1));
  assert(mock.records.has(`storyLightThreads/${threadId}/storyLightMembers/receiver`));
  await comments.revokeDiscussion(uuid(2));
  assert(!mock.records.has(`storyLightThreads/${threadId}/storyLightMembers/receiver`));
});

test("a recipient cannot join from a snapshot made before live photos changed", async () => {
  mock.records.set(`storyLightThreads/${threadId}`, { ownerUid: "owner", photoRevision: 2 });
  mock.records.set(`storyLightGrants/${uuid(9)}`, { threadId, recipientUid: "receiver", status: "pending" });
  await assert.rejects(mock.db.runTransaction((tx) => comments.acceptDiscussion(tx, uuid(9), {
    discussionId: threadId, senderUid: "owner", recipientUid: "receiver", photoRevision: 1,
  })), { statusCode: 410 });
  assert.equal(mock.records.get(`storyLightGrants/${uuid(9)}`).status, "pending");
});

test("account cleanup removes authored comments and memberships, owner cleanup removes the discussion", async () => {
  seedComment(1, "receiver"); seedComment(2, "owner");
  await comments.deleteAccountComments("receiver");
  assert(!mock.records.has(`storyLightComments/${uuid(1)}`));
  assert(mock.records.has(`storyLightComments/${uuid(2)}`));
  assert(!mock.records.has(`storyLightThreads/${threadId}/storyLightMembers/receiver`));
  await comments.deleteAccountComments("owner");
  assert(!mock.records.has(`storyLightThreads/${threadId}`));
  assert(![...mock.records.keys()].some((key) => key.startsWith("storyLightComments/")));
});

test("share identity and comment validation reject malformed data", () => {
  assert.equal(comments.sharingIdentity({}), null);
  assert.throws(() => comments.sharingIdentity({ sourceAlbumId: threadId, imageIds: [photoId, photoId] }));
  assert.throws(() => comments.commentText("   "));
  assert.throws(() => comments.commentText("a".repeat(2001)));
  assert.equal(comments.commentText("🙂".repeat(2000)).length, 4000);
  assert.throws(() => comments.createDiscussion({}, { id: threadId }, { exists: true, data: () => ({ ownerUid: "owner" }) }, uuid(1), "outsider", "receiver", null));
});

test("a writable user profile cannot impersonate another registered username", async () => {
  mock.records.set("users/receiver", { username: "owner" });
  await assert.rejects(comments.postComment(req("receiver", { id: uuid(1), imageId: photoId, text: "Fake identity" }), result()), { statusCode: 403 });
});

test("new-share lifecycle binds one durable conversation to the original folder", async () => {
  mock.bucket = () => ({ file: () => ({ getMetadata: async () => [{ size: "32" }], delete: async () => {} }) });
  for (const [moduleName, exports] of [
    ["profile", { resolveUsername: async (username) => ({ uid: username }) }],
    ["tickets", { issueTicket: () => "test-ticket" }],
  ]) {
    const path = require.resolve(`../lib/${moduleName}`);
    require.cache[path] = { id: path, loaded: true, exports };
  }
  const shares = require("../lib/shares");
  const sourceAlbumId = uuid(500);
  for (const [i, recipient] of ["receiver", "other"].entries()) {
    const shareId = uuid(600 + i);
    await shares.createShare({ uid: "owner", body: {
      shareId, recipientUsername: recipient, sourceAlbumId, imageIds: [photoId],
      sizeBytes: 32, sha256: "a".repeat(64), allowsDownloads: false,
      wrappedKey: { epk: Buffer.alloc(32).toString("base64url"), n: Buffer.alloc(12).toString("base64url"), ct: Buffer.alloc(48).toString("base64url") },
    } }, result());
    assert(!mock.records.has(`storyLightThreads/${sourceAlbumId}/storyLightMembers/${recipient}`));
    await shares.acceptShare({ uid: recipient, params: { shareId } }, result());
    assert(mock.records.has(`storyLightThreads/${sourceAlbumId}/storyLightMembers/${recipient}`));
    mock.records.delete(`shares/${shareId}`); // Transfer TTL expires independently.
  }
  await comments.postComment({ uid: "receiver", params: { threadId: sourceAlbumId },
    body: { id: uuid(700), imageId: photoId, text: "Everyone can see this" } }, result());
  const feed = result();
  await comments.listComments({ uid: "other", params: { threadId: sourceAlbumId }, query: {} }, feed);
  assert.equal(feed.body.items[0].text, "Everyone can see this");
});
