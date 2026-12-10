"use strict";

const { PROVIDER_META } = require("./providers/types");

const AUTO_LOWEST_SELECTION = "auto_lowest";
const LOWEST_PER_PROVIDER_SELECTION = "per_provider";
const DEFAULT_PRIMARY_SELECTION = LOWEST_PER_PROVIDER_SELECTION;
const PRIMARY_SELECTION_VERSION = 2;
const PINNED_PREFIX = "pinned:";

// A bucket at or below this is "used up": it carries no actionable information,
// so automatic picks skip it in favour of the lowest limit that still has room.
const EXHAUSTED_THRESHOLD = 0.005;

// Which window the automatic tray modes look at.
const MENU_BAR_WINDOWS = ["lowest", "5h", "weekly"];
const DEFAULT_MENU_BAR_WINDOW = "lowest";

const REFRESH_INTERVAL_PRESETS = [
  { seconds: 15, label: "15s" },
  { seconds: 30, label: "30s" },
  { seconds: 60, label: "60s" },
  { seconds: 120, label: "2m" },
  { seconds: 300, label: "5m" },
];

const DEFAULT_REFRESH_INTERVAL_SECONDS = 30;

function sanitizeRefreshIntervalSeconds(seconds) {
  const num = Number(seconds);
  if (REFRESH_INTERVAL_PRESETS.some((p) => p.seconds === num)) {
    return num;
  }
  return DEFAULT_REFRESH_INTERVAL_SECONDS;
}

function makeBucketKey(groupId, bucketId) {
  return `${groupId}::${bucketId}`;
}

function shortWindowTag(window) {
  const lower = String(window || "").toLowerCase();
  if (lower === "5h" || lower === "5hr" || lower === "five_hour") return "5h";
  if (lower === "daily" || lower === "1d") return "1d";
  if (lower === "weekly" || lower === "7d") return "Wk";
  if (lower === "monthly" || lower === "30d") return "Mo";
  return window ? String(window) : "";
}

function windowPriorityRank(window) {
  const lower = String(window || "").toLowerCase();
  if (lower === "5h" || lower === "5hr" || lower === "five_hour") return 0;
  if (lower === "daily" || lower === "1d") return 1;
  if (lower === "weekly" || lower === "7d") return 2;
  if (lower === "monthly" || lower === "30d") return 3;
  return 4;
}

function sanitizePrimaryQuotaSelection(raw) {
  if (typeof raw !== "string") return DEFAULT_PRIMARY_SELECTION;
  const trimmed = raw.trim();
  if (trimmed.startsWith(PINNED_PREFIX) && trimmed.length > PINNED_PREFIX.length) {
    return trimmed;
  }
  if (trimmed === AUTO_LOWEST_SELECTION) return AUTO_LOWEST_SELECTION;
  return DEFAULT_PRIMARY_SELECTION;
}

/**
 * v1 only knew single-number modes (auto lowest or one pin). The per-provider
 * strip supersedes both, so every v1 value starts on it; a pin can be re-chosen.
 */
function migratePrimaryQuotaSelection(raw, version) {
  if (Number(version) >= PRIMARY_SELECTION_VERSION) return sanitizePrimaryQuotaSelection(raw);
  return LOWEST_PER_PROVIDER_SELECTION;
}

function sanitizeMenuBarWindow(raw) {
  return MENU_BAR_WINDOWS.includes(raw) ? raw : DEFAULT_MENU_BAR_WINDOW;
}

function windowMatches(menuBarWindow, bucketWindow) {
  if (menuBarWindow === "5h") return windowPriorityRank(bucketWindow) === 0;
  if (menuBarWindow === "weekly") return windowPriorityRank(bucketWindow) === 2;
  return true;
}

/**
 * Keeps only buckets of the chosen window. A set of groups without any bucket of
 * that window (e.g. credit-based providers) is returned unchanged so it never vanishes.
 */
function restrictToWindow(groups, menuBarWindow) {
  const win = sanitizeMenuBarWindow(menuBarWindow);
  if (win === "lowest") return groups || [];
  const filtered = (groups || [])
    .map((g) => ({ ...g, buckets: (g.buckets || []).filter((b) => windowMatches(win, b.window)) }))
    .filter((g) => g.buckets.length > 0);
  return filtered.length > 0 ? filtered : groups || [];
}

function bucketFraction(bucket) {
  if (typeof bucket.remainingFraction === "number") return bucket.remainingFraction;
  return (bucket.remainingPercentage ?? 100) / 100;
}

function resetTimeMs(bucket) {
  const raw = bucket?.resetTime;
  if (raw == null || raw === "") return null;
  const ms = typeof raw === "number" ? raw : Date.parse(raw);
  return Number.isFinite(ms) ? ms : null;
}

function isUsable(bucket) {
  return bucketFraction(bucket) > EXHAUSTED_THRESHOLD;
}

/**
 * Lowest bucket that still has room. When every bucket is used up, the used-up
 * one that comes back soonest is returned with isExhausted = true.
 */
function lowestUsable(groups = []) {
  let best = null;
  let soonestExhausted = null;
  for (const group of groups || []) {
    for (const bucket of group.buckets || []) {
      const frac = bucketFraction(bucket);
      if (frac > EXHAUSTED_THRESHOLD) {
        if (!best) {
          best = { group, bucket, frac };
          continue;
        }
        const diff = frac - best.frac;
        if (
          diff < -0.0001 ||
          (Math.abs(diff) <= 0.0001 &&
            windowPriorityRank(bucket.window) < windowPriorityRank(best.bucket.window))
        ) {
          best = { group, bucket, frac };
        }
      } else {
        const a = resetTimeMs(bucket) ?? Infinity;
        const b = soonestExhausted ? resetTimeMs(soonestExhausted.bucket) ?? Infinity : Infinity;
        if (!soonestExhausted || a < b) soonestExhausted = { group, bucket };
      }
    }
  }
  if (best) return { group: best.group, bucket: best.bucket, isExhausted: false };
  if (soonestExhausted) {
    return { group: soonestExhausted.group, bucket: soonestExhausted.bucket, isExhausted: true };
  }
  return null;
}

function listPrimaryQuotaOptions(groups = [], enabledProviders = ["antigravity"]) {
  const enabledSet = new Set(enabledProviders);
  const multiProvider = enabledSet.size > 1;
  const options = [];

  for (const group of groups || []) {
    const pid = group.providerId || "antigravity";
    if (!enabledSet.has(pid)) continue;
    const shortBadge = PROVIDER_META[pid]?.shortName || pid.slice(0, 3).toUpperCase();
    const prefix = multiProvider ? `[${shortBadge}] ` : "";
    const sortedBuckets = [...(group.buckets || [])].sort(
      (a, b) => windowPriorityRank(a.window) - windowPriorityRank(b.window)
    );
    for (const bucket of sortedBuckets) {
      const bucketKey = makeBucketKey(group.id, bucket.id);
      const tag = shortWindowTag(bucket.window);
      const windowSuffix = tag || bucket.windowLabel || bucket.displayName || "Limit";
      options.push({
        id: `${PINNED_PREFIX}${bucketKey}`,
        bucketKey,
        label: `${prefix}${group.displayName} — ${windowSuffix}`,
        shortTitle: tag ? `${group.displayName} ${tag}` : group.displayName,
        providerId: pid,
      });
    }
  }
  return options;
}

function resolvePrimaryQuota(
  groups = [],
  selection = AUTO_LOWEST_SELECTION,
  enabledProviders = ["antigravity"],
  hiddenGroupIds = []
) {
  const enabledSet = new Set(enabledProviders || ["antigravity"]);
  const hiddenSet = new Set(hiddenGroupIds || []);
  const cleanSelection = sanitizePrimaryQuotaSelection(selection);

  const enabledGroups = (groups || []).filter((g) =>
    enabledSet.has(g.providerId || "antigravity")
  );
  const visibleGroups = enabledGroups.filter((g) => !hiddenSet.has(g.id));

  const buildResolved = buildResolvedQuota;

  if (cleanSelection.startsWith(PINNED_PREFIX)) {
    const targetKey = cleanSelection.slice(PINNED_PREFIX.length);
    for (const pool of [visibleGroups, enabledGroups]) {
      for (const group of pool) {
        const match = (group.buckets || []).find(
          (b) => makeBucketKey(group.id, b.id) === targetKey
        );
        if (match) {
          return buildResolved(group, match, true, false, !isUsable(match));
        }
      }
    }
  }

  const candidatePool = visibleGroups.length > 0 ? visibleGroups : enabledGroups;
  const winner = lowestUsable(candidatePool);
  if (!winner) return null;
  const isFallback = cleanSelection.startsWith(PINNED_PREFIX);
  return buildResolved(winner.group, winner.bucket, false, isFallback, winner.isExhausted);
}

function buildResolvedQuota(group, bucket, isPinned, isFallback, isExhausted = false) {
    const tag = shortWindowTag(bucket.window);
    const shortTitle = tag ? `${group.displayName} ${tag}` : group.displayName;
    const winLabel = bucket.windowLabel || bucket.displayName || "Limit";
    const percentage =
      typeof bucket.remainingPercentage === "number"
        ? bucket.remainingPercentage
        : Math.round((bucket.remainingFraction ?? 1) * 100);
    return {
      percentage,
      remainingFraction:
        typeof bucket.remainingFraction === "number"
          ? bucket.remainingFraction
          : percentage / 100,
      shortTitle,
      fullLabel: `${group.displayName} (${winLabel})`,
      providerId: group.providerId || "antigravity",
      bucketKey: makeBucketKey(group.id, bucket.id),
      isPinned,
      isFallback,
      isExhausted: Boolean(isExhausted),
      resetTime: bucket.resetTime ?? null,
      resetDuration: bucket.resetDuration || null,
      groupId: group.id,
      window: bucket.window || "",
    };
}

/**
 * One item per enabled provider that has visible data, in the user's provider
 * order: the lowest usable bucket of that provider within the chosen window.
 * A provider whose groups are all hidden is deliberately left out.
 */
function resolvePerProvider(
  groups = [],
  enabledProviders = ["antigravity"],
  providerOrder = [],
  hiddenGroupIds = [],
  menuBarWindow = DEFAULT_MENU_BAR_WINDOW
) {
  const enabledSet = new Set(enabledProviders || []);
  const hiddenSet = new Set(hiddenGroupIds || []);
  const order = [
    ...(providerOrder || []).filter((p) => enabledSet.has(p)),
    ...[...enabledSet].filter((p) => !(providerOrder || []).includes(p)).sort(),
  ];
  const visible = (groups || []).filter((g) => !hiddenSet.has(g.id));
  const out = [];
  for (const pid of order) {
    const pool = restrictToWindow(
      visible.filter((g) => (g.providerId || "antigravity") === pid),
      menuBarWindow
    );
    const winner = lowestUsable(pool);
    if (!winner) continue;
    out.push(buildResolvedQuota(winner.group, winner.bucket, false, false, winner.isExhausted));
  }
  return out;
}

/** Everything the tray shows, for the current selection mode. */
function resolveTrayQuotas({
  groups = [],
  selection = DEFAULT_PRIMARY_SELECTION,
  enabledProviders = ["antigravity"],
  providerOrder = [],
  hiddenGroupIds = [],
  menuBarWindow = DEFAULT_MENU_BAR_WINDOW,
} = {}) {
  const clean = sanitizePrimaryQuotaSelection(selection);
  if (clean === LOWEST_PER_PROVIDER_SELECTION) {
    return resolvePerProvider(groups, enabledProviders, providerOrder, hiddenGroupIds, menuBarWindow);
  }
  let pool = groups || [];
  if (clean === AUTO_LOWEST_SELECTION && sanitizeMenuBarWindow(menuBarWindow) !== "lowest") {
    // Restrict per provider so one without that window still competes with all of its buckets.
    const byProvider = new Map();
    for (const g of pool) {
      const pid = g.providerId || "antigravity";
      if (!byProvider.has(pid)) byProvider.set(pid, []);
      byProvider.get(pid).push(g);
    }
    pool = [...byProvider.values()].flatMap((gs) => restrictToWindow(gs, menuBarWindow));
  }
  const one = resolvePrimaryQuota(pool, clean, enabledProviders, hiddenGroupIds);
  return one ? [one] : [];
}

module.exports = {
  AUTO_LOWEST_SELECTION,
  LOWEST_PER_PROVIDER_SELECTION,
  DEFAULT_PRIMARY_SELECTION,
  PRIMARY_SELECTION_VERSION,
  EXHAUSTED_THRESHOLD,
  MENU_BAR_WINDOWS,
  DEFAULT_MENU_BAR_WINDOW,
  migratePrimaryQuotaSelection,
  sanitizeMenuBarWindow,
  restrictToWindow,
  isUsable,
  lowestUsable,
  resolvePerProvider,
  resolveTrayQuotas,
  buildResolvedQuota,
  PINNED_PREFIX,
  REFRESH_INTERVAL_PRESETS,
  DEFAULT_REFRESH_INTERVAL_SECONDS,
  sanitizeRefreshIntervalSeconds,
  makeBucketKey,
  shortWindowTag,
  windowPriorityRank,
  sanitizePrimaryQuotaSelection,
  listPrimaryQuotaOptions,
  resolvePrimaryQuota,
};
