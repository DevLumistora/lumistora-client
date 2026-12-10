"use strict";

/**
 * Capsule share lifecycle — directed, end-to-end-encrypted transfers.
 *
 * The server is zero-knowledge of capsule contents. The sender encrypts the
 * capsule with a random content key, wraps that key to the *recipient's* X25519
 * public key, and uploads only the ciphertext blob. We store the ciphertext plus
 * the opaque wrapped key (which only the recipient's device can open) and route
 * the share to the recipient's inbox.
 *
 * Firestore doc  shares/{shareId}:
 *   senderUid, senderUsername, recipientUid, recipientUsername,
 *   blobPath, sizeBytes, sha256, wrappedKey {epk,n,ct},
 *   status, label?, itemCount?, schemaVersion,
 *   createdAt, expiresAt, acceptedAt?, declinedAt?, revokedAt?
 *
 * Storage object  shares/{senderUid}/{shareId}.bin  (uploaded by the client SDK)
 */

const { db, bucket, FieldValue, Timestamp } = require("./admin");
const { config } = require("./config");
const { Errors } = require("./errors");
const tickets = require("./tickets");
const profile = require("./profile");
const v = require("./validation");
const comments = require("./comments");

const SCHEMA_VERSION = 2;
const SHARES = "shares";
const INBOX_SCAN_LIMIT = 100;

function blobPathFor(uid, shareId) {
  return `${SHARES}/${uid}/${shareId}.bin`;
}

async function deleteBlobQuietly(path) {
  if (!path) return;
  await bucket().file(path).delete({ ignoreNotFound: true }).catch(() => {});
}

/**
 * POST /v1/shares
 * Precondition: the client has already uploaded the ciphertext to
 * shares/{uid}/{shareId}.bin via the Firebase Storage SDK.
 */
async function createShare(req, res) {
  const uid = req.uid;
  const body = req.body || {};

  const shareId = v.requireUuid(body.shareId, "shareId");
  const recipientUsername = v.requireUsername(body.recipientUsername, "recipientUsername");
  const sizeBytes = v.requireSizeBytes(body.sizeBytes);
  const sha256 = v.requireSha256Hex(body.sha256, "sha256");
  const wrappedKey = v.requireWrappedKey(body.wrappedKey);
  const ttlHours = v.optionalTtlHours(body.ttlHours);
  const label = v.optionalLabel(body.label, "label");
  const itemCount = v.optionalItemCount(body.itemCount);
  const allowsDownloads = v.optionalAllowsDownloads(body.allowsDownloads);
  const discussion = comments.sharingIdentity(body);

  const blobPath = blobPathFor(uid, shareId);

  // The sender must be a registered user (has a handle + published key).
  const meSnap = await db.collection("users").doc(uid).get();
  const senderUsername = meSnap.exists ? meSnap.data().username : null;
  if (!senderUsername) {
    await deleteBlobQuietly(blobPath);
    throw Errors.forbidden("Set up a username before sharing capsules.");
  }

  // Resolve the recipient handle → uid + confirm they're a real user.
  const recipient = await profile.resolveUsername(recipientUsername);
  if (!recipient) {
    await deleteBlobQuietly(blobPath);
    throw Errors.notFound("No Lumistora user with that username.");
  }
  if (recipient.deleted) {
    await deleteBlobQuietly(blobPath);
    throw Errors.gone(
      "This Lumistora account was deleted and can no longer receive Story Lights."
    );
  }
  if (recipient.uid === uid) {
    await deleteBlobQuietly(blobPath);
    throw Errors.invalid("You can't share a capsule with yourself.");
  }

  // Respect the recipient's block list (UGC safety). Generic error avoids a
  // precise blocked/not-blocked oracle while still refusing delivery.
  const blocked = await db
    .collection("users").doc(recipient.uid)
    .collection("blocks").doc(uid).get();
  if (blocked.exists) {
    await deleteBlobQuietly(blobPath);
    throw Errors.forbidden("Unable to share with this user.");
  }

  const docRef = db.collection(SHARES).doc(shareId);
  if ((await docRef.get()).exists) {
    throw Errors.invalid("A share with this id already exists.");
  }

  // Confirm the uploaded blob exists and matches the declared size.
  const file = bucket().file(blobPath);
  let metadata;
  try {
    [metadata] = await file.getMetadata();
  } catch {
    throw Errors.invalid("Encrypted capsule was not uploaded before sharing.");
  }
  if (Number(metadata.size) !== sizeBytes) {
    throw Errors.invalid("Uploaded capsule size does not match request.");
  }

  const now = Date.now();
  const expiresAt = Timestamp.fromMillis(now + ttlHours * 3600 * 1000);

  const shareData = {
    senderUid: uid,
    senderUsername,
    recipientUid: recipient.uid,
    recipientUsername,
    blobPath,
    sizeBytes,
    sha256,
    wrappedKey,
    status: "pending",
    createdAt: Timestamp.fromMillis(now),
    expiresAt,
    label,
    itemCount,
    allowsDownloads,
    discussionId: discussion?.id || null,
    schemaVersion: SCHEMA_VERSION,
  };
  await db.runTransaction(async (tx) => {
    const [existing, thread, sender, receiver] = await Promise.all([
      tx.get(docRef),
      discussion ? tx.get(comments.threadRef(discussion.id)) : Promise.resolve(null),
      tx.get(db.collection("users").doc(uid)),
      tx.get(db.collection("users").doc(recipient.uid)),
    ]);
    if (existing.exists) throw Errors.invalid("A share with this id already exists.");
    if (!sender.exists || sender.data().deleting || !receiver.exists || receiver.data().deleting) throw Errors.gone();
    let photoRevision = thread?.exists ? (thread.data().photoRevision || 0) : 0;
    if (discussion && thread.exists) {
      const currentPhotos = await tx.get(comments.threadRef(discussion.id).collection("photos"));
      const included = new Set(discussion.imageIds);
      if (currentPhotos.docs.some((photo) => !photo.data().deletedAt && !included.has(photo.id))) {
        throw Errors.invalid("Story Light changed. Refresh it and share again.");
      }
      if (currentPhotos.docs.some((photo) => photo.data().deletedAt && included.has(photo.id))) {
        throw Errors.invalid("A deleted photo is still in this Story Light. Refresh it and share again.");
      }
      const existingIds = new Set(currentPhotos.docs.map((photo) => photo.id));
      if (discussion.imageIds.some((id) => !existingIds.has(id))) photoRevision += 1;
      // Older clients may have added photos locally before live sync existed.
      // Keep the authoritative count aligned with the encrypted snapshot.
      tx.update(comments.threadRef(discussion.id), {
        photoCount: discussion.imageIds.length, photoRevision,
      });
    }
    comments.createDiscussion(tx, discussion, thread, shareId, uid, recipient.uid, expiresAt);
    tx.create(docRef, { ...shareData, photoRevision });
  });

  res.status(201).json({
    shareId,
    recipientUsername,
    status: "pending",
    expiresAt: expiresAt.toDate().toISOString(),
  });
}

/**
 * GET /v1/inbox
 * Lists the caller's pending, unexpired incoming shares (newest first). No
 * ciphertext or wrapped key is returned here — that comes on accept.
 */
async function listInbox(req, res) {
  const uid = req.uid;
  const snap = await db
    .collection(SHARES)
    .where("recipientUid", "==", uid)
    .limit(INBOX_SCAN_LIMIT)
    .get();

  const now = Date.now();
  const candidates = snap.docs
    .map((d) => ({ id: d.id, ...d.data() }))
    .filter((s) => s.status === "pending" && (!s.expiresAt || s.expiresAt.toMillis() > now))
    .sort((a, b) => (b.createdAt?.toMillis() ?? 0) - (a.createdAt?.toMillis() ?? 0));
  const discussionIds = [...new Set(candidates.map((s) => s.discussionId).filter(Boolean))];
  const threads = discussionIds.length
    ? await db.getAll(...discussionIds.map((id) => comments.threadRef(id))) : [];
  const deleted = new Set(threads.filter((doc) => !doc.exists || doc.data().deletedAt).map((doc) => doc.id));
  const items = candidates
    .filter((s) => !deleted.has(s.discussionId))
    .map((s) => ({
      shareId: s.id,
      senderUid: s.senderUid,
      senderUsername: s.senderUsername || null,
      label: s.label || null,
      itemCount: s.itemCount ?? null,
      allowsDownloads: s.allowsDownloads === true,
      discussionId: s.discussionId || null,
      sizeBytes: s.sizeBytes,
      createdAt: s.createdAt?.toDate().toISOString() ?? null,
      expiresAt: s.expiresAt?.toDate().toISOString() ?? null,
    }));

  res.json({ items });
}

/**
 * POST /v1/shares/:shareId/accept
 * Recipient-only. Returns the wrapped key + a short-lived download ticket so the
 * client can fetch, verify, unwrap and decrypt the capsule. Marks the share
 * accepted and shortens its lifetime so the blob is purged soon after pickup.
 */
async function acceptShare(req, res) {
  const uid = req.uid;
  const shareId = v.requireUuid(req.params.shareId, "shareId");
  const docRef = db.collection(SHARES).doc(shareId);

  const share = await db.runTransaction(async (tx) => {
    const snap = await tx.get(docRef);
    if (!snap.exists) throw Errors.notFound("Share not found.");
    const share = snap.data();
    if (share.recipientUid !== uid) throw Errors.forbidden();
    if (!["pending", "accepted"].includes(share.status)) throw Errors.gone();
    if (share.expiresAt && share.expiresAt.toMillis() < Date.now()) throw Errors.gone("This share has expired.");
    await comments.acceptDiscussion(tx, shareId, share);
    tx.update(docRef, {
      status: "accepted", acceptedAt: FieldValue.serverTimestamp(),
      expiresAt: Timestamp.fromMillis(Date.now() + 3600 * 1000),
    });
    return share;
  });

  res.json({
    shareId,
    ticket: tickets.issueTicket(shareId, uid),
    downloadPath: `/v1/shares/${shareId}/blob`,
    ticketTtlSeconds: config.ticketTtlSeconds,
    sizeBytes: share.sizeBytes,
    sha256: share.sha256,
    wrappedKey: share.wrappedKey,
    senderUid: share.senderUid,
    senderUsername: share.senderUsername || null,
    label: share.label || null,
    itemCount: share.itemCount ?? null,
    allowsDownloads: share.allowsDownloads === true,
    discussionId: share.discussionId || null,
  });
}

/**
 * POST /v1/shares/:shareId/decline
 * Recipient-only. Deletes the ciphertext immediately and marks the share
 * declined so the sender can see it was not accepted.
 */
async function declineShare(req, res) {
  const uid = req.uid;
  const shareId = v.requireUuid(req.params.shareId, "shareId");
  const docRef = db.collection(SHARES).doc(shareId);

  const snap = await docRef.get();
  if (!snap.exists) throw Errors.notFound("Share not found.");
  const share = snap.data();
  if (share.recipientUid !== uid) throw Errors.forbidden();

  await comments.revokeDiscussion(shareId);
  await deleteBlobQuietly(share.blobPath);
  await docRef.update({
    status: "declined",
    declinedAt: FieldValue.serverTimestamp(),
    expiresAt: Timestamp.fromMillis(Date.now() + 3600 * 1000),
  });

  res.json({ shareId, status: "declined" });
}

/**
 * GET /v1/shares/:shareId/blob?ticket=...
 * Streams the ciphertext to a holder of a valid, unexpired ticket bound to this
 * shareId. The body is opaque ciphertext; the server cannot decrypt it.
 */
async function downloadBlob(req, res) {
  const shareId = v.requireUuid(req.params.shareId, "shareId");
  const ticket = req.query.ticket || req.headers["x-capsule-ticket"];

  const payload = tickets.verifyTicket(ticket);
  if (!payload || payload.sid !== shareId) {
    throw Errors.unauthorized("Invalid or expired download ticket.");
  }

  const snap = await db.collection(SHARES).doc(shareId).get();
  if (!snap.exists) throw Errors.notFound("Share not found.");
  const share = snap.data();
  if (share.status === "revoked" || share.status === "declined") throw Errors.gone();
  if (share.recipientUid !== payload.sub) throw Errors.unauthorized();

  const file = bucket().file(share.blobPath);
  res.setHeader("Content-Type", "application/octet-stream");
  res.setHeader("Content-Length", String(share.sizeBytes));
  res.setHeader("Cache-Control", "no-store");
  res.setHeader("X-Capsule-Sha256", share.sha256);

  const stream = file.createReadStream();
  stream.on("error", (err) => {
    console.error("Blob stream error:", err.message);
    if (!res.headersSent) {
      res.status(502).json({
        error: { code: "BLOB_READ_FAILED", message: "Could not read capsule." },
      });
    } else {
      res.destroy(err);
    }
  });
  stream.pipe(res);
}

/**
 * DELETE /v1/shares/:shareId   — sender revokes a share and deletes its blob.
 */
async function revokeShare(req, res) {
  const uid = req.uid;
  const shareId = v.requireUuid(req.params.shareId, "shareId");
  const docRef = db.collection(SHARES).doc(shareId);

  const snap = await docRef.get();
  if (!snap.exists) throw Errors.notFound("Share not found.");
  if (snap.data().senderUid !== uid) {
    throw Errors.forbidden("Only the sender can revoke this share.");
  }

  await comments.revokeDiscussion(shareId);
  await deleteBlobQuietly(snap.data().blobPath);
  await docRef.update({
    status: "revoked",
    revokedAt: FieldValue.serverTimestamp(),
    expiresAt: Timestamp.fromMillis(Date.now() + 3600 * 1000),
  });

  res.json({ shareId, status: "revoked" });
}

/**
 * GET /v1/shares/:shareId   — sender reads non-sensitive status.
 */
async function getShareStatus(req, res) {
  const uid = req.uid;
  const shareId = v.requireUuid(req.params.shareId, "shareId");
  const snap = await db.collection(SHARES).doc(shareId).get();
  if (!snap.exists) throw Errors.notFound("Share not found.");
  const share = snap.data();
  if (share.senderUid !== uid) throw Errors.forbidden();

  res.json({
    shareId,
    status: share.status,
    recipientUsername: share.recipientUsername || null,
    createdAt: share.createdAt?.toDate().toISOString() ?? null,
    expiresAt: share.expiresAt?.toDate().toISOString() ?? null,
    label: share.label || null,
    itemCount: share.itemCount ?? null,
  });
}

module.exports = {
  createShare,
  listInbox,
  acceptShare,
  declineShare,
  downloadBlob,
  revokeShare,
  getShareStatus,
};
