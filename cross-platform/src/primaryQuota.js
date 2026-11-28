"use strict";

const { PROVIDER_META } = require("./providers/types");

const AUTO_LOWEST_SELECTION = "auto_lowest";
const PINNED_PREFIX = "pinned:";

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
  if (typeof raw !== "string") return AUTO_LOWEST_SELECTION;
  const trimmed = raw.trim();
  if (trimmed.startsWith(PINNED_PREFIX) && trimmed.length > PINNED_PREFIX.length) {
    return trimmed;
  }
  return AUTO_LOWEST_SELECTION;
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

  const buildResolved = (group, bucket, isPinned, isFallback) => {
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
    };
  };

  if (cleanSelection.startsWith(PINNED_PREFIX)) {
    const targetKey = cleanSelection.slice(PINNED_PREFIX.length);
    for (const pool of [visibleGroups, enabledGroups]) {
      for (const group of pool) {
        const match = (group.buckets || []).find(
          (b) => makeBucketKey(group.id, b.id) === targetKey
        );
        if (match) {
          return buildResolved(group, match, true, false);
        }
      }
    }
  }

  const candidatePool = visibleGroups.length > 0 ? visibleGroups : enabledGroups;
  let best = null;

  for (const group of candidatePool) {
    for (const bucket of group.buckets || []) {
      const frac =
        typeof bucket.remainingFraction === "number"
          ? bucket.remainingFraction
          : (bucket.remainingPercentage ?? 100) / 100;
      if (!best) {
        best = { group, bucket, frac };
        continue;
      }
      const diff = frac - best.frac;
      if (diff < -0.0001) {
        best = { group, bucket, frac };
      } else if (Math.abs(diff) <= 0.0001) {
        if (windowPriorityRank(bucket.window) < windowPriorityRank(best.bucket.window)) {
          best = { group, bucket, frac };
        }
      }
    }
  }

  if (!best) return null;
  const isFallback = cleanSelection.startsWith(PINNED_PREFIX);
  return buildResolved(best.group, best.bucket, false, isFallback);
}

module.exports = {
  AUTO_LOWEST_SELECTION,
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
