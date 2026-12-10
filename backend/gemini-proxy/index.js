/**
 * Lumistora Gemini proxy — Cloud Run
 *
 * Reads GEMINI_API from the environment (mount from Google Secret Manager).
 * Accepts POST { "transcript": "..." } and returns structured search intent JSON.
 */

const express = require("express");
const { requireAppCheck, appCheckEnforced } = require("./app-check");

const PORT = process.env.PORT || 8080;
const GEMINI_API = process.env.GEMINI_API;
const GEMINI_MODEL = process.env.GEMINI_MODEL || "gemini-2.5-flash-lite";
const GEMINI_MAX_ATTEMPTS = 3;

const SEARCH_INTENT_SYSTEM_PROMPT = `Parse a spoken photo search into JSON only with keys: searchQuery, brand, object, product, scene, personContext, assistantMessage.
Use null for unused fields. No color terms. searchQuery is one combined metadata string. assistantMessage is one short friendly sentence.`;

const app = express();
app.use(express.json({ limit: "32kb" }));

app.get("/", (_req, res) => {
  res.json({
    status: "ok",
    service: "lumistora-gemini-proxy",
    appCheck: appCheckEnforced() ? "enforced" : "off",
  });
});

app.get("/health", (_req, res) => {
  res.json({ status: "ok" });
});

app.post("/", requireAppCheck, async (req, res) => {
  try {
    const transcript = typeof req.body?.transcript === "string"
      ? req.body.transcript.trim()
      : "";

    if (!transcript) {
      res.status(400).json({ error: "Missing or empty transcript." });
      return;
    }

    const text = await callGemini({
      systemPrompt: SEARCH_INTENT_SYSTEM_PROMPT,
      userPrompt: transcript,
      temperature: 0.2,
    });

    const parsed = parseAssistantJSON(text);
    res.json(parsed);
  } catch (error) {
    handleProxyError(res, error, "Gemini proxy error:");
  }
});

async function callGemini({ systemPrompt, userPrompt, temperature }) {
  if (!GEMINI_API) {
    throw new ProxyError("GEMINI_API secret is not configured on the server.", 500);
  }

  const geminiUrl =
    `https://generativelanguage.googleapis.com/v1beta/models/${GEMINI_MODEL}:generateContent`;

  const requestBody = JSON.stringify({
    systemInstruction: {
      parts: [{ text: systemPrompt }],
    },
    contents: [
      {
        role: "user",
        parts: [{ text: userPrompt }],
      },
    ],
    generationConfig: {
      temperature,
      maxOutputTokens: 256,
      responseMimeType: "application/json",
    },
  });

  for (let attempt = 1; attempt <= GEMINI_MAX_ATTEMPTS; attempt += 1) {
    let geminiResponse;
    try {
      geminiResponse = await fetch(geminiUrl, {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          "x-goog-api-key": GEMINI_API,
        },
        body: requestBody,
      });
    } catch (error) {
      if (attempt < GEMINI_MAX_ATTEMPTS) {
        await delay(retryDelayMs(attempt));
        continue;
      }
      throw new ProxyError("Unable to reach the Gemini API.", 503);
    }

    const geminiData = await parseJSONResponse(geminiResponse);

    if (geminiResponse.ok) {
      const text = extractGeminiText(geminiData);
      if (!text) {
        throw new ProxyError("Gemini returned an empty response.", 502);
      }
      return text;
    }

    if (isRetryableStatus(geminiResponse.status) && attempt < GEMINI_MAX_ATTEMPTS) {
      const retryAfterMs = parseRetryAfterMs(geminiResponse.headers.get("retry-after"));
      await delay(retryAfterMs ?? retryDelayMs(attempt));
      continue;
    }

    const message =
      geminiData?.error?.message ||
      `Gemini API error (${geminiResponse.status})`;
    throw new ProxyError(message, geminiResponse.status);
  }

  throw new ProxyError("Gemini API retry limit reached.", 503);
}

async function parseJSONResponse(response) {
  try {
    return await response.json();
  } catch {
    throw new ProxyError("Gemini returned an invalid response.", 502);
  }
}

function isRetryableStatus(status) {
  return status === 408 || status === 429 || status >= 500;
}

function parseRetryAfterMs(value) {
  if (!value) return null;
  const seconds = Number(value);
  if (Number.isFinite(seconds) && seconds >= 0) {
    return Math.min(seconds * 1000, 10_000);
  }
  return null;
}

function retryDelayMs(attempt) {
  const exponential = Math.min(500 * (2 ** (attempt - 1)), 4_000);
  const jitter = Math.floor(Math.random() * 250);
  return exponential + jitter;
}

function delay(milliseconds) {
  return new Promise((resolve) => setTimeout(resolve, milliseconds));
}

class ProxyError extends Error {
  constructor(message, statusCode = 500) {
    super(message);
    this.statusCode = statusCode;
  }
}

function handleProxyError(res, error, logPrefix) {
  console.error(logPrefix, error);
  const status = error instanceof ProxyError ? error.statusCode : 500;
  const message = error instanceof Error ? error.message : "Internal server error";
  res.status(status).json({ error: message });
}

function extractGeminiText(data) {
  const parts = data?.candidates?.[0]?.content?.parts;
  if (!Array.isArray(parts)) return "";
  return parts.map((part) => part.text || "").join("");
}

function parseAssistantJSON(text) {
  const trimmed = text.trim();
  let jsonString = trimmed;

  if (!trimmed.startsWith("{")) {
    const start = trimmed.indexOf("{");
    const end = trimmed.lastIndexOf("}");
    if (start === -1 || end === -1) {
      throw new Error("Invalid JSON from Gemini.");
    }
    jsonString = trimmed.slice(start, end + 1);
  }

  const parsed = JSON.parse(jsonString);

  return {
    searchQuery: String(parsed.searchQuery ?? ""),
    brand: parsed.brand ?? null,
    object: parsed.object ?? null,
    product: parsed.product ?? null,
    scene: parsed.scene ?? null,
    personContext: parsed.personContext ?? null,
    assistantMessage: String(parsed.assistantMessage ?? "I'll search your photos for that."),
  };
}

app.listen(PORT, () => {
  console.log(`Gemini proxy listening on port ${PORT}`);
});
