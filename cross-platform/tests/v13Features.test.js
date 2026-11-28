"use strict";

const assert = require("node:assert/strict");
const {
  AUTO_LOWEST_SELECTION,
  REFRESH_INTERVAL_PRESETS,
  sanitizeRefreshIntervalSeconds,
  sanitizePrimaryQuotaSelection,
  listPrimaryQuotaOptions,
  resolvePrimaryQuota,
} = require("../src/primaryQuota");
const {
  HOTKEY_PRESETS,
  DEFAULT_HOTKEYS,
  sanitizeHotkeyPreset,
  getHotkeyMeta,
  registerGlobalHotkeys,
} = require("../src/hotkeys");
const { ProviderManager } = require("../src/providers/providerManager");

console.log("Running v1.3.0 features tests (Refresh Interval, Primary Quota, Global Hotkeys)...");

// 1. Refresh Interval presets & sanitization (#2)
assert.deepEqual(
  REFRESH_INTERVAL_PRESETS.map((p) => p.seconds),
  [15, 30, 60, 120, 300]
);
assert.equal(sanitizeRefreshIntervalSeconds(15), 15);
assert.equal(sanitizeRefreshIntervalSeconds(120), 120);
assert.equal(sanitizeRefreshIntervalSeconds(300), 300);
assert.equal(sanitizeRefreshIntervalSeconds(99), 30);
assert.equal(sanitizeRefreshIntervalSeconds(null), 30);
console.log("  ✓ Refresh interval presets and sanitization passed");

// 2. ProviderManager respects userPollMs for local and max(defaultPollMs, userPollMs) for external (#2)
(async () => {
  let agyCalls = 0;
  let claudeCalls = 0;
  const pm = new ProviderManager(
    {
      antigravity: async () => {
        agyCalls += 1;
        return {
          providerId: "antigravity",
          status: "connected",
          groups: [],
          ringItems: [],
          retryAfterMs: 0,
        };
      },
      "claude-code": async () => {
        claudeCalls += 1;
        return {
          providerId: "claude-code",
          status: "connected",
          groups: [],
          ringItems: [],
          retryAfterMs: 0,
        };
      },
    },
    {}
  );

  await pm.refresh(["antigravity", "claude-code"], { userPollMs: 120_000 });
  assert.equal(agyCalls, 1);
  assert.equal(claudeCalls, 1);

  // Immediately refreshing without force hits cache for both
  await pm.refresh(["antigravity", "claude-code"], { userPollMs: 120_000 });
  assert.equal(agyCalls, 1);
  assert.equal(claudeCalls, 1);
  const claudeEntry = pm.cache.get("claude-code");
  assert.ok(claudeEntry.nextAllowedAt - Date.now() > 100_000);
  console.log("  ✓ ProviderManager userPollMs ceiling passed");
})().then(() => {
  // 3. Primary Quota Resolver (#3)
  const sampleGroups = [
    {
      id: "antigravity::gemini",
      providerId: "antigravity",
      displayName: "Gemini Models",
      buckets: [
        {
          id: "gemini-weekly",
          window: "weekly",
          windowLabel: "Weekly limit",
          remainingFraction: 0.72,
          remainingPercentage: 72,
        },
        {
          id: "gemini-5h",
          window: "5h",
          windowLabel: "5h limit",
          remainingFraction: 0.52,
          remainingPercentage: 52,
        },
      ],
    },
    {
      id: "claude-code::primary",
      providerId: "claude-code",
      displayName: "Claude Code",
      buckets: [
        {
          id: "cc-weekly",
          window: "weekly",
          windowLabel: "Weekly limit",
          remainingFraction: 0.25,
          remainingPercentage: 25,
        },
        {
          id: "cc-5h",
          window: "5h",
          windowLabel: "5h limit",
          remainingFraction: 0.25,
          remainingPercentage: 25,
        },
      ],
    },
  ];

  // Auto Lowest breaks ties in favor of 5h window
  const auto = resolvePrimaryQuota(
    sampleGroups,
    AUTO_LOWEST_SELECTION,
    ["antigravity", "claude-code"],
    []
  );
  assert.equal(auto.percentage, 25);
  assert.equal(auto.bucketKey, "claude-code::primary::cc-5h");
  assert.equal(auto.isPinned, false);
  assert.equal(auto.isFallback, false);

  // Hidden groups excluded in Auto Lowest
  const autoHidden = resolvePrimaryQuota(
    sampleGroups,
    AUTO_LOWEST_SELECTION,
    ["antigravity", "claude-code"],
    ["claude-code::primary"]
  );
  assert.equal(autoHidden.percentage, 52);
  assert.equal(autoHidden.bucketKey, "antigravity::gemini::gemini-5h");

  // Pinned bucket resolves exact choice
  const pinnedSel = sanitizePrimaryQuotaSelection("pinned:antigravity::gemini::gemini-weekly");
  const pinned = resolvePrimaryQuota(
    sampleGroups,
    pinnedSel,
    ["antigravity", "claude-code"],
    []
  );
  assert.equal(pinned.percentage, 72);
  assert.equal(pinned.isPinned, true);
  assert.equal(pinned.isFallback, false);

  // Missing pinned bucket falls back gracefully
  const fallback = resolvePrimaryQuota(
    sampleGroups,
    "pinned:codex::primary::codex-5h",
    ["antigravity", "claude-code"],
    []
  );
  assert.equal(fallback.percentage, 25);
  assert.equal(fallback.isPinned, false);
  assert.equal(fallback.isFallback, true);

  // Available options include provider badges when multi-provider enabled
  const opts = listPrimaryQuotaOptions(sampleGroups, ["antigravity", "claude-code"]);
  assert.equal(opts.length, 4);
  assert.ok(opts.some((o) => o.label.includes("[AGY]") && o.label.includes("5h")));
  assert.ok(opts.some((o) => o.label.includes("[CC]") && o.label.includes("5h")));
  console.log("  ✓ Primary quota auto-lowest, tie-breaking, pinning & fallback passed");

  // 4. Global Hotkeys (#5)
  assert.equal(sanitizeHotkeyPreset("toggleVisibility", "ctrl+alt+o"), "ctrl+alt+o");
  assert.equal(sanitizeHotkeyPreset("toggleVisibility", "off"), "off");
  assert.equal(
    sanitizeHotkeyPreset("toggleVisibility", "alt+shift+p"),
    DEFAULT_HOTKEYS.toggleVisibility
  );
  assert.equal(getHotkeyMeta("toggleCompactLayout", "alt+shift+p").accelerator, "Alt+Shift+P");
  assert.equal(HOTKEY_PRESETS.toggleVisibility.length, 4);

  const registered = new Map();
  let unregisteredCount = 0;
  const mockGlobalShortcut = {
    unregisterAll() {
      unregisteredCount += 1;
      registered.clear();
    },
    register(accel, fn) {
      if (accel === "Control+Alt+P") return false; // simulate OS conflict
      registered.set(accel, fn);
      return true;
    },
  };

  let visTriggered = 0;
  const statuses = registerGlobalHotkeys(
    mockGlobalShortcut,
    { toggleVisibility: "alt+shift+o", toggleCompactLayout: "ctrl+alt+p" },
    {
      toggleVisibility: () => {
        visTriggered += 1;
      },
      toggleCompactLayout: () => {},
    }
  );
  assert.equal(unregisteredCount, 1);
  assert.equal(statuses.toggleVisibility, "registered");
  assert.equal(statuses.toggleCompactLayout, "conflict");
  registered.get("Alt+Shift+O")();
  assert.equal(visTriggered, 1);

  const disabledStatuses = registerGlobalHotkeys(
    mockGlobalShortcut,
    { toggleVisibility: "off", toggleCompactLayout: "off" },
    { toggleVisibility: () => {}, toggleCompactLayout: () => {} }
  );
  assert.deepEqual(disabledStatuses, {
    toggleVisibility: "disabled",
    toggleCompactLayout: "disabled",
  });
  console.log("  ✓ Global hotkeys presets, registration, conflict handling & disable passed");

  console.log("✅ All v1.3.0 feature tests passed!");
});
