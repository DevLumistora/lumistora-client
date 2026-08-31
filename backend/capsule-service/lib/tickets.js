"use strict";

/**
 * Download-ticket cryptography.
 *
 * A download ticket is a short-lived signed token returned when a recipient
 * accepts a share. It is required to stream the ciphertext blob, bound to the
 * shareId + the accepting uid, with an expiry. Stateless (HMAC), so the blob
 * download needs no extra Firestore reads.
 */

const crypto = require("crypto");
const { config } = require("./config");

function base64url(buf) {
  return Buffer.from(buf).toString("base64url");
}

/** Issues a stateless download ticket for (shareId, uid). */
function issueTicket(shareId, uid) {
  const payload = {
    sid: shareId,
    sub: uid,
    exp: Math.floor(Date.now() / 1000) + config.ticketTtlSeconds,
  };
  const body = base64url(JSON.stringify(payload));
  const sig = base64url(
    crypto.createHmac("sha256", config.ticketSecret).update(body).digest()
  );
  return `${body}.${sig}`;
}

/** Verifies a ticket; returns its payload or null when invalid/expired. */
function verifyTicket(ticket) {
  if (typeof ticket !== "string" || !ticket.includes(".")) return null;
  const [body, sig] = ticket.split(".");
  if (!body || !sig) return null;

  const expected = base64url(
    crypto.createHmac("sha256", config.ticketSecret).update(body).digest()
  );
  const a = Buffer.from(sig);
  const b = Buffer.from(expected);
  if (a.length !== b.length || !crypto.timingSafeEqual(a, b)) return null;

  let payload;
  try {
    payload = JSON.parse(Buffer.from(body, "base64url").toString("utf8"));
  } catch {
    return null;
  }
  if (!payload || typeof payload.exp !== "number") return null;
  if (Math.floor(Date.now() / 1000) > payload.exp) return null;
  return payload;
}

module.exports = { issueTicket, verifyTicket };
