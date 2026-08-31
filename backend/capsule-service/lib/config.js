"use strict";

/**
 * Centralized, validated runtime configuration.
 *
 * Secrets (TICKET_SECRET) are mounted from Google Secret Manager. Everything
 * else comes from plain Cloud Run env vars with safe defaults so the service
 * fails closed when something critical is missing.
 */

function intEnv(name, fallback, { min = 0, max = Number.MAX_SAFE_INTEGER } = {}) {
  const raw = process.env[name];
  if (raw == null || raw === "") return fallback;
  const parsed = parseInt(raw, 10);
  if (Number.isNaN(parsed)) return fallback;
  return Math.min(Math.max(parsed, min), max);
}

function boolEnv(name, fallback) {
  const raw = process.env[name];
  if (raw == null || raw === "") return fallback;
  return raw.trim().toLowerCase() === "true";
}

// Usernames a user may not claim (impersonation / routing / abuse surface).
const RESERVED_USERNAMES = new Set([
  "admin", "administrator", "root", "support", "help", "info", "contact",
  "lumistora", "lumi", "team", "staff", "moderator", "mod", "system",
  "security", "abuse", "report", "official", "api", "null", "undefined", "me",
  "you", "everyone", "all", "anonymous", "user", "users", "test", "capsule",
]);

const config = {
  port: intEnv("PORT", 8080),

  // Firebase / GCP
  projectId:
    process.env.GOOGLE_CLOUD_PROJECT ||
    process.env.GCLOUD_PROJECT ||
    process.env.PROJECT_ID ||
    "",
  // Cloud Storage bucket that holds the encrypted capsule blobs.
  storageBucket: process.env.STORAGE_BUCKET || "",

  // Secret (HMAC key for download tickets). The service refuses to start without it.
  ticketSecret: process.env.TICKET_SECRET || "",

  // App integrity. Keep true in production; only disable for local testing.
  appCheckEnforce: boolEnv("APP_CHECK_ENFORCE", true),

  // Share policy — pending shares auto-expire and are purged.
  defaultTtlHours: intEnv("DEFAULT_TTL_HOURS", 336, { min: 1, max: 8760 }), // 14d
  maxTtlHours: intEnv("MAX_TTL_HOURS", 720, { min: 1, max: 8760 }), // 30d
  maxBlobBytes: intEnv("MAX_BLOB_BYTES", 50 * 1024 * 1024, { min: 1 }), // 50 MiB

  // Download ticket lifetime (seconds) returned on accept.
  ticketTtlSeconds: intEnv("TICKET_TTL_SECONDS", 300, { min: 30, max: 3600 }),

  // Username policy (Telegram-style handles).
  usernameRegex: /^[a-z][a-z0-9_]{4,31}$/,
  reservedUsernames: RESERVED_USERNAMES,

  // Per-user, per-instance rate limiting.
  rateLimitWindowMs: intEnv("RATE_LIMIT_WINDOW_MS", 60_000, { min: 1000 }),
  rateLimitMax: intEnv("RATE_LIMIT_MAX", 60, { min: 1 }),

  // Optional direct-feedback delivery. The service remains healthy without
  // these so sharing is never taken down by a mail-provider configuration.
  resendApiKey: process.env.RESEND_API_KEY || "",
  feedbackFrom: process.env.FEEDBACK_FROM || "",
  feedbackTo: process.env.FEEDBACK_TO || "dev@lumistora.com",
  // Feedback can contain personal data. Retain the durable delivery record only
  // long enough for the team to investigate a mail-provider failure.
  feedbackRetentionDays: intEnv("FEEDBACK_RETENTION_DAYS", 30, { min: 1, max: 365 }),
};

/** Throws if a required production secret/setting is missing. */
function assertReady() {
  const missing = [];
  if (!config.storageBucket) missing.push("STORAGE_BUCKET");
  if (!config.ticketSecret || config.ticketSecret.length < 16) {
    missing.push("TICKET_SECRET (>=16 chars)");
  }
  if (missing.length > 0) {
    throw new Error(
      `Capsule Share service misconfigured. Missing/invalid: ${missing.join(", ")}`
    );
  }
}

module.exports = { config, assertReady };
