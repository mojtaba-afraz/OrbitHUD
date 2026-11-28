"use strict";

const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { PROVIDER_ORDER, PROVIDER_META } = require("../src/providers/types");
const {
  saveProviderSecret,
  loadProviderSecret,
  hasProviderSecret,
} = require("../src/providers/providerSecrets");
const {
  parseGhHostsYaml,
  parseCopilotHostsJson,
  parseCopilotUsageResponse,
} = require("../src/providers/githubCopilotProvider");
const {
  discoverCursorCredential,
  parseCursorUsageResponse,
} = require("../src/providers/cursorProvider");
const { parseOpenRouterResponses } = require("../src/providers/openRouterProvider");
const {
  parseGeminiOAuthJson,
  parseGeminiOAuthQuotaResponse,
} = require("../src/providers/geminiProvider");

console.log("Running Expanded Opt-in Multi-Provider tests (#7)...");

// 1. Registry includes all 7 providers in canonical order
assert.deepEqual(PROVIDER_ORDER, [
  "antigravity",
  "claude-code",
  "codex",
  "cursor",
  "github-copilot",
  "openrouter",
  "gemini",
]);
for (const id of PROVIDER_ORDER) {
  assert.ok(PROVIDER_META[id], `missing PROVIDER_META for ${id}`);
}
console.log("  ✓ All 7 provider definitions registered");

// 2. Local secret store save/load/delete
{
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "orbithud-secrets-test-"));
  try {
    const storeFile = path.join(tmpDir, "provider_secrets.json");
    assert.equal(hasProviderSecret("openrouter", storeFile), false);
    saveProviderSecret("openrouter", "sk-or-v1-sample", storeFile);
    assert.equal(hasProviderSecret("openrouter", storeFile), true);
    assert.equal(loadProviderSecret("openrouter", storeFile), "sk-or-v1-sample");
    saveProviderSecret("openrouter", "", storeFile);
    assert.equal(hasProviderSecret("openrouter", storeFile), false);
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
}
console.log("  ✓ Provider local secret store round-trip passed");

// 3. GitHub Copilot parsing
{
  const yaml = `
github.com:
    user: dev
    oauth_token: gho_testToken123
`;
  assert.equal(parseGhHostsYaml(yaml), "gho_testToken123");
  assert.equal(
    parseCopilotHostsJson('{"github.com":{"oauth_token":"ghu_abc"}}'),
    "ghu_abc"
  );
  const parsed = parseCopilotUsageResponse({
    copilot_plan: "pro",
    quota_reset_date_utc: "2026-12-01T00:00:00Z",
    quota_snapshots: {
      premium_interactions: { entitlement: 300, remaining: 210, percent_remaining: 70, unlimited: false },
      chat: { entitlement: 500, remaining: 450, unlimited: false },
    },
  });
  assert.equal(parsed.groups.length, 1);
  assert.equal(parsed.groups[0].displayName, "GitHub Copilot (Pro)");
  assert.equal(parsed.groups[0].buckets[0].remainingPercentage, 70);
  assert.equal(parsed.groups[0].buckets[1].remainingPercentage, 90);
}
console.log("  ✓ GitHub Copilot credential & quota parsing passed");

// 4. Cursor parsing & credential discovery
{
  assert.deepEqual(
    discoverCursorCredential({ CURSOR_ACCESS_TOKEN: "curs_test_1" }, "/nonexistent/state.vscdb"),
    { state: "token", token: "curs_test_1" }
  );
  const modern = parseCursorUsageResponse({
    billingCycleEnd: "2026-12-15T00:00:00Z",
    planUsage: { limit: 2000, totalSpend: 500 },
  });
  assert.equal(modern.groups[0].buckets[0].remainingPercentage, 75);

  const legacy = parseCursorUsageResponse({
    "gpt-4": { numRequests: 100, maxRequestUsage: 500 },
  });
  assert.equal(legacy.groups[0].buckets[0].remainingPercentage, 80);
}
console.log("  ✓ Cursor credential discovery & usage parsing passed");

// 5. OpenRouter key & credits parsing
{
  const limited = parseOpenRouterResponses({
    data: { label: "Work", limit: 20, limit_remaining: 15, usage: 5 },
  });
  assert.equal(limited.groups[0].displayName, "OpenRouter (Work)");
  assert.equal(limited.groups[0].buckets[0].remainingPercentage, 75);
  assert.match(limited.groups[0].buckets[0].windowLabel, /\$15\.00 \/ \$20\.00/);

  const credits = parseOpenRouterResponses(
    { data: { limit: null, usage: 2 } },
    { data: { total_credits: 50, total_usage: 10 } }
  );
  assert.equal(credits.groups[0].buckets[0].remainingPercentage, 80);
}
console.log("  ✓ OpenRouter key limit & credits parsing passed");

// 6. Gemini CLI OAuth quota parsing
{
  assert.equal(parseGeminiOAuthJson('{"access_token":"ya29.abc"}'), "ya29.abc");
  const parsed = parseGeminiOAuthQuotaResponse({
    buckets: [
      { modelId: "gemini-2.5-pro", remainingFraction: 0.62, resetTime: "2026-11-29T00:00:00Z" },
      { modelId: "gemini-2.5-flash", remainingFraction: 0.91, resetTime: "2026-11-29T00:00:00Z" },
      { modelId: "gemini-2.5-pro-exp", remainingFraction: 0.85, resetTime: "2026-11-29T00:00:00Z" },
    ],
  });
  assert.equal(parsed.groups[0].buckets.length, 2);
  assert.equal(parsed.groups[0].buckets[0].remainingPercentage, 62);
  assert.equal(parsed.groups[0].buckets[1].remainingPercentage, 91);
}
console.log("  ✓ Gemini CLI OAuth quota parsing passed");

console.log("✅ All Expanded Multi-Provider tests passed!");
