"use strict";

const fs = require("node:fs");
const path = require("node:path");
const os = require("node:os");
const https = require("node:https");
const crypto = require("node:crypto");
const { formatResetDuration } = require("../quotaFetcher");
const { clampFraction, makeProviderResult } = require("./types");
const { loadProviderSecret } = require("./providerSecrets");

function parseGeminiOAuthJson(raw) {
  if (!raw || typeof raw !== "string") return null;
  try {
    const parsed = JSON.parse(raw);
    const token = parsed.access_token || parsed.accessToken || null;
    return typeof token === "string" && token.trim() ? token.trim() : null;
  } catch {
    return null;
  }
}

function discoverGeminiCredential(env = process.env, homeDir = os.homedir()) {
  const oauthPath = path.join(homeDir, ".gemini", "oauth_creds.json");
  try {
    if (fs.existsSync(oauthPath)) {
      const tok = parseGeminiOAuthJson(fs.readFileSync(oauthPath, "utf8"));
      if (tok) return { kind: "oauth", token: tok };
    }
  } catch {
    // ignore
  }

  for (const key of ["GEMINI_API_KEY", "GOOGLE_API_KEY"]) {
    if (env[key] && String(env[key]).trim()) {
      return { kind: "apiKey", apiKey: String(env[key]).trim() };
    }
  }
  const stored = loadProviderSecret("gemini");
  if (stored) return { kind: "apiKey", apiKey: stored };
  return { kind: "missing" };
}

function parseGeminiOAuthQuotaResponse(rawJson, nowMs = Date.now()) {
  const data = typeof rawJson === "string" ? JSON.parse(rawJson) : rawJson;
  const rawBuckets = Array.isArray(data?.buckets) ? data.buckets : [];
  if (rawBuckets.length === 0) return null;

  let proMin = null;
  let flashMin = null;
  let otherMin = null;

  for (const entry of rawBuckets) {
    const modelId = String(entry.modelId || entry.model_id || "").toLowerCase();
    const fracRaw =
      typeof entry.remainingFraction === "number"
        ? entry.remainingFraction
        : typeof entry.remaining_fraction === "number"
        ? entry.remaining_fraction
        : null;
    if (fracRaw === null) continue;
    const frac = clampFraction(fracRaw);
    const resetTime = entry.resetTime || entry.reset_time || null;

    if (modelId.includes("flash")) {
      if (!flashMin || frac < flashMin.frac) flashMin = { frac, resetTime };
    } else if (modelId.includes("pro") || modelId.includes("gemini")) {
      if (!proMin || frac < proMin.frac) proMin = { frac, resetTime };
    } else if (!otherMin || frac < otherMin.frac) {
      otherMin = { name: modelId || "Gemini CLI", frac, resetTime };
    }
  }

  const buckets = [];
  if (proMin) {
    buckets.push({
      id: "gemini-cli-pro",
      displayName: "Gemini Pro",
      window: "daily",
      windowLabel: "Daily limit",
      remainingFraction: proMin.frac,
      remainingPercentage: Math.round(proMin.frac * 100),
      resetTime: proMin.resetTime,
      resetDuration: formatResetDuration(proMin.resetTime, nowMs),
    });
  }
  if (flashMin) {
    buckets.push({
      id: "gemini-cli-flash",
      displayName: "Gemini Flash",
      window: "daily",
      windowLabel: "Daily limit",
      remainingFraction: flashMin.frac,
      remainingPercentage: Math.round(flashMin.frac * 100),
      resetTime: flashMin.resetTime,
      resetDuration: formatResetDuration(flashMin.resetTime, nowMs),
    });
  }
  if (buckets.length === 0 && otherMin) {
    buckets.push({
      id: "gemini-cli-other",
      displayName: otherMin.name,
      window: "daily",
      windowLabel: "Daily limit",
      remainingFraction: otherMin.frac,
      remainingPercentage: Math.round(otherMin.frac * 100),
      resetTime: otherMin.resetTime,
      resetDuration: formatResetDuration(otherMin.resetTime, nowMs),
    });
  }

  if (buckets.length === 0) return null;
  const groupId = "gemini::cli";
  return {
    groups: [
      {
        id: groupId,
        providerId: "gemini",
        displayName: "Gemini CLI",
        buckets,
      },
    ],
    ringItems: buckets.map((b) => ({
      id: b.id,
      groupId,
      providerId: "gemini",
      title: b.id === "gemini-cli-flash" ? "Gem Flash" : "Gem CLI",
      subtitle:
        b.remainingPercentage < 100 && b.resetDuration ? `↻ ${b.resetDuration}` : "Daily",
      remainingFraction: b.remainingFraction,
      remainingPercentage: b.remainingPercentage,
      category: "gemini",
    })),
  };
}

function httpsRequest(options, bodyText = null) {
  return new Promise((resolve) => {
    const req = https.request({ timeout: 6000, ...options }, (res) => {
      let body = "";
      res.setEncoding("utf8");
      res.on("data", (c) => {
        body += c;
      });
      res.on("end", () =>
        resolve({ statusCode: res.statusCode || 0, headers: res.headers || {}, body })
      );
    });
    req.on("error", () => resolve({ statusCode: 0, headers: {}, body: "" }));
    req.on("timeout", () => {
      req.destroy();
      resolve({ statusCode: 0, headers: {}, body: "" });
    });
    if (bodyText !== null) req.write(bodyText);
    req.end();
  });
}

async function fetchGeminiProvider() {
  const cred = discoverGeminiCredential();
  if (cred.kind === "missing") {
    return makeProviderResult("gemini", {
      status: "auth_required",
      message: "Run Gemini CLI login or set GEMINI_API_KEY",
    });
  }

  if (cred.kind === "oauth") {
    const res = await httpsRequest(
      {
        protocol: "https:",
        hostname: "cloudcode-pa.googleapis.com",
        path: "/v1internal:retrieveUserQuota",
        method: "POST",
        headers: {
          Authorization: `Bearer ${cred.token}`,
          "Content-Type": "application/json",
          "Cache-Control": "no-cache",
        },
      },
      "{}"
    );
    if (res.statusCode === 401 || res.statusCode === 403) {
      return makeProviderResult("gemini", {
        status: "auth_required",
        message: "Gemini CLI OAuth unauthorized — re-authenticate or set GEMINI_API_KEY",
        retryAfterMs: 180_000,
      });
    }
    if (res.statusCode === 429) {
      return makeProviderResult("gemini", {
        status: "rate_limited",
        message: "Gemini quota API rate limited",
        retryAfterMs: 240_000,
      });
    }
    if (res.statusCode >= 200 && res.statusCode < 300) {
      try {
        const parsed = parseGeminiOAuthQuotaResponse(res.body);
        if (parsed) {
          return makeProviderResult("gemini", {
            status: "connected",
            groups: parsed.groups,
            ringItems: parsed.ringItems,
          });
        }
      } catch {
        // fall through
      }
    }
    return makeProviderResult("gemini", {
      status: "disconnected",
      message: "Gemini CLI quota unavailable",
    });
  }

  // API key health check (AI Studio API keys do not expose server-side remaining % endpoint)
  const res = await httpsRequest({
    protocol: "https:",
    hostname: "generativelanguage.googleapis.com",
    path: "/v1beta/models?pageSize=1",
    method: "GET",
    headers: {
      "x-goog-api-key": cred.apiKey,
      Accept: "application/json",
    },
  });
  if (res.statusCode === 400 || res.statusCode === 401 || res.statusCode === 403) {
    return makeProviderResult("gemini", {
      status: "auth_required",
      message: "Invalid GEMINI_API_KEY",
      retryAfterMs: 180_000,
    });
  }
  if (res.statusCode === 429) {
    return makeProviderResult("gemini", {
      status: "rate_limited",
      message: "Gemini API rate limited",
      retryAfterMs: 180_000,
    });
  }
  if (res.statusCode < 200 || res.statusCode >= 300) {
    return makeProviderResult("gemini", {
      status: "disconnected",
      message: "Gemini API unreachable",
    });
  }

  const groupId = "gemini::api-key";
  return makeProviderResult("gemini", {
    status: "connected",
    groups: [
      {
        id: groupId,
        providerId: "gemini",
        displayName: "Gemini API",
        buckets: [
          {
            id: "gemini-api-health",
            displayName: "API Key active",
            window: "API Key active",
            windowLabel: "API Key active",
            remainingFraction: 1.0,
            remainingPercentage: 100,
            resetTime: null,
            resetDuration: null,
          },
        ],
      },
    ],
    ringItems: [
      {
        id: "gemini-api-health",
        groupId,
        providerId: "gemini",
        title: "Gem API",
        subtitle: "API Key active",
        remainingFraction: 1.0,
        remainingPercentage: 100,
        category: "gemini",
      },
    ],
  });
}

function getGeminiCredentialFingerprint() {
  const cred = discoverGeminiCredential();
  if (cred.kind === "oauth") {
    return crypto.createHash("sha256").update(`gemini-oauth:${cred.token}`).digest("hex").slice(0, 24);
  }
  if (cred.kind === "apiKey") {
    return crypto.createHash("sha256").update(`gemini-key:${cred.apiKey}`).digest("hex").slice(0, 24);
  }
  return null;
}

module.exports = {
  parseGeminiOAuthJson,
  discoverGeminiCredential,
  parseGeminiOAuthQuotaResponse,
  fetchGeminiProvider,
  getGeminiCredentialFingerprint,
};
