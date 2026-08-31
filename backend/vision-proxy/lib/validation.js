"use strict";

const ALLOWED_FEATURES = new Set([
  "LOGO_DETECTION",
  "LABEL_DETECTION",
  "WEB_DETECTION",
  "TEXT_DETECTION",
  "OBJECT_LOCALIZATION",
]);

const MAX_REQUESTS = 1;
const MAX_FEATURES = 5;
const MAX_RESULTS = 20;
const MAX_IMAGE_BYTES = 1_000_000;

class ValidationError extends Error {
  constructor(message) {
    super(message);
    this.name = "ValidationError";
  }
}

function decodeBase64Image(content) {
  if (typeof content !== "string" || content.length === 0) {
    throw new ValidationError("Image content must be a non-empty base64 string.");
  }
  if (content.length % 4 !== 0 || !/^[A-Za-z0-9+/]+={0,2}$/.test(content)) {
    throw new ValidationError("Image content is not valid base64.");
  }

  const bytes = Buffer.from(content, "base64");
  if (bytes.length === 0 || bytes.length > MAX_IMAGE_BYTES) {
    throw new ValidationError(`Image must be at most ${MAX_IMAGE_BYTES} bytes.`);
  }
  return bytes;
}

function sanitizeVisionRequest(body) {
  if (!body || typeof body !== "object" || Array.isArray(body)) {
    throw new ValidationError("Request body must be a JSON object.");
  }
  if (!Array.isArray(body.requests) || body.requests.length < 1 || body.requests.length > MAX_REQUESTS) {
    throw new ValidationError("Exactly one Vision request is required.");
  }

  const request = body.requests[0];
  if (!request || typeof request !== "object" || Array.isArray(request)) {
    throw new ValidationError("Invalid Vision request.");
  }

  const content = request.image?.content;
  decodeBase64Image(content);

  if (!Array.isArray(request.features) || request.features.length < 1 || request.features.length > MAX_FEATURES) {
    throw new ValidationError(`Provide between 1 and ${MAX_FEATURES} features.`);
  }

  const seen = new Set();
  const features = request.features.map((feature) => {
    const type = feature?.type;
    if (typeof type !== "string" || !ALLOWED_FEATURES.has(type)) {
      throw new ValidationError(`Unsupported Vision feature: ${String(type)}.`);
    }
    if (seen.has(type)) {
      throw new ValidationError(`Duplicate Vision feature: ${type}.`);
    }
    seen.add(type);

    const maxResults = feature.maxResults == null ? 10 : feature.maxResults;
    if (!Number.isInteger(maxResults) || maxResults < 1 || maxResults > MAX_RESULTS) {
      throw new ValidationError(`maxResults for ${type} must be between 1 and ${MAX_RESULTS}.`);
    }
    return { type, maxResults };
  });

  return {
    requests: [
      {
        image: { content },
        features,
      },
    ],
  };
}

module.exports = {
  ALLOWED_FEATURES,
  MAX_IMAGE_BYTES,
  ValidationError,
  sanitizeVisionRequest,
};
