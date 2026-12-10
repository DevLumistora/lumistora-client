"use strict";

const { db, bucket, Timestamp, FieldValue } = require("./admin");
const { Errors } = require("./errors");
const v = require("./validation");
const THREADS = "storyLightThreads";
const COMMENTS = "storyLightComments";
const GRANTS = "storyLightGrants";
const PAGE_SIZE = 30;

const threadRef = (id) => db.collection(THREADS).doc(id);
const memberRef = (id, uid) => threadRef(id).collection("storyLightMembers").doc(uid);
const userRef = (uid) => db.collection("users").doc(uid);
const blockRef = (uid, other) => userRef(uid).collection("blocks").doc(other);

function sharingIdentity(body) {
  if (body.sourceAlbumId == null && body.imageIds == null) return null; // Older clients.
  const id = v.requireUuid(body.sourceAlbumId, "sourceAlbumId");
  if (!Array.isArray(body.imageIds) || body.imageIds.length < 1 || body.imageIds.length > 100) {
    throw Errors.invalid("Share between 1 and 100 photo IDs to enable comments.");
  }
  const imageIds = body.imageIds.map((id) => v.requireUuid(id, "imageId"));
  if (new Set(imageIds).size !== imageIds.length) throw Errors.invalid("Photo IDs must be unique.");
  return { id, imageIds };
}

// Called inside the share-creation transaction, after all reads have completed.
function createDiscussion(tx, identity, existing, shareId, uid, recipientUid, expiresAt) {
  if (!identity) return;
  if (existing.exists && existing.data().ownerUid !== uid) throw Errors.forbidden();
  if (existing.exists && existing.data().deletedAt) throw Errors.gone("This Story Light was deleted.");
  if (!existing.exists) tx.create(threadRef(identity.id), { ownerUid: uid, createdAt: Timestamp.now(), photoCount: identity.imageIds.length, photoRevision: 0 });
  tx.set(memberRef(identity.id, uid), { uid, active: true });
  for (const imageId of identity.imageIds) {
    tx.set(threadRef(identity.id).collection("photos").doc(imageId), { imageId }, { merge: true });
  }
  tx.create(db.collection(GRANTS).doc(shareId), {
    threadId: identity.id, recipientUid, status: "pending", expiresAt,
  });
}

async function acceptDiscussion(tx, shareId, share) {
  if (!share.discussionId) return;
  const grantRef = db.collection(GRANTS).doc(shareId);
  const [grant, thread, owner, recipient, blocked, blocking] = await Promise.all([
    tx.get(grantRef), tx.get(threadRef(share.discussionId)),
    tx.get(userRef(share.senderUid)), tx.get(userRef(share.recipientUid)),
    tx.get(blockRef(share.senderUid, share.recipientUid)), tx.get(blockRef(share.recipientUid, share.senderUid)),
  ]);
  if (!grant.exists || !thread.exists || thread.data().deletedAt || grant.data().status === "revoked") throw Errors.gone();
  if (grant.data().status === "pending" && share.photoRevision != null &&
      share.photoRevision !== (thread.data().photoRevision || 0)) {
    throw Errors.gone("This Story Light changed after it was shared. Ask the owner to share it again.");
  }
  if (!owner.exists || owner.data().deleting || !recipient.exists || recipient.data().deleting || blocked.exists || blocking.exists) throw Errors.forbidden();
  tx.update(grantRef, { status: "active", expiresAt: FieldValue.delete() });
  tx.set(memberRef(share.discussionId, share.recipientUid), { uid: share.recipientUid, active: true });
}

async function revokeDiscussion(shareId) {
  const ref = db.collection(GRANTS).doc(shareId);
  await db.runTransaction(async (tx) => {
    const grant = await tx.get(ref);
    if (!grant.exists) return;
    const data = grant.data();
    const others = await tx.get(db.collection(GRANTS).where("threadId", "==", data.threadId)
      .where("recipientUid", "==", data.recipientUid).where("status", "==", "active").limit(2));
    tx.update(ref, { status: "revoked", expiresAt: Timestamp.fromMillis(Date.now() + 86400000) });
    if (!others.docs.some((doc) => doc.id !== shareId)) {
      tx.delete(memberRef(data.threadId, data.recipientUid));
    }
  });
}

async function access(id, uid, tx = null) {
  const get = (ref) => tx ? tx.get(ref) : ref.get();
  const [thread, member, me] = await Promise.all([get(threadRef(id)), get(memberRef(id, uid)), get(userRef(uid))]);
  if (!thread.exists || thread.data().deletedAt || !member.exists || !member.data().active) throw Errors.forbidden("This conversation is not available to you.");
  const ownerUid = thread.data().ownerUid;
  const [owner, blocked, blocking] = await Promise.all([
    get(userRef(ownerUid)), get(blockRef(ownerUid, uid)), get(blockRef(uid, ownerUid)),
  ]);
  if (!me.exists || me.data().deleting || !owner.exists || owner.data().deleting || blocked.exists || blocking.exists) {
    throw Errors.forbidden("This conversation is unavailable.");
  }
  return { ownerUid, username: me.data().username };
}

function encodeCursor(doc) {
  const time = doc.data().createdAt;
  return Buffer.from(JSON.stringify([time.seconds, time.nanoseconds, doc.id])).toString("base64url");
}
function decodeCursor(value) {
  if (value == null) return null;
  try {
    if (typeof value !== "string" || value.length > 256) throw new Error();
    const [seconds, nanos, id] = JSON.parse(Buffer.from(value, "base64url").toString());
    if (!Number.isSafeInteger(seconds) || seconds < 0 || !Number.isInteger(nanos) || nanos < 0 || nanos >= 1e9) throw new Error();
    return [new Timestamp(seconds, nanos), v.requireUuid(id, "cursor")];
  } catch { throw Errors.invalid("Invalid comment page cursor."); }
}
function serialize(doc) {
  const data = doc.data();
  return { id: doc.id, threadId: data.threadId, imageId: data.imageId,
    authorUid: data.authorUid, authorUsername: data.authorUsername,
    text: data.deleted ? "Comment deleted" : data.text,
    deleted: data.deleted === true, createdAt: data.createdAt.toDate().toISOString() };
}
async function visibleComments(docs, uid) {
  const authors = [...new Set(docs.map((doc) => doc.data().authorUid))].filter((author) => author !== uid);
  if (!authors.length) return docs.map(serialize);
  const refs = authors.flatMap((author) => [blockRef(uid, author), blockRef(author, uid)]);
  const blocks = await db.getAll(...refs);
  const hidden = new Set(authors.filter((_, i) => blocks[i * 2].exists || blocks[i * 2 + 1].exists));
  return docs.filter((doc) => !hidden.has(doc.data().authorUid)).map(serialize);
}

async function listComments(req, res) {
  const id = v.requireUuid(req.params.threadId, "threadId");
  await access(id, req.uid);
  const imageId = req.query.imageId == null ? null : v.requireUuid(req.query.imageId, "imageId");
  let query = db.collection(COMMENTS).where("threadId", "==", id);
  if (imageId) query = query.where("imageId", "==", imageId);
  query = query.orderBy("createdAt", "desc").orderBy("__name__", "desc");
  const cursor = decodeCursor(req.query.cursor);
  if (cursor) query = query.startAfter(...cursor);
  const page = await query.limit(PAGE_SIZE + 1).get();
  const docs = page.docs.slice(0, PAGE_SIZE);
  let focused = null;
  if (req.query.focusId) {
    const focusId = v.requireUuid(req.query.focusId, "focusId");
    const doc = await db.collection(COMMENTS).doc(focusId).get();
    if (doc.exists && doc.data().threadId === id && (!imageId || doc.data().imageId === imageId)) {
      focused = (await visibleComments([doc], req.uid))[0] || null;
    }
  }
  res.json({ items: await visibleComments(docs, req.uid),
    nextCursor: page.docs.length > PAGE_SIZE ? encodeCursor(docs[docs.length - 1]) : null,
    focusedComment: focused });
}

function commentText(value) {
  if (typeof value !== "string") throw Errors.invalid("Write a comment first.");
  const text = value.trim();
  if (!text.length || [...text].length > 2000) throw Errors.invalid("Comments must contain 1–2,000 characters.");
  return text;
}
async function postComment(req, res) {
  const id = v.requireUuid(req.params.threadId, "threadId");
  const commentId = v.requireUuid(req.body?.id, "id");
  const imageId = v.requireUuid(req.body?.imageId, "imageId");
  const text = commentText(req.body?.text);
  const ref = db.collection(COMMENTS).doc(commentId);
  const saved = await db.runTransaction(async (tx) => {
    const actor = await access(id, req.uid, tx);
    const username = v.requireUsername(actor.username);
    const limitRef = db.collection("storyLightCommentLimits").doc(req.uid);
    const [photo, existing, limit, directory] = await Promise.all([
      tx.get(threadRef(id).collection("photos").doc(imageId)), tx.get(ref), tx.get(limitRef),
      tx.get(db.collection("usernames").doc(username)),
    ]);
    if (!directory.exists || directory.data().uid !== req.uid) throw Errors.forbidden("Set up your username before commenting.");
    if (!photo.exists || photo.data().deletedAt) throw Errors.invalid("This photo is no longer in this Story Light.");
    if (existing.exists) {
      const previous = existing.data();
      if (previous.authorUid !== req.uid || previous.threadId !== id || previous.imageId !== imageId || (!previous.deleted && previous.text !== text)) {
        throw Errors.invalid("This comment ID has already been used.");
      }
      return serialize(existing); // A retry must never duplicate or resurrect a comment.
    }
    if (limit.exists && Date.now() - limit.data().lastPostedAt.toMillis() < 2000) throw Errors.rateLimited();
    const data = { threadId: id, imageId, authorUid: req.uid,
      authorUsername: username, text, deleted: false, createdAt: Timestamp.now() };
    tx.create(ref, data);
    tx.set(limitRef, { lastPostedAt: Timestamp.now() });
    return serialize({ id: commentId, data: () => data });
  });
  res.status(201).json(saved);
}

async function deleteComment(req, res) {
  const id = v.requireUuid(req.params.threadId, "threadId");
  const commentId = v.requireUuid(req.params.commentId, "commentId");
  await db.runTransaction(async (tx) => {
    const actor = await access(id, req.uid, tx);
    const ref = db.collection(COMMENTS).doc(commentId);
    const doc = await tx.get(ref);
    if (!doc.exists || doc.data().threadId !== id) throw Errors.notFound();
    if (doc.data().authorUid !== req.uid && actor.ownerUid !== req.uid) throw Errors.forbidden();
    tx.update(ref, { text: FieldValue.delete(), deleted: true });
  });
  res.json({ status: "deleted" });
}

async function storyLightStatus(req, res) {
  const id = v.requireUuid(req.params.threadId, "threadId");
  const [thread, member] = await Promise.all([threadRef(id).get(), memberRef(id, req.uid).get()]);
  if (!thread.exists) { res.json({ status: "not-shared" }); return; }
  if (!member.exists || !member.data().active) throw Errors.forbidden();
  res.json({ status: thread.data().deletedAt ? "deleted" : "active" });
}

async function deleteStoryLight(req, res) {
  const id = v.requireUuid(req.params.threadId, "threadId");
  const found = await db.runTransaction(async (tx) => {
    const ref = threadRef(id);
    const thread = await tx.get(ref);
    if (!thread.exists) return false;
    if (thread.data().ownerUid !== req.uid) throw Errors.forbidden("Only the owner can delete this Story Light.");
    if (!thread.data().deletedAt) tx.update(ref, { deletedAt: Timestamp.now() });
    return true;
  });
  if (found) await deleteThreadPhotoBlobs(id);
  // Keep the tombstone and member records so imported clients can remove their
  // local copies on refresh. Content and conversations are no longer accessible.
  res.json({ status: found ? "deleted" : "not-shared" });
}

async function deleteThreadPhotoBlobs(id) {
  let cursor = null;
  for (;;) {
    let query = threadRef(id).collection("photos").orderBy("__name__").limit(100);
    if (cursor) query = query.startAfter(cursor);
    const photos = await query.get();
    await Promise.allSettled(photos.docs.filter((doc) => doc.data().blobPath)
      .map((doc) => bucket().file(doc.data().blobPath).delete({ ignoreNotFound: true })));
    if (photos.docs.length < 100) break;
    cursor = photos.docs[photos.docs.length - 1].id;
  }
}

async function deleteQuery(query) {
  // Bounded batches instead of loading a user's lifetime history into memory.
  for (;;) {
    const page = await query.limit(200).get();
    if (page.empty) return;
    const batch = db.batch();
    page.docs.forEach((doc) => batch.delete(doc.ref));
    await batch.commit();
  }
}
async function deleteAccountComments(uid) {
  // The caller marks the profile deleting first, preventing concurrent new posts.
  for (;;) {
    const owned = await db.collection(THREADS).where("ownerUid", "==", uid).limit(20).get();
    if (owned.empty) break;
    for (const doc of owned.docs) {
      await deleteThreadPhotoBlobs(doc.id);
      await deleteQuery(db.collection(COMMENTS).where("threadId", "==", doc.id));
      await deleteQuery(db.collection(GRANTS).where("threadId", "==", doc.id));
      await db.recursiveDelete(doc.ref);
    }
  }
  await deleteQuery(db.collection(COMMENTS).where("authorUid", "==", uid));
  await deleteQuery(db.collectionGroup("storyLightMembers").where("uid", "==", uid));
  await deleteQuery(db.collection(GRANTS).where("recipientUid", "==", uid));
  await db.collection("storyLightCommentLimits").doc(uid).delete();
}

module.exports = { threadRef, access, sharingIdentity, createDiscussion, acceptDiscussion, revokeDiscussion,
  listComments, postComment, deleteComment, storyLightStatus, deleteStoryLight,
  deleteAccountComments, commentText, decodeCursor };
