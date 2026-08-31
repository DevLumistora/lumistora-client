"use strict";

/** Application error carrying an HTTP status and a stable machine code. */
class ApiError extends Error {
  constructor(statusCode, code, message) {
    super(message);
    this.statusCode = statusCode;
    this.code = code;
  }
}

const Errors = {
  unauthorized: (msg = "Authentication required.") =>
    new ApiError(401, "UNAUTHENTICATED", msg),
  appCheck: (msg = "App attestation failed.") =>
    new ApiError(401, "APP_CHECK_FAILED", msg),
  forbidden: (msg = "Not allowed.") => new ApiError(403, "FORBIDDEN", msg),
  notFound: (msg = "Not found.") => new ApiError(404, "NOT_FOUND", msg),
  invalid: (msg = "Invalid request.") => new ApiError(400, "INVALID_REQUEST", msg),
  rateLimited: (msg = "Too many requests. Please slow down.") =>
    new ApiError(429, "RATE_LIMITED", msg),
  gone: (msg = "This share is no longer available.") =>
    new ApiError(410, "SHARE_UNAVAILABLE", msg),
  internal: (msg = "An unexpected error occurred.") =>
    new ApiError(500, "INTERNAL_ERROR", msg),
};

function sendError(res, statusCode, code, message) {
  res.status(statusCode).json({ error: { code, message } });
}

/** Wraps async route handlers so rejected promises hit the error middleware. */
function asyncHandler(fn) {
  return (req, res, next) => Promise.resolve(fn(req, res, next)).catch(next);
}

// eslint-disable-next-line no-unused-vars
function errorMiddleware(err, req, res, _next) {
  if (err instanceof ApiError) {
    if (err.statusCode >= 500) console.error("Capsule service error:", err);
    sendError(res, err.statusCode, err.code, err.message);
    return;
  }
  // Never leak internal error details to clients.
  console.error("Unhandled capsule service error:", err);
  sendError(res, 500, "INTERNAL_ERROR", "An unexpected error occurred.");
}

module.exports = { ApiError, Errors, sendError, asyncHandler, errorMiddleware };
