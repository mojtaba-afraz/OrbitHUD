"use strict";

const fs = require("node:fs");
const path = require("node:path");
const os = require("node:os");
const https = require("node:https");
const crypto = require("node:crypto");
const { formatResetDuration } = require("../quotaFetcher");
const { clampFraction, makeProviderResult } = require("./types");
const { loadProviderSecret } = require("./providerSecrets");
const { SecureTokenCache, readDarwinKeychainSecret, readGhAuthToken } = require("./silentCredentials");

function parseGhHostsYaml(raw) {
  if (!raw || typeof raw !== "string") return null;
  let inGithubCom = false;
  for (const line of raw.split(/\r?\n/)) {
    const trimmed = line.trim();
    if (!trimmed || trimmed.startsWith("#")) continue;
    if (!line.startsWith(" ") && !line.startsWith("\t")) {
      inGithubCom = trimmed.startsWith("github.com:");
      continue;
    }
    if (inGithubCom && trimmed.startsWith("oauth_token:")) {
      const val = trimmed
        .slice("oauth_token:".length)
        .trim()
        .replace(/^["']|["']$/g, "");
      if (val) return val;
    }
  }
  return null;
}

function parseCopilotHostsJson(raw) {
  if (!raw || typeof raw !== "string") return null;
  try {
    const parsed = JSON.parse(raw);
    for (const [k, v] of Object.entries(parsed || {})) {
      if (k.includes("github.com") && v && typeof v.oauth_token === "string" && v.oauth_token.trim()) {
        return v.oauth_token.trim();
      }
    }
  } catch {
    // ignore
  }
  return null;
}

const COPILOT_KEYCHAIN_SERVICE = "gh:github.com";
const copilotSecureStoreCache = new SecureTokenCache();

function clearCopilotKeychainDenial() {
  copilotSecureStoreCache.clearDenial();
}

function resetCopilotSecureStoreCache() {
  copilotSecureStoreCache.reset();
}

function getGhConfigDirs(env = process.env, homeDir = os.homedir()) {
  const dirs = [];
  if (env.GH_CONFIG_DIR) dirs.push(env.GH_CONFIG_DIR);
  if (env.XDG_CONFIG_HOME) dirs.push(path.join(env.XDG_CONFIG_HOME, "gh"));
  dirs.push(path.join(homeDir, ".config", "gh"));
  if (env.APPDATA) dirs.push(path.join(env.APPDATA, "GitHub CLI"));
  return [...new Set(dirs)];
}

/** Env vars, the in-app stored key and plain config files. Never prompts. */
function discoverCopilotTokenFromFiles(
  env = process.env,
  homeDir = os.homedir(),
  loadStoredSecret = () => loadProviderSecret("github-copilot")
) {
  for (const key of ["COPILOT_GITHUB_TOKEN", "GH_TOKEN", "GITHUB_TOKEN"]) {
    if (env[key] && String(env[key]).trim()) {
      return String(env[key]).trim();
    }
  }
  const stored = loadStoredSecret();
  if (stored) return stored;

  for (const dir of getGhConfigDirs(env, homeDir)) {
    const p = path.join(dir, "hosts.yml");
    try {
      if (fs.existsSync(p)) {
        const tok = parseGhHostsYaml(fs.readFileSync(p, "utf8"));
        if (tok) return tok;
      }
    } catch {
      // ignore
    }
  }

  const copilotConfigDirs = [];
  if (env.XDG_CONFIG_HOME) copilotConfigDirs.push(path.join(env.XDG_CONFIG_HOME, "github-copilot"));
  copilotConfigDirs.push(path.join(homeDir, ".config", "github-copilot"));
  if (env.LOCALAPPDATA) copilotConfigDirs.push(path.join(env.LOCALAPPDATA, "github-copilot"));
  for (const dir of [...new Set(copilotConfigDirs)]) {
    for (const file of ["hosts.json", "apps.json"]) {
      const fp = path.join(dir, file);
      try {
        if (fs.existsSync(fp)) {
          const tok = parseCopilotHostsJson(fs.readFileSync(fp, "utf8"));
          if (tok) return tok;
        }
      } catch {
        // ignore
      }
    }
  }
  return null;
}

/**
 * Synchronous, side-effect-free lookup (fingerprints): files, else the secure-store value
 * already cached in memory. Never spawns gh / security.
 */
function discoverCopilotToken(env = process.env, homeDir = os.homedir()) {
  return discoverCopilotTokenFromFiles(env, homeDir) || copilotSecureStoreCache.peek();
}

/** Default secure-store reader: macOS Keychain via /usr/bin/security, then `gh auth token` everywhere. */
async function readCopilotSecureStore(o, platform, env, homeDir) {
  if (platform === "darwin") {
    const res = await readDarwinKeychainSecret(COPILOT_KEYCHAIN_SERVICE, o);
    if (res.status !== "notFound") return res;
  }
  return readGhAuthToken({ ...o, platform, env, homeDir });
}

async function resolveCopilotToken(options = {}) {
  const platform = options.platform || process.platform;
  const env = options.env || process.env;
  const homeDir = options.homeDir || os.homedir();
  const fromFiles = discoverCopilotTokenFromFiles(env, homeDir, options.loadStoredSecret);
  if (fromFiles) return { token: fromFiles, denied: false };

  const read = options.readSecureStore || ((o) => readCopilotSecureStore(o, platform, env, homeDir));
  const { value, denied, pending } = await copilotSecureStoreCache.resolve({
    read,
    interactive: Boolean(options.interactive),
    now: typeof options.now === "number" ? options.now : Date.now(),
  });
  return pending ? { token: value, denied, pending } : { token: value, denied };
}

function parseCopilotUsageResponse(rawJson, nowMs = Date.now()) {
  const data = typeof rawJson === "string" ? JSON.parse(rawJson) : rawJson;
  if (!data || typeof data !== "object") return null;

  const resetIso =
    data.quota_reset_date_utc || data.quota_reset_date || data.limited_user_reset_date || null;
  const resetDuration = formatResetDuration(resetIso, nowMs);
  const plan = typeof data.copilot_plan === "string" && data.copilot_plan.trim()
    ? data.copilot_plan.trim()
    : null;
  const displayName = plan
    ? `GitHub Copilot (${plan.charAt(0).toUpperCase()}${plan.slice(1)})`
    : "GitHub Copilot";

  const buckets = [];
  if (data.quota_snapshots && typeof data.quota_snapshots === "object") {
    const mappings = [
      { key: "premium_interactions", id: "copilot-premium", name: "Premium requests" },
      { key: "chat", id: "copilot-chat", name: "Chat quota" },
      { key: "completions", id: "copilot-completions", name: "Completions" },
    ];
    for (const m of mappings) {
      const snap = data.quota_snapshots[m.key];
      if (!snap || typeof snap !== "object") continue;
      if (snap.unlimited === true) {
        if (m.key === "premium_interactions") {
          buckets.push({
            id: m.id,
            displayName: m.name,
            window: "monthly",
            windowLabel: "Monthly limit",
            remainingFraction: 1.0,
            remainingPercentage: 100,
            resetTime: resetIso,
            resetDuration,
          });
        }
        continue;
      }
      let frac = null;
      if (typeof snap.percent_remaining === "number" && Number.isFinite(snap.percent_remaining)) {
        frac = clampFraction(snap.percent_remaining / 100);
      } else if (
        typeof snap.remaining === "number" &&
        typeof snap.entitlement === "number" &&
        snap.entitlement > 0
      ) {
        frac = clampFraction(snap.remaining / snap.entitlement);
      }
      if (frac !== null) {
        buckets.push({
          id: m.id,
          displayName: m.name,
          window: "monthly",
          windowLabel: m.name,
          remainingFraction: frac,
          remainingPercentage: Math.round(frac * 100),
          resetTime: resetIso,
          resetDuration,
        });
      }
    }
  }

  if (buckets.length === 0 && data.monthly_quotas && data.limited_user_quotas) {
    for (const [k, label] of [
      ["chat", "Chat quota"],
      ["completions", "Completions"],
    ]) {
      const total = Number(data.monthly_quotas[k]);
      const rem = Number(data.limited_user_quotas[k]);
      if (total > 0 && Number.isFinite(rem)) {
        const frac = clampFraction(rem / total);
        buckets.push({
          id: `copilot-${k}`,
          displayName: label,
          window: "monthly",
          windowLabel: label,
          remainingFraction: frac,
          remainingPercentage: Math.round(frac * 100),
          resetTime: resetIso,
          resetDuration,
        });
      }
    }
  }

  if (buckets.length === 0) return null;
  const topBuckets = buckets.slice(0, 2);
  const groupId = "github-copilot::primary";
  const groups = [
    {
      id: groupId,
      providerId: "github-copilot",
      displayName,
      buckets: topBuckets,
    },
  ];
  const ringItems = topBuckets.map((b) => ({
    id: b.id,
    groupId,
    providerId: "github-copilot",
    title: topBuckets.length > 1 ? `Copilot ${b.displayName.split(" ")[0]}` : "Copilot",
    subtitle:
      b.remainingPercentage < 100 && b.resetDuration ? `↻ ${b.resetDuration}` : "Monthly",
    remainingFraction: b.remainingFraction,
    remainingPercentage: b.remainingPercentage,
    category: "github-copilot",
  }));

  return { groups, ringItems };
}

function requestCopilotUser(token) {
  return new Promise((resolve) => {
    const req = https.request(
      {
        protocol: "https:",
        hostname: "api.github.com",
        path: "/copilot_internal/user",
        method: "GET",
        headers: {
          Authorization: `Bearer ${token}`,
          Accept: "application/json",
          "User-Agent": "GitHubCopilotChat/0.26.7",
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
    req.end();
  });
}

async function fetchGitHubCopilotProvider(options = {}) {
  const userInitiated = Boolean(options.userInitiated);
  if (userInitiated) clearCopilotKeychainDenial();
  const { token, denied, pending } = await resolveCopilotToken({ interactive: userInitiated });
  if (!token && pending) {
    return makeProviderResult("github-copilot", {
      status: "disconnected",
      message: "Waiting for credential store…",
      retryAfterMs: 30_000,
    });
  }
  if (!token && denied) {
    return makeProviderResult("github-copilot", {
      status: "auth_required",
      message: "Credential store access denied — click Refresh or add token in Settings",
      retryAfterMs: 1_800_000,
    });
  }
  if (!token) {
    return makeProviderResult("github-copilot", {
      status: "auth_required",
      message: 'Run "gh auth login" or add token in Settings',
    });
  }

  const res = await requestCopilotUser(token);
  if (res.statusCode === 401 || res.statusCode === 403) {
    copilotSecureStoreCache.invalidate();
    return makeProviderResult("github-copilot", {
      status: "auth_required",
      message: 'Copilot token unauthorized — re-run "gh auth login"',
      retryAfterMs: 180_000,
    });
  }
  if (res.statusCode === 429) {
    return makeProviderResult("github-copilot", {
      status: "rate_limited",
      message: "Copilot API rate limited",
      retryAfterMs: 240_000,
    });
  }
  if (res.statusCode < 200 || res.statusCode >= 300) {
    return makeProviderResult("github-copilot", {
      status: "disconnected",
      message: "GitHub Copilot endpoint unreachable",
    });
  }

  try {
    const parsed = parseCopilotUsageResponse(res.body);
    if (!parsed) {
      return makeProviderResult("github-copilot", {
        status: "disconnected",
        message: "Copilot quota unavailable",
      });
    }
    return makeProviderResult("github-copilot", {
      status: "connected",
      groups: parsed.groups,
      ringItems: parsed.ringItems,
    });
  } catch {
    return makeProviderResult("github-copilot", {
      status: "disconnected",
      message: "Failed to parse Copilot quota",
    });
  }
}

function getCopilotCredentialFingerprint() {
  const token = discoverCopilotToken(process.env, os.homedir());
  if (!token) return null;
  return crypto.createHash("sha256").update(`copilot:${token}`).digest("hex").slice(0, 24);
}

module.exports = {
  parseGhHostsYaml,
  parseCopilotHostsJson,
  discoverCopilotToken,
  discoverCopilotTokenFromFiles,
  resolveCopilotToken,
  clearCopilotKeychainDenial,
  resetCopilotSecureStoreCache,
  getGhConfigDirs,
  parseCopilotUsageResponse,
  fetchGitHubCopilotProvider,
  getCopilotCredentialFingerprint,
};
