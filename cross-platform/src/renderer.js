"use strict";

// OrbitHUD widget renderer (Windows / Linux / macOS Electron build).
// Layout and behaviour mirror the native macOS widget: a header with freshness,
// provider tabs, an optional "closest to running out" hero, per-provider sections of
// quota rows, the accounts pool, a compact pill, and a drag-to-reorder arrange mode.

const widgetCard = document.getElementById("widget-card");
const hudHeader = document.getElementById("hud-header");
const arrangeBar = document.getElementById("arrange-bar");
const arrangeDoneBtn = document.getElementById("arrange-done-btn");
const refreshBtn = document.getElementById("refresh-btn");
const menuBtn = document.getElementById("menu-btn");
const providerTabsEl = document.getElementById("provider-tabs");
const updateBanner = document.getElementById("update-banner");
const smartSwitchBanner = document.getElementById("smart-switch-banner");
const accountBadgeBtn = document.getElementById("account-badge-btn");
const bentoContainer = document.getElementById("bento-container");
const analyticsDrawerEl = document.getElementById("analytics-drawer");
const statusDot = document.getElementById("status-dot");
const freshnessText = document.getElementById("freshness-text");
const analyticsBtn = null; // the analytics toggle lives in the ⋯ menu

const EXHAUSTED_THRESHOLD = 0.005;
const ACCOUNTS_SECTION_ID = "accounts";

let latestRenderState = null;
let latestUpdateState = null;
let latestAccountSwitcher = null;
let currentResolvedTheme = "obsidian";
let isAccountPoolExpanded = true;
let latestProviderMeta = {
  antigravity: { id: "antigravity", name: "Antigravity", shortName: "AGY", accentColor: "#3DDB94" },
  "claude-code": { id: "claude-code", name: "Claude Code", shortName: "CC", accentColor: "#E8926B" },
  codex: { id: "codex", name: "Codex CLI", shortName: "CDX", accentColor: "#38BDF8" },
  cursor: { id: "cursor", name: "Cursor", shortName: "CUR", accentColor: "#A78BFA" },
  "github-copilot": { id: "github-copilot", name: "GitHub Copilot", shortName: "COP", accentColor: "#818CF8" },
  openrouter: { id: "openrouter", name: "OpenRouter", shortName: "OR", accentColor: "#F472B6" },
  gemini: { id: "gemini", name: "Gemini", shortName: "GEM", accentColor: "#60A5FA" },
};

// ---------- Small helpers ----------

function semanticColor(fraction) {
  if (fraction <= 0.15) return "var(--critical)";
  if (fraction <= 0.4) return "var(--warning)";
  return "var(--healthy)";
}

function bucketFraction(b) {
  if (typeof b?.remainingFraction === "number") return b.remainingFraction;
  return (b?.remainingPercentage ?? 100) / 100;
}

function bucketPercent(b) {
  if (typeof b?.remainingPercentage === "number") return b.remainingPercentage;
  return Math.round(bucketFraction(b) * 100);
}

function windowRank(window) {
  const w = String(window || "").toLowerCase();
  if (w === "5h" || w === "5hr" || w === "five_hour") return 0;
  if (w === "daily" || w === "1d") return 1;
  if (w === "weekly" || w === "7d") return 2;
  if (w === "monthly" || w === "30d") return 3;
  return 4;
}

/** Same short window names as the macOS rows: 5h, Day, Week, Month. */
function windowShort(bucket) {
  switch (windowRank(bucket?.window)) {
    case 0:
      return "5h";
    case 1:
      return "Day";
    case 2:
      return "Week";
    case 3:
      return "Month";
    default:
      return bucket?.windowLabel || bucket?.displayName || "Limit";
  }
}

function resetLabel(bucket) {
  if (bucketPercent(bucket) >= 100) return "full";
  return bucket?.resetDuration || "—";
}

function providerName(pid) {
  return latestProviderMeta[pid]?.name || pid;
}

function providerAccent(pid) {
  return latestProviderMeta[pid]?.accentColor || "#94A3B8";
}

function glyph(pid, size = 12) {
  return `<span class="row-glyph" style="color:${providerAccent(pid)}">${renderProviderIconSvg(pid, size)}</span>`;
}

function ringSvg(fraction, size, stroke, labelHtml = "") {
  const r = (size - stroke) / 2;
  const c = 2 * Math.PI * r;
  const f = Math.min(Math.max(fraction, 0), 1);
  // No sliver at 0%: an empty ring reads as "used up", a tiny arc reads as a bug.
  const arc =
    f > EXHAUSTED_THRESHOLD
      ? `<circle cx="${size / 2}" cy="${size / 2}" r="${r}" fill="none" stroke="${semanticColor(f)}" stroke-width="${stroke}" stroke-linecap="round" stroke-dasharray="${(c * f).toFixed(2)} ${c.toFixed(2)}" />`
      : "";
  return `
    <div class="ring" style="width:${size}px;height:${size}px">
      <svg viewBox="0 0 ${size} ${size}" width="${size}" height="${size}" aria-hidden="true">
        <circle cx="${size / 2}" cy="${size / 2}" r="${r}" fill="none" stroke="var(--track)" stroke-width="${stroke}" />
        ${arc}
      </svg>
      ${labelHtml ? `<div class="ring-label">${labelHtml}</div>` : ""}
    </div>`;
}

const ICONS = {
  hourglass: `<svg viewBox="0 0 24 24" width="13" height="13" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M6 3h12M6 21h12M7 3c0 5 5 6 5 9s-5 4-5 9M17 3c0 5-5 6-5 9s5 4 5 9"/></svg>`,
  reset: `<svg viewBox="0 0 24 24" width="11" height="11" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M4 12a8 8 0 1 0 2.34-5.66"/><polyline points="4 4 4 9 9 9"/></svg>`,
  grip: `<svg viewBox="0 0 24 24" width="14" height="14" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" aria-hidden="true"><line x1="5" y1="8" x2="19" y2="8"/><line x1="5" y1="12" x2="19" y2="12"/><line x1="5" y1="16" x2="19" y2="16"/></svg>`,
  chevron: `<svg viewBox="0 0 24 24" width="12" height="12" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><polyline points="6 9 12 15 18 9"/></svg>`,
  people: `<svg viewBox="0 0 24 24" width="13" height="13" fill="currentColor" aria-hidden="true"><path d="M9 11a4 4 0 1 0-4-4 4 4 0 0 0 4 4Zm8 1a3 3 0 1 0-3-3 3 3 0 0 0 3 3Zm-8 2c-3.33 0-6 1.67-6 3.75V20h12v-2.25C15 15.67 12.33 14 9 14Zm8 .5c-.53 0-1.03.06-1.5.17 1.24.9 2 2.13 2 3.58V20H22v-1.75c0-1.93-2.24-3.75-5-3.75Z"/></svg>`,
  download: `<svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M12 3v12M7 10l5 5 5-5M4 20h16"/></svg>`,
  swap: `<svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M7 4 3 8l4 4M3 8h14M17 20l4-4-4-4M21 16H7"/></svg>`,
  warning: `<svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M12 3 2 21h20L12 3Z"/><path d="M12 10v5M12 18h.01"/></svg>`,
  expand: `<svg viewBox="0 0 24 24" width="13" height="13" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M15 3h6v6M9 21H3v-6M21 3l-7 7M3 21l7-7"/></svg>`,
  dots: `<svg viewBox="0 0 24 24" width="13" height="13" fill="currentColor" aria-hidden="true"><circle cx="5" cy="12" r="1.9"/><circle cx="12" cy="12" r="1.9"/><circle cx="19" cy="12" r="1.9"/></svg>`,
  up: `<svg viewBox="0 0 24 24" width="13" height="13" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M12 19V5M5 12l7-7 7 7"/></svg>`,
};

function bannerHtml({ tone = "info", icon = "", title, message = "", actions = "", progress = null }) {
  return `
    <div class="banner" data-tone="${tone}">
      ${icon ? `<span class="banner-icon">${icon}</span>` : ""}
      <div class="banner-text">
        <span class="banner-title">${escapeHtml(title)}</span>
        ${message ? `<span class="banner-message">${escapeHtml(message)}</span>` : ""}
        ${progress !== null ? `<div class="banner-progress"><div style="width:${progress}%"></div></div>` : ""}
      </div>
      ${actions ? `<div class="banner-actions">${actions}</div>` : ""}
    </div>`;
}

function on(id, handler) {
  const el = document.getElementById(id);
  if (el) {
    el.addEventListener("click", (e) => {
      e.stopPropagation();
      handler(e);
    });
  }
}

// ---------- Quota selection (same rule as the tray / macOS) ----------

/** Lowest bucket that still has room; if everything is used up, the one back soonest. */
function lowestUsable(groups) {
  let best = null;
  let soonest = null;
  for (const group of groups) {
    for (const bucket of group.buckets || []) {
      const f = bucketFraction(bucket);
      if (f > EXHAUSTED_THRESHOLD) {
        if (
          !best ||
          f < best.f - 0.0001 ||
          (Math.abs(f - best.f) <= 0.0001 && windowRank(bucket.window) < windowRank(best.bucket.window))
        ) {
          best = { group, bucket, f };
        }
      } else {
        const t = Date.parse(bucket.resetTime || "") || Infinity;
        if (!soonest || t < soonest.t) soonest = { group, bucket, t };
      }
    }
  }
  if (best) return { ...best, isExhausted: false };
  if (soonest) return { ...soonest, isExhausted: true };
  return null;
}

function exhaustedBuckets(groups) {
  const out = [];
  for (const group of groups) {
    for (const bucket of group.buckets || []) {
      if (bucketFraction(bucket) <= EXHAUSTED_THRESHOLD) {
        out.push({ group, bucket, t: Date.parse(bucket.resetTime || "") || Infinity });
      }
    }
  }
  return out.sort((a, b) => a.t - b.t);
}

// ---------- Carried over: icons, avatars, analytics drawer ----------

function shortWindowPrefix(bucket) {
  const w = (bucket?.window || "").toLowerCase();
  if (w === "5h" || w === "5hr" || w === "five_hour") return "5h";
  if (w === "weekly") return "Wk";
  if (w === "daily") return "1d";
  return bucket?.window || "";
}

function formatShortPillName(title) {
  if (!title) return "";
  if (title === "Gemini 5h") return "Gem 5h";
  if (title === "Gemini Wk") return "Gem Wk";
  if (title === "Claude 5h") return "Cld 5h";
  if (title === "Claude Wk") return "Cld Wk";
  if (title === "Argon 4") return "Argon";
  // Shorten verbose future model names cleanly (e.g., "Gemini 4 Neon 5h" -> "Neon 5h")
  const cleaned = title
    .replace(/^Gemini\s+\d+(?:\.\d+)?\s+/i, "")
    .replace(/\bModels?\b/gi, "")
    .replace(/\s+/g, " ")
    .trim();
  return cleaned.length > 10 ? `${cleaned.slice(0, 9)}…` : cleaned;
}

function renderProviderIconSvg(providerId, size = 12) {
  const pid = providerId || "antigravity";
  if (pid === "claude-code") {
    // Claude iconic 12-spoke starburst
    const spokes = [];
    for (let i = 0; i < 12; i++) {
      spokes.push(
        `<rect x="11.1" y="1.8" width="1.8" height="7.2" rx="0.9" transform="rotate(${i * 30} 12 12)" />`
      );
    }
    return `<svg class="provider-svg" viewBox="0 0 24 24" width="${size}" height="${size}" fill="currentColor" aria-hidden="true">${spokes.join("")}</svg>`;
  }
  if (pid === "codex") {
    // OpenAI / Codex iconic 6-petal hexagonal knot
    const petals = [];
    for (let i = 0; i < 6; i++) {
      petals.push(
        `<path d="M12 4.2 C14.6 4.2 16.4 6 16.4 8.4 L16.4 12 L12 14.5" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" transform="rotate(${i * 60} 12 12)" />`
      );
    }
    return `<svg class="provider-svg" viewBox="0 0 24 24" width="${size}" height="${size}" aria-hidden="true">${petals.join("")}</svg>`;
  }
  if (pid === "cursor") {
    return `<svg class="provider-svg" viewBox="0 0 24 24" width="${size}" height="${size}" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><polygon points="12,2.5 21,7.5 21,16.5 12,21.5 3,16.5 3,7.5"/><line x1="12" y1="2.5" x2="12" y2="12"/><line x1="12" y1="12" x2="21" y2="16.5"/><line x1="12" y1="12" x2="3" y2="16.5"/></svg>`;
  }
  if (pid === "github-copilot") {
    return `<svg class="provider-svg" viewBox="0 0 24 24" width="${size}" height="${size}" fill="none" stroke="currentColor" stroke-width="1.9" aria-hidden="true"><rect x="2.5" y="6" width="19" height="12" rx="5.5"/><circle cx="9" cy="12" r="1.7" fill="currentColor" stroke="none"/><circle cx="15" cy="12" r="1.7" fill="currentColor" stroke="none"/></svg>`;
  }
  if (pid === "openrouter") {
    return `<svg class="provider-svg" viewBox="0 0 24 24" width="${size}" height="${size}" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M5 12 H12 L19 6 M12 12 L19 18"/><circle cx="5" cy="12" r="2.2" fill="currentColor" stroke="none"/><circle cx="19" cy="6" r="2.2" fill="currentColor" stroke="none"/><circle cx="19" cy="18" r="2.2" fill="currentColor" stroke="none"/></svg>`;
  }
  if (pid === "gemini") {
    return `<svg class="provider-svg" viewBox="0 0 24 24" width="${size}" height="${size}" fill="currentColor" aria-hidden="true"><path d="M12 2 C12.8 8.2 15.8 11.2 22 12 C15.8 12.8 12.8 15.8 12 22 C11.2 15.8 8.2 12.8 2 12 C8.2 11.2 11.2 8.2 12 2 Z"/></svg>`;
  }
  // Official Google Antigravity arch glyph (from assets/antigravity-logo.svg)
  return `<svg class="provider-svg" viewBox="0 0 113 113" width="${size}" height="${size}" fill="currentColor" aria-hidden="true"><path d="M89.6992 93.695C94.3659 97.195 101.366 94.8617 94.9492 88.445C75.6992 69.7783 79.7825 18.445 55.8659 18.445C31.9492 18.445 36.0325 69.7783 16.7825 88.445C9.78251 95.445 17.3658 97.195 22.0325 93.695C40.1159 81.445 38.9492 59.8617 55.8659 59.8617C72.7825 59.8617 71.6159 81.445 89.6992 93.695Z"/></svg>`;
}

const ACCOUNT_COLOR_HEX = {
  emerald: "#3DDB94",
  cyan: "#38BDF8",
  indigo: "#818CF8",
  amber: "#FAB838",
  rose: "#FB7185",
  slate: "#94A3B8",
};

function resolveAccountAccentHex(iconColor, status = "ready", isActive = false) {
  if (iconColor && ACCOUNT_COLOR_HEX[iconColor]) {
    return ACCOUNT_COLOR_HEX[iconColor];
  }
  if (status === "needs_relogin") return "#FF5252";
  if (isActive || status === "active") return "#3DDB94";
  if (status === "cooldown") return "#FAB838";
  return "#38BDF8";
}

function renderAccountPresetIconSvg(iconName, size = 12) {
  switch (iconName) {
    case "person":
      return `<svg viewBox="0 0 24 24" width="${size}" height="${size}" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><circle cx="12" cy="8" r="4"/><path d="M5 20c0-3.6 3.1-6 7-6s7 2.4 7 6"/></svg>`;
    case "briefcase":
      return `<svg viewBox="0 0 24 24" width="${size}" height="${size}" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><rect x="3" y="7" width="18" height="13" rx="2"/><path d="M8 7V5a2 2 0 0 1 2-2h4a2 2 0 0 1 2 2v2"/></svg>`;
    case "building":
      return `<svg viewBox="0 0 24 24" width="${size}" height="${size}" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><rect x="4" y="3" width="16" height="18" rx="2"/><path d="M9 7h2M13 7h2M9 11h2M13 11h2M9 15h2M13 15h2"/></svg>`;
    case "graduationcap":
      return `<svg viewBox="0 0 24 24" width="${size}" height="${size}" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M2 10l10-5 10 5-10 5-10-5z"/><path d="M6 12v5c2 1.8 4 2.5 6 2.5s4-.7 6-2.5v-5"/></svg>`;
    case "laptop":
      return `<svg viewBox="0 0 24 24" width="${size}" height="${size}" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><rect x="4" y="5" width="16" height="11" rx="2"/><path d="M2 19h20"/></svg>`;
    case "terminal":
      return `<svg viewBox="0 0 24 24" width="${size}" height="${size}" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><polyline points="5 8 10 12 5 16"/><line x1="12" y1="16" x2="19" y2="16"/></svg>`;
    case "cpu":
      return `<svg viewBox="0 0 24 24" width="${size}" height="${size}" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><rect x="6" y="6" width="12" height="12" rx="2"/><rect x="9.5" y="9.5" width="5" height="5" rx="1"/><path d="M9 2v4M15 2v4M9 18v4M15 18v4M2 9h4M2 15h4M18 9h4M18 15h4"/></svg>`;
    case "sparkles":
      return `<svg viewBox="0 0 24 24" width="${size}" height="${size}" fill="currentColor" aria-hidden="true"><path d="M12 2.5c.6 4.7 2.8 6.9 7.5 7.5-4.7.6-6.9 2.8-7.5 7.5-.6-4.7-2.8-6.9-7.5-7.5 4.7-.6 6.9-2.8 7.5-7.5Zm6.5 12.5c.3 2 1.2 2.9 3.2 3.2-2 .3-2.9 1.2-3.2 3.2-.3-2-1.2-2.9-3.2-3.2 2-.3 2.9-1.2 3.2-3.2Z"/></svg>`;
    case "bolt":
      return `<svg viewBox="0 0 24 24" width="${size}" height="${size}" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><polygon points="13 2 4 14 11 14 10 22 20 10 13 10 13 2"/></svg>`;
    case "flame":
      return `<svg viewBox="0 0 24 24" width="${size}" height="${size}" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M12 3c2.5 3.5 5 6.2 5 10a5 5 0 0 1-10 0c0-2.2 1.1-4.1 2.5-5.7.2 1.8 1.2 2.7 2.5 2.7 0-2.6-.3-4.9 0-7Z"/></svg>`;
    case "rocket":
      return `<svg viewBox="0 0 24 24" width="${size}" height="${size}" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M4.5 16.5c-1.5 1.3-2 4.5-2 4.5s3.2-.5 4.5-2c.8-.9.8-2.1 0-2.9-.8-.7-1.7-.4-2.5.4Z"/><path d="M12 15l-3-3c2.2-4.8 6.2-8 11.5-8.5-.5 5.3-3.7 9.3-8.5 11.5Z"/><path d="M9 12H5l-1 3 4 1M12 15v4l3 1 1-4"/></svg>`;
    case "star":
      return `<svg viewBox="0 0 24 24" width="${size}" height="${size}" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><polygon points="12 2.5 14.9 8.5 21.5 9.4 16.7 14 17.9 20.6 12 17.5 6.1 20.6 7.3 14 2.5 9.4 9.1 8.5 12 2.5"/></svg>`;
    case "crown":
      return `<svg viewBox="0 0 24 24" width="${size}" height="${size}" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M3 18h18l1-11-5.5 4.5L12 5 7.5 11.5 2 7l1 11Z"/></svg>`;
    case "shield":
      return `<svg viewBox="0 0 24 24" width="${size}" height="${size}" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M12 2.5l8 3.5v6c0 5.2-3.4 8.7-8 10.2-4.6-1.5-8-5-8-10.2V6l8-3.5Z"/></svg>`;
    case "globe":
      return `<svg viewBox="0 0 24 24" width="${size}" height="${size}" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><circle cx="12" cy="12" r="9"/><line x1="3" y1="12" x2="21" y2="12"/><path d="M12 3c2.5 2.6 3.8 5.6 3.8 9s-1.3 6.4-3.8 9c-2.5-2.6-3.8-5.6-3.8-9s1.3-6.4 3.8-9Z"/></svg>`;
    case "gamecontroller":
      return `<svg viewBox="0 0 24 24" width="${size}" height="${size}" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><rect x="2.5" y="7" width="19" height="10" rx="5"/><path d="M7.5 10v4M5.5 12h4"/><circle cx="15.2" cy="11" r="1" fill="currentColor"/><circle cx="17.8" cy="13" r="1" fill="currentColor"/></svg>`;
    default:
      return "";
  }
}

function renderAccountAvatarBadge(item, size = 22) {
  const accent = resolveAccountAccentHex(item.iconColor, item.status, item.isActive);
  const iconSvg = item.iconName
    ? renderAccountPresetIconSvg(item.iconName, Math.round(size * 0.54))
    : "";
  const initial = escapeHtml(
    String(item.label || item.email || "?")
      .trim()
      .charAt(0)
      .toUpperCase() || "?"
  );
  return `
    <span class="acct-custom-avatar" style="width:${size}px;height:${size}px;color:${accent};background:${accent}22;border-color:${accent}55">
      ${iconSvg || `<span style="font-size:${Math.max(Math.round(size * 0.45), 9)}px;font-weight:700">${initial}</span>`}
    </span>
  `;
}

function formatTokensShort(count) {
  const n = Number(count) || 0;
  if (n >= 1_000_000) return `${(n / 1_000_000).toFixed(1)}M`;
  if (n >= 1_000) return `${(n / 1_000).toFixed(1)}K`;
  return String(Math.round(n));
}

function renderAnalyticsDrawer(analytics, isOpen, isCompact, visibleGroupIds) {
  if (!analyticsDrawerEl) return;
  if (analyticsBtn) {
    analyticsBtn.classList.toggle("active", Boolean(isOpen));
  }
  if (!isOpen || isCompact) {
    analyticsDrawerEl.classList.add("hidden");
    analyticsDrawerEl.innerHTML = "";
    return;
  }

  analyticsDrawerEl.classList.remove("hidden");
  const burnRates = (analytics?.burnRates || [])
    .filter((b) => !visibleGroupIds || visibleGroupIds.size === 0 || visibleGroupIds.has(b.groupId))
    .slice(0, 3);
  const tokenUsage = analytics?.tokenUsage || {};
  const dailyBuckets = Array.isArray(tokenUsage.dailyBuckets) ? tokenUsage.dailyBuckets : [];
  const maxDaily = Math.max(...dailyBuckets.map((d) => d.totalTokens || 0), 1);
  const topModels = (Array.isArray(tokenUsage.modelBreakdowns) ? tokenUsage.modelBreakdowns : []).slice(0, 3);
  const maxModel = Math.max(topModels[0]?.totalTokens || 0, 1);

  const burnHtml =
    burnRates.length > 0
      ? burnRates
          .map((item) => {
            const tag = shortWindowPrefix({ window: item.window });
            const label = tag ? `${item.groupName} ${tag}` : item.groupName;
            const runwayClass =
              item.remainingPercentage <= 0
                ? "runway-critical"
                : item.willDepleteBeforeReset
                ? "runway-warn"
                : item.burnRatePercentPerHour >= 0.1
                ? "runway-safe"
                : "runway-idle";
            return `
              <div class="burn-row">
                <span class="burn-label" title="${label}">${label}</span>
                <span class="burn-right">
                  <span class="burn-rate">${item.formattedBurnRate || "Idle"}</span>
                  <span class="burn-sep">·</span>
                  <span class="burn-runway ${runwayClass}">${item.formattedRunway || "Idle"}</span>
                </span>
              </div>
            `;
          })
          .join("")
      : `<div class="analytics-empty">Collecting usage velocity samples...</div>`;

  const barsHtml =
    dailyBuckets.length > 0
      ? `
        <div class="token-bars">
          ${dailyBuckets
            .map((d, idx) => {
              const isToday = idx === dailyBuckets.length - 1;
              const hPct =
                (d.totalTokens || 0) > 0
                  ? Math.max(Math.round(((d.totalTokens || 0) / maxDaily) * 100), 12)
                  : 8;
              return `
                <div class="token-bar-col" title="${d.id}: ${formatTokensShort(d.totalTokens)} tokens">
                  <div class="token-bar-track">
                    <div class="token-bar-fill ${isToday ? "today" : ""}" style="height:${hPct}%"></div>
                  </div>
                  <span class="token-bar-day ${isToday ? "today" : ""}">${(d.dayLabel || "").slice(0, 2)}</span>
                </div>
              `;
            })
            .join("")}
        </div>
      `
      : "";

  const modelsHtml =
    topModels.length > 0
      ? `
        <div class="analytics-divider"></div>
        <div class="analytics-section">
          <div class="analytics-head"><span>Top Models (7d)</span></div>
          ${topModels
            .map((m) => {
              const pct = Math.max(Math.round(((m.totalTokens || 0) / maxModel) * 100), 5);
              return `
                <div class="model-bar-item">
                  <div class="model-bar-top">
                    <span class="model-bar-name">${m.modelName}</span>
                    <span class="model-bar-val">${formatTokensShort(m.totalTokens)}</span>
                  </div>
                  <div class="model-bar-track">
                    <div class="model-bar-fill" style="width:${pct}%"></div>
                  </div>
                </div>
              `;
            })
            .join("")}
        </div>
      `
      : "";

  analyticsDrawerEl.innerHTML = `
    <div class="surface analytics-card">
      <div class="analytics-section">
        <div class="analytics-head">
          <span>Burn Rate &amp; Runway</span>
          <span class="analytics-meta">Live</span>
        </div>
        ${burnHtml}
      </div>
      <div class="analytics-divider"></div>
      <div class="analytics-section">
        <div class="analytics-head">
          <span>7-Day Tokens</span>
          <span class="analytics-meta">Today ${formatTokensShort(tokenUsage.todayTotalTokens)} · 7d ${formatTokensShort(tokenUsage.sevenDayTotalTokens)}</span>
        </div>
        ${barsHtml}
        <div class="token-micro-row">
          <span class="token-micro-pill">In <b>${formatTokensShort(tokenUsage.todayInputTokens)}</b></span>
          <span class="token-micro-pill">Out <b>${formatTokensShort(tokenUsage.todayOutputTokens)}</b></span>
          <span class="token-micro-pill">Cache <b>${formatTokensShort(tokenUsage.todayCacheReadTokens)}</b></span>
        </div>
      </div>
      ${modelsHtml}
    </div>
  `;
}

function escapeHtml(str) {
  return String(str ?? "")
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
    .replace(/'/g, "&#39;");
}

// ---------- Hero: closest to running out ----------

function renderHero(groups, canFilter) {
  if (groups.length === 0) return "";
  const winner = lowestUsable(groups);
  if (!winner) return "";
  const exhausted = exhaustedBuckets(groups);
  const allFull = groups.every((g) => (g.buckets || []).every((b) => bucketPercent(b) >= 100));

  let ring;
  let overline;
  let title;
  let sub;
  if (winner.isExhausted) {
    ring = ringSvg(0, 64, 6, `<span style="color:var(--critical)">${ICONS.hourglass}</span>`);
    overline = "All limits used up";
    title = `<span>Back in ${escapeHtml(winner.bucket.resetDuration || "—")}</span>`;
    sub = `${escapeHtml(winner.group.displayName)} · ${windowShort(winner.bucket)} is the first to refill`;
  } else if (allFull) {
    ring = ringSvg(1, 64, 6, `100<small>%</small>`);
    overline = "All quotas full";
    title = `<span>Everything at 100%</span>`;
    sub = "Nothing used in the current windows";
  } else {
    const p = bucketPercent(winner.bucket);
    ring = ringSvg(winner.f, 64, 6, `${p}<small>%</small>`);
    overline = "Closest to running out";
    title = `${glyph(winner.group.providerId || "antigravity", 14)}<span>${escapeHtml(winner.group.displayName)} · ${windowShort(winner.bucket)}</span>`;
    sub =
      p < 100 && winner.bucket.resetDuration
        ? `${ICONS.reset} Resets in ${escapeHtml(winner.bucket.resetDuration)}`
        : "Full";
  }

  let foot = "";
  if (!winner.isExhausted && exhausted.length > 0) {
    const first = exhausted[0];
    const text =
      exhausted.length === 1
        ? `${escapeHtml(first.group.displayName)} · ${windowShort(first.bucket)} used up${
            first.bucket.resetDuration ? ` · back in ${escapeHtml(first.bucket.resetDuration)}` : ""
          }`
        : `${exhausted.length} limits used up${
            first.bucket.resetDuration ? ` · next back in ${escapeHtml(first.bucket.resetDuration)}` : ""
          }`;
    foot = `<button class="hero-foot" id="hero-foot-btn" data-provider="${escapeHtml(
      first.group.providerId || "antigravity"
    )}" ${canFilter ? "" : "disabled"}><span class="hourglass">${ICONS.hourglass}</span><span>${text}</span></button>`;
  }

  return `
    <div class="surface hero">
      <div class="hero-main">
        ${ring}
        <div class="hero-text">
          <span class="overline">${overline}</span>
          <span class="hero-title">${title}</span>
          <span class="hero-sub">${sub}</span>
        </div>
      </div>
      ${foot}
    </div>`;
}

// ---------- Rows ----------

function sortedBuckets(group) {
  return [...(group.buckets || [])].sort((a, b) => windowRank(a.window) - windowRank(b.window));
}

function renderQuotaRow(group, showGlyph) {
  const lines = sortedBuckets(group)
    .map((b) => {
      const p = bucketPercent(b);
      const f = bucketFraction(b);
      const pctColor = f <= 0.15 ? "var(--critical)" : "var(--text-primary)";
      return `
        <div class="line" title="${escapeHtml(`${group.displayName} · ${b.windowLabel || windowShort(b)}: ${p}%${
          p < 100 && b.resetDuration ? ` · resets in ${b.resetDuration}` : ""
        }`)}">
          <span class="line-label">${escapeHtml(windowShort(b))}</span>
          <div class="meter"><div class="meter-fill" style="width:${f > EXHAUSTED_THRESHOLD ? Math.max(p, 2) : 0}%;background:${semanticColor(f)}"></div></div>
          <span class="line-pct" style="color:${pctColor}">${p}%</span>
          <span class="line-reset">${escapeHtml(resetLabel(b))}</span>
        </div>`;
    })
    .join("");
  return `
    <div class="surface hoverable quota-row" data-group-id="${escapeHtml(group.id)}">
      <div class="row-head">
        ${showGlyph ? glyph(group.providerId || "antigravity", 12) : ""}
        <span class="row-title" title="${escapeHtml(group.description || group.displayName)}">${escapeHtml(group.displayName)}</span>
      </div>
      ${lines}
    </div>`;
}

function renderStatusRow(st) {
  const warn = st.status === "auth_required" || st.status === "rate_limited";
  return `
    <div class="surface status-row">
      <span class="dot" style="background:${warn ? "var(--warning)" : "var(--text-muted)"}"></span>
      ${glyph(st.id, 12)}
      <span class="status-row-text" title="${escapeHtml(st.message || "")}">${escapeHtml(
        st.message || `${st.name} disconnected`
      )}</span>
      ${st.status === "auth_required" ? `<button class="btn" data-open-providers="1">Configure</button>` : ""}
    </div>`;
}

function providerStatusesToShow(pid, statuses, hasRows, filter) {
  const st = statuses[pid];
  if (!st || st.status === "connected") return null;
  if (hasRows && st.status !== "rate_limited") return null;
  if (st.status === "auth_required" || st.status === "rate_limited" || filter === pid) return st;
  return null;
}

// ---------- Accounts section ----------

function accountSwitchable(item) {
  return !item.isActive && item.status !== "needs_relogin" && item.fiveHourPercent > 0 && item.weeklyPercent > 0;
}

function renderAccountsSection(aggregate, isSwitching) {
  if (!aggregate) return "";
  const relogin = aggregate.needsReloginCount || 0;
  const chips = [
    `<span class="chip"><span class="dot" style="background:${
      aggregate.usableAccountsCount > 0 ? "var(--healthy)" : "var(--text-muted)"
    }"></span>${aggregate.usableAccountsCount}/${aggregate.totalAccounts} usable</span>`,
    relogin > 0 ? `<span class="chip"><span class="dot" style="background:var(--critical)"></span>${relogin} sign-in</span>` : "",
  ].join("");

  const header = `
    <div class="section-header">
      <span class="section-title">Accounts · ${aggregate.totalAccounts}</span>
      <span class="section-trailing">
        ${chips}
        <button id="aggregate-accounts-toggle" class="chevron-btn ${isAccountPoolExpanded ? "" : "collapsed"}" title="${
          isAccountPoolExpanded ? "Collapse" : "Expand"
        }" aria-expanded="${isAccountPoolExpanded}">${ICONS.chevron}</button>
      </span>
    </div>`;
  if (!isAccountPoolExpanded) return `<div class="section" data-section-id="${ACCOUNTS_SECTION_ID}">${header}</div>`;

  const poolLine = (label, fraction, percent) => `
    <div class="line">
      <span class="line-label">${label}</span>
      <div class="meter"><div class="meter-fill" style="width:${Math.max(percent, 2)}%;background:${semanticColor(fraction)}"></div></div>
      <span class="line-pct" style="color:${semanticColor(fraction)}">${percent}%</span>
      <span class="line-reset">avg</span>
    </div>`;

  const rows = (aggregate.accounts || [])
    .map((item) => {
      const isRelogin = item.status === "needs_relogin";
      const tags = [
        item.isRecommended && !item.isActive ? `<span class="pill-tag best">Best</span>` : "",
        item.isActive ? `<span class="pill-tag active">Active</span>` : "",
      ].join("");
      let sub;
      if (isRelogin) sub = `<span class="acct-sub critical">Session expired — sign in again</span>`;
      else if (item.isActive && item.fiveHourShortReset && item.fiveHourPercent < 100)
        sub = `<span class="acct-sub">Week ${item.weeklyPercent}% · 5h resets ${escapeHtml(item.fiveHourShortReset)}</span>`;
      else sub = `<span class="acct-sub">Week ${item.weeklyPercent}%</span>`;
      const right = isRelogin
        ? ""
        : `
          <div class="acct-pct" title="5h limit">
            <span class="acct-pct-val" style="color:${item.fiveHourPercent <= 15 ? "var(--critical)" : "var(--text-primary)"}">${item.fiveHourPercent}%</span>
            <div class="acct-mini-meter"><div style="width:${Math.max(item.fiveHourPercent, 2)}%;background:${semanticColor(
              item.fiveHourFraction
            )}"></div></div>
          </div>
          ${
            accountSwitchable(item)
              ? `<button class="btn" data-pool-switch="${escapeHtml(item.id)}" ${isSwitching ? "disabled" : ""}>Switch</button>`
              : ""
          }`;
      return `
        <div class="acct-row" title="${escapeHtml(item.email || "")}">
          ${renderAccountAvatarBadge(item, 26)}
          <div class="acct-text">
            <div class="acct-name-line"><span class="acct-name">${escapeHtml(item.label)}</span>${tags}</div>
            ${sub}
          </div>
          <div class="acct-right">${right}</div>
        </div>`;
    })
    .join("");

  return `
    <div class="section" data-section-id="${ACCOUNTS_SECTION_ID}">
      ${header}
      <div class="surface pool">
        <div class="pool-head">
          <span class="pool-title"><span style="color:var(--healthy);display:inline-flex">${ICONS.people}</span>Pooled capacity</span>
          ${
            aggregate.fiveHourAveragePercent < 100 && aggregate.formattedNextFiveHourReset
              ? `<span class="pool-meta">next reset ${escapeHtml(aggregate.formattedNextFiveHourReset)}</span>`
              : ""
          }
        </div>
        ${poolLine("5h", aggregate.fiveHourAverageFraction, aggregate.fiveHourAveragePercent)}
        ${poolLine("Week", aggregate.weeklyAverageFraction, aggregate.weeklyAveragePercent)}
        <div class="pool-divider"></div>
        ${rows}
      </div>
    </div>`;
}

// ---------- Header pieces ----------

function renderProviderTabs(enabledProviders, activeFilter, statuses, hide) {
  if (hide || enabledProviders.length <= 1) {
    providerTabsEl.classList.add("hidden");
    providerTabsEl.innerHTML = "";
    return;
  }
  providerTabsEl.classList.remove("hidden");
  // Icon-only inactive tabs once there is no room for every label.
  const width = widgetCard.getBoundingClientRect().width || 360;
  const maxInline = width < 340 ? 3 : 4;
  const collapse = enabledProviders.length + 1 > maxInline;
  const shortLabel = (id) =>
    id === "claude-code" ? "Claude" : id === "codex" ? "Codex" : id === "github-copilot" ? "Copilot" : providerName(id);
  const tabs = [
    `<button class="segment ${activeFilter === "all" ? "active" : ""}" data-provider-filter="all"><span class="segment-label">All</span></button>`,
    ...enabledProviders.map((id) => {
      const st = statuses?.[id]?.status;
      const color = st === "auth_required" || st === "rate_limited" ? "var(--warning)" : providerAccent(id);
      const isActive = activeFilter === id;
      const iconOnly = collapse && !isActive;
      return `<button class="segment ${isActive ? "active" : ""} ${iconOnly ? "icon-only" : ""}" data-provider-filter="${id}" title="${escapeHtml(
        providerName(id)
      )}"><span class="segment-icon" style="color:${color}">${renderProviderIconSvg(id, 12)}</span>${
        iconOnly ? "" : `<span class="segment-label">${escapeHtml(shortLabel(id))}</span>`
      }</button>`;
    }),
  ];
  providerTabsEl.innerHTML = tabs.join("");
  providerTabsEl.querySelectorAll("[data-provider-filter]").forEach((btn) => {
    btn.addEventListener("click", (e) => {
      e.stopPropagation();
      window.antigravityWidget.setProviderFilter(btn.getAttribute("data-provider-filter"));
    });
  });
}

function renderUpdateBanner(update, hide) {
  const visible =
    !hide &&
    update &&
    !update.dismissed &&
    ["available", "downloading", "installing", "error"].includes(update.status);
  if (!visible) {
    updateBanner.classList.add("hidden");
    updateBanner.innerHTML = "";
    return;
  }
  updateBanner.classList.remove("hidden");
  const dismiss = `<button id="banner-dismiss-btn" class="icon-btn" title="Dismiss">✕</button>`;
  if (update.status === "available") {
    updateBanner.innerHTML = bannerHtml({
      tone: "info",
      icon: ICONS.download,
      title: `Update v${update.latestVersion} available`,
      message: "Installs and restarts OrbitHUD",
      actions: `<button id="banner-update-btn" class="btn btn-primary">Update</button>${dismiss}`,
    });
  } else if (update.status === "downloading") {
    const pct = Math.min(Math.max(update.progress || 0, 0), 100);
    updateBanner.innerHTML = bannerHtml({
      tone: "info",
      icon: ICONS.download,
      title: `Downloading v${update.latestVersion || ""} · ${pct}%`,
      progress: pct,
    });
  } else if (update.status === "installing") {
    updateBanner.innerHTML = bannerHtml({ tone: "info", icon: ICONS.download, title: "Installing update & restarting…", progress: 100 });
  } else {
    updateBanner.innerHTML = bannerHtml({
      tone: "critical",
      icon: ICONS.warning,
      title: "Update failed",
      message: update.error || "Try again",
      actions: `<button id="banner-retry-btn" class="btn">Retry</button>${dismiss}`,
    });
  }
  on("banner-update-btn", () => window.antigravityWidget.startUpdate());
  on("banner-retry-btn", () => window.antigravityWidget.checkUpdate());
  on("banner-dismiss-btn", () => window.antigravityWidget.dismissUpdate());
}

function renderAccountHeaderAndBanner(acct, hideBanners) {
  if (acct && acct.enabled && acct.accountCount > 1 && acct.activeAccount) {
    const act = acct.activeAccount;
    accountBadgeBtn.innerHTML = `${renderAccountAvatarBadge({ ...act, isActive: true }, 18)}<span class="account-chip-text">${escapeHtml(
      act.label || act.email
    )}</span>`;
    accountBadgeBtn.title = `Active Antigravity account: ${act.email} · Click to manage`;
    accountBadgeBtn.classList.remove("hidden");
  } else {
    accountBadgeBtn.classList.add("hidden");
  }

  if (!hideBanners && acct && acct.enabled && (acct.isSwitching || acct.isRestarting)) {
    smartSwitchBanner.classList.remove("hidden");
    smartSwitchBanner.innerHTML = bannerHtml({
      tone: "info",
      icon: ICONS.swap,
      title: acct.isRestarting ? "Restarting Antigravity…" : "Switching account…",
      message: acct.notice || "Applying credentials and verifying live session",
      actions: "",
    });
  } else if (!hideBanners && acct && acct.enabled && acct.pendingRestartAction) {
    const pending = acct.pendingRestartAction;
    const busy = Boolean(acct.isRestarting);
    smartSwitchBanner.classList.remove("hidden");
    smartSwitchBanner.innerHTML = bannerHtml({
      tone: "warning",
      icon: ICONS.swap,
      title: pending.type === "switch" ? `Restart to activate ${pending.label}` : "Restart for the new Google sign-in",
      message:
        acct.error ||
        (pending.type === "switch"
          ? "Antigravity still holds the previous session"
          : "Local session cleared safely (saved tokens kept)"),
      actions: `<button id="btn-restart-agy-go" class="btn btn-primary" ${busy ? "disabled" : ""}>${busy ? "Restarting…" : "Restart"}</button>`,
    });
    on("btn-restart-agy-go", () => window.antigravityWidget.restartAntigravity?.());
  } else if (!hideBanners && acct && acct.enabled && acct.error) {
    smartSwitchBanner.classList.remove("hidden");
    smartSwitchBanner.innerHTML = bannerHtml({
      tone: "warning",
      icon: ICONS.swap,
      title: "Account switch failed",
      message: acct.error,
      actions: `<button id="btn-acct-err-dismiss" class="icon-btn" title="Dismiss">✕</button>`,
    });
    on("btn-acct-err-dismiss", () => window.antigravityWidget.clearAccountBanner?.());
  } else if (!hideBanners && acct && acct.enabled && acct.suggestedTarget) {
    const t = acct.suggestedTarget;
    smartSwitchBanner.classList.remove("hidden");
    smartSwitchBanner.innerHTML = bannerHtml({
      tone: "warning",
      icon: renderAccountAvatarBadge(t, 26),
      title: "5h quota running low",
      message: `Switch to ${t.label} · ${t.effectiveFiveHourPercent ?? 100}% left`,
      actions: `<button id="btn-smart-switch-go" class="btn btn-primary" ${acct.isSwitching ? "disabled" : ""}>${
        acct.isSwitching ? "Switching…" : "Switch"
      }</button><button id="btn-smart-switch-dismiss" class="icon-btn" title="Dismiss">✕</button>`,
    });
    on("btn-smart-switch-go", () => window.antigravityWidget.switchAccount(t.id));
    on("btn-smart-switch-dismiss", () => window.antigravityWidget.dismissSwitchSuggestion());
  } else {
    smartSwitchBanner.classList.add("hidden");
    smartSwitchBanner.innerHTML = "";
  }
}

// ---------- Compact pill ----------

function renderPill(ringItems, statusCards, multiProvider, update) {
  const actions = `
    <div class="pill-actions">
      ${
        update && update.status === "available" && !update.dismissed
          ? `<button id="pill-update-btn" class="icon-btn" title="Install update v${update.latestVersion}" style="color:var(--accent)">${ICONS.up}</button>`
          : ""
      }
      <button id="expand-pill-btn" class="icon-btn" title="Expand">${ICONS.expand}</button>
      <button id="pill-menu-btn" class="icon-btn" title="More">${ICONS.dots}</button>
    </div>`;
  let body;
  if (ringItems.length === 0) {
    const msg = statusCards.length > 0 ? `${statusCards[0].shortName}: ${statusCards[0].message || "Login needed"}` : "Waiting for live quota…";
    body = `<span class="pill-empty">${escapeHtml(msg)}</span>`;
  } else {
    body = ringItems
      .slice(0, 6)
      .map((item) => {
        const pid = item.providerId || "antigravity";
        return `
          <div class="pill-item" title="${escapeHtml(`${item.title}: ${item.remainingPercentage}% (${item.subtitle || ""})`)}">
            ${ringSvg(item.remainingFraction, 24, 3)}
            <div class="pill-text">
              <span class="pill-pct">${item.remainingPercentage}%</span>
              <span class="pill-name">${multiProvider ? `<span class="dot" style="background:${providerAccent(pid)}"></span>` : ""}${escapeHtml(
                formatShortPillName(item.title)
              )}</span>
            </div>
          </div>`;
      })
      .join("");
  }
  bentoContainer.innerHTML = `<div class="pill-row">${body}${actions}</div>`;
  on("pill-update-btn", () => window.antigravityWidget.startUpdate());
  on("expand-pill-btn", () => window.antigravityWidget.toggleCompact());
  on("pill-menu-btn", () => window.antigravityWidget.showMenu());
}

// ---------- Arrange mode ----------

function renderArrange(s, groupsByProvider, aggregate) {
  const statuses = s.quotaData?.providerStatuses || {};
  const sectionIds = (s.sectionOrder || []).filter(
    (id) => (id === ACCOUNTS_SECTION_ID && aggregate) || s.enabledProviders.includes(id)
  );
  const sections = sectionIds
    .map((id) => {
      if (id === ACCOUNTS_SECTION_ID) {
        return `
          <div class="arrange-section reorder-item" data-reorder-id="${id}" tabindex="0">
            <div class="arrange-head reorder-grip"><span class="drag-handle">${ICONS.grip}</span><span class="row-glyph" style="color:var(--healthy)">${ICONS.people}</span>Accounts<span class="arrange-meta">${aggregate.totalAccounts} · sorted by value</span></div>
          </div>`;
      }
      const groups = groupsByProvider.get(id) || [];
      const rows =
        groups.length > 0
          ? `<div class="arrange-list" data-list="groups">${groups
              .map((g) => {
                // Arrange rows show the group's lowest limit, used-up ones included.
                const pcts = (g.buckets || []).map(bucketPercent);
                const pct = pcts.length > 0 ? Math.min(...pcts) : null;
                return `<div class="arrange-row reorder-item" data-reorder-id="${escapeHtml(g.id)}" tabindex="0"><span class="drag-handle">${ICONS.grip}</span><span class="row-title">${escapeHtml(
                  g.displayName
                )}</span>${pct !== null ? `<span class="arrange-meta">${pct}%</span>` : ""}</div>`;
              })
              .join("")}</div>`
          : `<div class="arrange-note">${escapeHtml(statuses[id]?.message || "No data yet")}</div>`;
      return `
        <div class="arrange-section reorder-item" data-reorder-id="${escapeHtml(id)}" tabindex="0">
          <div class="arrange-head reorder-grip"><span class="drag-handle">${ICONS.grip}</span>${glyph(id, 13)}${escapeHtml(providerName(id))}</div>
          ${rows}
        </div>`;
    })
    .join("");
  bentoContainer.innerHTML = `<div class="arrange-list" data-list="sections" style="display:flex;flex-direction:column;gap:8px">${sections}</div>`;

  const sectionList = bentoContainer.querySelector('[data-list="sections"]');
  enableReorder(sectionList, (ids) => window.antigravityWidget.applySectionOrder(ids));
  bentoContainer.querySelectorAll('[data-list="groups"]').forEach((list) => {
    list.style.display = "flex";
    list.style.flexDirection = "column";
    list.style.gap = "6px";
    enableReorder(list, (ids) => window.antigravityWidget.applyGroupOrder(ids));
  });
}

/**
 * Pointer-based reordering for the direct `.reorder-item` children of `list`.
 * The dragged item follows the pointer; siblings slide out of the way; on release
 * the new id order is committed. Alt+↑/↓ moves the focused item from the keyboard.
 */
function enableReorder(list, onCommit) {
  const itemsOf = () => [...list.children].filter((n) => n.classList.contains("reorder-item"));
  const commit = (ordered) => onCommit(ordered.map((n) => n.getAttribute("data-reorder-id")));

  itemsOf().forEach((el) => {
    const grip = el.querySelector(":scope > .reorder-grip") || el;
    grip.addEventListener("pointerdown", (e) => {
      if (e.button !== 0) return;
      e.preventDefault();
      e.stopPropagation();
      const all = itemsOf();
      const from = all.indexOf(el);
      const rects = all.map((n) => n.getBoundingClientRect());
      const gap = all.length > 1 ? Math.max(0, rects[1].top - rects[0].bottom) : 0;
      const shift = rects[from].height + gap;
      const startY = e.clientY;
      let to = from;
      grip.setPointerCapture(e.pointerId);
      el.classList.add("dragging");

      const move = (ev) => {
        const minDy = rects[0].top - rects[from].top;
        const maxDy = rects[rects.length - 1].bottom - rects[from].bottom;
        const dy = Math.max(minDy, Math.min(maxDy, ev.clientY - startY));
        el.style.transform = `translateY(${dy}px)`;
        const center = rects[from].top + rects[from].height / 2 + dy;
        to = rects.filter((r, i) => i !== from && r.top + r.height / 2 < center).length;
        all.forEach((n, i) => {
          if (i === from) return;
          let offset = 0;
          if (i < from && i >= to) offset = shift;
          if (i > from && i <= to) offset = -shift;
          n.style.transform = offset ? `translateY(${offset}px)` : "";
        });
      };
      const up = () => {
        grip.removeEventListener("pointermove", move);
        grip.removeEventListener("pointerup", up);
        grip.removeEventListener("pointercancel", up);
        el.classList.remove("dragging");
        all.forEach((n) => (n.style.transform = ""));
        if (to !== from) {
          const ordered = all.filter((n) => n !== el);
          ordered.splice(to, 0, el);
          ordered.forEach((n) => list.appendChild(n)); // optimistic, the next state confirms it
          commit(ordered);
        }
      };
      grip.addEventListener("pointermove", move);
      grip.addEventListener("pointerup", up);
      grip.addEventListener("pointercancel", up);
    });

    el.addEventListener("keydown", (e) => {
      if (!e.altKey || (e.key !== "ArrowUp" && e.key !== "ArrowDown")) return;
      e.preventDefault();
      e.stopPropagation();
      const all = itemsOf();
      const i = all.indexOf(el);
      const j = e.key === "ArrowUp" ? i - 1 : i + 1;
      if (j < 0 || j >= all.length) return;
      [all[i], all[j]] = [all[j], all[i]];
      all.forEach((n) => list.appendChild(n));
      el.focus();
      commit(all);
    });
  });
}

// ---------- Main render ----------

function renderWidget(s) {
  const isCompact = Boolean(s.compact) && !s.isArranging;
  const isArranging = Boolean(s.isArranging);
  widgetCard.classList.toggle("compact-mode", isCompact);
  widgetCard.classList.toggle("arranging", isArranging);
  hudHeader.classList.toggle("hidden", isArranging);
  arrangeBar.classList.toggle("hidden", !isArranging);

  const enabledProviders = s.enabledProviders || ["antigravity"];
  const filter = isArranging ? "all" : s.activeProviderFilter || "all";
  const statuses = s.quotaData?.providerStatuses || {};
  const multiProvider = enabledProviders.length > 1;
  const enabledSet = new Set(enabledProviders);
  const hiddenSet = new Set(s.hiddenGroupIds || []);
  const allGroups = (s.quotaData?.groups || []).filter((g) => enabledSet.has(g.providerId || "antigravity"));
  const filtered = allGroups.filter((g) => filter === "all" || (g.providerId || "antigravity") === filter);
  const visibleGroups = filtered.filter((g) => !hiddenSet.has(g.id));

  renderProviderTabs(enabledProviders, filter, statuses, isCompact || isArranging);
  renderUpdateBanner(latestUpdateState, isCompact || isArranging);
  renderAccountHeaderAndBanner(latestAccountSwitcher, isCompact || isArranging);

  const acct = latestAccountSwitcher;
  const aggregate =
    acct?.enabled && acct.aggregateUsage && enabledSet.has("antigravity") && (filter === "all" || filter === "antigravity")
      ? acct.aggregateUsage
      : null;

  if (isArranging) {
    const byProvider = new Map();
    for (const g of allGroups.filter((x) => !hiddenSet.has(x.id))) {
      const pid = g.providerId || "antigravity";
      if (!byProvider.has(pid)) byProvider.set(pid, []);
      byProvider.get(pid).push(g);
    }
    renderArrange(s, byProvider, acct?.enabled && acct.aggregateUsage ? acct.aggregateUsage : null);
    return;
  }

  const statusCards = enabledProviders
    .filter((pid) => filter === "all" || pid === filter)
    .map((pid) =>
      providerStatusesToShow(pid, statuses, visibleGroups.some((g) => (g.providerId || "antigravity") === pid), filter)
    )
    .filter(Boolean);

  if (isCompact) {
    const ringItems = (s.quotaData?.ringItems || []).filter((item) => {
      const pid = item.providerId || "antigravity";
      if (!enabledSet.has(pid)) return false;
      if (filter !== "all" && pid !== filter) return false;
      return !item.groupId || !hiddenSet.has(item.groupId);
    });
    renderPill(ringItems, statusCards, multiProvider, latestUpdateState);
    return;
  }

  const parts = [];
  if (s.showHeroSummary && visibleGroups.length > 0) {
    parts.push(renderHero(visibleGroups, multiProvider && filter === "all"));
  }

  const showSectionHeaders = filter === "all" && multiProvider;
  const sectionOrder = (s.sectionOrder || []).filter((id) => id === ACCOUNTS_SECTION_ID || enabledSet.has(id));
  for (const id of sectionOrder) {
    if (id === ACCOUNTS_SECTION_ID) {
      if (aggregate) parts.push(renderAccountsSection(aggregate, Boolean(acct.isSwitching)));
      continue;
    }
    if (filter !== "all" && id !== filter) continue;
    const groups = visibleGroups.filter((g) => (g.providerId || "antigravity") === id);
    const st = statusCards.find((c) => c.id === id);
    if (groups.length === 0 && !st) continue;
    const header = showSectionHeaders
      ? `<div class="section-header"><span class="section-title">${glyph(id, 12)}${escapeHtml(providerName(id))}</span></div>`
      : "";
    parts.push(`
      <div class="section" data-section-id="${escapeHtml(id)}">
        ${header}
        ${groups.map((g) => renderQuotaRow(g, false)).join("")}
        ${st ? renderStatusRow(st) : ""}
      </div>`);
  }

  if (allGroups.length === 0 && statusCards.length === 0) {
    parts.push(`<div class="skeleton"></div><div class="skeleton" style="opacity:.6"></div>`);
  } else if (filtered.length > 0 && visibleGroups.length === 0) {
    parts.push(`
      <div class="state-view">
        <span class="state-title">All models are hidden</span>
        <button id="show-all-btn" class="btn">Show All</button>
      </div>`);
  }

  bentoContainer.innerHTML = parts.join("");

  on("aggregate-accounts-toggle", () => {
    isAccountPoolExpanded = !isAccountPoolExpanded;
    if (latestRenderState) renderAll(latestRenderState);
  });
  bentoContainer.querySelectorAll("[data-pool-switch]").forEach((btn) => {
    btn.addEventListener("click", (e) => {
      e.stopPropagation();
      window.antigravityWidget.switchAccount(btn.getAttribute("data-pool-switch"));
    });
  });
  bentoContainer.querySelectorAll("[data-open-providers]").forEach((btn) => {
    btn.addEventListener("click", (e) => {
      e.stopPropagation();
      window.antigravityWidget.openSettings?.("providers");
    });
  });
  on("show-all-btn", () => window.antigravityWidget.showAllGroups());
  on("hero-foot-btn", (e) => {
    const pid = e.currentTarget.getAttribute("data-provider");
    if (pid) window.antigravityWidget.setProviderFilter(pid);
  });
}

// ---------- Sizing ----------

function syncHeight(isCompact) {
  requestAnimationFrame(() => {
    const scrolls = bentoContainer.scrollHeight > bentoContainer.clientHeight + 1;
    bentoContainer.classList.toggle("scrolls", scrolls && !isCompact);
    if (isCompact) return;
    // Natural height = card without the clipped part of the scrolling list.
    const card = widgetCard.getBoundingClientRect().height;
    const natural = Math.ceil(card - bentoContainer.clientHeight + bentoContainer.scrollHeight);
    if (natural > 60) window.antigravityWidget.syncHeight(natural);
  });
}

// ---------- Freshness ----------

function updateFreshness() {
  const ts = Date.parse(latestRenderState?.quotaData?.timestamp || "");
  if (!Number.isFinite(ts)) {
    freshnessText.textContent = "—";
    statusDot.className = "status-dot stale";
    return;
  }
  const sec = Math.max(0, Math.round((Date.now() - ts) / 1000));
  freshnessText.textContent =
    sec < 5 ? "now" : sec < 60 ? `${sec}s ago` : sec < 3600 ? `${Math.floor(sec / 60)}m ago` : `${Math.floor(sec / 3600)}h ago`;
  const statuses = Object.values(latestRenderState?.quotaData?.providerStatuses || {});
  const offline = statuses.length > 0 && statuses.every((st) => st.status !== "connected");
  statusDot.className = `status-dot${offline ? " offline" : sec > 300 ? " stale" : ""}`;
}

setInterval(updateFreshness, 1000);

// ---------- State & events ----------

function renderAll(s) {
  latestRenderState = s;
  latestAccountSwitcher = s.accountSwitcher || null;
  latestUpdateState = s.update || null;
  currentResolvedTheme = s.resolvedTheme || "obsidian";
  if (s.providerMeta) latestProviderMeta = s.providerMeta;
  widgetCard.setAttribute("data-theme", currentResolvedTheme);
  widgetCard.setAttribute("data-density", s.hudDensity === "compact" ? "compact" : "comfortable");
  widgetCard.classList.toggle("locked", Boolean(s.locked));

  renderWidget(s);

  const isCompact = Boolean(s.compact) && !s.isArranging;
  const enabledSet = new Set(s.enabledProviders || ["antigravity"]);
  const hiddenSet = new Set(s.hiddenGroupIds || []);
  const filter = s.activeProviderFilter || "all";
  const visibleGroupIds = new Set(
    (s.quotaData?.groups || [])
      .filter((g) => {
        const pid = g.providerId || "antigravity";
        return enabledSet.has(pid) && !hiddenSet.has(g.id) && (filter === "all" || pid === filter);
      })
      .map((g) => g.id)
  );
  renderAnalyticsDrawer(s.analytics || null, Boolean(s.analyticsDrawerOpen) && !s.isArranging, isCompact, visibleGroupIds);
  updateFreshness();
  syncHeight(isCompact);
}

window.antigravityWidget.onStateUpdate(renderAll);

refreshBtn.addEventListener("click", async (e) => {
  e.stopPropagation();
  refreshBtn.classList.add("spinning");
  try {
    await window.antigravityWidget.refresh();
  } finally {
    refreshBtn.classList.remove("spinning");
  }
});

menuBtn.addEventListener("click", (e) => {
  e.stopPropagation();
  window.antigravityWidget.showMenu();
});

accountBadgeBtn.addEventListener("click", (e) => {
  e.stopPropagation();
  window.antigravityWidget.openSettings?.("accounts");
});

arrangeDoneBtn.addEventListener("click", (e) => {
  e.stopPropagation();
  window.antigravityWidget.setArranging(false);
});

window.addEventListener("keydown", (e) => {
  if (e.key === "Escape" && latestRenderState?.isArranging) {
    window.antigravityWidget.setArranging(false);
  }
});

// Right-click: row actions (pin to tray, hide, arrange) on top of the full control menu.
window.addEventListener("contextmenu", (e) => {
  e.preventDefault();
  const row = e.target.closest?.("[data-group-id]");
  window.antigravityWidget.showMenu(row ? { groupId: row.getAttribute("data-group-id") } : null);
});

// Keep the height in step with content that changes without a new state (fonts, images).
new ResizeObserver(() => syncHeight(Boolean(latestRenderState?.compact) && !latestRenderState?.isArranging)).observe(bentoContainer);
