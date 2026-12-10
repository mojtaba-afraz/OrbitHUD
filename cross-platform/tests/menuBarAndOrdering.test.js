"use strict";

const assert = require("assert");
const {
  LOWEST_PER_PROVIDER_SELECTION,
  AUTO_LOWEST_SELECTION,
  lowestUsable,
  resolvePerProvider,
  resolveTrayQuotas,
  resolvePrimaryQuota,
  migratePrimaryQuotaSelection,
  sanitizePrimaryQuotaSelection,
  sanitizeMenuBarWindow,
} = require("../src/primaryQuota");
const {
  ACCOUNTS_SECTION_ID,
  normalizeSectionOrder,
  providerOrderFromSections,
  reorderVisible,
  orderGroups,
  orderRingItems,
} = require("../src/layoutOrder");
const { formatShortCountdown } = require("../src/accounts/accountVault");
const { renderBadgeBitmap, badgeText, fitScale, trayTitleStrip } = require("../src/trayIcons");

console.log("Running Tray Per-Provider & Layout Ordering tests...");

const now = Date.now();
const iso = (ms) => new Date(now + ms).toISOString();
const bucket = (id, window, frac, resetMs) => ({
  id,
  window,
  displayName: id,
  windowLabel: window,
  remainingFraction: frac,
  remainingPercentage: Math.round(frac * 100),
  resetTime: resetMs == null ? null : iso(resetMs),
  resetDuration: resetMs == null ? null : "52m",
});

// The real case reported by the user: Gemini 5h 100%, weekly 11%; Claude & GPT weekly used up.
const groups = [
  {
    id: "Gemini Models",
    providerId: "antigravity",
    displayName: "Gemini Models",
    buckets: [bucket("gemini-weekly", "weekly", 0.11039, 3 * 86400e3), bucket("gemini-5h", "5h", 0.99993, 4 * 3600e3)],
  },
  {
    id: "Claude and GPT models",
    providerId: "antigravity",
    displayName: "Claude and GPT models",
    buckets: [bucket("3p-weekly", "weekly", 0, 2 * 86400e3), bucket("3p-5h", "5h", 1, null)],
  },
  {
    id: "claude-code::primary",
    providerId: "claude-code",
    displayName: "Claude Code",
    buckets: [bucket("cc-5h", "5h", 0.12, 3600e3), bucket("cc-wk", "weekly", 0.78, 6 * 86400e3)],
  },
  {
    id: "openrouter::credits",
    providerId: "openrouter",
    displayName: "OpenRouter",
    buckets: [bucket("or", "monthly", 0.4, null)],
  },
];

// lowestUsable never picks a used-up bucket while another one has room
{
  const w = lowestUsable(groups.slice(0, 2));
  assert.strictEqual(w.bucket.id, "gemini-weekly");
  assert.strictEqual(w.isExhausted, false);
  const allOut = lowestUsable([
    { id: "a", buckets: [bucket("x", "weekly", 0, 2 * 86400e3), bucket("y", "5h", 0, 3600e3)] },
  ]);
  assert.strictEqual(allOut.isExhausted, true);
  assert.strictEqual(allOut.bucket.id, "y", "soonest reset wins when everything is used up");
  console.log("  ✓ lowestUsable skips 0% and falls back to the soonest reset");
}

// One item per provider, in the user's order, respecting the window preference
{
  const enabled = ["antigravity", "claude-code", "openrouter"];
  const order = ["claude-code", "antigravity", "openrouter"];
  const run = (win) => resolvePerProvider(groups, enabled, order, [], win);
  assert.deepStrictEqual(run("lowest").map((r) => r.providerId), order);
  assert.deepStrictEqual(run("lowest").map((r) => r.percentage), [12, 11, 40]);
  assert.deepStrictEqual(run("5h").map((r) => r.percentage), [12, 100, 40], "OpenRouter has no 5h: keeps its own buckets");
  assert.deepStrictEqual(run("weekly").map((r) => r.percentage), [78, 11, 40], "used-up weekly is skipped, never 0%");
  assert.ok(run("lowest").every((r) => !r.isExhausted));
  // hidden groups are left out; a provider with all groups hidden disappears
  const hidden = resolvePerProvider(groups, enabled, order, ["claude-code::primary"], "lowest");
  assert.deepStrictEqual(hidden.map((r) => r.providerId), ["antigravity", "openrouter"]);
  console.log("  ✓ resolvePerProvider: order, window preference, hidden groups");
}

// Tray modes, selection sanitizing and migration
{
  const base = { groups, enabledProviders: ["antigravity", "claude-code"], providerOrder: ["antigravity", "claude-code"] };
  assert.strictEqual(resolveTrayQuotas({ ...base, selection: LOWEST_PER_PROVIDER_SELECTION }).length, 2);
  const overall = resolveTrayQuotas({ ...base, selection: AUTO_LOWEST_SELECTION });
  assert.strictEqual(overall.length, 1);
  assert.strictEqual(overall[0].percentage, 11);
  const overall5h = resolveTrayQuotas({ ...base, selection: AUTO_LOWEST_SELECTION, menuBarWindow: "5h" });
  assert.strictEqual(overall5h[0].percentage, 12);
  const pinned = resolveTrayQuotas({ ...base, selection: "pinned:Gemini Models::gemini-5h" });
  assert.strictEqual(pinned[0].percentage, 100);
  assert.strictEqual(pinned[0].isPinned, true);
  const auto = resolvePrimaryQuota(groups.slice(0, 2), AUTO_LOWEST_SELECTION, ["antigravity"], []);
  assert.strictEqual(auto.percentage, 11, "auto lowest no longer picks the 0% bucket");

  assert.strictEqual(sanitizePrimaryQuotaSelection(undefined), LOWEST_PER_PROVIDER_SELECTION);
  assert.strictEqual(sanitizePrimaryQuotaSelection("auto_lowest"), AUTO_LOWEST_SELECTION);
  assert.strictEqual(migratePrimaryQuotaSelection("auto_lowest", undefined), LOWEST_PER_PROVIDER_SELECTION);
  assert.strictEqual(migratePrimaryQuotaSelection("pinned:a::b", 1), LOWEST_PER_PROVIDER_SELECTION);
  assert.strictEqual(migratePrimaryQuotaSelection("pinned:a::b", 2), "pinned:a::b");
  assert.strictEqual(sanitizeMenuBarWindow("bogus"), "lowest");
  assert.strictEqual(sanitizeMenuBarWindow("5h"), "5h");
  console.log("  ✓ tray modes, selection sanitizing, v1 → v2 migration");
}

// Ordering helpers
{
  const norm = normalizeSectionOrder(["codex", "codex", "bogus", ACCOUNTS_SECTION_ID]);
  assert.strictEqual(norm[0], "codex");
  assert.strictEqual(norm[1], ACCOUNTS_SECTION_ID);
  assert.strictEqual(new Set(norm).size, norm.length);
  assert.ok(norm.includes("antigravity") && norm.includes("gemini"));
  assert.ok(!providerOrderFromSections(norm).includes(ACCOUNTS_SECTION_ID));

  // hidden "b" keeps its slot while visible a/c/d are reordered
  assert.deepStrictEqual(reorderVisible(["a", "b", "c", "d"], ["d", "a", "c"]), ["d", "b", "a", "c"]);

  const ordered = orderGroups(groups, ["accounts", "claude-code", "antigravity"], ["Claude and GPT models"]);
  assert.deepStrictEqual(ordered.map((g) => g.id), [
    "claude-code::primary",
    "Claude and GPT models",
    "Gemini Models",
    "openrouter::credits",
  ]);
  const rings = orderRingItems(
    [
      { id: "g5", groupId: "Gemini Models" },
      { id: "gw", groupId: "Gemini Models" },
      { id: "c5", groupId: "claude-code::primary" },
    ],
    groups,
    ["claude-code", "antigravity"],
    []
  );
  assert.deepStrictEqual(rings.map((r) => r.id), ["c5", "g5", "gw"], "window order inside a group is kept");
  console.log("  ✓ section/group ordering and visible-subset reorder");
}

// Short account countdown
{
  assert.strictEqual(formatShortCountdown(40, iso(4300e3), now), "1h 11m");
  assert.strictEqual(formatShortCountdown(50, iso(6 * 86400e3 + 23 * 3600e3 + 60e3), now), "6d 23h");
  assert.strictEqual(formatShortCountdown(100, iso(3600e3), now), "full");
  assert.strictEqual(formatShortCountdown(30, iso(-1000), now), "full");
  assert.strictEqual(formatShortCountdown(30, null, now), "full");
  console.log("  ✓ formatShortCountdown never produces a long string");
}

// Tray badge bitmaps
{
  for (const size of [16, 32]) {
    const { width, height, buffer } = renderBadgeBitmap({ text: "100", accentHex: "#E8926B", size });
    assert.strictEqual(width, size);
    assert.strictEqual(height, size);
    assert.strictEqual(buffer.length, size * size * 4);
    const fit = fitScale(3, size - 2);
    assert.ok(fit.width <= size - 2, "three digits fit inside the badge");
  }
  const red = renderBadgeBitmap({ text: "X", accentHex: "#3DDB94", exhausted: true, size: 16 });
  const corner = (16 * 0 + 8) * 4; // top edge, middle column: background colour (BGRA)
  assert.strictEqual(red.buffer[corner + 2], 0xff, "exhausted badges are red");
  assert.strictEqual(badgeText({ percentage: 12 }), "12");
  assert.strictEqual(badgeText({ percentage: 0, isExhausted: true }), "X");
  assert.strictEqual(
    trayTitleStrip(
      [
        { providerId: "antigravity", percentage: 11 },
        { providerId: "claude-code", isExhausted: true, resetDuration: "52m" },
      ],
      (p) => (p === "antigravity" ? "AGY" : "CC")
    ),
    "AGY 11%  CC ↻52m"
  );
  console.log("  ✓ tray badge bitmaps and macOS title strip");
}

console.log("✅ All Tray Per-Provider & Layout Ordering tests passed!");
