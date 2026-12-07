"use strict";

const fs = require("node:fs");
const path = require("node:path");
const os = require("node:os");
const { makeBucketKey } = require("./primaryQuota");

const MAX_AGE_MS = 24 * 60 * 60 * 1000;
const MAX_SAMPLES_PER_BUCKET = 400;

function nominalWindowDurationMs(window) {
  const w = String(window || "").toLowerCase();
  if (w === "5h" || w === "5hr" || w === "five_hour") return 5 * 3600 * 1000;
  if (w === "daily" || w === "1d") return 24 * 3600 * 1000;
  if (w === "weekly" || w === "7d") return 7 * 24 * 3600 * 1000;
  if (w === "monthly" || w === "30d") return 30 * 24 * 3600 * 1000;
  return null;
}

function formatCompactDuration(seconds) {
  const total = Math.max(Math.round(seconds), 60);
  const days = Math.floor(total / 86400);
  const hours = Math.floor((total % 86400) / 3600);
  const minutes = Math.floor((total % 3600) / 60);
  if (days > 0) return hours > 0 ? `${days}d ${hours}h` : `${days}d`;
  if (hours > 0) return minutes > 0 ? `${hours}h ${minutes}m` : `${hours}h`;
  return `${Math.max(minutes, 1)}m`;
}

function formatBurnRate(ratePercentPerHour) {
  if (!Number.isFinite(ratePercentPerHour) || ratePercentPerHour < 0.1) return "Idle";
  if (ratePercentPerHour >= 10) return `${Math.round(ratePercentPerHour)}%/hr`;
  return `${ratePercentPerHour.toFixed(1)}%/hr`;
}

function formatRunway(insight) {
  if (insight.remainingPercentage <= 0) return "Depleted";
  if (!insight.burnRatePercentPerHour || insight.burnRatePercentPerHour < 0.1 || insight.estimatedDepletionSeconds == null) {
    return "Idle";
  }
  if (!insight.willDepleteBeforeReset && insight.resetTime) {
    return "Safe until reset";
  }
  return `~${formatCompactDuration(insight.estimatedDepletionSeconds)} left`;
}

function getDefaultHistoryPath() {
  return path.join(
    os.homedir(),
    ".gemini",
    "antigravity-usage-widget",
    "quota_history.json"
  );
}

class QuotaBurnRateTracker {
  constructor(historyPath = getDefaultHistoryPath(), options = {}) {
    this.historyPath = historyPath;
    this.samplesByBucket = {};
    if (options.loadExisting !== false) {
      this.load();
    }
  }

  load() {
    if (!this.historyPath) return;
    try {
      const raw = fs.readFileSync(this.historyPath, "utf8");
      const parsed = JSON.parse(raw);
      if (parsed && typeof parsed === "object") {
        this.samplesByBucket = parsed;
      }
    } catch {
      // start clean
    }
  }

  save() {
    if (!this.historyPath) return;
    try {
      fs.mkdirSync(path.dirname(this.historyPath), { recursive: true });
      fs.writeFileSync(
        this.historyPath,
        JSON.stringify(this.samplesByBucket),
        "utf8"
      );
    } catch {
      // ignore disk write errors
    }
  }

  clearSamplesForGroupIds(groupIds = [], persist = true) {
    const set = new Set(Array.isArray(groupIds) ? groupIds : Array.from(groupIds || []));
    if (set.size === 0) return false;
    let mutated = false;
    for (const key of Object.keys(this.samplesByBucket)) {
      const sep = key.indexOf("::");
      const gid = sep >= 0 ? key.slice(0, sep) : key;
      if (set.has(gid)) {
        delete this.samplesByBucket[key];
        mutated = true;
      }
    }
    if (mutated && persist) {
      this.save();
    }
    return mutated;
  }

  record(groups = [], nowMs = Date.now()) {
    const cutoff = nowMs - MAX_AGE_MS;
    let mutated = false;

    for (const group of groups || []) {
      for (const bucket of group.buckets || []) {
        const key = makeBucketKey(group.id, bucket.id);
        const frac =
          typeof bucket.remainingFraction === "number"
            ? Math.min(Math.max(bucket.remainingFraction, 0), 1)
            : Math.min(Math.max((bucket.remainingPercentage ?? 100) / 100, 0), 1);
        const resetMs = bucket.resetTime ? Date.parse(bucket.resetTime) : null;
        const cleanResetMs = Number.isFinite(resetMs) ? resetMs : null;

        let list = Array.isArray(this.samplesByBucket[key])
          ? this.samplesByBucket[key].filter((s) => s.ts >= cutoff)
          : [];

        const last = list[list.length - 1];
        if (last) {
          const jumpedUp = frac - last.frac > 0.05;
          const resetShifted =
            last.resetMs != null &&
            cleanResetMs != null &&
            cleanResetMs - last.resetMs > 600_000;

          if (jumpedUp || resetShifted) {
            list = [{ ts: nowMs, frac, resetMs: cleanResetMs }];
            this.samplesByBucket[key] = list;
            mutated = true;
            continue;
          }

          const elapsed = nowMs - last.ts;
          const changed = Math.abs(frac - last.frac) >= 0.0005;
          if (!changed && elapsed < 60_000) {
            this.samplesByBucket[key] = list;
            continue;
          }
        }

        list.push({ ts: nowMs, frac, resetMs: cleanResetMs });
        if (list.length > MAX_SAMPLES_PER_BUCKET) {
          list = list.slice(list.length - MAX_SAMPLES_PER_BUCKET);
        }
        this.samplesByBucket[key] = list;
        mutated = true;
      }
    }

    if (mutated) {
      this.save();
    }
  }

  computeInsights(groups = [], nowMs = Date.now()) {
    const insights = [];

    for (const group of groups || []) {
      for (const bucket of group.buckets || []) {
        const key = makeBucketKey(group.id, bucket.id);
        const samples = this.samplesByBucket[key] || [];
        const frac =
          typeof bucket.remainingFraction === "number"
            ? Math.min(Math.max(bucket.remainingFraction, 0), 1)
            : Math.min(Math.max((bucket.remainingPercentage ?? 100) / 100, 0), 1);
        const pct =
          typeof bucket.remainingPercentage === "number"
            ? bucket.remainingPercentage
            : Math.round(frac * 100);
        const resetMs = bucket.resetTime ? Date.parse(bucket.resetTime) : null;
        const cleanResetMs = Number.isFinite(resetMs) ? resetMs : null;

        const { rate, isWindowAvg } = this._computeBurnRate(
          bucket.window,
          frac,
          cleanResetMs,
          samples,
          nowMs
        );

        let ttdSeconds = null;
        if (rate >= 0.1) {
          ttdSeconds =
            frac <= 0
              ? 0
              : Math.min(((frac * 100) / rate) * 3600, 365 * 86400);
        }

        let willDepleteBeforeReset = false;
        if (ttdSeconds !== null) {
          if (frac <= 0) {
            willDepleteBeforeReset = true;
          } else if (cleanResetMs !== null && cleanResetMs > nowMs) {
            const untilResetSec = (cleanResetMs - nowMs) / 1000;
            willDepleteBeforeReset = ttdSeconds < untilResetSec - 60;
          } else {
            willDepleteBeforeReset = ttdSeconds < 5 * 3600;
          }
        }

        const insight = {
          id: key,
          groupId: group.id,
          bucketId: bucket.id,
          groupName: group.displayName,
          providerId: group.providerId || "antigravity",
          window: bucket.window || "",
          windowLabel: bucket.windowLabel || bucket.displayName || "Limit",
          remainingPercentage: pct,
          remainingFraction: frac,
          burnRatePercentPerHour: Number(rate.toFixed(2)),
          estimatedDepletionSeconds: ttdSeconds !== null ? Math.round(ttdSeconds) : null,
          resetTime: bucket.resetTime || null,
          willDepleteBeforeReset,
          isEstimatedFromWindowAverage: isWindowAvg,
        };
        insight.formattedBurnRate = formatBurnRate(insight.burnRatePercentPerHour);
        insight.formattedRunway = formatRunway(insight);
        insights.push(insight);
      }
    }

    insights.sort((a, b) => {
      if (a.willDepleteBeforeReset !== b.willDepleteBeforeReset) {
        return a.willDepleteBeforeReset ? -1 : 1;
      }
      if (Math.abs(a.burnRatePercentPerHour - b.burnRatePercentPerHour) > 0.25) {
        return b.burnRatePercentPerHour - a.burnRatePercentPerHour;
      }
      return a.remainingFraction - b.remainingFraction;
    });

    return insights;
  }

  _computeBurnRate(window, currentFrac, resetMs, samples, nowMs) {
    const rollingCutoff = nowMs - 2 * 3600 * 1000;
    const recent = samples.filter((s) => s.ts >= rollingCutoff && s.ts <= nowMs);
    if (recent.length > 0) {
      const anchor = recent[0];
      const elapsedSec = (nowMs - anchor.ts) / 1000;
      const drop = anchor.frac - currentFrac;
      if (elapsedSec >= 300 || (elapsedSec >= 120 && drop >= 0.005)) {
        const rate = Math.max(0, (drop * 100) / (elapsedSec / 3600));
        return { rate, isWindowAvg: false };
      }
    }

    // Fallback: window-average rate on fresh launch when cycle elapsed >= 10m
    const nominalMs = nominalWindowDurationMs(window);
    if (currentFrac < 0.99 && resetMs !== null && nominalMs !== null) {
      const untilResetMs = resetMs - nowMs;
      if (untilResetMs > 0 && untilResetMs < nominalMs) {
        const elapsedMs = nominalMs - untilResetMs;
        if (elapsedMs >= 600_000) {
          const usedPct = (1 - currentFrac) * 100;
          const rate = usedPct / (elapsedMs / 3_600_000);
          return { rate: Math.max(0, rate), isWindowAvg: true };
        }
      }
    }

    return { rate: 0, isWindowAvg: false };
  }
}

module.exports = {
  QuotaBurnRateTracker,
  nominalWindowDurationMs,
  formatCompactDuration,
  formatBurnRate,
  formatRunway,
};
