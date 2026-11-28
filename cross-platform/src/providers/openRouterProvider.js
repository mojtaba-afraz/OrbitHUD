"use strict";

const https = require("node:https");
const crypto = require("node:crypto");
const { clampFraction, makeProviderResult } = require("./types");
const { loadProviderSecret } = require("./providerSecrets");

function discoverOpenRouterApiKey(env = process.env) {
  if (env.OPENROUTER_API_KEY && String(env.OPENROUTER_API_KEY).trim()) {
    return String(env.OPENROUTER_API_KEY).trim();
  }
  return loadProviderSecret("openrouter");
}

function httpsGetJson(hostname, reqPath, headers, timeoutMs = 6000) {
  return new Promise((resolve) => {
    const req = https.request(
      {
        protocol: "https:",
        hostname,
        path: reqPath,
        method: "GET",
        headers: { Accept: "application/json", "Cache-Control": "no-cache", ...headers },
        timeout: timeoutMs,
      },
      (res) => {
        let body = "";
        res.setEncoding("utf8");
        res.on("data", (c) => {
          body += c;
        });
        res.on("end", () =>
          resolve({ statusCode: res.statusCode || 0, headers: res.headers || {}, body })
        );
      }
    );
    req.on("error", () => resolve({ statusCode: 0, headers: {}, body: "" }));
    req.on("timeout", () => {
      req.destroy();
      resolve({ statusCode: 0, headers: {}, body: "" });
    });
    req.end();
  });
}

function parseOpenRouterResponses(keyJson, creditsJson = null) {
  const root = typeof keyJson === "string" ? JSON.parse(keyJson) : keyJson;
  if (!root || typeof root !== "object") return null;
  const data = root.data || root;

  const limit = typeof data.limit === "number" ? data.limit : null;
  const limitRemaining = typeof data.limit_remaining === "number" ? data.limit_remaining : null;
  const usage = typeof data.usage === "number" ? data.usage : 0;
  const dailyUsage = typeof data.usage_daily === "number" ? data.usage_daily : null;

  let remainingFraction = 1.0;
  let windowLabel = "Credits";

  if (limit !== null && limit > 0) {
    const rem = limitRemaining !== null ? limitRemaining : Math.max(limit - usage, 0);
    remainingFraction = clampFraction(rem / limit);
    windowLabel = `$${rem.toFixed(2)} / $${limit.toFixed(2)} left`;
  } else if (creditsJson) {
    try {
      const cRoot = typeof creditsJson === "string" ? JSON.parse(creditsJson) : creditsJson;
      const cData = cRoot?.data || cRoot || {};
      if (typeof cData.total_credits === "number" && cData.total_credits > 0 && typeof cData.total_usage === "number") {
        const rem = Math.max(cData.total_credits - cData.total_usage, 0);
        remainingFraction = clampFraction(rem / cData.total_credits);
        windowLabel = `$${rem.toFixed(2)} / $${cData.total_credits.toFixed(2)} credits`;
      }
    } catch {
      // ignore credits parse failure
    }
  } else {
    const spend = dailyUsage !== null ? dailyUsage : usage;
    windowLabel = `No cap · $${spend.toFixed(2)} spent`;
  }

  const label = typeof data.label === "string" ? data.label.trim() : "";
  const displayName = label && label.length <= 18 ? `OpenRouter (${label})` : "OpenRouter";
  const pct = Math.round(remainingFraction * 100);
  const groupId = "openrouter::primary";
  const bucket = {
    id: "openrouter-credits",
    displayName: windowLabel,
    window: windowLabel,
    windowLabel,
    remainingFraction,
    remainingPercentage: pct,
    resetTime: null,
    resetDuration: null,
  };

  return {
    groups: [
      {
        id: groupId,
        providerId: "openrouter",
        displayName,
        buckets: [bucket],
      },
    ],
    ringItems: [
      {
        id: bucket.id,
        groupId,
        providerId: "openrouter",
        title: "OR",
        subtitle: windowLabel,
        remainingFraction,
        remainingPercentage: pct,
        category: "openrouter",
      },
    ],
  };
}

async function fetchOpenRouterProvider() {
  const apiKey = discoverOpenRouterApiKey();
  if (!apiKey) {
    return makeProviderResult("openrouter", {
      status: "auth_required",
      message: "Set OPENROUTER_API_KEY or add key in Settings",
    });
  }

  const keyRes = await httpsGetJson("openrouter.ai", "/api/v1/key", {
    Authorization: `Bearer ${apiKey}`,
  });
  if (keyRes.statusCode === 401 || keyRes.statusCode === 403) {
    return makeProviderResult("openrouter", {
      status: "auth_required",
      message: "Invalid OpenRouter API key",
      retryAfterMs: 180_000,
    });
  }
  if (keyRes.statusCode === 429) {
    return makeProviderResult("openrouter", {
      status: "rate_limited",
      message: "OpenRouter API rate limited",
      retryAfterMs: 240_000,
    });
  }
  if (keyRes.statusCode < 200 || keyRes.statusCode >= 300) {
    return makeProviderResult("openrouter", {
      status: "disconnected",
      message: "OpenRouter endpoint unreachable",
    });
  }

  let creditsBody = null;
  const creditsRes = await httpsGetJson(
    "openrouter.ai",
    "/api/v1/credits",
    { Authorization: `Bearer ${apiKey}` },
    4000
  );
  if (creditsRes.statusCode >= 200 && creditsRes.statusCode < 300) {
    creditsBody = creditsRes.body;
  }

  try {
    const parsed = parseOpenRouterResponses(keyRes.body, creditsBody);
    if (!parsed) {
      return makeProviderResult("openrouter", {
        status: "disconnected",
        message: "Failed to parse OpenRouter usage",
      });
    }
    return makeProviderResult("openrouter", {
      status: "connected",
      groups: parsed.groups,
      ringItems: parsed.ringItems,
    });
  } catch {
    return makeProviderResult("openrouter", {
      status: "disconnected",
      message: "Failed to parse OpenRouter usage",
    });
  }
}

function getOpenRouterCredentialFingerprint() {
  const key = discoverOpenRouterApiKey();
  if (!key) return null;
  return crypto.createHash("sha256").update(`openrouter:${key}`).digest("hex").slice(0, 24);
}

module.exports = {
  discoverOpenRouterApiKey,
  parseOpenRouterResponses,
  fetchOpenRouterProvider,
  getOpenRouterCredentialFingerprint,
};
