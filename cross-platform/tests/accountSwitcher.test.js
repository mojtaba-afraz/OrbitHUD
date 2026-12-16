"use strict";

const assert = require("node:assert");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const {
  ACCOUNT_ICON_PRESETS,
  ACCOUNT_COLOR_PRESETS,
  AntigravityAccountVault,
  sortProfilesByWorthwhileness,
  computeAggregatedAccountsUsage,
  formatAccountUnits,
} = require("../src/accounts/accountVault");
const {
  UNIFIED_ACCOUNT,
  LEGACY_ACCOUNT,
  WIN_TARGETS,
  APP_STORAGE_PRIMARY_EMAIL_KEY,
  APP_STORAGE_LEGACY_EMAIL_KEY,
  parseSessionPayload,
  payloadHasUnifiedFlag,
  adaptPayloadForUnifiedSession,
  decodeWinCredBlob,
  decodeDarwinSecurityPasswordOutput,
  buildDarwinSecurityInteractiveAddCommand,
  parseWinWriteOutput,
  verifyWrittenCredential,
  readAppStorageEmail,
  writeAppStorageEmail,
} = require("../src/accounts/credentialBridge");
const { parseLanguageServerProcesses } = require("../src/accounts/appLifecycle");
const { parseGetUserStatusResponse } = require("../src/quotaFetcher");
const { QuotaAlertEvaluator } = require("../src/quotaAlerts");
const { QuotaBurnRateTracker } = require("../src/burnRate");

function testParseGetUserStatusAndUserTierPriority() {
  // Legacy fallback when userTier is absent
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

  // Real Free account where planStatus.planInfo misleadingly says TEAMS_TIER_PRO / "Pro",
  // while userTier.id reports "free-tier" -> MUST resolve to "Free"!
  const freeTierParsed = parseGetUserStatusResponse(
    JSON.stringify({
      userStatus: {
        email: "freeuser@example.com",
        name: "Free User",
        userTier: { id: "free-tier", name: "Antigravity Free" },
        planStatus: {
          planInfo: {
            planName: "Pro",
            teamsTier: "TEAMS_TIER_PRO",
          },
        },
      },
    })
  );
  assert.strictEqual(freeTierParsed.plan, "Free");

  // Google AI Pro & Ultra tiers
  const proTierParsed = parseGetUserStatusResponse(
    JSON.stringify({
      userStatus: {
        email: "pro@example.com",
        userTier: { id: "g1-pro-tier", name: "Google AI Pro" },
      },
    })
  );
  assert.strictEqual(proTierParsed.plan, "Pro");

  const ultraTierParsed = parseGetUserStatusResponse(
    JSON.stringify({
      userStatus: {
        email: "ultra@example.com",
        userTier: { id: "g1-ultra-tier", name: "Google AI Ultra" },
      },
    })
  );
  assert.strictEqual(ultraTierParsed.plan, "Ultra");
}

function testGoKeyringAndCredentialDecoders() {
  const innerJson = JSON.stringify({
    token: "ya29.real_agy_token",
    auth_method: "google_oauth",
    writer_id: "agy-desktop",
  });
  const goKeyringRaw = `go-keyring-base64:${Buffer.from(innerJson, "utf8").toString("base64")}`;
  const parsed = parseSessionPayload(goKeyringRaw);
  assert.ok(parsed);
  assert.strictEqual(parsed.rawJson, goKeyringRaw);
  assert.strictEqual(parsed.hasToken, true);
  assert.strictEqual(parsed.email, null);

  // Nested token structure
  const nested = parseSessionPayload(
    JSON.stringify({
      state: { oauth: { refresh_token: "1//nested_refresh" }, user: { email: "nested@example.com" } },
    })
  );
  assert.ok(nested);
  assert.strictEqual(nested.hasToken, true);
  assert.strictEqual(nested.email, "nested@example.com");

  // Opaque secret accepted, empty {} rejected
  const opaque = parseSessionPayload("opaque_token_secret_payload_12345");
  assert.ok(opaque && opaque.hasToken === true);
  assert.strictEqual(parseSessionPayload("{}"), null);
  assert.strictEqual(parseSessionPayload("go-keyring-base64:"), null);

  // Windows UTF-16LE & UTF-8 credential blob decoder
  const utf16Buf = Buffer.from(goKeyringRaw, "utf16le");
  assert.strictEqual(decodeWinCredBlob(utf16Buf), goKeyringRaw);
  const utf8Buf = Buffer.from(goKeyringRaw, "utf8");
  assert.strictEqual(decodeWinCredBlob(utf8Buf), goKeyringRaw);

  // macOS hex output decoder
  const hexOut = Buffer.from(goKeyringRaw, "utf8").toString("hex");
  assert.strictEqual(decodeDarwinSecurityPasswordOutput(hexOut), goKeyringRaw);
}

function testAppStorageAgyAndJetskiKeys() {
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "orbithud-appstorage-"));
  try {
    const storagePath = path.join(tmpDir, "app_storage.json");
    // Legacy-only file falls back to jetski key
    fs.writeFileSync(
      storagePath,
      JSON.stringify({
        keepMe: true,
        [APP_STORAGE_LEGACY_EMAIL_KEY]: "legacy@example.com",
      }),
      "utf8"
    );
    assert.strictEqual(readAppStorageEmail(storagePath), "legacy@example.com");

    // Writing updates agy.onboarding.lastLoginUsername and keeps existing legacy key in sync
    assert.strictEqual(writeAppStorageEmail("modern@example.com", storagePath), true);
    const updated = JSON.parse(fs.readFileSync(storagePath, "utf8"));
    assert.strictEqual(updated[APP_STORAGE_PRIMARY_EMAIL_KEY], "modern@example.com");
    assert.strictEqual(updated[APP_STORAGE_LEGACY_EMAIL_KEY], "modern@example.com");
    assert.strictEqual(updated.keepMe, true);
    assert.strictEqual(readAppStorageEmail(storagePath), "modern@example.com");

    // Clearing removes login email keys without touching unrelated settings
    assert.strictEqual(writeAppStorageEmail(null, storagePath), true);
    assert.strictEqual(readAppStorageEmail(storagePath), null);
    const afterClear = JSON.parse(fs.readFileSync(storagePath, "utf8"));
    assert.strictEqual(afterClear.keepMe, true);
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
}

function testVaultEncryptedSwitchActiveFlagAndLocalClear() {
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "orbithud-vault-test-"));
  try {
    const appStoragePath = path.join(tmpDir, "app_storage.json");
    fs.writeFileSync(
      appStoragePath,
      JSON.stringify({ otherKey: 42, [APP_STORAGE_PRIMARY_EMAIL_KEY]: "alice@example.com" }),
      "utf8"
    );

    const makeGoKeyring = (tok) =>
      `go-keyring-base64:${Buffer.from(JSON.stringify({ token: tok, auth_method: "oauth" }), "utf8").toString("base64")}`;

    let liveCred = makeGoKeyring("tok_a_1");
    const mockBridge = {
      readActiveCredential: () => liveCred,
      writeActiveCredential: (raw) => {
        liveCred = raw;
        return true;
      },
      clearActiveCredential: () => {
        liveCred = null;
        return true;
      },
      readAppStorageEmail: (p) => readAppStorageEmail(p),
      writeAppStorageEmail: (e, p) => writeAppStorageEmail(e, p),
    };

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

    // Add second account (go-keyring payload without inline email!)
    liveCred = makeGoKeyring("tok_b_1");
    writeAppStorageEmail("bob@example.com", appStoragePath);
    const p2 = vault.snapshotCurrentAccount({
      label: "Personal",
      userStatus: { email: "bob@example.com", name: "Bob", plan: "Free" },
    });
    assert.strictEqual(p2.isActive, true);

    // Fast-path
    const fast = vault.performAtomicCredentialSwitch(p2.id);
    assert.strictEqual(fast.alreadyActive, true);

    // Switch to p1 while p2 has a refreshed go-keyring token (no inline email, relies on app_storage!)
    liveCred = makeGoKeyring("tok_b_2");
    const switched = vault.performAtomicCredentialSwitch(p1.id);
    assert.strictEqual(switched.alreadyActive, false);
    assert.strictEqual(liveCred, makeGoKeyring("tok_a_1"));
    assert.strictEqual(readAppStorageEmail(appStoragePath), "alice@example.com");

    // REGRESSION TEST: syncActiveSessionDetailed after switch MUST keep p1.isActive === true
    // (previously object spread overwrote isActive back to false, showing Switch on BOTH accounts!)
    const afterSync = vault.syncActiveSessionDetailed({
      userStatus: { email: "alice@example.com", name: "Alice", plan: "Pro" },
      syncCredentialFromOS: false,
    });
    const activeProfiles = afterSync.profiles.filter((p) => p.isActive);
    assert.strictEqual(activeProfiles.length, 1);
    assert.strictEqual(activeProfiles[0].id, p1.id);

    // Verify outgoing go-keyring backup saved tok_b_2 for p2, and rogue app_storage email does NOT pollute p1
    liveCred = makeGoKeyring("tok_rogue");
    writeAppStorageEmail("rogue@example.com", appStoragePath);
    vault.performAtomicCredentialSwitch(p2.id);
    assert.strictEqual(liveCred, makeGoKeyring("tok_b_2"));
    vault.performAtomicCredentialSwitch(p1.id);
    assert.strictEqual(liveCred, makeGoKeyring("tok_a_1"));

    // Test local session clear (zero-revocation Add Account flow) & reapplyVaultSessionToActive
    vault.clearActiveLocalSession();
    assert.strictEqual(liveCred, null);
    assert.strictEqual(readAppStorageEmail(appStoragePath), null);
    assert.strictEqual(vault.listProfiles().every((p) => !p.isActive), true);

    const reapplied = vault.reapplyVaultSessionToActive(p2.id);
    assert.strictEqual(reapplied.id, p2.id);
    assert.strictEqual(liveCred, makeGoKeyring("tok_b_2"));
    assert.strictEqual(readAppStorageEmail(appStoragePath), "bob@example.com");
    assert.strictEqual(vault.listProfiles().find((p) => p.id === p2.id)?.isActive, true);

    // Test custom appearance persistence & sanitization
    assert.strictEqual(ACCOUNT_ICON_PRESETS.length, 16);
    assert.strictEqual(ACCOUNT_COLOR_PRESETS.length, 6);
    const customized = vault.updateProfileAppearance(p2.id, {
      label: "Rocket Account",
      iconName: "rocket",
      iconColor: "indigo",
    });
    assert.strictEqual(customized.label, "Rocket Account");
    assert.strictEqual(customized.iconName, "rocket");
    assert.strictEqual(customized.iconColor, "indigo");

    // Invalid preset IDs sanitize cleanly to null
    const sanitized = vault.updateProfileAppearance(p2.id, {
      label: "   ",
      iconName: "unknown_icon",
      iconColor: "neon_pink",
    });
    assert.strictEqual(sanitized.label, "bob@example.com");
    assert.strictEqual(sanitized.iconName, null);
    assert.strictEqual(sanitized.iconColor, null);

    // Cannot delete active p2
    assert.throws(() => vault.removeProfile(p2.id), /Cannot delete currently active account/);
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
}

function testWorthwhilenessSortingAndResetUrgency() {
  const nowMs = Date.now();
  const inHours = (h) => new Date(nowMs + h * 3600_000).toISOString();

  // 1. Depleted 0% Active account MUST move below ready accounts;
  //    among ready accounts, urgent expiring Weekly quota (8h left) outranks far Weekly reset (6d left).
  const profiles = [
    {
      id: "active_depleted",
      label: "Depleted Active",
      email: "a@example.com",
      isActive: true,
      fiveHourFraction: 0.0,
      fiveHourResetTime: inHours(3),
      weeklyFraction: 0.55,
      weeklyResetTime: inHours(120),
    },
    {
      id: "steady_ready",
      label: "Steady Ready",
      email: "b@example.com",
      isActive: false,
      fiveHourFraction: 0.72,
      fiveHourResetTime: inHours(4),
      weeklyFraction: 0.72,
      weeklyResetTime: inHours(144), // 6 days left
    },
    {
      id: "urgent_weekly",
      label: "Expiring Weekly",
      email: "c@example.com",
      isActive: false,
      fiveHourFraction: 0.68,
      fiveHourResetTime: inHours(2),
      weeklyFraction: 0.68,
      weeklyResetTime: inHours(8), // Resets in 8h -> use before losing!
    },
    {
      id: "cooldown_sooner",
      label: "Wakes Soon",
      email: "d@example.com",
      isActive: false,
      fiveHourFraction: 0.0,
      fiveHourResetTime: inHours(0.5), // Wakes in 30m
      weeklyFraction: 0.8,
      weeklyResetTime: inHours(100),
    },
    {
      id: "relogin_last",
      label: "Needs Relogin",
      email: "e@example.com",
      isActive: false,
      needsRelogin: true,
      fiveHourFraction: 1.0,
      weeklyFraction: 1.0,
    },
  ];

  const sorted = sortProfilesByWorthwhileness(profiles, nowMs);
  assert.deepStrictEqual(
    sorted.map((p) => p.id),
    [
      "urgent_weekly",
      "steady_ready",
      "cooldown_sooner",
      "active_depleted",
      "relogin_last",
    ]
  );
  assert.strictEqual(sorted[0].isRecommended, true);
  assert.strictEqual(sorted[1].isRecommended, false);
  assert.strictEqual(sorted[2].isRecommended, false);

  // Standby candidate for Smart Switch picks the exact same #1 worthwhile account
  const standby = AntigravityAccountVault.selectBestStandbyCandidate(profiles, nowMs);
  assert.ok(standby);
  assert.strictEqual(standby.id, "urgent_weekly");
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

testParseGetUserStatusAndUserTierPriority();
testGoKeyringAndCredentialDecoders();
testAppStorageAgyAndJetskiKeys();
testVaultEncryptedSwitchActiveFlagAndLocalClear();
testWorthwhilenessSortingAndResetUrgency();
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
      iconName: "rocket",
      iconColor: "cyan",
      plan: "Free",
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
      iconName: "briefcase",
      iconColor: "emerald",
      plan: "Pro",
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
  // Pure value order: refilled (100% 5h, 60% Wk => bottleneck 60%) outranks active (40% 5h, 80% Wk => bottleneck 40%)!
  assert.deepStrictEqual(
    agg.accounts.map((a) => a.id),
    ["refilled", "active", "cooldown", "relogin"]
  );
  assert.strictEqual(agg.accounts[0].isRecommended, true);
  assert.strictEqual(agg.accounts[0].iconName, "rocket");
  assert.strictEqual(agg.accounts[0].iconColor, "cyan");
  assert.strictEqual(agg.accounts[1].isRecommended, false);
  assert.strictEqual(formatAccountUnits(2.0), "2");
  assert.strictEqual(formatAccountUnits(2.25), "2.3");
})();

// Test login-race & stale-email guard in syncActiveSessionDetailed (including go-keyring + app_storage fallback)
(function testSyncActiveSessionLoginRace() {
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "orbithud-sync-race-"));
  try {
    let liveCred = `go-keyring-base64:${Buffer.from(JSON.stringify({ token: "tok_1" })).toString("base64")}`;
    let storedEmail = "one@example.com";
    const mockBridge = {
      readActiveCredential: () => liveCred,
      writeActiveCredential: (raw) => { liveCred = raw; return true; },
      readAppStorageEmail: () => storedEmail,
      writeAppStorageEmail: (e) => { storedEmail = e; return true; },
    };
    const vault = new AntigravityAccountVault({
      indexPath: path.join(tmpDir, "accounts.json"),
      sessionsPath: path.join(tmpDir, "sessions.json"),
      credentialBridge: mockBridge,
      allowUnencryptedForTests: true,
    });
    vault.snapshotCurrentAccount({ userStatus: { email: "one@example.com", plan: "Pro" } });

    const status2 = { email: "two@example.com", name: "Two", plan: "Free" };
    // storedEmail is still "one@example.com" -> must detect stale_email even for go-keyring payload!
    const staleRes = vault.syncActiveSessionDetailed({ userStatus: status2, syncCredentialFromOS: true });
    assert.strictEqual(staleRes.savedEmailInVault, false);
    assert.strictEqual(staleRes.credentialOutcome, "stale_email");
    assert.strictEqual(staleRes.profiles.length, 1);

    liveCred = null;
    const notFoundRes = vault.syncActiveSessionDetailed({ userStatus: status2, syncCredentialFromOS: true });
    assert.strictEqual(notFoundRes.savedEmailInVault, false);
    assert.strictEqual(notFoundRes.credentialOutcome, "not_found");

    liveCred = `go-keyring-base64:${Buffer.from(JSON.stringify({ token: "tok_2" })).toString("base64")}`;
    storedEmail = "two@example.com";
    const savedRes = vault.syncActiveSessionDetailed({ userStatus: status2, syncCredentialFromOS: true });
    assert.strictEqual(savedRes.savedEmailInVault, true);
    assert.strictEqual(savedRes.credentialOutcome, "saved");
    assert.strictEqual(savedRes.profiles.length, 2);
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
})();

// Test strict email-mismatch guards, read-back verification, security -i sizing, and LS process detection
(function testSwitchIntegrityAndLifecycleGuards() {
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "orbithud-integrity-"));
  try {
    const credA = `go-keyring-base64:${Buffer.from(
      JSON.stringify({ token: { access_token: "tok_a", refresh_token: "ref_a" }, id_token_email: "alice@example.com" })
    ).toString("base64")}`;
    const credB = `go-keyring-base64:${Buffer.from(
      JSON.stringify({ token: { access_token: "tok_b", refresh_token: "ref_b" }, id_token_email: "bob@example.com" })
    ).toString("base64")}`;

    let liveCred = credA;
    let storedEmail = "alice@example.com";
    const mockBridge = {
      readActiveCredential: () => liveCred,
      writeActiveCredential: (raw) => { liveCred = raw; return true; },
      clearActiveCredential: () => { liveCred = null; return true; },
      readAppStorageEmail: () => storedEmail,
      writeAppStorageEmail: (e) => { storedEmail = e; return true; },
    };

    const vault = new AntigravityAccountVault({
      indexPath: path.join(tmpDir, "accounts.json"),
      sessionsPath: path.join(tmpDir, "sessions.json"),
      credentialBridge: mockBridge,
      allowUnencryptedForTests: true,
    });

    // 1. snapshotCurrentAccount rejects live userStatus vs Keychain id_token_email mismatch
    assert.throws(
      () => vault.snapshotCurrentAccount({ userStatus: { email: "bob@example.com", plan: "Pro" } }),
      /mismatch/i
    );
    assert.strictEqual(vault.listProfiles().length, 0);

    // 2. Valid snapshots succeed
    const pA = vault.snapshotCurrentAccount({ label: "Alice", userStatus: { email: "alice@example.com", plan: "Pro" } });
    liveCred = credB;
    storedEmail = "bob@example.com";
    const pB = vault.snapshotCurrentAccount({ label: "Bob", userStatus: { email: "bob@example.com", plan: "Free" } });
    assert.strictEqual(pB.isActive, true);

    // 3. Polluted vault slot (pA overwritten with credB) must be caught and marked needsRelogin
    vault._writeVaultSession(pA.id, credB);
    assert.throws(() => vault.performAtomicCredentialSwitch(pA.id), /mismatch/i);
    assert.strictEqual(vault.listProfiles().find((p) => p.id === pA.id).needsRelogin, true);
    assert.strictEqual(liveCred, credB);

    assert.throws(() => vault.reapplyVaultSessionToActive(pA.id), /mismatch/i);

    // 4. markProfileNeedsRelogin and setActiveProfileByEmail reconcile state accurately
    vault.markProfileNeedsRelogin(pB.id);
    assert.strictEqual(vault.listProfiles().find((p) => p.id === pB.id).needsRelogin, true);
    assert.strictEqual(vault.listProfiles().find((p) => p.id === pB.id).isActive, false);
    const reconciled = vault.setActiveProfileByEmail("alice@example.com");
    assert.strictEqual(reconciled.find((p) => p.id === pA.id).isActive, true);
    assert.strictEqual(reconciled.find((p) => p.id === pB.id).isActive, false);

    // 5. Credential write read-back verification & Darwin security -i 3800-byte line limit
    assert.strictEqual(verifyWrittenCredential(credA, credA).ok, true);
    assert.strictEqual(verifyWrittenCredential(credA, credB).ok, false);
    assert.strictEqual(verifyWrittenCredential(credA, null).ok, false);

    const normalCmd = buildDarwinSecurityInteractiveAddCommand("go-keyring-base64:" + "A".repeat(800));
    assert.ok(normalCmd && normalCmd.includes(" -X ") && Buffer.byteLength(normalCmd, "utf8") <= 3800);

    const mediumCmd = buildDarwinSecurityInteractiveAddCommand("go-keyring-base64:" + "B".repeat(2500));
    assert.ok(mediumCmd && mediumCmd.includes(" -w ") && Buffer.byteLength(mediumCmd, "utf8") <= 3800);

    const hugeCmd = buildDarwinSecurityInteractiveAddCommand("C".repeat(4500));
    assert.strictEqual(hugeCmd, null);

    // 6. Language server process detection matches Antigravity LS and excludes OrbitHUD / unrelated LS
    const psOut = [
      "  739 /Applications/OrbitHUD.app/Contents/MacOS/OrbitHUD",
      "39133 /Applications/Antigravity.app/Contents/MacOS/Antigravity",
      "39897 /Applications/Antigravity.app/Contents/Resources/bin/language_server --standalone --override_ide_name antigravity --subclient_type hub",
      "41002 /Applications/Antigravity IDE.app/Contents/Resources/bin/language_server --subclient_type ide",
      "55100 /usr/local/bin/language_server --override_ide_name vscode",
    ].join("\n");
    const lsProcs = parseLanguageServerProcesses(psOut, new Set([739]));
    assert.deepStrictEqual(
      lsProcs.map((p) => p.pid),
      [39897, 41002]
    );

    // 7. Unified session adaptation (`antigravity-unified` slot)
    assert.strictEqual(UNIFIED_ACCOUNT, "antigravity-unified");
    assert.strictEqual(LEGACY_ACCOUNT, "antigravity");
    assert.ok(WIN_TARGETS.includes("gemini:antigravity-unified"));
    assert.strictEqual(payloadHasUnifiedFlag(credA), false);
    const adaptedUnified = adaptPayloadForUnifiedSession(credA);
    assert.strictEqual(payloadHasUnifiedFlag(adaptedUnified), true);
    const parsedUnified = parseSessionPayload(adaptedUnified);
    assert.strictEqual(parsedUnified.email, "alice@example.com");
    assert.strictEqual(parsedUnified.hasToken, true);
    assert.strictEqual(adaptPayloadForUnifiedSession(adaptedUnified), adaptedUnified);

    const unifiedDarwinCmd = buildDarwinSecurityInteractiveAddCommand(
      adaptedUnified,
      3800,
      UNIFIED_ACCOUNT
    );
    assert.ok(unifiedDarwinCmd && unifiedDarwinCmd.includes('-a "antigravity-unified"'));

    // 8. Windows write output parser preserves both ok and wroteUnified flags
    assert.deepStrictEqual(parseWinWriteOutput("True|True"), { ok: true, wroteUnified: true });
    assert.deepStrictEqual(parseWinWriteOutput("True|False"), { ok: true, wroteUnified: false });
    assert.deepStrictEqual(parseWinWriteOutput("False|True"), { ok: false, wroteUnified: true });
    assert.deepStrictEqual(parseWinWriteOutput(""), { ok: false, wroteUnified: false });
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
})();

console.log("All accountSwitcher.test.js assertions passed!");
