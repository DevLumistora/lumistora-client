"use strict";

const { Errors } = require("./errors");
const { config } = require("./config");

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const HEX64_RE = /^[0-9a-f]{64}$/i;
const B64URL_RE = /^[A-Za-z0-9_-]+$/;

function requireUuid(value, field) {
  if (typeof value !== "string" || !UUID_RE.test(value)) {
    throw Errors.invalid(`'${field}' must be a UUID.`);
  }
  return value.toLowerCase();
}

function requireSha256Hex(value, field) {
  if (typeof value !== "string" || !HEX64_RE.test(value)) {
    throw Errors.invalid(`'${field}' must be a 64-char hex SHA-256.`);
  }
  return value.toLowerCase();
}

function requireSizeBytes(value) {
  const n = Number(value);
  if (!Number.isInteger(n) || n <= 0) {
    throw Errors.invalid("'sizeBytes' must be a positive integer.");
  }
  if (n > config.maxBlobBytes) {
    throw Errors.invalid(
      `Capsule too large. Max is ${config.maxBlobBytes} bytes.`
    );
  }
  return n;
}

function optionalTtlHours(value) {
  if (value == null) return config.defaultTtlHours;
  const n = Number(value);
  if (!Number.isInteger(n) || n < 1) {
    throw Errors.invalid("'ttlHours' must be a positive integer.");
  }
  return Math.min(n, config.maxTtlHours);
}

/** Optional, non-PII UI hint (e.g. capsule name). Bounded and sanitized. */
function optionalLabel(value, field, max = 60) {
  if (value == null) return null;
  if (typeof value !== "string") {
    throw Errors.invalid(`'${field}' must be a string.`);
  }
  const trimmed = value.trim().slice(0, max);
  return trimmed.length > 0 ? trimmed : null;
}

/** Optional small integer item count for receiver-side UI previews. */
function optionalItemCount(value) {
  if (value == null) return null;
  const n = Number(value);
  if (!Number.isInteger(n) || n < 0 || n > 10000) return null;
  return n;
}

/** Downloads require an explicit boolean opt-in; legacy shares are read-only. */
function optionalAllowsDownloads(value) {
  if (value == null) return false;
  if (typeof value !== "boolean") {
    throw Errors.invalid("'allowsDownloads' must be a boolean.");
  }
  return value;
}

// ── Identity + E2E key validators ────────────────────────────────────────────

/** Normalizes + validates a Telegram-style username. Returns the lowercase form. */
function requireUsername(value, field = "username") {
  if (typeof value !== "string") {
    throw Errors.invalid(`'${field}' must be a string.`);
  }
  const normalized = value.trim().toLowerCase();
  if (!config.usernameRegex.test(normalized)) {
    throw Errors.invalid(
      "Username must be 5–32 characters, start with a letter, and use only lowercase letters, numbers, or underscores."
    );
  }
  if (config.reservedUsernames.has(normalized)) {
    throw Errors.invalid("That username is reserved. Please choose another.");
  }
  return normalized;
}

/** Validates a base64url X25519 public key (32 raw bytes). Returns as-is. */
function requirePublicKey(value, field = "publicKey") {
  if (typeof value !== "string" || !B64URL_RE.test(value)) {
    throw Errors.invalid(`'${field}' must be a base64url string.`);
  }
  const bytes = Buffer.from(value, "base64url");
  if (bytes.length !== 32) {
    throw Errors.invalid(`'${field}' must decode to a 32-byte X25519 key.`);
  }
  return value;
}

/**
 * Validates the opaque wrapped-key envelope the sender produced for the
 * recipient: `{ epk, n, ct }` (all base64url). The server never opens it; it
 * only checks shape + sane sizes and passes it through.
 */
function requireWrappedKey(value, field = "wrappedKey") {
  if (!value || typeof value !== "object") {
    throw Errors.invalid(`'${field}' must be an object.`);
  }
  const check = (k, min, max) => {
    const v = value[k];
    if (typeof v !== "string" || !B64URL_RE.test(v)) {
      throw Errors.invalid(`'${field}.${k}' must be a base64url string.`);
    }
    const len = Buffer.from(v, "base64url").length;
    if (len < min || len > max) {
      throw Errors.invalid(`'${field}.${k}' has an unexpected length.`);
    }
    return v;
  };
  return {
    epk: check("epk", 32, 32), // ephemeral X25519 public key
    n: check("n", 12, 12), // AES-GCM nonce
    ct: check("ct", 33, 96), // 32-byte content key + 16-byte tag (+slack)
  };
}

module.exports = {
  requireUuid,
  requireSha256Hex,
  requireSizeBytes,
  optionalTtlHours,
  optionalLabel,
  optionalItemCount,
  optionalAllowsDownloads,
  requireUsername,
  requirePublicKey,
  requireWrappedKey,
};
