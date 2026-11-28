"use strict";

const PROVIDER_META = {
  antigravity: {
    id: "antigravity",
    name: "Antigravity",
    shortName: "AGY",
    accentColor: "#3DDB94",
    defaultPollMs: 20_000,
    isLocal: true,
  },
  "claude-code": {
    id: "claude-code",
    name: "Claude Code",
    shortName: "CC",
    accentColor: "#E8926B",
    defaultPollMs: 90_000,
    isLocal: false,
  },
  codex: {
    id: "codex",
    name: "Codex CLI",
    shortName: "CDX",
    accentColor: "#38BDF8",
    defaultPollMs: 90_000,
    isLocal: false,
  },
  cursor: {
    id: "cursor",
    name: "Cursor",
    shortName: "CUR",
    accentColor: "#A78BFA",
    defaultPollMs: 120_000,
    isLocal: false,
    supportsManualKey: true,
    keyPlaceholder: "Cursor session/access token (optional)",
  },
  "github-copilot": {
    id: "github-copilot",
    name: "GitHub Copilot",
    shortName: "COP",
    accentColor: "#818CF8",
    defaultPollMs: 120_000,
    isLocal: false,
    supportsManualKey: true,
    keyPlaceholder: "gho_... token (optional if gh logged in)",
  },
  openrouter: {
    id: "openrouter",
    name: "OpenRouter",
    shortName: "OR",
    accentColor: "#F472B6",
    defaultPollMs: 120_000,
    isLocal: false,
    supportsManualKey: true,
    keyPlaceholder: "sk-or-v1-... OpenRouter API key",
  },
  gemini: {
    id: "gemini",
    name: "Gemini",
    shortName: "GEM",
    accentColor: "#60A5FA",
    defaultPollMs: 120_000,
    isLocal: false,
    supportsManualKey: true,
    keyPlaceholder: "AIza... GEMINI_API_KEY (optional if CLI OAuth)",
  },
};

const PROVIDER_ORDER = [
  "antigravity",
  "claude-code",
  "codex",
  "cursor",
  "github-copilot",
  "openrouter",
  "gemini",
];

function clampFraction(val) {
  if (typeof val !== "number" || !Number.isFinite(val)) return 1.0;
  return Math.min(Math.max(val, 0.0), 1.0);
}

function utilizationToRemaining(utilization) {
  if (typeof utilization !== "number" || !Number.isFinite(utilization)) return 1.0;
  // Upstream APIs (Codex `used_percent`, Claude Code `utilization`) report 0..100 percentages
  const usedFraction = utilization / 100.0;
  return clampFraction(1.0 - usedFraction);
}

function makeProviderResult(providerId, partial = {}) {
  return {
    providerId,
    status: partial.status || "disconnected", // "connected" | "auth_required" | "rate_limited" | "disconnected"
    message: partial.message || null,
    groups: Array.isArray(partial.groups) ? partial.groups : [],
    ringItems: Array.isArray(partial.ringItems) ? partial.ringItems : [],
    retryAfterMs: typeof partial.retryAfterMs === "number" ? partial.retryAfterMs : 0,
    fetchedAt: partial.fetchedAt || Date.now(),
  };
}

module.exports = {
  PROVIDER_META,
  PROVIDER_ORDER,
  clampFraction,
  utilizationToRemaining,
  makeProviderResult,
};
