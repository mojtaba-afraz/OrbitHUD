"use strict";

/**
 * Prompt-free access to credentials that other CLIs keep in the OS secure store.
 *
 * macOS: Claude Code and the GitHub CLI (go-keyring) both write their Keychain items through
 * `/usr/bin/security`, so that binary is already on each item's ACL. Reading through it is
 * silent, and unlike "Always Allow" granted to our own (ad-hoc signed) app it survives app
 * updates and the CLI rewriting the item on every token refresh.
 *
 * Windows / Linux: Claude Code keeps credentials in a plain file. The GitHub CLI may keep its
 * token in Credential Manager / Secret Service; `gh auth token` reads it without a prompt.
 *
 * Every read is async (never blocks the Electron main process) and goes through
 * SecureTokenCache so a background refresh loop can never turn into a read loop.
 */

const fs = require("node:fs");
const path = require("node:path");
const { execFile } = require("node:child_process");

const GO_KEYRING_B64_PREFIX = "go-keyring-base64:";
const BACKGROUND_TIMEOUT_MS = 5_000;
// A user-initiated read may surface a one-time OS dialog; give them time to answer it.
const INTERACTIVE_TIMEOUT_MS = 60_000;
const SECURITY_ERR_ITEM_NOT_FOUND = 44;

function execFileAsync(file, args, options) {
  return new Promise((resolve) => {
    execFile(file, args, options, (error, stdout) => {
      resolve({ error: error || null, stdout: typeof stdout === "string" ? stdout : String(stdout || "") });
    });
  });
}

/** Decodes `security -w` output (hex when the secret is not plain ASCII) and go-keyring's base64 envelope. */
function decodeSecureStoreOutput(raw) {
  let value = String(raw ?? "").replace(/\0+$/g, "").trim();
  if (!value) return null;

  if (value.length >= 16 && value.length % 2 === 0 && /^[0-9a-fA-F]+$/.test(value)) {
    try {
      const decoded = Buffer.from(value, "hex").toString("utf8").replace(/\0+$/g, "").trim();
      if (decoded && (decoded.startsWith("{") || decoded.startsWith(GO_KEYRING_B64_PREFIX))) {
        value = decoded;
      }
    } catch {
      // keep literal value (e.g. a legacy 40-char hex GitHub token)
    }
  }

  if (value.startsWith(GO_KEYRING_B64_PREFIX)) {
    try {
      value = Buffer.from(value.slice(GO_KEYRING_B64_PREFIX.length).trim(), "base64")
        .toString("utf8")
        .trim();
    } catch {
      return null;
    }
  }
  return value || null;
}

/**
 * @returns {Promise<{status: "found"|"notFound"|"denied"|"unavailable", value?: string}>}
 */
async function readDarwinKeychainSecret(service, options = {}) {
  const exec = options.exec || execFileAsync;
  const timeout = options.interactive ? INTERACTIVE_TIMEOUT_MS : BACKGROUND_TIMEOUT_MS;
  const { error, stdout } = await exec(
    "/usr/bin/security",
    ["find-generic-password", "-s", service, "-w"],
    { encoding: "utf8", timeout, windowsHide: true, maxBuffer: 1024 * 1024 }
  );
  if (error) {
    if (error.code === SECURITY_ERR_ITEM_NOT_FOUND) return { status: "notFound" };
    // Killed by our timeout or could not start: right after login securityd is often too busy
    // to answer in time. That is not a denial, so it must not stop background polling.
    if (error.killed || error.signal || typeof error.code === "string") return { status: "unavailable" };
    // Denied / cancelled: callers back off (see SecureTokenCache).
    return { status: "denied" };
  }
  const value = decodeSecureStoreOutput(stdout);
  return value ? { status: "found", value } : { status: "notFound" };
}

/** Candidate GitHub CLI locations; GUI apps often launch without the user's shell PATH. */
function getGhBinaryCandidates(platform = process.platform, env = process.env, homeDir = require("node:os").homedir()) {
  const candidates = [];
  if (platform === "win32") {
    const pf = env.ProgramFiles || "C:\\Program Files";
    const pf86 = env["ProgramFiles(x86)"] || "C:\\Program Files (x86)";
    const local = env.LOCALAPPDATA || path.join(homeDir, "AppData", "Local");
    candidates.push(
      path.win32.join(pf, "GitHub CLI", "gh.exe"),
      path.win32.join(pf86, "GitHub CLI", "gh.exe"),
      path.win32.join(local, "Programs", "GitHub CLI", "gh.exe"),
      path.win32.join(local, "Microsoft", "WinGet", "Links", "gh.exe"),
      path.win32.join(homeDir, "scoop", "shims", "gh.exe")
    );
  } else if (platform === "darwin") {
    candidates.push(
      "/opt/homebrew/bin/gh",
      "/usr/local/bin/gh",
      "/opt/local/bin/gh",
      path.join(homeDir, ".local", "bin", "gh")
    );
  } else {
    candidates.push(
      "/usr/bin/gh",
      "/usr/local/bin/gh",
      "/snap/bin/gh",
      "/home/linuxbrew/.linuxbrew/bin/gh",
      path.join(homeDir, ".linuxbrew", "bin", "gh"),
      path.join(homeDir, ".local", "bin", "gh"),
      path.join(homeDir, "bin", "gh")
    );
  }
  return candidates;
}

function findGhBinary(platform = process.platform, env = process.env, homeDir = require("node:os").homedir(), exists = fs.existsSync) {
  for (const candidate of getGhBinaryCandidates(platform, env, homeDir)) {
    try {
      if (exists(candidate)) return candidate;
    } catch {
      // ignore
    }
  }
  // Fall back to PATH lookup (libuv resolves gh.exe on Windows).
  return platform === "win32" ? "gh.exe" : "gh";
}

/**
 * Reads the GitHub CLI token from whatever store gh uses (file, Keychain, Credential Manager,
 * Secret Service) without any UI: prompts are disabled and the process window is hidden.
 * @returns {Promise<{status: "found"|"notFound"|"denied", value?: string}>}
 */
async function readGhAuthToken(options = {}) {
  const platform = options.platform || process.platform;
  const env = options.env || process.env;
  const exec = options.exec || execFileAsync;
  const bin = options.ghBinary || findGhBinary(platform, env, options.homeDir);
  const timeout = options.interactive ? INTERACTIVE_TIMEOUT_MS : BACKGROUND_TIMEOUT_MS;
  const { error, stdout } = await exec(bin, ["auth", "token", "--hostname", "github.com"], {
    encoding: "utf8",
    timeout,
    windowsHide: true,
    maxBuffer: 1024 * 1024,
    env: { ...env, GH_PROMPT_DISABLED: "1", GH_NO_UPDATE_NOTIFIER: "1", NO_COLOR: "1" },
  });
  if (error) {
    // ENOENT (gh not installed) or a non-zero exit (not logged in) are both "nothing to read".
    if (error.killed || error.signal) return { status: "denied" };
    return { status: "notFound" };
  }
  const token = String(stdout || "").trim().split(/\r?\n/)[0]?.trim();
  return token ? { status: "found", value: token } : { status: "notFound" };
}

/**
 * Memoizes one secret read from a secure store.
 *  - a fresh cached value is reused; it is silently re-read at most every `recheckMs`
 *    (picks up account switches / token refreshes done by the owning CLI)
 *  - misses and parse failures are retried at most every `minRetryMs`
 *  - a denial is sticky for background reads for `deniedRetryMs`, or until the user explicitly
 *    retries (interactive) or clearDenial(); then one silent background read is tried again
 *  - "unavailable" (timeout, store not ready) is never sticky: retried after `minRetryMs`
 */
class SecureTokenCache {
  constructor({ recheckMs = 10 * 60_000, minRetryMs = 60_000, deniedRetryMs = 30 * 60_000 } = {}) {
    this.recheckMs = recheckMs;
    this.minRetryMs = minRetryMs;
    this.deniedRetryMs = deniedRetryMs;
    this.reset();
  }

  reset() {
    this.value = null;
    this.readAt = 0;
    this.lastAttemptAt = 0;
    this.denied = false;
    this.deniedAt = 0;
  }

  clearDenial() {
    this.denied = false;
    this.deniedAt = 0;
    this.lastAttemptAt = 0;
  }

  /** Forces the next resolve() to re-read (e.g. after a 401), still bounded by minRetryMs. */
  invalidate() {
    this.readAt = 0;
  }

  peek() {
    return this.value;
  }

  /**
   * @param {{read: (o:{interactive:boolean}) => Promise<{status:string,value?:any}>, interactive?: boolean,
   *          now?: number, isFresh?: (value:any, now:number) => boolean}} params
   * @returns {Promise<{value: any, denied: boolean, pending: boolean}>}
   */
  async resolve({ read, interactive = false, now = Date.now(), isFresh = () => true }) {
    const cachedUsable = this.value != null && isFresh(this.value, now);
    const fallback = () => ({
      value: cachedUsable ? this.value : null,
      denied: !cachedUsable && this.denied,
      pending: false,
    });

    if (cachedUsable && this.readAt > 0 && now - this.readAt < this.recheckMs) {
      return { value: this.value, denied: false, pending: false };
    }
    const denialExpired = now - this.deniedAt >= this.deniedRetryMs;
    if (this.denied && !interactive && !denialExpired) return fallback();
    if (!interactive && this.lastAttemptAt > 0 && now - this.lastAttemptAt < this.minRetryMs) {
      return fallback();
    }

    this.lastAttemptAt = now;
    let res;
    try {
      res = await read({ interactive });
    } catch {
      res = { status: "notFound" };
    }

    if (res?.status === "found" && res.value != null) {
      this.value = res.value;
      this.readAt = now;
      this.denied = false;
      this.deniedAt = 0;
      return { value: this.value, denied: false, pending: false };
    }
    if (res?.status === "denied") {
      this.denied = true;
      this.deniedAt = now;
      return fallback();
    }
    if (res?.status === "unavailable") {
      return { value: cachedUsable ? this.value : null, denied: false, pending: !cachedUsable };
    }
    // notFound / invalid: the item is gone or unreadable; drop any stale value.
    this.value = null;
    this.readAt = 0;
    return { value: null, denied: false, pending: false };
  }
}

module.exports = {
  GO_KEYRING_B64_PREFIX,
  BACKGROUND_TIMEOUT_MS,
  INTERACTIVE_TIMEOUT_MS,
  decodeSecureStoreOutput,
  readDarwinKeychainSecret,
  getGhBinaryCandidates,
  findGhBinary,
  readGhAuthToken,
  SecureTokenCache,
};
