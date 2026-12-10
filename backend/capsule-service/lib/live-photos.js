"use strict";

const crypto = require("crypto");
const { db, bucket, Timestamp } = require("./admin");
const { Errors } = require("./errors");
const v = require("./validation");
const comments = require("./comments");

const MAX_PHOTOS = 10;
const MAX_PHOTO_BYTES = 8 * 1024 * 1024;
const photoRef = (threadId, photoId) => comments.threadRef(threadId).collection("photos").doc(photoId);
const blobPath = (threadId, photoId) => `storyLightPhotos/${threadId}/${photoId}.bin`;

async function members(req, res) {
  const id = v.requireUuid(req.params.threadId, "threadId");
  await comments.access(id, req.uid);
  const snap = await comments.threadRef(id).collection("storyLightMembers").get();
  const active = snap.docs.filter((doc) => doc.data().active);
  if (active.length > 50) throw Errors.invalid("Too many Story Light members.");
  const users = active.length ? await db.getAll(...active.map((doc) => db.collection("users").doc(doc.id))) : [];
  if (users.some((doc) => !doc.exists || !doc.data().publicKey || doc.data().deleting)) {
    throw Errors.gone("A member’s encryption key is unavailable. Try again later.");
  }
  res.json({ members: users.map((doc) => ({ uid: doc.id, publicKey: doc.data().publicKey })) });
}

async function uploadBlob(req, res) {
  const id = v.requireUuid(req.params.threadId, "threadId");
  const photoId = v.requireUuid(req.params.photoId, "photoId");
  await comments.access(id, req.uid);
  if (!Buffer.isBuffer(req.body) || req.body.length < 29 || req.body.length > MAX_PHOTO_BYTES) {
    throw Errors.invalid("Encrypted photo exceeds the size limit.");
  }
  const sha256 = crypto.createHash("sha256").update(req.body).digest("hex");
  const file = bucket().file(blobPath(id, photoId));
  try {
    await file.save(req.body, { resumable: false, preconditionOpts: { ifGenerationMatch: 0 },
      metadata: { contentType: "application/octet-stream", metadata: { sha256, uploaderUid: req.uid } } });
  } catch (error) {
    if (error.code === 412) throw Errors.invalid("This photo ID is already in use.");
    throw error;
  }
  res.status(201).json({ sizeBytes: req.body.length, sha256 });
}

async function createPhoto(req, res) {
  const id = v.requireUuid(req.params.threadId, "threadId");
  const photoId = v.requireUuid(req.params.photoId, "photoId");
  const sha256 = v.requireSha256Hex(req.body?.sha256, "sha256");
  const sizeBytes = v.requireSizeBytes(req.body?.sizeBytes);
  if (sizeBytes > MAX_PHOTO_BYTES) throw Errors.invalid("Encrypted photo exceeds the size limit.");
  const wraps = req.body?.wrappedKeys;
  if (!wraps || typeof wraps !== "object" || Array.isArray(wraps) || Object.keys(wraps).length > 50) {
    throw Errors.invalid("Wrapped keys are required for every member.");
  }
  const file = bucket().file(blobPath(id, photoId));
  const [meta] = await file.getMetadata();
  if (Number(meta.size) !== sizeBytes || meta.metadata?.sha256 !== sha256 || meta.metadata?.uploaderUid !== req.uid) {
    throw Errors.invalid("Uploaded encrypted photo does not match its registration.");
  }
  await db.runTransaction(async (tx) => {
    await comments.access(id, req.uid, tx);
    const thread = await tx.get(comments.threadRef(id));
    const photos = thread.data().photoCount == null
      ? await tx.get(comments.threadRef(id).collection("photos").limit(101)) : null;
    const count = thread.data().photoCount ?? photos.docs.filter((doc) => !doc.data().deletedAt).length;
    if (count >= MAX_PHOTOS) {
      throw Errors.invalid("This Story Light is full.");
    }
    const memberSnap = await tx.get(comments.threadRef(id).collection("storyLightMembers"));
    const active = memberSnap.docs.filter((doc) => doc.data().active).map((doc) => doc.id);
    if (!active.includes(req.uid) || Object.keys(wraps).length !== active.length ||
        active.some((uid) => !Object.prototype.hasOwnProperty.call(wraps, uid))) {
      throw Errors.invalid("Membership changed. Retry the photo upload.");
    }
    const checked = Object.fromEntries(active.map((uid) => [uid, v.requireWrappedKey(wraps[uid])]));
    const ref = photoRef(id, photoId);
    const existing = await tx.get(ref);
    if (existing.exists) throw Errors.invalid("This photo ID is already in use.");
    tx.create(ref, { imageId: photoId, uploaderUid: req.uid, sizeBytes, sha256,
      wrappedKeys: checked, blobPath: blobPath(id, photoId), createdAt: Timestamp.now() });
    tx.update(comments.threadRef(id), { photoCount: count + 1,
      photoRevision: (thread.data().photoRevision || 0) + 1 });
  });
  res.status(201).json({ status: "active" });
}

async function listPhotos(req, res) {
  const id = v.requireUuid(req.params.threadId, "threadId");
  await comments.access(id, req.uid);
  const limit = 100;
  const cursor = req.query?.cursor;
  if (cursor != null) v.requireUuid(cursor, "cursor");
  let query = comments.threadRef(id).collection("photos").orderBy("__name__").limit(limit + 1);
  if (cursor) query = query.startAfter(cursor);
  const snap = await query.get();
  const page = snap.docs.slice(0, limit);
  res.json({ items: page.map((doc) => {
    const p = doc.data();
    return { photoId: doc.id, deleted: !!p.deletedAt, sizeBytes: p.sizeBytes || null,
      sha256: p.sha256 || null, wrappedKey: p.wrappedKeys?.[req.uid] || null };
  }), nextCursor: snap.docs.length > limit ? page[page.length - 1].id : null });
}

async function downloadBlob(req, res) {
  const id = v.requireUuid(req.params.threadId, "threadId");
  const photoId = v.requireUuid(req.params.photoId, "photoId");
  await comments.access(id, req.uid);
  const photo = await photoRef(id, photoId).get();
  if (!photo.exists || photo.data().deletedAt || !photo.data().blobPath || !photo.data().wrappedKeys?.[req.uid]) {
    throw Errors.notFound();
  }
  const [data] = await bucket().file(photo.data().blobPath).download();
  res.setHeader("Content-Type", "application/octet-stream");
  res.setHeader("Cache-Control", "no-store");
  res.send(data);
}

async function deletePhoto(req, res) {
  const id = v.requireUuid(req.params.threadId, "threadId");
  const photoId = v.requireUuid(req.params.photoId, "photoId");
  const path = await db.runTransaction(async (tx) => {
    const actor = await comments.access(id, req.uid, tx);
    if (actor.ownerUid !== req.uid) throw Errors.forbidden("Only the owner can delete a shared photo.");
    const ref = photoRef(id, photoId);
    const snap = await tx.get(ref);
    if (!snap.exists) throw Errors.notFound();
    if (!snap.data().deletedAt) {
      const thread = await tx.get(comments.threadRef(id));
      const photos = thread.data().photoCount == null
        ? await tx.get(comments.threadRef(id).collection("photos").limit(101)) : null;
      const count = thread.data().photoCount ?? photos.docs.filter((doc) => !doc.data().deletedAt).length;
      tx.update(ref, { deletedAt: Timestamp.now() });
      tx.update(comments.threadRef(id), { photoCount: Math.max(0, count - 1),
        photoRevision: (thread.data().photoRevision || 0) + 1 });
    }
    return snap.data().blobPath || null;
  });
  if (path) await bucket().file(path).delete({ ignoreNotFound: true });
  res.json({ status: "deleted" });
}

module.exports = { members, uploadBlob, createPhoto, listPhotos, downloadBlob, deletePhoto };
