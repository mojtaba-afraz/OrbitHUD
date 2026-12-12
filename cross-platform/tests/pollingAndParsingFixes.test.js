"use strict";

const assert = require("node:assert/strict");
const { fastRecoveryIntervalMs } = require("../src/recoveryBackoff");
const { classifyQuotaHttpResponse } = require("../src/quotaFetcher");
const { parseTranscriptJSONL } = require("../src/tokenAnalytics");

// Exponential recovery backoff (parity with UsageViewModel.fastRecoveryInterval)
assert.deepEqual(
  [0, 1, 2, 3, 4, 5, 6].map((s) => fastRecoveryIntervalMs(s, 60_000)),
  [3000, 6000, 12000, 24000, 30000, 30000, 30000]
);
assert.equal(fastRecoveryIntervalMs(5, 60_000, { signedOut: true }), 10_000);
assert.equal(fastRecoveryIntervalMs(6, 15_000), 15_000);
assert.equal(fastRecoveryIntervalMs(6, 60_000, { holdFastest: true, signedOut: true }), 3000);
console.log("  ✓ Fast-recovery backoff passed");

// A valid quota payload wins over auth keywords inside descriptions
const body = JSON.stringify({
  response: {
    groups: [
      {
        displayName: "Gemini",
        description: "Paused while logged out",
        buckets: [{ bucketId: "g-5h", displayName: "5h", window: "5h", remainingFraction: 0.5 }],
      },
    ],
  },
});
assert.equal(classifyQuotaHttpResponse(200, body).status, "connected");
console.log("  ✓ Quota classification keyword guard passed");

// Steps without created_at use the supplied fallback (file mtime), not "now"
const fallbackMs = Date.UTC(2026, 0, 2, 3, 4, 5);
const steps = parseTranscriptJSONL('{"model":"gemini-2.5-pro","input_tokens":10,"output_tokens":5}', fallbackMs);
assert.equal(steps.length, 1);
assert.equal(steps[0].createdAtMs, fallbackMs);
console.log("  ✓ Transcript created_at fallback passed");

console.log("✅ All polling & parsing fix tests passed!");
