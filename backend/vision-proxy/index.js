"use strict";

const express = require("express");
const { GoogleAuth } = require("google-auth-library");
const { requireAppCheck, appCheckEnforced } = require("./app-check");
const { ValidationError, sanitizeVisionRequest } = require("./lib/validation");

const PORT = Number.parseInt(process.env.PORT || "8080", 10);
const MAX_JSON_BYTES = 1_500_000;
const VISION_ANNOTATE_URL = "https://vision.googleapis.com/v1/images:annotate";

const auth = new GoogleAuth({
  scopes: ["https://www.googleapis.com/auth/cloud-platform"],
});
let authClientPromise;

function authClient() {
  if (!authClientPromise) authClientPromise = auth.getClient();
  return authClientPromise;
}

const app = express();
app.disable("x-powered-by");
app.set("trust proxy", true);
app.use(express.json({ limit: MAX_JSON_BYTES }));

app.get("/", (_req, res) => {
  res.json({
    status: "ok",
    service: "lumistora-vision-proxy",
    appCheck: appCheckEnforced() ? "enforced" : "off",
  });
});
app.get("/health", (_req, res) => res.json({ status: "ok" }));

app.post("/", requireAppCheck, async (req, res) => {
  let visionRequest;
  try {
    visionRequest = sanitizeVisionRequest(req.body);
  } catch (error) {
    if (error instanceof ValidationError) {
      res.status(400).json({ error: error.message });
      return;
    }
    throw error;
  }

  try {
    const client = await authClient();
    const upstream = await client.request({
      url: VISION_ANNOTATE_URL,
      method: "POST",
      data: visionRequest,
      headers: { "Content-Type": "application/json" },
    });
    res.status(upstream.status || 200).json(upstream.data);
  } catch (error) {
    if (error?.response?.data) {
      res.status(error.response.status || 502).json(error.response.data);
      return;
    }
    console.error("Vision API request failed:", error instanceof Error ? error.message : error);
    res.status(502).json({ error: "Unable to reach Cloud Vision." });
  }
});

app.use((error, _req, res, _next) => {
  if (error?.type === "entity.too.large") {
    res.status(413).json({ error: `Request body must be at most ${MAX_JSON_BYTES} bytes.` });
    return;
  }
  if (error instanceof SyntaxError) {
    res.status(400).json({ error: "Request body must contain valid JSON." });
    return;
  }
  console.error("Vision proxy error:", error);
  res.status(500).json({ error: "Internal server error." });
});

app.listen(PORT, () => {
  console.log(`Vision proxy listening on :${PORT} (appCheck=${appCheckEnforced() ? "enforced" : "OFF"})`);
});
