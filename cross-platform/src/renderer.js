"use strict";

const modeBtn = document.getElementById("mode-btn");
const modeBtnText = document.getElementById("mode-btn-text");
const modeBadge = document.getElementById("mode-badge");
const analyticsBtn = document.getElementById("analytics-btn");
const layoutBtn = document.getElementById("layout-btn");
const refreshBtn = document.getElementById("refresh-btn");
const menuBtn = document.getElementById("menu-btn");
const quitBtn = document.getElementById("quit-btn");
const providerTabsEl = document.getElementById("provider-tabs");
const updateBanner = document.getElementById("update-banner");
const smartSwitchBanner = document.getElementById("smart-switch-banner");
const accountBadgeBtn = document.getElementById("account-badge-btn");
const bentoContainer = document.getElementById("bento-container");
const analyticsDrawerEl = document.getElementById("analytics-drawer");
const widgetCard = document.getElementById("widget-card");
let latestUpdateState = null;
let currentResolvedTheme = "obsidian";
let isAccountPoolExpanded = true;
let latestAccountSwitcher = null;
let latestRenderState = null;
let latestProviderMeta = {
  antigravity: { id: "antigravity", name: "Antigravity", shortName: "AGY", accentColor: "#3DDB94" },
  "claude-code": { id: "claude-code", name: "Claude Code", shortName: "CC", accentColor: "#E8926B" },
  codex: { id: "codex", name: "Codex CLI", shortName: "CDX", accentColor: "#38BDF8" },
  cursor: { id: "cursor", name: "Cursor", shortName: "CUR", accentColor: "#A78BFA" },
  "github-copilot": { id: "github-copilot", name: "GitHub Copilot", shortName: "COP", accentColor: "#818CF8" },
  openrouter: { id: "openrouter", name: "OpenRouter", shortName: "OR", accentColor: "#F472B6" },
  gemini: { id: "gemini", name: "Gemini", shortName: "GEM", accentColor: "#60A5FA" },
};

function semanticColor(fraction) {
  const isLight = currentResolvedTheme === "frost";
  if (fraction <= 0.15) return isLight ? "#DC2626" : "#FF5252";
  if (fraction <= 0.4) return isLight ? "#D97706" : "#FAB838";
  return isLight ? "#059669" : "#3DDB94";
}

function renderCircularGauge(fraction, size = 46, strokeWidth = 4.5, showText = true) {
  const clamped = Math.min(Math.max(fraction, 0.02), 1.0);
  const pct = Math.round(fraction * 100);
  const radius = (size - strokeWidth) / 2;
  const circumference = 2 * Math.PI * radius;
  const offset = circumference * (1 - clamped);
  const color = semanticColor(fraction);
  const trackStroke =
    currentResolvedTheme === "frost" ? "rgba(15,23,42,0.12)" : "rgba(255,255,255,0.18)";

  return `
    <div class="gauge-wrap" style="width:${size}px;height:${size}px">
      <svg class="gauge-svg" viewBox="0 0 ${size} ${size}">
        <circle
          cx="${size / 2}"
          cy="${size / 2}"
          r="${radius}"
          fill="none"
          stroke="${trackStroke}"
          stroke-width="${strokeWidth}"
        />
        <circle
          cx="${size / 2}"
          cy="${size / 2}"
          r="${radius}"
          fill="none"
          stroke="${color}"
          stroke-width="${strokeWidth}"
          stroke-linecap="round"
          stroke-dasharray="${circumference.toFixed(2)}"
          stroke-dashoffset="${offset.toFixed(2)}"
        />
      </svg>
      ${showText ? `<div class="gauge-pct">${pct}<small>%</small></div>` : ""}
    </div>
  `;
}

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

function renderProviderBadge(providerId, showBadge) {
  if (!showBadge) return "";
  const pid = providerId || "antigravity";
  const meta = latestProviderMeta[pid] || { name: pid, accentColor: "#94A3B8" };
  return `<span class="provider-icon-badge" title="${meta.name}" style="color:${meta.accentColor};border-color:${meta.accentColor}44;background:${meta.accentColor}1a">${renderProviderIconSvg(pid, 11)}</span>`;
}

function renderProviderTabs(enabledProviders, activeFilter, providerStatuses, isCompact) {
  if (!providerTabsEl) return;
  if (isCompact || !Array.isArray(enabledProviders) || enabledProviders.length <= 1) {
    providerTabsEl.classList.add("hidden");
    providerTabsEl.innerHTML = "";
    return;
  }

  providerTabsEl.classList.remove("hidden");
  const tabs = [
    { id: "all", label: "All", iconHtml: "" },
    ...enabledProviders.map((id) => {
      const meta = latestProviderMeta[id] || { name: id, accentColor: "#94A3B8" };
      const st = providerStatuses?.[id]?.status;
      const iconColor =
        st === "auth_required" || st === "rate_limited"
          ? "#FAB838"
          : st === "disconnected"
          ? "rgba(255,255,255,0.35)"
          : meta.accentColor;
      const shortTab =
        id === "claude-code"
          ? "Claude"
          : id === "codex"
          ? "Codex"
          : id === "github-copilot"
          ? "Copilot"
          : meta.name;
      return {
        id,
        label: shortTab,
        iconHtml: `<span class="provider-tab-icon" style="color:${iconColor}">${renderProviderIconSvg(id, 10.5)}</span>`,
      };
    }),
  ];

  providerTabsEl.innerHTML = tabs
    .map(
      (t) => `
      <button class="provider-tab ${activeFilter === t.id ? "active" : ""}" data-provider-filter="${t.id}">
        ${t.iconHtml}
        <span>${t.label}</span>
      </button>
    `
    )
    .join("");

  providerTabsEl.querySelectorAll(".provider-tab").forEach((btn) => {
    btn.addEventListener("click", (e) => {
      e.stopPropagation();
      const target = btn.getAttribute("data-provider-filter");
      if (target && window.antigravityWidget.setProviderFilter) {
        window.antigravityWidget.setProviderFilter(target);
      }
    });
  });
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

function renderPlanPill(plan) {
  const clean = String(plan || "Free").trim() || "Free";
  const lower = clean.toLowerCase();
  const tierClass = lower.includes("ultra")
    ? "ultra"
    : lower.includes("pro") || lower.includes("plus") || lower.includes("team") || lower.includes("enterprise")
    ? "pro"
    : "free";
  return `<span class="acct-plan-pill ${tierClass}">${escapeHtml(clean)}</span>`;
}

function renderAggregateAccountsCard(aggregate, isExpanded, isSwitching) {
  if (!aggregate) return "";
  const fhColor = semanticColor(aggregate.fiveHourAverageFraction);
  const wkColor = semanticColor(aggregate.weeklyAverageFraction);
  const usableColor = aggregate.usableAccountsCount > 0 ? "var(--runway-safe)" : "var(--text-muted)";

  const chipsHtml = [
    `<span class="aggregate-chip"><span class="aggregate-dot" style="background:${usableColor}"></span>${aggregate.usableAccountsCount}/${aggregate.totalAccounts} usable</span>`,
    aggregate.cooldownCount > 0
      ? `<span class="aggregate-chip"><span class="aggregate-dot" style="background:var(--runway-warn)"></span>${aggregate.cooldownCount} cooldown</span>`
      : "",
    aggregate.needsReloginCount > 0
      ? `<span class="aggregate-chip"><span class="aggregate-dot" style="background:var(--runway-crit)"></span>${aggregate.needsReloginCount} re-login</span>`
      : "",
    aggregate.fiveHourAveragePercent < 100 && aggregate.formattedNextFiveHourReset
      ? `<span class="aggregate-reset">↻ ${escapeHtml(aggregate.formattedNextFiveHourReset)}</span>`
      : "",
  ]
    .filter(Boolean)
    .join("");

  const nestedChildrenHtml = isExpanded
    ? `
      <div class="aggregate-divider"></div>
      <div class="aggregate-nested-drawer">
        <div class="aggregate-tree-rail"></div>
        <div class="aggregate-nested-list">
          ${(aggregate.accounts || [])
            .map((item) => {
              const isRelogin = item.status === "needs_relogin";
              const statusClass =
                item.status === "active"
                  ? "active"
                  : item.status === "ready"
                  ? "ready"
                  : item.status === "cooldown"
                  ? "cooldown"
                  : "relogin";
              const statusTitle =
                item.status === "active"
                  ? "Active"
                  : item.status === "ready"
                  ? "Ready"
                  : item.status === "cooldown"
                  ? "Cooldown"
                  : "Re-login";
              const showSwitch = !item.isActive && !isRelogin && item.fiveHourPercent > 0 && item.weeklyPercent > 0;
              const fhBarColor = semanticColor(item.fiveHourFraction);

              const rightTopHtml = showSwitch
                ? `<button class="aggregate-acct-switch" data-pool-switch="${escapeHtml(item.id)}" ${isSwitching ? "disabled" : ""}>Switch</button>`
                : !isRelogin
                ? `<span class="acct-usage-fh" style="color:${fhBarColor}">5h ${item.fiveHourPercent}%</span>`
                : "";

              const metaParts = [];
              if (showSwitch) metaParts.push(`5h ${item.fiveHourPercent}%`);
              if (item.fiveHourShortReset) metaParts.push(`5h ↻ ${escapeHtml(item.fiveHourShortReset)}`);
              metaParts.push(`Wk ${item.weeklyPercent}%`);
              if (item.weeklyShortReset && item.weeklyPercent < 100) {
                metaParts.push(`Wk ↻ ${escapeHtml(item.weeklyShortReset)}`);
              }

              const bottomHtml = isRelogin
                ? `<div class="acct-usage-relogin-msg">Session expired — sign in to restore</div>`
                : `
                  <div class="acct-nested-metrics-row">
                    <div class="glass-bar-track acct-nested-bar">
                      <div class="glass-bar-fill" style="width:${Math.max(item.fiveHourPercent, 4)}%;background:${fhBarColor}"></div>
                    </div>
                    <span class="acct-nested-meta">${metaParts.join(" · ")}</span>
                  </div>
                `;

              return `
                <div class="account-nested-row ${item.isActive ? "is-active" : ""}">
                  ${renderAccountAvatarBadge(item, 23)}
                  <div class="acct-usage-details">
                    <div class="acct-usage-top">
                      <div class="acct-usage-title-wrap">
                        <span class="acct-usage-title ${item.isActive ? "active" : ""}" title="${escapeHtml(item.email)}">${escapeHtml(item.label)}</span>
                        ${item.isRecommended ? `<span class="acct-best-pill" title="Most worthwhile account right now">★ Best</span>` : ""}
                        ${renderPlanPill(item.plan)}
                        <span class="acct-status-pill ${statusClass}">${statusTitle}</span>
                      </div>
                      ${rightTopHtml}
                    </div>
                    ${bottomHtml}
                  </div>
                </div>
              `;
            })
            .join("")}
        </div>
      </div>
    `
    : "";

  return `
    <div class="bento-card aggregate-card">
      <button id="aggregate-accounts-toggle" class="aggregate-toggle" type="button" aria-expanded="${isExpanded ? "true" : "false"}">
        <div class="bento-hero">
          ${renderCircularGauge(aggregate.fiveHourAverageFraction, 46, 4.5, true)}
          <div class="hero-details">
            <div class="hero-top-row">
              <div class="hero-title-wrap">
                <span class="aggregate-icon-badge" title="All Saved Accounts">
                  <svg viewBox="0 0 24 24" width="11" height="11" fill="currentColor" aria-hidden="true">
                    <path d="M9 11a4 4 0 1 0-4-4 4 4 0 0 0 4 4Zm8 1a3 3 0 1 0-3-3 3 3 0 0 0 3 3Zm-8 2c-3.33 0-6 1.67-6 3.75V20h12v-2.25C15 15.67 12.33 14 9 14Zm8 .5c-.53 0-1.03.06-1.5.17 1.24.9 2 2.13 2 3.58V20H22v-1.75c0-1.93-2.24-3.75-5-3.75Z"/>
                  </svg>
                </span>
                <span class="hero-title">All Accounts</span>
                <span class="aggregate-count-pill">${aggregate.totalAccounts}</span>
              </div>
              <span class="hero-meta" style="color:${fhColor};font-weight:600">5h: ${escapeHtml(aggregate.formattedFiveHourPool)}</span>
            </div>
            <div>
              <div class="weekly-row">
                <span class="weekly-label">Weekly pool</span>
                <span class="weekly-val">${aggregate.weeklyAveragePercent}% · ${escapeHtml(aggregate.formattedWeeklyPool)}</span>
              </div>
              <div class="glass-bar-track">
                <div class="glass-bar-fill" style="width:${Math.max(aggregate.weeklyAveragePercent, 4)}%;background:${wkColor}"></div>
              </div>
            </div>
          </div>
        </div>
        <div class="aggregate-status-row">
          <div class="aggregate-chips">${chipsHtml}</div>
          <span class="aggregate-chevron">${isExpanded ? "▴" : "▾"}</span>
        </div>
      </button>
      ${nestedChildrenHtml}
    </div>
  `;
}

function bindAggregateCardEvents() {
  const toggleBtn = document.getElementById("aggregate-accounts-toggle");
  if (toggleBtn) {
    toggleBtn.addEventListener("click", (e) => {
      e.stopPropagation();
      isAccountPoolExpanded = !isAccountPoolExpanded;
      if (latestRenderState) {
        renderWidget(
          latestRenderState.quotaData,
          latestRenderState.compact,
          latestRenderState.hiddenGroupIds || [],
          latestRenderState.enabledProviders || ["antigravity"],
          latestRenderState.activeProviderFilter || "all"
        );
      }
    });
  }
  bentoContainer.querySelectorAll("[data-pool-switch]").forEach((btn) => {
    btn.addEventListener("click", (e) => {
      e.stopPropagation();
      const targetId = btn.getAttribute("data-pool-switch");
      if (targetId && window.antigravityWidget.switchAccount) {
        window.antigravityWidget.switchAccount(targetId);
      }
    });
  });
}

function renderDualWindowBentoCard(group, showProviderBadge = false) {
  if (!group || !group.buckets || group.buckets.length === 0) return "";
  const primary =
    group.buckets.find((b) => (b.window || "").toLowerCase() === "5h") ||
    group.buckets.find((b) => (b.window || "").toLowerCase() === "daily") ||
    group.buckets[0];
  const secondary =
    group.buckets.find(
      (b) => b.id !== primary.id && (b.window || "").toLowerCase() === "weekly"
    ) || group.buckets.find((b) => b.id !== primary.id);

  const primaryColor = semanticColor(primary.remainingFraction);
  const primaryPrefix = shortWindowPrefix(primary);
  const primaryMeta =
    primary.remainingPercentage < 100
      ? `${primaryPrefix ? `${primaryPrefix}: ` : ""}${primary.remainingPercentage}% · ${primary.resetDuration || "soon"}`
      : `${primaryPrefix ? `${primaryPrefix}: ` : ""}100% left`;

  const secondaryLabel = secondary?.windowLabel || "Weekly limit";

  return `
    <div class="bento-card bento-hero">
      ${renderCircularGauge(primary.remainingFraction, 46, 4.5, true)}
      <div class="hero-details">
        <div class="hero-top-row">
          <div class="hero-title-wrap">
            ${renderProviderBadge(group.providerId, showProviderBadge)}
            <span class="hero-title" title="${group.displayName}">${group.displayName}</span>
          </div>
          <span class="hero-meta" style="color:${primaryColor};font-weight:600">${primaryMeta}</span>
        </div>
        ${
          secondary
            ? `
          <div>
            <div class="weekly-row">
              <span class="weekly-label">${secondaryLabel}</span>
              <span class="weekly-val">${
                secondary.remainingPercentage < 100
                  ? `${secondary.remainingPercentage}% left · ${secondary.resetDuration || ""}`
                  : "100% left"
              }</span>
            </div>
            <div class="glass-bar-track">
              <div class="glass-bar-fill" style="width:${Math.max(
                secondary.remainingPercentage,
                4
              )}%;background:${semanticColor(secondary.remainingFraction)}"></div>
            </div>
          </div>
        `
            : ""
        }
      </div>
    </div>
  `;
}

function renderSingleWindowBentoCard(group, showProviderBadge = false) {
  if (!group || !group.buckets || group.buckets.length === 0) return "";
  const b = group.buckets[0];
  const color = semanticColor(b.remainingFraction);
  const winLabel = b.windowLabel || "Weekly limit";
  const sub =
    b.remainingPercentage < 100 && b.resetDuration
      ? `${winLabel} · Resets in ${b.resetDuration}`
      : `${winLabel} · Full`;

  return `
    <div class="bento-card bento-hero">
      ${renderCircularGauge(b.remainingFraction, 42, 4.2, true)}
      <div class="hero-details">
        <div class="hero-top-row">
          <div class="hero-title-wrap">
            ${renderProviderBadge(group.providerId, showProviderBadge)}
            <span class="hero-title" title="${group.displayName}">${group.displayName}</span>
          </div>
          <span class="tile-pct" style="color:${color}">${b.remainingPercentage}% left</span>
        </div>
        <div class="glass-bar-track">
          <div class="glass-bar-fill" style="width:${Math.max(
            b.remainingPercentage,
            4
          )}%;background:${color}"></div>
        </div>
        <div class="tile-sub" style="margin-top:2px">${sub}</div>
      </div>
    </div>
  `;
}

function renderProviderStatusCard(statusObj) {
  const accent = statusObj.accentColor || "#FAB838";
  const isWarn = statusObj.status === "auth_required" || statusObj.status === "rate_limited";
  const dotColor = isWarn ? "#FAB838" : "rgba(255,255,255,0.35)";
  const configBtn =
    statusObj.status === "auth_required"
      ? `<button class="glass-pill-btn provider-config-btn" data-open-providers="1">Configure</button>`
      : "";
  return `
    <div class="bento-card provider-status-card">
      <div class="provider-status-left">
        <span class="provider-dot" style="background:${dotColor}"></span>
        <span class="provider-icon-badge" title="${statusObj.name}" style="color:${accent};border-color:${accent}44;background:${accent}1a">${renderProviderIconSvg(statusObj.id, 11)}</span>
        <span class="provider-status-msg">${statusObj.message || `${statusObj.name} disconnected`}</span>
      </div>
      ${configBtn}
    </div>
  `;
}

function renderUpdateBanner(update) {
  if (!updateBanner) return;
  if (
    !update ||
    update.dismissed ||
    (update.status !== "available" &&
      update.status !== "downloading" &&
      update.status !== "installing" &&
      update.status !== "error")
  ) {
    updateBanner.classList.add("hidden");
    updateBanner.innerHTML = "";
    return;
  }

  updateBanner.classList.remove("hidden");

  if (update.status === "available") {
    updateBanner.innerHTML = `
      <div class="update-info">
        <span class="update-text">Update v${update.latestVersion} available</span>
      </div>
      <div class="update-actions">
        <button id="banner-update-btn" class="update-action-btn">Update</button>
        <button id="banner-dismiss-btn" class="update-dismiss-btn" title="Dismiss">✕</button>
      </div>
    `;
    const btn = document.getElementById("banner-update-btn");
    if (btn) {
      btn.addEventListener("click", (e) => {
        e.stopPropagation();
        window.antigravityWidget.startUpdate();
      });
    }
    const dismissBtn = document.getElementById("banner-dismiss-btn");
    if (dismissBtn) {
      dismissBtn.addEventListener("click", (e) => {
        e.stopPropagation();
        window.antigravityWidget.dismissUpdate();
      });
    }
  } else if (update.status === "downloading") {
    const pct = Math.min(Math.max(update.progress || 0, 0), 100);
    updateBanner.innerHTML = `
      <div class="update-info">
        <span class="update-text">Downloading v${update.latestVersion || ""}... ${pct}%</span>
        <div class="update-progress-track">
          <div class="update-progress-fill" style="width:${pct}%"></div>
        </div>
      </div>
    `;
  } else if (update.status === "installing") {
    updateBanner.innerHTML = `
      <div class="update-info">
        <span class="update-text">Installing update & restarting...</span>
        <div class="update-progress-track">
          <div class="update-progress-fill" style="width:100%"></div>
        </div>
      </div>
    `;
  } else if (update.status === "error") {
    updateBanner.innerHTML = `
      <div class="update-info">
        <span class="update-text">Update error — try again</span>
      </div>
      <div class="update-actions">
        <button id="banner-retry-btn" class="update-action-btn">Retry</button>
        <button id="banner-dismiss-btn" class="update-dismiss-btn" title="Dismiss">✕</button>
      </div>
    `;
    const retryBtn = document.getElementById("banner-retry-btn");
    if (retryBtn) {
      retryBtn.addEventListener("click", (e) => {
        e.stopPropagation();
        window.antigravityWidget.checkUpdate();
      });
    }
    const dismissBtn = document.getElementById("banner-dismiss-btn");
    if (dismissBtn) {
      dismissBtn.addEventListener("click", (e) => {
        e.stopPropagation();
        window.antigravityWidget.dismissUpdate();
      });
    }
  }
}

function syncBentoHeightIfNeeded(isCompact) {
  if (isCompact) return;
  requestAnimationFrame(() => {
    const rectHeight = Math.ceil(widgetCard.getBoundingClientRect().height);
    if (rectHeight > 60 && window.antigravityWidget.syncHeight) {
      window.antigravityWidget.syncHeight(rectHeight);
    }
  });
}

function bindCompactButtons() {
  const pillUpdateBtn = document.getElementById("pill-update-btn");
  if (pillUpdateBtn) {
    pillUpdateBtn.addEventListener("click", (e) => {
      e.stopPropagation();
      window.antigravityWidget.startUpdate();
    });
  }
  const expandBtn = document.getElementById("expand-pill-btn");
  if (expandBtn) {
    expandBtn.addEventListener("click", (e) => {
      e.stopPropagation();
      window.antigravityWidget.toggleCompact();
    });
  }
  const pillMenuBtn = document.getElementById("pill-menu-btn");
  if (pillMenuBtn) {
    pillMenuBtn.addEventListener("click", (e) => {
      e.stopPropagation();
      window.antigravityWidget.showMenu();
    });
  }
  const showAllBtn = document.getElementById("show-all-btn");
  if (showAllBtn) {
    showAllBtn.addEventListener("click", (e) => {
      e.stopPropagation();
      window.antigravityWidget.showAllGroups();
    });
  }
}

function renderWidget(
  quotaData,
  isCompact,
  hiddenGroupIds = [],
  enabledProviders = ["antigravity"],
  activeProviderFilter = "all"
) {
  widgetCard.classList.toggle("compact-mode", Boolean(isCompact));

  const providerStatuses = quotaData?.providerStatuses || {};
  renderProviderTabs(enabledProviders, activeProviderFilter, providerStatuses, isCompact);

  const multiProvider = Array.isArray(enabledProviders) && enabledProviders.length > 1;
  const showProviderBadges = multiProvider && activeProviderFilter === "all";

  const enabledSet = new Set(enabledProviders);
  const allEnabledGroups = (quotaData?.groups || []).filter((g) =>
    enabledSet.has(g.providerId || "antigravity")
  );
  const filteredByProviderGroups = allEnabledGroups.filter(
    (g) => activeProviderFilter === "all" || (g.providerId || "antigravity") === activeProviderFilter
  );

  const hiddenSet = new Set(Array.isArray(hiddenGroupIds) ? hiddenGroupIds : []);
  const visibleGroups = filteredByProviderGroups.filter((g) => !hiddenSet.has(g.id));

  const ringItems = (quotaData?.ringItems || []).filter((item) => {
    const pid = item.providerId || "antigravity";
    if (!enabledSet.has(pid)) return false;
    if (activeProviderFilter !== "all" && pid !== activeProviderFilter) return false;
    return !item.groupId || !hiddenSet.has(item.groupId);
  });

  // Collect status cards for enabled providers that have no live cards shown
  const statusCards = enabledProviders
    .filter((pid) => activeProviderFilter === "all" || pid === activeProviderFilter)
    .map((pid) => providerStatuses[pid])
    .filter((st) => {
      if (!st) return false;
      if (st.status === "connected") return false;
      const hasCards = visibleGroups.some((g) => (g.providerId || "antigravity") === st.id);
      if (hasCards && st.status !== "rate_limited") return false;
      return st.status === "auth_required" || st.status === "rate_limited" || activeProviderFilter === st.id;
    });

  const showAggregate =
    !isCompact &&
    Boolean(latestAccountSwitcher?.enabled) &&
    Boolean(latestAccountSwitcher?.aggregateUsage) &&
    enabledSet.has("antigravity") &&
    (activeProviderFilter === "all" || activeProviderFilter === "antigravity");
  const aggregateCardHtml = showAggregate
    ? renderAggregateAccountsCard(
        latestAccountSwitcher.aggregateUsage,
        isAccountPoolExpanded,
        Boolean(latestAccountSwitcher.isSwitching)
      )
    : "";

  if (allEnabledGroups.length === 0 && statusCards.length === 0) {
    if (isCompact) {
      bentoContainer.innerHTML = `
        <div class="pill-row">
          <span class="empty-pill-text">Waiting for live quota...</span>
          <div class="pill-actions">
            <button id="expand-pill-btn" class="glass-icon-btn" title="Expand Bento View">⤢</button>
            <button id="pill-menu-btn" class="glass-icon-btn" title="Settings & Controls">⚙</button>
          </div>
        </div>
      `;
      bindCompactButtons();
      return;
    }
    bentoContainer.innerHTML = `
      ${aggregateCardHtml}
      <div class="bento-card empty-card">
        <span>Waiting for live quota...</span>
      </div>
    `;
    bindAggregateCardEvents();
    syncBentoHeightIfNeeded(isCompact);
    return;
  }

  if (filteredByProviderGroups.length > 0 && visibleGroups.length === 0) {
    if (isCompact) {
      bentoContainer.innerHTML = `
        <div class="pill-row">
          <span class="empty-pill-text">All models hidden</span>
          <div class="pill-actions">
            <button id="show-all-btn" class="glass-pill-btn">Show All</button>
            <button id="expand-pill-btn" class="glass-icon-btn" title="Expand Bento View">⤢</button>
            <button id="pill-menu-btn" class="glass-icon-btn" title="Settings & Controls">⚙</button>
          </div>
        </div>
      `;
      bindCompactButtons();
      return;
    }
    bentoContainer.innerHTML = `
      ${aggregateCardHtml}
      <div class="bento-card empty-card">
        <span>All models are hidden</span>
        <button id="show-all-btn" class="glass-pill-btn">Show All</button>
      </div>
    `;
    bindAggregateCardEvents();
    const showAllBtn = document.getElementById("show-all-btn");
    if (showAllBtn) {
      showAllBtn.addEventListener("click", (e) => {
        e.stopPropagation();
        window.antigravityWidget.showAllGroups();
      });
    }
    syncBentoHeightIfNeeded(isCompact);
    return;
  }

  if (isCompact) {
    if (ringItems.length === 0 && statusCards.length > 0) {
      bentoContainer.innerHTML = `
        <div class="pill-row">
          <span class="empty-pill-text">${statusCards[0].shortName}: ${statusCards[0].message || "Login needed"}</span>
          <div class="pill-actions">
            <button id="expand-pill-btn" class="glass-icon-btn" title="Expand Bento View">⤢</button>
            <button id="pill-menu-btn" class="glass-icon-btn" title="Settings & Controls">⚙</button>
          </div>
        </div>
      `;
      bindCompactButtons();
      return;
    }

    bentoContainer.innerHTML = `
      <div class="pill-row">
        ${ringItems
          .slice(0, 6)
          .map((item) => {
            const shortName = formatShortPillName(item.title);
            const pid = item.providerId || "antigravity";
            const accent = latestProviderMeta[pid]?.accentColor || "#3DDB94";
            return `
              <div class="pill-item" title="${item.title}: ${item.remainingPercentage}% (${item.subtitle || ""})">
                ${renderCircularGauge(item.remainingFraction, 24, 2.8, false)}
                <div class="pill-text">
                  <div class="pill-pct">${item.remainingPercentage}%</div>
                  <div class="pill-name">${
                    multiProvider
                      ? `<span class="pill-provider-dot" style="background:${accent}"></span>`
                      : ""
                  }${shortName}</div>
                </div>
              </div>
            `;
          })
          .join("")}
        <div class="pill-actions">
          ${
            latestUpdateState &&
            latestUpdateState.status === "available" &&
            !latestUpdateState.dismissed
              ? `<button id="pill-update-btn" class="glass-icon-btn update-pill-btn" title="Install Update v${latestUpdateState.latestVersion}">↑</button>`
              : ""
          }
          <button id="expand-pill-btn" class="glass-icon-btn" title="Expand Bento View">⤢</button>
          <button id="pill-menu-btn" class="glass-icon-btn" title="Settings & Controls">⚙</button>
        </div>
      </div>
    `;
    bindCompactButtons();
    return;
  }

  const groupCardsHtml = visibleGroups
    .map((group) =>
      Array.isArray(group.buckets) && group.buckets.length >= 2
        ? renderDualWindowBentoCard(group, showProviderBadges)
        : renderSingleWindowBentoCard(group, showProviderBadges)
    )
    .join("");
  const statusCardsHtml = statusCards.map(renderProviderStatusCard).join("");

  bentoContainer.innerHTML = `${aggregateCardHtml}${groupCardsHtml}${statusCardsHtml}`;
  bindAggregateCardEvents();
  bentoContainer.querySelectorAll("[data-open-providers]").forEach((btn) => {
    btn.addEventListener("click", (e) => {
      e.stopPropagation();
      if (window.antigravityWidget.openSettings) {
        window.antigravityWidget.openSettings("providers");
      }
    });
  });
  syncBentoHeightIfNeeded(isCompact);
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
    <div class="bento-card analytics-card">
      <div class="analytics-section">
        <div class="analytics-head">
          <span>🔥 Burn Rate &amp; Runway</span>
          <span class="analytics-meta">Live</span>
        </div>
        ${burnHtml}
      </div>
      <div class="analytics-divider"></div>
      <div class="analytics-section">
        <div class="analytics-head">
          <span>📊 7-Day Tokens</span>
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

window.antigravityWidget.onStateUpdate((state) => {
  latestRenderState = state;
  latestAccountSwitcher = state.accountSwitcher || null;
  currentResolvedTheme = state.resolvedTheme || "obsidian";
  widgetCard.setAttribute("data-theme", currentResolvedTheme);
  const isFloating = state.mode === "floating";
  modeBadge.textContent = isFloating ? "Float" : "Desktop";
  modeBtnText.textContent = isFloating ? "Pin Desktop" : "Float Top";
  widgetCard.classList.toggle("locked", Boolean(state.locked));
  latestUpdateState = state.update || null;
  if (state.providerMeta) {
    latestProviderMeta = state.providerMeta;
  }
  renderAccountHeaderAndBanner(latestAccountSwitcher, Boolean(state.compact));
  renderUpdateBanner(latestUpdateState);
  renderWidget(
    state.quotaData,
    state.compact,
    state.hiddenGroupIds || [],
    state.enabledProviders || ["antigravity"],
    state.activeProviderFilter || "all"
  );
  const hiddenSet = new Set(state.hiddenGroupIds || []);
  const enabledSet = new Set(state.enabledProviders || ["antigravity"]);
  const filter = state.activeProviderFilter || "all";
  const visibleGroupIds = new Set(
    (state.quotaData?.groups || [])
      .filter((g) => {
        const pid = g.providerId || "antigravity";
        return enabledSet.has(pid) && !hiddenSet.has(g.id) && (filter === "all" || pid === filter);
      })
      .map((g) => g.id)
  );
  renderAnalyticsDrawer(
    state.analytics || null,
    Boolean(state.analyticsDrawerOpen),
    Boolean(state.compact),
    visibleGroupIds
  );
  syncBentoHeightIfNeeded(Boolean(state.compact));
});

modeBtn.addEventListener("click", (e) => {
  e.stopPropagation();
  window.antigravityWidget.toggleMode();
});

if (analyticsBtn) {
  analyticsBtn.addEventListener("click", (e) => {
    e.stopPropagation();
    window.antigravityWidget.toggleAnalytics();
  });
}

layoutBtn.addEventListener("click", (e) => {
  e.stopPropagation();
  window.antigravityWidget.toggleCompact();
});

refreshBtn.addEventListener("click", (e) => {
  e.stopPropagation();
  window.antigravityWidget.refresh();
});

if (menuBtn) {
  menuBtn.addEventListener("click", (e) => {
    e.stopPropagation();
    if (window.antigravityWidget.openSettings) {
      window.antigravityWidget.openSettings("general");
    } else {
      window.antigravityWidget.showMenu();
    }
  });
}

if (quitBtn) {
  quitBtn.addEventListener("click", (e) => {
    e.stopPropagation();
    window.antigravityWidget.quit();
  });
}

// Right-click anywhere on the widget opens the full OrbitHUD control menu (Windows / Linux / macOS)
window.addEventListener("contextmenu", (e) => {
  e.preventDefault();
  window.antigravityWidget.showMenu();
});

function escapeHtml(str) {
  return String(str ?? "")
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
    .replace(/'/g, "&#39;");
}

function renderAccountHeaderAndBanner(acctState, isCompact) {
  if (accountBadgeBtn) {
    if (
      !isCompact &&
      acctState &&
      acctState.enabled &&
      acctState.accountCount > 1 &&
      acctState.activeAccount
    ) {
      const act = acctState.activeAccount;
      const accent = resolveAccountAccentHex(act.iconColor, act.status, true);
      const miniIcon = act.iconName
        ? renderAccountPresetIconSvg(act.iconName, 10)
        : `<span class="account-badge-dot" style="background:${accent}"></span>`;
      accountBadgeBtn.innerHTML = `<span class="account-badge-icon" style="color:${accent}">${miniIcon}</span><span class="account-badge-text">${escapeHtml(act.label || act.email)}</span>`;
      accountBadgeBtn.title = `Active Antigravity account: ${act.email} · Click to manage`;
      accountBadgeBtn.classList.remove("hidden");
    } else {
      accountBadgeBtn.classList.add("hidden");
    }
  }

  if (smartSwitchBanner) {
    if (!isCompact && acctState && acctState.enabled && acctState.pendingRestartAction) {
      const pending = acctState.pendingRestartAction;
      const isRestarting = Boolean(acctState.isRestarting);
      const title =
        pending.type === "switch"
          ? `Restart to activate ${pending.label}`
          : "Restart for new Google sign-in";
      const sub =
        pending.type === "switch"
          ? "Antigravity cached the previous session in memory"
          : "Local session cleared safely (saved tokens preserved)";

      smartSwitchBanner.classList.remove("hidden");
      smartSwitchBanner.classList.add("restart-mode");
      smartSwitchBanner.innerHTML = `
        <div class="smart-switch-info">
          <span class="smart-switch-title">${escapeHtml(title)}</span>
          <span class="smart-switch-sub">${escapeHtml(sub)}</span>
        </div>
        <div class="smart-switch-actions">
          <button id="btn-restart-agy-go" class="smart-switch-btn restart-btn" ${isRestarting ? "disabled" : ""}>${isRestarting ? "Restarting..." : "↻ Restart"}</button>
        </div>
      `;
      document.getElementById("btn-restart-agy-go")?.addEventListener("click", (e) => {
        e.stopPropagation();
        window.antigravityWidget.restartAntigravity?.();
      });
    } else if (!isCompact && acctState && acctState.enabled && acctState.suggestedTarget) {
      const t = acctState.suggestedTarget;
      const pct = t.effectiveFiveHourPercent ?? 100;
      smartSwitchBanner.classList.remove("hidden", "restart-mode");
      smartSwitchBanner.innerHTML = `
        <div class="smart-switch-info">
          <span class="smart-switch-title">5h quota low</span>
          <span class="smart-switch-sub">Switch to ${escapeHtml(t.label)} (${pct}% 5h)</span>
        </div>
        <div class="smart-switch-actions">
          <button id="btn-smart-switch-go" class="smart-switch-btn" ${acctState.isSwitching ? "disabled" : ""}>${acctState.isSwitching ? "Switching..." : "Switch"}</button>
          <button id="btn-smart-switch-dismiss" class="smart-switch-dismiss" title="Dismiss">✕</button>
        </div>
      `;
      document.getElementById("btn-smart-switch-go")?.addEventListener("click", (e) => {
        e.stopPropagation();
        window.antigravityWidget.switchAccount(t.id);
      });
      document.getElementById("btn-smart-switch-dismiss")?.addEventListener("click", (e) => {
        e.stopPropagation();
        window.antigravityWidget.dismissSwitchSuggestion();
      });
    } else {
      smartSwitchBanner.classList.add("hidden");
      smartSwitchBanner.classList.remove("restart-mode");
      smartSwitchBanner.innerHTML = "";
    }
  }
}

if (accountBadgeBtn) {
  accountBadgeBtn.addEventListener("click", (e) => {
    e.stopPropagation();
    window.antigravityWidget.openSettings?.("accounts");
  });
}
