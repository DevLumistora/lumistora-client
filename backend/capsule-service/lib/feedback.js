"use strict";

const crypto = require("crypto");
const { config } = require("./config");
const { Errors } = require("./errors");
const { db, FieldValue, Timestamp } = require("./admin");

// Feedback has a tighter limit than the general API to prevent a valid client
// session from turning the mail provider into a spam relay.
const FEEDBACK = "feedback";
const feedbackBuckets = new Map();
const FEEDBACK_WINDOW_MS = 60 * 60 * 1000;
const FEEDBACK_MAX_PER_WINDOW = 5;

function normalizeString(value, maxLength) {
  if (typeof value !== "string") return "";
  return value.trim().slice(0, maxLength);
}

function validateEmail(value) {
  if (!value) return "";
  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(value)) {
    throw Errors.invalid("Enter a valid reply email address.");
  }
  return value;
}

function feedbackId(value) {
  const candidate = normalizeString(value, 80);
  // UUIDs are generated on-device. The server-generated fallback keeps old app
  // versions working while avoiding arbitrary Firestore document IDs.
  if (!candidate) return crypto.randomUUID();
  if (!/^[A-Za-z0-9_-]{8,80}$/.test(candidate)) {
    throw Errors.invalid("Feedback request ID is invalid.");
  }
  return candidate;
}

function enforceFeedbackLimit(uid) {
  const now = Date.now();
  const current = feedbackBuckets.get(uid);
  if (!current || now - current.startedAt >= FEEDBACK_WINDOW_MS) {
    feedbackBuckets.set(uid, { startedAt: now, count: 1 });
    return;
  }
  current.count += 1;
  if (current.count > FEEDBACK_MAX_PER_WINDOW) {
    throw Errors.rateLimited("You have sent several messages recently. Please try again later.");
  }
}

async function submitFeedback(req, res) {
  const message = normalizeString(req.body?.message, 4000);
  if (message.length < 10) {
    throw Errors.invalid("Please enter at least 10 characters.");
  }
  const replyEmail = validateEmail(normalizeString(req.body?.replyEmail, 254));
  const appVersion = normalizeString(req.body?.appVersion, 80) || "unknown";
  const device = normalizeString(req.body?.device, 160) || "unknown";
  const osVersion = normalizeString(req.body?.osVersion, 80) || "unknown";
  const id = feedbackId(req.body?.requestId);
  const ref = db.collection(FEEDBACK).doc(id);

  // Persist the support request before handing it to the mail provider. A
  // provider timeout or misconfiguration can no longer make feedback vanish.
  let stored;
  try {
    const existing = await ref.get();
    if (existing.exists) {
      stored = existing.data();
      if (stored.uid !== req.uid) {
        throw Errors.forbidden("This feedback request does not belong to you.");
      }
    } else {
      enforceFeedbackLimit(req.uid);
      stored = { message, replyEmail, appVersion, device, osVersion, uid: req.uid };
      await ref.create({
        ...stored,
        createdAt: FieldValue.serverTimestamp(),
        updatedAt: FieldValue.serverTimestamp(),
        expiresAt: Timestamp.fromMillis(
          Date.now() + config.feedbackRetentionDays * 24 * 60 * 60 * 1000
        ),
        deliveryStatus: "pending",
        deliveryAttempts: 0,
      });
    }
  } catch (error) {
    if (error.statusCode) throw error;
    console.error("Could not persist feedback:", error);
    throw Errors.internal("Your message could not be saved. Please try again.");
  }

  if (!config.resendApiKey || !config.feedbackFrom) {
    await ref.update({
      deliveryStatus: "configuration_error",
      updatedAt: FieldValue.serverTimestamp(),
      deliveryError: "Feedback email provider is not configured.",
    });
    throw Errors.internal("Feedback delivery is temporarily unavailable.");
  }

  const lines = [
    "New Lumistora feedback",
    "",
    stored.message,
    "",
    `Firebase UID: ${stored.uid}`,
    `Reply email: ${stored.replyEmail || "not provided"}`,
    `App version: ${stored.appVersion}`,
    `Device: ${stored.device}`,
    `OS: ${stored.osVersion}`,
  ];

  const payload = {
    from: config.feedbackFrom,
    to: [config.feedbackTo],
    subject: `Lumistora feedback · ${stored.appVersion}`,
    text: lines.join("\n"),
  };
  if (stored.replyEmail) payload.reply_to = stored.replyEmail;

  let response;
  try {
    response = await fetch("https://api.resend.com/emails", {
      method: "POST",
      headers: {
        Authorization: `Bearer ${config.resendApiKey}`,
        "Content-Type": "application/json",
        // A retry from the app or service must not produce a duplicate email.
        "Idempotency-Key": `lumistora-feedback/${id}`,
      },
      body: JSON.stringify(payload),
    });
  } catch (error) {
    await ref.update({
      deliveryStatus: "failed",
      deliveryAttempts: FieldValue.increment(1),
      updatedAt: FieldValue.serverTimestamp(),
      deliveryError: error instanceof Error ? error.message.slice(0, 500) : "Network error",
    });
    throw Errors.internal("Your message was saved but email delivery failed. Please try again.");
  }

  if (!response.ok) {
    const detail = await response.text();
    console.error("Resend feedback delivery failed:", response.status, detail.slice(0, 500));
    await ref.update({
      deliveryStatus: "failed",
      deliveryAttempts: FieldValue.increment(1),
      updatedAt: FieldValue.serverTimestamp(),
      deliveryError: `Resend ${response.status}: ${detail.slice(0, 500)}`,
    });
    throw Errors.internal("Your message was saved but email delivery failed. Please try again.");
  }

  const result = await response.json().catch(() => ({}));
  await ref.update({
    deliveryStatus: "sent",
    deliveryAttempts: FieldValue.increment(1),
    deliveryId: typeof result.id === "string" ? result.id : null,
    deliveryError: FieldValue.delete(),
    deliveredAt: FieldValue.serverTimestamp(),
    updatedAt: FieldValue.serverTimestamp(),
  });
  res.status(201).json({
    status: "sent",
    deliveryId: typeof result.id === "string" ? result.id : null,
  });
}

module.exports = { submitFeedback };
