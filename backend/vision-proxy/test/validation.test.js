"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const { sanitizeVisionRequest, ValidationError } = require("../lib/validation");

function validBody() {
  return {
    requests: [
      {
        image: { content: Buffer.from("image").toString("base64") },
        features: [
          { type: "LOGO_DETECTION", maxResults: 5 },
          { type: "LABEL_DETECTION", maxResults: 10 },
        ],
      },
    ],
  };
}

test("accepts and sanitizes the iOS request shape", () => {
  assert.deepEqual(sanitizeVisionRequest(validBody()), validBody());
});

test("rejects unsupported billable feature types", () => {
  const body = validBody();
  body.requests[0].features = [{ type: "DOCUMENT_TEXT_DETECTION", maxResults: 1 }];
  assert.throws(() => sanitizeVisionRequest(body), ValidationError);
});

test("rejects multiple images in one billable call", () => {
  const body = validBody();
  body.requests.push(body.requests[0]);
  assert.throws(() => sanitizeVisionRequest(body), ValidationError);
});

test("rejects invalid base64", () => {
  const body = validBody();
  body.requests[0].image.content = "not-base64";
  assert.throws(() => sanitizeVisionRequest(body), ValidationError);
});
