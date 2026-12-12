"use strict";

const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { QuotaBurnRateTracker, formatCompactDuration } = require("../src/burnRate");
const {
  formatTokenCount,
  parseTranscriptJSONL,
  aggregateTranscriptSteps,
  TranscriptUsageAggregator,
} = require("../src/tokenAnalytics");

console.log("Running Burn Rate & 7-Day Token Analytics tests (#6)...");

// 1. Rolling burn-rate calculation, reset detection & window-average fallback
{
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "orbithud-burn-test-"));
  try {
    const historyPath = path.join(tmpDir, "quota_history.json");
    const tracker = new QuotaBurnRateTracker(historyPath, { loadExisting: false });
    const t0 = Date.parse("2026-11-26T10:00:00Z");
    const reset1 = new Date(t0 + 4 * 3600 * 1000).toISOString();

    const makeGroups = (frac, resetIso) => [
      {
        id: "antigravity::gemini",
        providerId: "antigravity",
        displayName: "Gemini Models",
        buckets: [
          {
            id: "gemini-5h",
            window: "5h",
            windowLabel: "5h limit",
            remainingFraction: frac,
            remainingPercentage: Math.round(frac * 100),
            resetTime: resetIso,
          },
        ],
      },
    ];

    tracker.record(makeGroups(0.8, reset1), t0);
    const t1 = t0 + 30 * 60 * 1000; // +30m -> dropped 20% => 40%/hr; 60% left => ~1h 30m
    const g1 = makeGroups(0.6, reset1);
    tracker.record(g1, t1);

    const insights1 = tracker.computeInsights(g1, t1);
    assert.equal(insights1.length, 1);
    assert.ok(Math.abs(insights1[0].burnRatePercentPerHour - 40) < 0.5);
    assert.equal(insights1[0].willDepleteBeforeReset, true);
    assert.equal(insights1[0].formattedBurnRate, "40%/hr");
    assert.equal(insights1[0].formattedRunway, "~1h 30m left");

    // Reset jump clears prior history -> Idle
    const t2 = t0 + 60 * 60 * 1000;
    const reset2 = new Date(t2 + 5 * 3600 * 1000).toISOString();
    const gReset = makeGroups(1.0, reset2);
    tracker.record(gReset, t2);
    const insightsReset = tracker.computeInsights(gReset, t2);
    assert.equal(insightsReset[0].burnRatePercentPerHour, 0);
    assert.equal(insightsReset[0].formattedBurnRate, "Idle");
    assert.equal(insightsReset[0].willDepleteBeforeReset, false);

    // Fresh launch window-average fallback: 2h into 5h window, 70% remaining -> 15%/hr -> TTD 4.67h > 3h reset => Safe
    const freshTracker = new QuotaBurnRateTracker(null, { loadExisting: false });
    const freshNow = Date.parse("2026-11-26T14:00:00Z");
    const freshGroups = makeGroups(0.7, new Date(freshNow + 3 * 3600 * 1000).toISOString());
    const freshInsights = freshTracker.computeInsights(freshGroups, freshNow);
    assert.ok(Math.abs(freshInsights[0].burnRatePercentPerHour - 15) < 0.5);
    assert.equal(freshInsights[0].isEstimatedFromWindowAverage, true);
    assert.equal(freshInsights[0].willDepleteBeforeReset, false);
    assert.equal(freshInsights[0].formattedRunway, "Safe until reset");
    assert.equal(formatCompactDuration(5400), "1h 30m");
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
}
console.log("  ✓ Burn rate rolling window, reset detection, and window-average fallback passed");

// 2. 7-Day Transcript Token Aggregator
{
  const jsonl = [
    '{"type":"USER_INPUT","content":"hi"}',
    '{"created_at":"2026-11-23T09:00:00Z","model":"gemini-2.5-pro","input_tokens":1000,"output_tokens":200,"cache_read_tokens":300}',
    '{"created_at":"2026-11-23T14:30:00Z","model":"claude-3-7-sonnet","input_tokens":4000,"output_tokens":500,"cache_read_tokens":500}',
    '{"created_at":"2026-11-20T12:00:00Z","model":"gemini-2.5-pro","input_tokens":2000,"output_tokens":1000,"cache_read_tokens":0}',
    '{"created_at":"2026-11-10T12:00:00Z","model":"gemini-2.5-flash","input_tokens":99999,"output_tokens":0,"cache_read_tokens":0}',
  ].join("\n");

  const steps = parseTranscriptJSONL(jsonl);
  assert.equal(steps.length, 4);

  const refMs = Date.parse("2026-11-23T15:00:00Z");
  const summary = aggregateTranscriptSteps(steps, 2, refMs, { useUTC: true });
  assert.equal(summary.todayTotalTokens, 6500);
  assert.equal(summary.sevenDayTotalTokens, 9500);
  assert.equal(summary.dailyBuckets.length, 7);
  assert.equal(summary.dailyBuckets[6].id, "2026-11-23");
  assert.equal(summary.dailyBuckets[6].totalTokens, 6500);
  assert.equal(summary.activeModelName, "Claude Sonnet");
  assert.equal(summary.modelBreakdowns[0].modelName, "Claude Sonnet");
  assert.equal(summary.modelBreakdowns[0].totalTokens, 5000);
  assert.equal(formatTokenCount(50_000), "50.0K");
  assert.equal(formatTokenCount(1_500_000), "1.5M");

  // File-system scan & caching
  const tmpBrain = fs.mkdtempSync(path.join(os.tmpdir(), "orbithud-brain-test-"));
  try {
    const logsDir = path.join(tmpBrain, "conv-1", ".system_generated", "logs");
    fs.mkdirSync(logsDir, { recursive: true });
    fs.writeFileSync(path.join(logsDir, "transcript.jsonl"), jsonl, "utf8");
    const agg = new TranscriptUsageAggregator(tmpBrain);
    const first = agg.collectUsageSummary(refMs, { useUTC: true });
    const second = agg.collectUsageSummary(refMs, { useUTC: true });
    assert.deepEqual(second, first);
    assert.equal(first.scannedConversationsCount, 1);
  } finally {
    fs.rmSync(tmpBrain, { recursive: true, force: true });
  }
}
console.log("  ✓ 7-Day transcript parser, aggregator, and mtime cache passed");
const { getWatchedDirsForProviders } = require("../src/watchedPaths");

// Scoped watcher directory tests
{
  const agyOnly = getWatchedDirsForProviders(["antigravity"], {
    home: "/tmp/test-home",
    env: {},
    platform: "darwin",
  });
  const agyDirs = agyOnly.map((e) => e.dir);
  assert.ok(agyDirs.some((d) => d.includes("antigravity")));
  assert.ok(!agyDirs.some((d) => d.endsWith(`${path.sep}.gemini`)));
  assert.ok(!agyDirs.some((d) => d.includes(".claude")));
  assert.ok(agyOnly.every((e) => e.triggersExternalRefresh === false));

  const multi = getWatchedDirsForProviders(["antigravity", "claude-code", "gemini"], {
    home: "/tmp/test-home",
    env: {},
    platform: "darwin",
  });
  const claudeEntry = multi.find((e) => e.dir.endsWith(`${path.sep}.claude`));
  const geminiEntry = multi.find((e) => e.dir.endsWith(`${path.sep}.gemini`));
  // ~/.claude is written on every Claude Code prompt; it must not force API/credential refreshes
  assert.ok(claudeEntry && claudeEntry.triggersExternalRefresh === false);
  const codexEntries = getWatchedDirsForProviders(["codex"], { home: "/tmp/test-home", env: {}, platform: "linux" });
  assert.ok(codexEntries.length === 1 && codexEntries[0].triggersExternalRefresh === false);
  const codexCustom = getWatchedDirsForProviders(["codex"], { home: "/tmp/test-home", env: { CODEX_HOME: "/tmp/cx" }, platform: "win32" });
  assert.ok(codexCustom[0].dir === path.normalize("/tmp/cx") && codexCustom[0].triggersExternalRefresh === false);
  assert.ok(geminiEntry && geminiEntry.triggersExternalRefresh === true);
  console.log("  ✓ Scoped FileSystem watcher path filtering passed");
}

console.log("✅ All Burn Rate & 7-Day Token Analytics tests passed!");
