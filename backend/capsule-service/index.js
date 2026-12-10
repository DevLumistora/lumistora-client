"use strict";

/**
 * Lumistora Capsule Share service — Cloud Run.
 *
 * Directed, zero-knowledge, end-to-end-encrypted capsule transfer between
 * Lumistora users identified by @username:
 *   1. Users register a @username + their X25519 public key (POST /v1/register).
 *   2. A sender looks up a recipient (GET /v1/users/lookup), encrypts the capsule
 *      client-side, wraps the content key to the recipient's public key, uploads
 *      the ciphertext, then POSTs /v1/shares addressed to that recipient.
 *   3. The recipient lists /v1/inbox, accepts a share to get the wrapped key + a
 *      short-lived download ticket, then downloads and decrypts locally.
 *
 * Every /v1 route requires a Firebase ID token and an App Check token.
 */

const express = require("express");
const { config, assertReady } = require("./lib/config");

// Fail fast and loudly if secrets/config are missing.
assertReady();

const {
  requireAuth,
  requireAppCheck,
  rateLimit,
} = require("./lib/middleware");
const { asyncHandler, errorMiddleware } = require("./lib/errors");
const shares = require("./lib/shares");
const profile = require("./lib/profile");
const feedback = require("./lib/feedback");
const comments = require("./lib/comments");
const livePhotos = require("./lib/live-photos");

const app = express();
app.disable("x-powered-by");
app.set("trust proxy", true);
app.use(express.json({ limit: "16kb" }));

// ── Public health endpoints ──────────────────────────────────────────────────
app.get("/", (_req, res) =>
  res.json({ status: "ok", service: "lumistora-capsule-service" })
);
app.get("/health", (_req, res) => res.json({ status: "ok" }));

// The blob download is authorized by a download ticket (not a session), so it is
// registered BEFORE the session-required router and behind App Check only.
app.get(
  "/v1/shares/:shareId/blob",
  requireAppCheck,
  asyncHandler(shares.downloadBlob)
);

// ── Authenticated + attested API ─────────────────────────────────────────────
const secure = express.Router();
secure.use(requireAppCheck, requireAuth, rateLimit);

// Identity / directory
secure.post("/register", asyncHandler(profile.registerProfile));
secure.get("/username/check", asyncHandler(profile.checkUsername));
secure.get("/users/lookup", asyncHandler(profile.lookupUser));
secure.delete("/account", asyncHandler(profile.deleteAccount));
secure.post("/feedback", asyncHandler(feedback.submitFeedback));

// Sharing
secure.post("/shares", asyncHandler(shares.createShare));
secure.get("/inbox", asyncHandler(shares.listInbox));
secure.post("/shares/:shareId/accept", asyncHandler(shares.acceptShare));
secure.post("/shares/:shareId/decline", asyncHandler(shares.declineShare));
secure.get("/shares/:shareId", asyncHandler(shares.getShareStatus));
secure.delete("/shares/:shareId", asyncHandler(shares.revokeShare));
secure.get("/story-lights/:threadId/comments", asyncHandler(comments.listComments));
secure.post("/story-lights/:threadId/comments", asyncHandler(comments.postComment));
secure.delete("/story-lights/:threadId/comments/:commentId", asyncHandler(comments.deleteComment));
secure.get("/story-lights/:threadId/status", asyncHandler(comments.storyLightStatus));
secure.delete("/story-lights/:threadId", asyncHandler(comments.deleteStoryLight));
secure.get("/story-lights/:threadId/members", asyncHandler(livePhotos.members));
secure.get("/story-lights/:threadId/photos", asyncHandler(livePhotos.listPhotos));
secure.post("/story-lights/:threadId/photos/:photoId/blob",
  express.raw({ type: "application/octet-stream", limit: "8mb" }), asyncHandler(livePhotos.uploadBlob));
secure.get("/story-lights/:threadId/photos/:photoId/blob", asyncHandler(livePhotos.downloadBlob));
secure.post("/story-lights/:threadId/photos/:photoId", asyncHandler(livePhotos.createPhoto));
secure.delete("/story-lights/:threadId/photos/:photoId", asyncHandler(livePhotos.deletePhoto));

app.use("/v1", secure);

app.use((_req, res) =>
  res.status(404).json({ error: { code: "NOT_FOUND", message: "Not found." } })
);
app.use(errorMiddleware);

app.listen(config.port, () => {
  console.log(
    `Capsule Share service listening on :${config.port} ` +
      `(appCheck=${config.appCheckEnforce ? "enforced" : "OFF"})`
  );
});
