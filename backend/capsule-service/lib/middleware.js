"use strict";

const { auth, appCheck } = require("./admin");
const { config } = require("./config");
const { Errors, asyncHandler } = require("./errors");

/**
 * Verifies the Firebase ID token from `Authorization: Bearer <token>` and
 * attaches `req.uid`. Rejects unauthenticated callers.
 */
const requireAuth = asyncHandler(async (req, _res, next) => {
  const header = req.headers.authorization || "";
  const match = header.match(/^Bearer\s+(.+)$/i);
  if (!match) throw Errors.unauthorized("Missing bearer token.");

  let decoded;
  try {
    decoded = await auth.verifyIdToken(match[1], true);
  } catch {
    throw Errors.unauthorized("Invalid or expired session.");
  }
  req.uid = decoded.uid;
  next();
});

/**
 * Verifies the Firebase App Check token from `X-Firebase-AppCheck`. Confirms
 * the request comes from a genuine, unmodified build of the app (App Attest on
 * iOS). Can be disabled via APP_CHECK_ENFORCE=false for local testing only.
 */
const requireAppCheck = asyncHandler(async (req, _res, next) => {
  if (!config.appCheckEnforce) return next();

  const token = req.headers["x-firebase-appcheck"];
  if (!token || typeof token !== "string") {
    throw Errors.appCheck("Missing App Check token.");
  }
  try {
    await appCheck.verifyToken(token);
  } catch {
    throw Errors.appCheck("App Check verification failed.");
  }
  next();
});

// ── Per-user, per-instance rate limiting ─────────────────────────────────────
// In-memory and therefore approximate across Cloud Run instances. Sufficient as
// a first line of defense for the beta; move to a Firestore/Redis counter if a
// strict global limit becomes necessary.

const buckets = new Map();

function rateLimit(req, _res, next) {
  const key = req.uid || req.ip || "anon";
  const now = Date.now();
  let bucket = buckets.get(key);
  if (!bucket || now - bucket.windowStart > config.rateLimitWindowMs) {
    bucket = { windowStart: now, count: 0 };
    buckets.set(key, bucket);
  }
  bucket.count += 1;
  if (bucket.count > config.rateLimitMax) {
    return next(Errors.rateLimited());
  }
  next();
}

setInterval(() => {
  const now = Date.now();
  for (const [key, bucket] of buckets) {
    if (now - bucket.windowStart > config.rateLimitWindowMs * 2) {
      buckets.delete(key);
    }
  }
}, config.rateLimitWindowMs * 2).unref();

module.exports = { requireAuth, requireAppCheck, rateLimit };
