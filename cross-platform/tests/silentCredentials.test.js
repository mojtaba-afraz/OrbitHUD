"use strict";

// Prompt-free credential discovery for Claude Code + GitHub Copilot on macOS, Windows and Linux.
// No real Keychain / gh process is touched: every OS call goes through an injected fake.

const assert = require("assert");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");

const {
  decodeSecureStoreOutput,
  readDarwinKeychainSecret,
  readGhAuthToken,
  findGhBinary,
  getGhBinaryCandidates,
  SecureTokenCache,
  BACKGROUND_TIMEOUT_MS,
  INTERACTIVE_TIMEOUT_MS,
} = require("../src/providers/silentCredentials");
const claude = require("../src/providers/claudeCodeProvider");
const copilot = require("../src/providers/githubCopilotProvider");

function tmpHome() {
  return fs.mkdtempSync(path.join(os.tmpdir(), "orbithud-silent-"));
}

function fakeExec(handler) {
  const calls = [];
  const exec = async (file, args, options) => {
    calls.push({ file, args, options });
    return handler(file, args, options);
  };
  exec.calls = calls;
  return exec;
}

function exitError(code) {
  const err = new Error(`exit ${code}`);
  err.code = code;
  return err;
}

(async () => {
  // ---- decodeSecureStoreOutput ----
  {
    const json = '{"claudeAiOauth":{"accessToken":"sk-x"}}';
    assert.strictEqual(decodeSecureStoreOutput(Buffer.from(json).toString("hex") + "\n"), json);
    const goKeyring = "go-keyring-base64:" + Buffer.from("gho_abc").toString("base64");
    assert.strictEqual(decodeSecureStoreOutput(goKeyring), "gho_abc");
    assert.strictEqual(decodeSecureStoreOutput(Buffer.from(goKeyring).toString("hex")), "gho_abc");
    const legacyHex = "ab12".repeat(10); // 40-char legacy GitHub token must stay literal
    assert.strictEqual(decodeSecureStoreOutput(legacyHex), legacyHex);
    assert.strictEqual(decodeSecureStoreOutput("  \n"), null);
    console.log("  ✓ secure-store output decoding (hex + go-keyring) passed");
  }

  // ---- readDarwinKeychainSecret: uses /usr/bin/security, maps exit codes, timeouts ----
  {
    const ok = fakeExec(() => ({ error: null, stdout: "secret-value\n" }));
    assert.deepStrictEqual(await readDarwinKeychainSecret("svc", { exec: ok }), { status: "found", value: "secret-value" });
    assert.strictEqual(ok.calls[0].file, "/usr/bin/security");
    assert.deepStrictEqual(ok.calls[0].args, ["find-generic-password", "-s", "svc", "-w"]);
    assert.strictEqual(ok.calls[0].options.timeout, BACKGROUND_TIMEOUT_MS);

    const interactive = fakeExec(() => ({ error: null, stdout: "x" }));
    await readDarwinKeychainSecret("svc", { exec: interactive, interactive: true });
    assert.strictEqual(interactive.calls[0].options.timeout, INTERACTIVE_TIMEOUT_MS);

    const missing = fakeExec(() => ({ error: exitError(44), stdout: "" }));
    assert.strictEqual((await readDarwinKeychainSecret("svc", { exec: missing })).status, "notFound");

    const deniedExit = fakeExec(() => ({ error: exitError(51), stdout: "" }));
    assert.strictEqual((await readDarwinKeychainSecret("svc", { exec: deniedExit })).status, "denied");

    const timedOut = fakeExec(() => {
      const e = new Error("timeout");
      e.killed = true;
      e.signal = "SIGTERM";
      return { error: e, stdout: "" };
    });
    // A timeout (busy securityd right after login) is transient, not a denial
    assert.strictEqual((await readDarwinKeychainSecret("svc", { exec: timedOut })).status, "unavailable");
    console.log("  ✓ macOS /usr/bin/security reader passed");
  }

  // ---- gh binary discovery per platform ----
  {
    const winEnv = { ProgramFiles: "C:\\Program Files", LOCALAPPDATA: "C:\\Users\\u\\AppData\\Local" };
    const winCandidates = getGhBinaryCandidates("win32", winEnv, "C:\\Users\\u");
    assert.ok(winCandidates.includes("C:\\Program Files\\GitHub CLI\\gh.exe"));
    assert.ok(winCandidates.some((c) => c.endsWith("WinGet\\Links\\gh.exe")));
    assert.ok(winCandidates.some((c) => c.endsWith("scoop\\shims\\gh.exe")));
    assert.strictEqual(findGhBinary("win32", winEnv, "C:\\Users\\u", () => false), "gh.exe");
    assert.strictEqual(
      findGhBinary("win32", winEnv, "C:\\Users\\u", (p) => p === "C:\\Program Files\\GitHub CLI\\gh.exe"),
      "C:\\Program Files\\GitHub CLI\\gh.exe"
    );

    const linuxCandidates = getGhBinaryCandidates("linux", {}, "/home/u");
    for (const p of ["/usr/bin/gh", "/snap/bin/gh", "/home/linuxbrew/.linuxbrew/bin/gh"]) {
      assert.ok(linuxCandidates.includes(p), p);
    }
    assert.strictEqual(findGhBinary("linux", {}, "/home/u", (p) => p === "/snap/bin/gh"), "/snap/bin/gh");
    assert.strictEqual(findGhBinary("linux", {}, "/home/u", () => false), "gh");

    assert.strictEqual(findGhBinary("darwin", {}, "/Users/u", (p) => p === "/opt/homebrew/bin/gh"), "/opt/homebrew/bin/gh");
    console.log("  ✓ gh binary discovery (Windows / Linux / macOS) passed");
  }

  // ---- readGhAuthToken: hidden window, prompts disabled, failure mapping ----
  {
    const ok = fakeExec(() => ({ error: null, stdout: "gho_token123\r\n" }));
    const res = await readGhAuthToken({ exec: ok, platform: "win32", env: { PATH: "x" }, ghBinary: "gh.exe" });
    assert.deepStrictEqual(res, { status: "found", value: "gho_token123" });
    const call = ok.calls[0];
    assert.deepStrictEqual(call.args, ["auth", "token", "--hostname", "github.com"]);
    assert.strictEqual(call.options.windowsHide, true);
    assert.strictEqual(call.options.env.GH_PROMPT_DISABLED, "1");
    assert.strictEqual(call.options.env.PATH, "x");

    const notInstalled = fakeExec(() => ({ error: exitError("ENOENT"), stdout: "" }));
    assert.strictEqual((await readGhAuthToken({ exec: notInstalled, platform: "linux", ghBinary: "gh" })).status, "notFound");
    const loggedOut = fakeExec(() => ({ error: exitError(1), stdout: "" }));
    assert.strictEqual((await readGhAuthToken({ exec: loggedOut, platform: "linux", ghBinary: "gh" })).status, "notFound");
    const hung = fakeExec(() => {
      const e = new Error("t");
      e.killed = true;
      e.signal = "SIGTERM";
      return { error: e, stdout: "" };
    });
    // e.g. a locked Linux keyring waiting for an unlock dialog
    assert.strictEqual((await readGhAuthToken({ exec: hung, platform: "linux", ghBinary: "gh" })).status, "denied");
    console.log("  ✓ gh auth token reader passed");
  }

  // ---- SecureTokenCache: refresh loop never becomes a read loop ----
  {
    const cache = new SecureTokenCache({ recheckMs: 600_000, minRetryMs: 60_000 });
    let reads = 0;
    let next = { status: "found", value: "t1" };
    const read = async () => {
      reads++;
      return next;
    };
    let now = 1_000_000;

    assert.strictEqual((await cache.resolve({ read, now })).value, "t1");
    for (let i = 0; i < 100; i++) {
      now += 5_000; // a refresh every 5s for 500s
      assert.strictEqual((await cache.resolve({ read, now })).value, "t1");
    }
    assert.strictEqual(reads, 1);

    now += 200_000; // past recheck window -> one silent re-read
    next = { status: "found", value: "t2" };
    assert.strictEqual((await cache.resolve({ read, now })).value, "t2");
    assert.strictEqual(reads, 2);

    // Denial: sticky for background, cached usable token still served
    cache.invalidate();
    next = { status: "denied" };
    now += 61_000;
    let r = await cache.resolve({ read, now });
    assert.deepStrictEqual(r, { value: "t2", denied: false, pending: false });
    now += 1_700_000;
    await cache.resolve({ read, now });
    assert.strictEqual(reads, 3);

    // Only an interactive resolve retries
    next = { status: "found", value: "t3" };
    r = await cache.resolve({ read, now, interactive: true });
    assert.strictEqual(r.value, "t3");
    assert.strictEqual(reads, 4);

    // Misses are retried at most once per minRetryMs
    const missCache = new SecureTokenCache();
    let missReads = 0;
    const missRead = async () => {
      missReads++;
      return { status: "invalid" };
    };
    await missCache.resolve({ read: missRead, now: 0 + 1 });
    await missCache.resolve({ read: missRead, now: 30_000 });
    assert.strictEqual(missReads, 1);
    await missCache.resolve({ read: missRead, now: 70_000 });
    assert.strictEqual(missReads, 2);

    // Denied with nothing cached reports denied
    const deniedCache = new SecureTokenCache();
    const d = await deniedCache.resolve({ read: async () => ({ status: "denied" }), now: 1 });
    assert.deepStrictEqual(d, { value: null, denied: true, pending: false });

    // A background denial is retried once its cooldown expires
    let laterReads = 0;
    let laterNext = { status: "denied" };
    const laterRead = async () => {
      laterReads++;
      return laterNext;
    };
    const laterCache = new SecureTokenCache();
    await laterCache.resolve({ read: laterRead, now: 1 });
    assert.strictEqual((await laterCache.resolve({ read: laterRead, now: 1_800_000 })).denied, true);
    assert.strictEqual(laterReads, 1);
    laterNext = { status: "found", value: "later" };
    assert.strictEqual((await laterCache.resolve({ read: laterRead, now: 1_800_001 })).value, "later");
    assert.strictEqual(laterReads, 2);

    // Store not ready at login: pending (not denied), retried on the next poll without user action
    let bootReads = 0;
    let bootNext = { status: "unavailable" };
    const bootRead = async () => {
      bootReads++;
      return bootNext;
    };
    const bootCache = new SecureTokenCache();
    assert.deepStrictEqual(await bootCache.resolve({ read: bootRead, now: 1 }), { value: null, denied: false, pending: true });
    await bootCache.resolve({ read: bootRead, now: 30_000 });
    assert.strictEqual(bootReads, 1);
    bootNext = { status: "found", value: "after-boot" };
    assert.deepStrictEqual(await bootCache.resolve({ read: bootRead, now: 61_000 }), { value: "after-boot", denied: false, pending: false });
    assert.strictEqual(bootReads, 2);
    console.log("  ✓ SecureTokenCache rate limiting + denial semantics passed");
  }

  // ---- Claude: Windows/Linux read only the credential file, never a secure store ----
  {
    for (const platform of ["win32", "linux"]) {
      claude.resetClaudeKeychainCache();
      const home = tmpHome();
      let keychainCalls = 0;
      const readKeychain = async () => {
        keychainCalls++;
        return { status: "found", value: "{}" };
      };
      let res = await claude.resolveClaudeCredentials({ platform, homeDir: home, env: {}, readKeychain });
      assert.deepStrictEqual(res, { creds: null, denied: false });

      fs.mkdirSync(path.join(home, ".claude"));
      fs.writeFileSync(
        path.join(home, ".claude", ".credentials.json"),
        JSON.stringify({ claudeAiOauth: { accessToken: "sk-file", expiresAt: Date.now() + 3_600_000 } })
      );
      res = await claude.resolveClaudeCredentials({ platform, homeDir: home, env: {}, readKeychain });
      assert.strictEqual(res.creds.accessToken, "sk-file");
      assert.strictEqual(keychainCalls, 0, `${platform} must never touch a keychain`);
      fs.rmSync(home, { recursive: true, force: true });
    }

    // CLAUDE_CONFIG_DIR is honored
    const home = tmpHome();
    const custom = path.join(home, "cfg");
    fs.mkdirSync(custom);
    fs.writeFileSync(path.join(custom, ".credentials.json"), JSON.stringify({ claudeAiOauth: { accessToken: "sk-custom" } }));
    const res = await claude.resolveClaudeCredentials({ platform: "linux", homeDir: home, env: { CLAUDE_CONFIG_DIR: custom } });
    assert.strictEqual(res.creds.accessToken, "sk-custom");
    fs.rmSync(home, { recursive: true, force: true });
    console.log("  ✓ Claude credentials on Windows / Linux (file only, CLAUDE_CONFIG_DIR) passed");
  }

  // ---- Claude: macOS Keychain is read silently, once, and fingerprint never reads it ----
  {
    claude.resetClaudeKeychainCache();
    const home = tmpHome();
    let reads = 0;
    const raw = JSON.stringify({ claudeAiOauth: { accessToken: "sk-kc", expiresAt: Date.now() + 3_600_000 } });
    const readKeychain = async () => {
      reads++;
      return { status: "found", value: raw };
    };

    assert.strictEqual(claude.discoverClaudeCredentials("darwin", home, { env: {} }), null);
    assert.strictEqual(reads, 0);
    for (let i = 0; i < 30; i++) {
      const r = await claude.resolveClaudeCredentials({ platform: "darwin", homeDir: home, env: {}, readKeychain });
      assert.strictEqual(r.creds.accessToken, "sk-kc");
    }
    assert.strictEqual(reads, 1);
    assert.strictEqual(claude.discoverClaudeCredentials("darwin", home, { env: {} }).accessToken, "sk-kc");
    assert.strictEqual(reads, 1);

    // expiry detection
    assert.strictEqual(claude.isClaudeCredentialFresh({ accessToken: "a", expiresAt: Date.now() - 1 }), false);
    assert.strictEqual(claude.isClaudeCredentialFresh({ accessToken: "a", expiresAt: Date.now() + 3_600_000 }), true);
    assert.strictEqual(claude.isClaudeCredentialFresh({ accessToken: "a", expiresAt: null }), true);
    assert.strictEqual(claude.isClaudeCredentialFresh({ accessToken: "a", expiresAt: Math.floor(Date.now() / 1000) - 10 }), false);

    claude.resetClaudeKeychainCache();
    fs.rmSync(home, { recursive: true, force: true });
    console.log("  ✓ Claude macOS Keychain caching + expiry passed");
  }

  // ---- Copilot: secure-store fallback per platform, cached ----
  {
    const home = tmpHome();
    const noStored = () => null;
    for (const platform of ["darwin", "win32", "linux"]) {
      copilot.resetCopilotSecureStoreCache();
      let reads = 0;
      const readSecureStore = async () => {
        reads++;
        return { status: "found", value: `gho_${platform}` };
      };
      for (let i = 0; i < 10; i++) {
        const r = await copilot.resolveCopilotToken({ platform, env: {}, homeDir: home, readSecureStore, loadStoredSecret: noStored });
        assert.strictEqual(r.token, `gho_${platform}`);
      }
      assert.strictEqual(reads, 1, `${platform}: secure store read once`);
    }

    // hosts.yml / env win without spawning anything
    copilot.resetCopilotSecureStoreCache();
    fs.mkdirSync(path.join(home, ".config", "gh"), { recursive: true });
    fs.writeFileSync(path.join(home, ".config", "gh", "hosts.yml"), "github.com:\n    oauth_token: gho_fromfile\n");
    let spawned = 0;
    const r = await copilot.resolveCopilotToken({
      platform: "linux",
      env: {},
      homeDir: home,
      loadStoredSecret: noStored,
      readSecureStore: async () => {
        spawned++;
        return { status: "notFound" };
      },
    });
    assert.strictEqual(r.token, "gho_fromfile");
    assert.strictEqual(spawned, 0);

    // GH_CONFIG_DIR is honored (e.g. Windows %AppData%\GitHub CLI or custom)
    const custom = path.join(home, "ghcfg");
    fs.mkdirSync(custom);
    fs.writeFileSync(path.join(custom, "hosts.yml"), "github.com:\n    oauth_token: gho_custom\n");
    assert.strictEqual(copilot.discoverCopilotTokenFromFiles({ GH_CONFIG_DIR: custom }, tmpHome(), noStored), "gho_custom");
    assert.strictEqual(copilot.discoverCopilotTokenFromFiles({ GH_TOKEN: "env_tok" }, home, noStored), "env_tok");

    copilot.resetCopilotSecureStoreCache();
    fs.rmSync(home, { recursive: true, force: true });
    console.log("  ✓ Copilot token discovery across macOS / Windows / Linux passed");
  }

  console.log("silentCredentials tests passed");
})().catch((err) => {
  console.error(err);
  process.exit(1);
});
