"use strict";

/**
 * User identity: Telegram-style usernames + published E2E public keys.
 *
 * Two Firestore locations back the directory:
 *   usernames/{username}  { uid, displayName, publicKey, updatedAt }  — public
 *       directory. Security rules allow authenticated `get` (exact-handle
 *       lookup) but deny `list` (no enumeration) and all client writes; only
 *       this service (Admin SDK) writes it.
 *   users/{uid}           { username, publicKey, displayName, updatedAt, ... }
 *       — the owner's private profile (owner-only by rules).
 *
 * Usernames are reserved transactionally so two devices racing for the same
 * handle cannot both win.
 */

const { db, bucket, FieldValue, Timestamp } = require("./admin");
const { Errors } = require("./errors");
const v = require("./validation");

const USERNAMES = "usernames";
const USERS = "users";
const SHARES = "shares";
const DELETED_USERNAMES = "deletedUsernames";

function usernameRef(username) {
  return db.collection(USERNAMES).doc(username);
}
function userRef(uid) {
  return db.collection(USERS).doc(uid);
}
function deletedUsernameRef(username) {
  return db.collection(DELETED_USERNAMES).doc(username);
}

/**
 * POST /v1/register  { username, publicKey, displayName? }
 * Claims/updates the caller's handle and publishes their E2E public key.
 * Idempotent when the caller re-registers the same handle.
 */
async function registerProfile(req, res) {
  const uid = req.uid;
  const body = req.body || {};
  const username = v.requireUsername(body.username);
  const publicKey = v.requirePublicKey(body.publicKey);
  const displayName = v.optionalLabel(body.displayName, "displayName", 40);

  await db.runTransaction(async (tx) => {
    const meSnap = await tx.get(userRef(uid));
    const oldUsername = meSnap.exists ? meSnap.data().username : null;
    const targetSnap = await tx.get(usernameRef(username));
    const deletedTargetSnap = await tx.get(deletedUsernameRef(username));

    if (deletedTargetSnap.exists) {
      throw Errors.forbidden(
        "That username belonged to a deleted account and is no longer available."
      );
    }

    if (targetSnap.exists && targetSnap.data().uid !== uid) {
      throw Errors.forbidden("That username is already taken.");
    }

    // Release a previously-held, different handle (only if it still maps to us).
    if (oldUsername && oldUsername !== username) {
      const oldSnap = await tx.get(usernameRef(oldUsername));
      if (oldSnap.exists && oldSnap.data().uid === uid) {
        tx.delete(usernameRef(oldUsername));
      }
    }

    const now = FieldValue.serverTimestamp();
    tx.set(usernameRef(username), {
      uid,
      displayName: displayName || null,
      publicKey,
      updatedAt: now,
    });
    tx.set(
      userRef(uid),
      { username, publicKey, displayName: displayName || null, updatedAt: now },
      { merge: true }
    );
  });

  res.json({ username, publicKey });
}

/**
 * GET /v1/username/check?u=<handle>
 * Availability check for the setup UI. `available` is true when the handle is
 * valid and either unclaimed or already owned by the caller.
 */
async function checkUsername(req, res) {
  const uid = req.uid;
  let username;
  try {
    username = v.requireUsername(req.query.u);
  } catch (e) {
    return res.json({ available: false, reason: e.message });
  }
  const snap = await usernameRef(username).get();
  const deletedSnap = await deletedUsernameRef(username).get();
  const available = !deletedSnap.exists && (!snap.exists || snap.data().uid === uid);
  res.json({
    available,
    username,
    reason: deletedSnap.exists ? "That account was deleted." : null,
  });
}

/**
 * GET /v1/users/lookup?u=<handle>
 * Resolves a handle to the routing + public-key info a sender needs to address
 * and E2E-wrap a capsule. Returns only public directory fields.
 */
async function lookupUser(req, res) {
  const username = v.requireUsername(req.query.u);
  const snap = await usernameRef(username).get();
  if (!snap.exists) {
    const deletedSnap = await deletedUsernameRef(username).get();
    if (deletedSnap.exists) {
      throw Errors.gone(
        "This Lumistora account was deleted and can no longer receive Story Lights."
      );
    }
    throw Errors.notFound("No Lumistora user with that username.");
  }
  const data = snap.data();
  if (data.uid === req.uid) throw Errors.invalid("You can't share a capsule with yourself.");
  res.json({
    uid: data.uid,
    username,
    displayName: data.displayName || null,
    publicKey: data.publicKey,
  });
}

/** Admin-side resolver reused by the share-create path. */
async function resolveUsername(username) {
  const snap = await usernameRef(username).get();
  if (snap.exists) return { username, ...snap.data() };
  const deletedSnap = await deletedUsernameRef(username).get();
  return deletedSnap.exists ? { username, deleted: true } : null;
}

/**
 * DELETE /v1/account  — server-side data erasure for account deletion
 * (App Store Guideline 5.1.1(v)). Revokes the caller's outgoing shares + blobs,
 * releases their username, and deletes their profile doc. The client then
 * deletes the Firebase Auth user itself.
 */
async function deleteAccount(req, res) {
  const uid = req.uid;
  await userRef(uid).set({ deleting: true }, { merge: true });
  await require("./comments").deleteAccountComments(uid);

  // 1) Revoke outgoing shares and delete their ciphertext blobs.
  const outgoing = await db.collection(SHARES).where("senderUid", "==", uid).get();
  await Promise.all(
    outgoing.docs.map(async (doc) => {
      const blobPath = doc.data().blobPath;
      if (blobPath) {
        await bucket().file(blobPath).delete({ ignoreNotFound: true });
      }
      await doc.ref.delete();
    })
  );

  // 2) Remove incoming payloads that can no longer be opened.
  const incoming = await db.collection(SHARES).where("recipientUid", "==", uid).get();
  await Promise.all(
    incoming.docs.map(async (doc) => {
      const blobPath = doc.data().blobPath;
      if (blobPath) {
        await bucket().file(blobPath).delete({ ignoreNotFound: true }).catch(() => {});
      }
      await doc.ref.delete();
    })
  );

  // 3) Replace the username reservation with a deletion tombstone. Keeping the
  // handle unavailable prevents cached recipient entries from ever being routed
  // to a different account and lets senders see an accurate error.
  const meSnap = await userRef(uid).get();
  const username = meSnap.exists ? meSnap.data().username : null;
  if (username) {
    await db.runTransaction(async (tx) => {
      const uSnap = await tx.get(usernameRef(username));
      if (uSnap.exists && uSnap.data().uid === uid) {
        tx.delete(usernameRef(username));
      }
      tx.set(deletedUsernameRef(username), {
        deletedAt: FieldValue.serverTimestamp(),
      });
      tx.delete(userRef(uid));
    });
  } else {
    await userRef(uid).delete().catch(() => {});
  }

  res.json({ status: "deleted" });
}

module.exports = {
  registerProfile,
  checkUsername,
  lookupUser,
  resolveUsername,
  deleteAccount,
  Timestamp,
};
