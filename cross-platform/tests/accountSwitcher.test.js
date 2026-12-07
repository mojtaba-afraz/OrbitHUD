"use strict";

const assert = require("node:assert");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const {
  AntigravityAccountVault,
  computeAggregatedAccountsUsage,
  formatAccountUnits,
} = require("../src/accounts/accountVault");
const { readAppStorageEmail, writeAppStorageEmail } = require("../src/accounts/credentialBridge");
const { parseGetUserStatusResponse } = require("../src/quotaFetcher");
const { QuotaAlertEvaluator } = require("../src/quotaAlerts");
const { QuotaBurnRateTracker } = require("../src/burnRate");

function testParseGetUserStatus() {
  const parsed = parseGetUserStatusResponse(
    JSON.stringify({
      userStatus: {
        email: "alice@example.com",
        name: "Alice",
        profilePictureUrl: "https://example.com/a.png",
        planStatus: { planInfo: { teamsTier: "TEAMS_TIER_PRO" } },
      },
    })
  );
  assert.strictEqual(parsed.email, "alice@example.com");
  assert.strictEqual(parsed.name, "Alice");
  assert.strictEqual(parsed.plan, "Pro");
  assert.strictEqual(parsed.profilePictureUrl, "https://example.com/a.png");
}

function testVaultEncryptedSwitchAndCrossCheck() {
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "orbithud-vault-test-"));
  try {
    const appStoragePath = path.join(tmpDir, "app_storage.json");
    fs.writeFileSync(
      appStoragePath,
      JSON.stringify({ otherKey: 42, "jetski.onboarding.lastLoginUsername": "init@example.com" }),
      "utf8"
    );

    let liveCred = JSON.stringify({ token: "tok_a_1", id_token_email: "alice@example.com" });
    const mockBridge = {
      readActiveCredential: () => liveCred,
      writeActiveCredential: (raw) => {
        liveCred = raw;
        return true;
      },
      readAppStorageEmail: (p) => readAppStorageEmail(p),
      writeAppStorageEmail: (e, p) => writeAppStorageEmail(e, p),
    };

    // Mock Electron safeStorage (base64 xor/prefix)
    const mockSafeStorage = () => ({
      isEncryptionAvailable: () => true,
      encryptString: (str) => Buffer.from(`ENC:${str}`, "utf8"),
      decryptString: (buf) => {
        const s = buf.toString("utf8");
        if (!s.startsWith("ENC:")) throw new Error("bad cipher");
        return s.slice(4);
      },
    });

    const sessionsPath = path.join(tmpDir, "sessions.enc.json");
    const vault = new AntigravityAccountVault({
      indexPath: path.join(tmpDir, "accounts.json"),
      sessionsPath,
      appStoragePath,
      credentialBridge: mockBridge,
      safeStorageProvider: mockSafeStorage,
    });

    const p1 = vault.snapshotCurrentAccount({
      label: "Work",
      userStatus: { email: "alice@example.com", name: "Alice", plan: "Pro" },
    });
    assert.strictEqual(p1.isActive, true);

    // Ensure raw token is NOT stored in plaintext on disk
    const rawSessionsDisk = fs.readFileSync(sessionsPath, "utf8");
    assert.strictEqual(rawSessionsDisk.includes("tok_a_1"), false);

    // Add second account
    liveCred = JSON.stringify({ token: "tok_b_1", id_token_email: "bob@example.com" });
    const p2 = vault.snapshotCurrentAccount({
      label: "Personal",
      userStatus: { email: "bob@example.com", name: "Bob", plan: "Free" },
    });
    assert.strictEqual(p2.isActive, true);

    // Fast-path
    const fast = vault.performAtomicCredentialSwitch(p2.id);
    assert.strictEqual(fast.alreadyActive, true);

    // Switch to p1 with refreshed p2 token
    liveCred = JSON.stringify({ token: "tok_b_2", id_token_email: "bob@example.com" });
    const switched = vault.performAtomicCredentialSwitch(p1.id);
    assert.strictEqual(switched.alreadyActive, false);
    assert.strictEqual(JSON.parse(liveCred).token, "tok_a_1");
    assert.strictEqual(readAppStorageEmail(appStoragePath), "alice@example.com");

    // Preserve unrelated keys in app_storage.json
    const appStorageObj = JSON.parse(fs.readFileSync(appStoragePath, "utf8"));
    assert.strictEqual(appStorageObj.otherKey, 42);

    // Cannot delete active p1
    assert.throws(() => vault.removeProfile(p1.id), /Cannot delete currently active account/);

    // Switch to p2 while liveCred was tampered with (rogue email) -> must NOT pollute p1 backup
    liveCred = JSON.stringify({ token: "tok_rogue", id_token_email: "rogue@example.com" });
    vault.performAtomicCredentialSwitch(p2.id);
    assert.strictEqual(JSON.parse(liveCred).token, "tok_b_2");
    vault.performAtomicCredentialSwitch(p1.id);
    assert.strictEqual(JSON.parse(liveCred).token, "tok_a_1");
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
}

function testResetProjectionAndStandbySelection() {
  const nowMs = Date.now();
  const profiles = [
    {
      id: "a",
      label: "Active",
      email: "a@example.com",
      isActive: true,
      fiveHourFraction: 0.04,
      fiveHourResetTime: new Date(nowMs + 3600_000).toISOString(),
      weeklyFraction: 0.8,
      weeklyResetTime: new Date(nowMs + 3600_000).toISOString(),
    },
    {
      id: "b",
      label: "Refilled",
      email: "b@example.com",
      isActive: false,
      fiveHourFraction: 0.0,
      fiveHourResetTime: new Date(nowMs - 60_000).toISOString(),
      weeklyFraction: 0.6,
      weeklyResetTime: new Date(nowMs + 3600_000).toISOString(),
    },
    {
      id: "c",
      label: "CooldownWk",
      email: "c@example.com",
      isActive: false,
      fiveHourFraction: 0.9,
      fiveHourResetTime: new Date(nowMs + 3600_000).toISOString(),
      weeklyFraction: 0.05,
      weeklyResetTime: new Date(nowMs + 3600_000).toISOString(),
    },
  ];
  const best = AntigravityAccountVault.selectBestStandbyCandidate(profiles, nowMs);
  assert.ok(best);
  assert.strictEqual(best.id, "b");
  assert.strictEqual(best.effectiveFiveHourPercent, 100);
}

function testAlertAndBurnRateGroupReset() {
  const evaluator = new QuotaAlertEvaluator();
  const cfg = { enabled: true, lowThresholdPercent: 20, notifyOnReset: true };
  const t0 = Date.now();

  const agyLow = {
    id: "Gemini Models",
    providerId: "antigravity",
    displayName: "Gemini Models",
    buckets: [{ id: "gemini-5h", window: "5h", remainingFraction: 0.05 }],
  };
  const claudeLow = {
    id: "claude-code::primary",
    providerId: "claude-code",
    displayName: "Claude Code",
    buckets: [{ id: "five_hour", window: "5h", remainingFraction: 0.05 }],
  };

  evaluator.evaluate([agyLow, claudeLow], cfg, t0);
  evaluator.resetGroupIds(["Gemini Models"]);

  const agyFull = { ...agyLow, buckets: [{ id: "gemini-5h", window: "5h", remainingFraction: 1.0 }] };
  const claudeFull = { ...claudeLow, buckets: [{ id: "five_hour", window: "5h", remainingFraction: 1.0 }] };
  const events = evaluator.evaluate([agyFull, claudeFull], cfg, t0 + 5000);
  assert.strictEqual(events.length, 1);
  assert.strictEqual(events[0].groupId, "claude-code::primary");

  const tracker = new QuotaBurnRateTracker(null, { loadExisting: false });
  tracker.record([agyLow, claudeLow], t0);
  assert.strictEqual(tracker.clearSamplesForGroupIds(["Gemini Models"], false), true);
}

testParseGetUserStatus();
testVaultEncryptedSwitchAndCrossCheck();
testResetProjectionAndStandbySelection();
testAlertAndBurnRateGroupReset();

(function testAggregatedAccountsUsage() {
  const nowMs = Date.now();
  assert.strictEqual(computeAggregatedAccountsUsage([], nowMs), null);

  const expiredReset = new Date(nowMs - 120_000).toISOString();
  const soonerReset = new Date(nowMs + (2 * 3600 + 15 * 60) * 1000).toISOString();
  const laterReset = new Date(nowMs + 4 * 3600 * 1000).toISOString();
  const weeklyReset = new Date(nowMs + (3 * 86400 + 5 * 3600) * 1000).toISOString();

  const profiles = [
    {
      id: "cooldown",
      label: "Backup",
      email: "backup@example.com",
      isActive: false,
      fiveHourFraction: 0.05,
      fiveHourResetTime: soonerReset,
      weeklyFraction: 0.5,
      weeklyResetTime: weeklyReset,
    },
    {
      id: "relogin",
      label: "Expired",
      email: "expired@example.com",
      isActive: false,
      fiveHourFraction: 0.9,
      fiveHourResetTime: laterReset,
      weeklyFraction: 0.9,
      weeklyResetTime: weeklyReset,
      needsRelogin: true,
    },
    {
      id: "refilled",
      label: "Personal",
      email: "personal@example.com",
      isActive: false,
      fiveHourFraction: 0.0,
      fiveHourResetTime: expiredReset,
      weeklyFraction: 0.6,
      weeklyResetTime: weeklyReset,
    },
    {
      id: "active",
      label: "Work",
      email: "work@example.com",
      isActive: true,
      fiveHourFraction: 0.4,
      fiveHourResetTime: laterReset,
      weeklyFraction: 0.8,
      weeklyResetTime: weeklyReset,
    },
  ];

  const agg = computeAggregatedAccountsUsage(profiles, nowMs);
  assert.ok(agg);
  assert.strictEqual(agg.totalAccounts, 4);
  assert.strictEqual(agg.activeCount, 1);
  assert.strictEqual(agg.readyCount, 1);
  assert.strictEqual(agg.cooldownCount, 1);
  assert.strictEqual(agg.needsReloginCount, 1);
  assert.strictEqual(agg.usableAccountsCount, 3);
  assert.ok(Math.abs(agg.fiveHourRemainingSum - 1.45) < 0.0001);
  assert.strictEqual(agg.fiveHourAveragePercent, 36);
  assert.strictEqual(agg.weeklyAveragePercent, 48);
  assert.strictEqual(agg.formattedFiveHourPool, "1.5/4");
  assert.strictEqual(agg.formattedWeeklyPool, "1.9/4");
  assert.strictEqual(agg.formattedNextFiveHourReset, "2h 15m");
  assert.strictEqual(agg.formattedNextWeeklyReset, "3d 5h");
  assert.deepStrictEqual(
    agg.accounts.map((a) => a.id),
    ["active", "refilled", "cooldown", "relogin"]
  );
  assert.strictEqual(formatAccountUnits(2.0), "2");
  assert.strictEqual(formatAccountUnits(2.25), "2.3");
})();

// Test login-race & stale-email guard in syncActiveSessionDetailed
(function testSyncActiveSessionLoginRace() {
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "orbithud-sync-race-"));
  try {
    let liveCred = JSON.stringify({ token: "tok_1", id_token_email: "one@example.com" });
    const mockBridge = {
      readActiveCredential: () => liveCred,
      writeActiveCredential: (raw) => { liveCred = raw; return true; },
      readAppStorageEmail: () => null,
      writeAppStorageEmail: () => true,
    };
    const vault = new AntigravityAccountVault({
      indexPath: path.join(tmpDir, "accounts.json"),
      sessionsPath: path.join(tmpDir, "sessions.json"),
      credentialBridge: mockBridge,
      allowUnencryptedForTests: true,
    });
    vault.snapshotCurrentAccount({ userStatus: { email: "one@example.com", plan: "Pro" } });

    const status2 = { email: "two@example.com", name: "Two", plan: "Free" };
    const staleRes = vault.syncActiveSessionDetailed({ userStatus: status2, syncCredentialFromOS: true });
    assert.strictEqual(staleRes.savedEmailInVault, false);
    assert.strictEqual(staleRes.credentialOutcome, "stale_email");
    assert.strictEqual(staleRes.profiles.length, 1);

    liveCred = null;
    const notFoundRes = vault.syncActiveSessionDetailed({ userStatus: status2, syncCredentialFromOS: true });
    assert.strictEqual(notFoundRes.savedEmailInVault, false);
    assert.strictEqual(notFoundRes.credentialOutcome, "not_found");

    liveCred = JSON.stringify({ token: "tok_2", id_token_email: "two@example.com" });
    const savedRes = vault.syncActiveSessionDetailed({ userStatus: status2, syncCredentialFromOS: true });
    assert.strictEqual(savedRes.savedEmailInVault, true);
    assert.strictEqual(savedRes.credentialOutcome, "saved");
    assert.strictEqual(savedRes.profiles.length, 2);
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
})();

console.log("All accountSwitcher.test.js assertions passed!");
