"use strict";

const fs = require("node:fs");
const path = require("node:path");
const os = require("node:os");
const https = require("node:https");
const crypto = require("node:crypto");
const { execFileSync } = require("node:child_process");
const { formatResetDuration } = require("../quotaFetcher");
const { clampFraction, makeProviderResult } = require("./types");
const { loadProviderSecret } = require("./providerSecrets");

function getCursorStateDbPath(platform = process.platform, homeDir = os.homedir(), env = process.env) {
  if (platform === "darwin") {
    return path.join(homeDir, "Library", "Application Support", "Cursor", "User", "globalStorage", "state.vscdb");
  }
  if (platform === "win32") {
    const appData = env.APPDATA || path.join(homeDir, "AppData", "Roaming");
    return path.join(appData, "Cursor", "User", "globalStorage", "state.vscdb");
  }
  return path.join(homeDir, ".config", "Cursor", "User", "globalStorage", "state.vscdb");
}

function readTokenFromCursorSqlite(dbPath) {
  if (!dbPath || !fs.existsSync(dbPath)) return { state: "missing" };
  try {
    const out = execFileSync(
      "sqlite3",
      ["-readonly", dbPath, "SELECT value FROM ItemTable WHERE key = 'cursorAuth/accessToken' LIMIT 1;"],
      { encoding: "utf8", timeout: 2500, stdio: ["ignore", "pipe", "ignore"] }
    ).trim();
    if (!out) return { state: "missing" };
    if (out.startsWith("cursor-safe-storage:")) {
      return { state: "encrypted" };
    }
    return { state: "token", token: out };
  } catch {
    return { state: "missing" };
  }
}

function discoverCursorCredential(env = process.env, dbPath = null) {
  for (const key of ["CURSOR_ACCESS_TOKEN", "CURSOR_SESSION_TOKEN"]) {
    if (env[key] && String(env[key]).trim()) {
      return { state: "token", token: String(env[key]).trim() };
    }
  }
  const stored = loadProviderSecret("cursor");
  if (stored) return { state: "token", token: stored };

  const targetDb = dbPath || getCursorStateDbPath();
  return readTokenFromCursorSqlite(targetDb);
}

function parseCursorUsageResponse(rawJson, nowMs = Date.now()) {
  const data = typeof rawJson === "string" ? JSON.parse(rawJson) : rawJson;
  if (!data || typeof data !== "object") return null;

  const rawReset = data.billingCycleEnd || data.billing_cycle_end || null;
  let resetIso = null;
  if (typeof rawReset === "number" && Number.isFinite(rawReset)) {
    const ms = rawReset > 1e12 ? rawReset : rawReset * 1000;
    resetIso = new Date(ms).toISOString();
  } else if (typeof rawReset === "string" && rawReset.trim()) {
    resetIso = rawReset.trim();
  }
  const resetDuration = formatResetDuration(resetIso, nowMs);

  const buckets = [];
  const planUsage = data.planUsage || data.individualUsage || null;
  if (planUsage && typeof planUsage === "object") {
    const limit = Number(planUsage.limit ?? planUsage.totalSpendLimit ?? planUsage.includedLimit);
    const used = Number(planUsage.totalSpend ?? planUsage.includedSpend ?? planUsage.used);
    const rem = Number(planUsage.remaining);
    if (Number.isFinite(limit) && limit > 0) {
      let frac = 1.0;
      if (Number.isFinite(rem)) frac = clampFraction(rem / limit);
      else if (Number.isFinite(used)) frac = clampFraction(1 - used / limit);
      buckets.push({
        id: "cursor-plan",
        displayName: "Monthly Plan",
        window: "monthly",
        windowLabel: "Monthly limit",
        remainingFraction: frac,
        remainingPercentage: Math.round(frac * 100),
        resetTime: resetIso,
        resetDuration,
      });
    } else if (typeof planUsage.totalPercentUsed === "number" || typeof planUsage.apiPercentUsed === "number") {
      const pctUsed = Number(planUsage.totalPercentUsed ?? planUsage.apiPercentUsed);
      const frac = clampFraction(1 - pctUsed / 100);
      buckets.push({
        id: "cursor-plan",
        displayName: "Monthly Plan",
        window: "monthly",
        windowLabel: "Monthly limit",
        remainingFraction: frac,
        remainingPercentage: Math.round(frac * 100),
        resetTime: resetIso,
        resetDuration,
      });
    }
  }

  if (buckets.length === 0 && data["gpt-4"] && typeof data["gpt-4"] === "object") {
    const maxReq = Number(data["gpt-4"].maxRequestUsage);
    const numReq = Number(data["gpt-4"].numRequests);
    if (Number.isFinite(maxReq) && maxReq > 0 && Number.isFinite(numReq)) {
      const frac = clampFraction(1 - numReq / maxReq);
      buckets.push({
        id: "cursor-fast-requests",
        displayName: "Fast Requests",
        window: "monthly",
        windowLabel: "Monthly limit",
        remainingFraction: frac,
        remainingPercentage: Math.round(frac * 100),
        resetTime: resetIso,
        resetDuration,
      });
    }
  }

  if (buckets.length === 0) return null;
  const groupId = "cursor::primary";
  return {
    groups: [
      {
        id: groupId,
        providerId: "cursor",
        displayName: "Cursor",
        buckets,
      },
    ],
    ringItems: buckets.map((b) => ({
      id: b.id,
      groupId,
      providerId: "cursor",
      title: "Cursor",
      subtitle:
        b.remainingPercentage < 100 && b.resetDuration ? `↻ ${b.resetDuration}` : "Monthly",
      remainingFraction: b.remainingFraction,
      remainingPercentage: b.remainingPercentage,
      category: "cursor",
    })),
  };
}

function requestCursorUsage(token) {
  return new Promise((resolve) => {
    const req = https.request(
      {
        protocol: "https:",
        hostname: "api2.cursor.sh",
        path: "/aiserver.v1.DashboardService/GetCurrentPeriodUsage",
        method: "POST",
        headers: {
          Authorization: `Bearer ${token}`,
          "Content-Type": "application/json",
          "Connect-Protocol-Version": "1",
          "Cache-Control": "no-cache",
        },
        timeout: 6000,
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
    req.write("{}");
    req.end();
  });
}

async function fetchCursorProvider() {
  const cred = discoverCursorCredential();
  if (cred.state === "encrypted") {
    return makeProviderResult("cursor", {
      status: "auth_required",
      message: "Cursor token encrypted — add token in Settings",
    });
  }
  if (cred.state !== "token" || !cred.token) {
    return makeProviderResult("cursor", {
      status: "auth_required",
      message: "Sign in to Cursor or add token in Settings",
    });
  }

  const res = await requestCursorUsage(cred.token);
  if (res.statusCode === 401 || res.statusCode === 403) {
    return makeProviderResult("cursor", {
      status: "auth_required",
      message: "Cursor session expired — update token in Settings",
      retryAfterMs: 180_000,
    });
  }
  if (res.statusCode === 429) {
    return makeProviderResult("cursor", {
      status: "rate_limited",
      message: "Cursor API rate limited",
      retryAfterMs: 240_000,
    });
  }
  if (res.statusCode < 200 || res.statusCode >= 300) {
    return makeProviderResult("cursor", {
      status: "disconnected",
      message: "Cursor usage endpoint unreachable",
    });
  }

  try {
    const parsed = parseCursorUsageResponse(res.body);
    if (!parsed) {
      return makeProviderResult("cursor", {
        status: "disconnected",
        message: "Cursor usage unavailable",
      });
    }
    return makeProviderResult("cursor", {
      status: "connected",
      groups: parsed.groups,
      ringItems: parsed.ringItems,
    });
  } catch {
    return makeProviderResult("cursor", {
      status: "disconnected",
      message: "Failed to parse Cursor usage",
    });
  }
}

function getCursorCredentialFingerprint() {
  const cred = discoverCursorCredential();
  if (cred.state === "encrypted") return "cursor:encrypted";
  if (cred.state !== "token" || !cred.token) return null;
  return crypto.createHash("sha256").update(`cursor:${cred.token}`).digest("hex").slice(0, 24);
}

module.exports = {
  getCursorStateDbPath,
  discoverCursorCredential,
  parseCursorUsageResponse,
  fetchCursorProvider,
  getCursorCredentialFingerprint,
};
