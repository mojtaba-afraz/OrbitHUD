"use strict";

const fs = require("node:fs");
const path = require("node:path");
const os = require("node:os");
const { execFileSync } = require("node:child_process");

// zalando/go-keyring on Windows writes CredWriteW TargetName = "gemini:antigravity"
// (which Windows Explorer UI renders as "LegacyGeneric:target=gemini:antigravity").
// Support both targets seamlessly so native go-keyring entries and legacy entries interoperate.
const WIN_PRIMARY_TARGET = "gemini:antigravity";
const WIN_LEGACY_TARGET = "LegacyGeneric:target=gemini:antigravity";
const WIN_TARGETS = [WIN_PRIMARY_TARGET, WIN_LEGACY_TARGET];

const APP_STORAGE_PRIMARY_EMAIL_KEY = "agy.onboarding.lastLoginUsername";
const APP_STORAGE_LEGACY_EMAIL_KEY = "jetski.onboarding.lastLoginUsername";
const APP_STORAGE_EMAIL_KEYS = [
  APP_STORAGE_PRIMARY_EMAIL_KEY,
  APP_STORAGE_LEGACY_EMAIL_KEY,
];

const GO_KEYRING_B64_PREFIX = "go-keyring-base64:";
const DARWIN_SECURITY_INTERACTIVE_MAX_LINE_BYTES = 3800;

function quoteSecurityInteractiveArg(val) {
  return `"${String(val).replace(/\\/g, "\\\\").replace(/"/g, '\\"')}"`;
}

function buildDarwinSecurityInteractiveAddCommand(
  payloadStr,
  maxLineBytes = DARWIN_SECURITY_INTERACTIVE_MAX_LINE_BYTES
) {
  const hexPayload = Buffer.from(payloadStr, "utf8").toString("hex");
  const hexCmd = `add-generic-password -U -s "gemini" -a "antigravity" -X ${hexPayload}\n`;
  if (Buffer.byteLength(hexCmd, "utf8") <= maxLineBytes) {
    return hexCmd;
  }
  if (/^[\x20-\x7e]+$/.test(payloadStr)) {
    const wordCmd = `add-generic-password -U -s "gemini" -a "antigravity" -w ${quoteSecurityInteractiveArg(payloadStr)}\n`;
    if (Buffer.byteLength(wordCmd, "utf8") <= maxLineBytes) {
      return wordCmd;
    }
  }
  return null;
}

function verifyWrittenCredential(expectedPayload, readBackValue) {
  const expected = String(expectedPayload || "").trim();
  const actual = typeof readBackValue === "string" ? readBackValue.trim() : "";
  if (!expected) {
    return { ok: false, reason: "Refusing to write empty credential payload." };
  }
  if (!actual) {
    return {
      ok: false,
      reason: "OS credential write verification failed: stored session could not be read back.",
    };
  }
  if (actual !== expected) {
    return {
      ok: false,
      reason: `OS credential write verification failed: stored payload (${actual.length} chars) did not match expected session (${expected.length} chars).`,
    };
  }
  return { ok: true };
}

function getAntigravityAppDataDir(
  platform = process.platform,
  homeDir = os.homedir(),
  env = process.env
) {
  if (platform === "win32") {
    return path.join(
      env.APPDATA || path.join(homeDir, "AppData", "Roaming"),
      "Antigravity"
    );
  }
  if (platform === "darwin") {
    return path.join(homeDir, "Library", "Application Support", "Antigravity");
  }
  return path.join(
    env.XDG_CONFIG_HOME || path.join(homeDir, ".config"),
    "Antigravity"
  );
}

function getAppStoragePath(
  platform = process.platform,
  homeDir = os.homedir(),
  env = process.env
) {
  return path.join(
    getAntigravityAppDataDir(platform, homeDir, env),
    "app_storage.json"
  );
}

function getDevToolsPortPath(
  platform = process.platform,
  homeDir = os.homedir(),
  env = process.env
) {
  return path.join(
    getAntigravityAppDataDir(platform, homeDir, env),
    "DevToolsActivePort"
  );
}

const TOKEN_FIELD_KEYS = [
  "token",
  "access_token",
  "accessToken",
  "refresh_token",
  "refreshToken",
  "id_token",
  "idToken",
  "oauth_token",
  "oauthToken",
  "secret",
  "credentials",
];

const NESTED_CONTAINER_KEYS = ["state", "oauth", "auth", "session", "data", "user"];

function extractEmailFromObject(obj, depth = 0) {
  if (!obj || typeof obj !== "object" || depth > 2) return null;
  const direct = [obj.id_token_email, obj.email, obj.user_email, obj.username]
    .map((v) => (typeof v === "string" ? v.trim() : ""))
    .find((v) => v.includes("@"));
  if (direct) return direct;

  for (const key of NESTED_CONTAINER_KEYS) {
    const child = obj[key];
    if (child && typeof child === "object") {
      const found = extractEmailFromObject(child, depth + 1);
      if (found) return found;
    }
  }
  return null;
}

function containsTokenInObject(obj, depth = 0) {
  if (!obj || typeof obj !== "object" || depth > 2) return false;
  for (const key of TOKEN_FIELD_KEYS) {
    const val = obj[key];
    if (typeof val === "string" && val.trim().length > 0) return true;
    if (val && typeof val === "object" && containsTokenInObject(val, depth + 1)) {
      return true;
    }
  }
  for (const key of NESTED_CONTAINER_KEYS) {
    const child = obj[key];
    if (child && typeof child === "object" && containsTokenInObject(child, depth + 1)) {
      return true;
    }
  }
  return false;
}

function parseSessionPayload(rawInput) {
  if (!rawInput) return null;

  let rawJson = "";
  let candidateJson = "";
  let obj = null;

  if (typeof rawInput === "string") {
    rawJson = rawInput.trim();
    if (!rawJson || rawJson === "null" || rawJson === "{}" || rawJson === "[]") {
      return null;
    }
    candidateJson = rawJson;
    if (rawJson.startsWith(GO_KEYRING_B64_PREFIX)) {
      const b64Part = rawJson.slice(GO_KEYRING_B64_PREFIX.length).trim();
      if (!b64Part) return null;
      try {
        const decodedBuf = Buffer.from(b64Part, "base64");
        if (!decodedBuf.length) return null;
        candidateJson = decodedBuf.toString("utf8").trim();
      } catch {
        return null;
      }
      if (!candidateJson || candidateJson === "{}" || candidateJson === "null") {
        return null;
      }
    }

    try {
      obj = JSON.parse(candidateJson);
    } catch {
      // Accept non-empty opaque non-JSON secrets stored by future Antigravity builds,
      // while rejecting malformed empty wrappers.
      if (
        !candidateJson.startsWith("{") &&
        !candidateJson.startsWith("[") &&
        candidateJson.length >= 8
      ) {
        return {
          rawJson,
          parsed: { opaque: true },
          email: null,
          hasToken: true,
        };
      }
      return null;
    }
  } else if (typeof rawInput === "object" && !Array.isArray(rawInput)) {
    obj = rawInput;
    rawJson = JSON.stringify(obj);
  } else {
    return null;
  }

  if (!obj || typeof obj !== "object" || Array.isArray(obj)) {
    if (typeof obj === "string" && obj.trim().length >= 8) {
      return {
        rawJson,
        parsed: { token: obj.trim() },
        email: null,
        hasToken: true,
      };
    }
    return null;
  }

  const email = extractEmailFromObject(obj);
  const hasToken = containsTokenInObject(obj);

  return { rawJson, parsed: obj, email, hasToken };
}

function decodeWinCredBlob(buf) {
  if (!Buffer.isBuffer(buf) || buf.length === 0) return "";
  // Detect UTF-16LE BOM or alternating null bytes (Windows Unicode CredWrite blobs)
  if (buf.length >= 2 && buf[0] === 0xff && buf[1] === 0xfe) {
    return buf.subarray(2).toString("utf16le").replace(/\0+$/g, "");
  }
  if (buf.length >= 4 && buf.length % 2 === 0) {
    let zeroOdd = 0;
    const samplePairs = Math.min(buf.length / 2, 16);
    for (let i = 0; i < samplePairs; i++) {
      if (buf[i * 2 + 1] === 0) zeroOdd += 1;
    }
    if (zeroOdd >= Math.ceil(samplePairs * 0.75)) {
      return buf.toString("utf16le").replace(/\0+$/g, "");
    }
  }
  return buf.toString("utf8").replace(/\0+$/g, "");
}

function decodeDarwinSecurityPasswordOutput(rawOut) {
  const trimmed = String(rawOut || "").trim();
  if (!trimmed) return null;
  // /usr/bin/security find-generic-password -w prints hex when secret contains newlines or non-ASCII
  if (
    trimmed.length >= 16 &&
    trimmed.length % 2 === 0 &&
    /^[0-9a-fA-F]+$/.test(trimmed)
  ) {
    try {
      const decoded = Buffer.from(trimmed, "hex").toString("utf8").trim();
      if (
        decoded &&
        (decoded.startsWith("{") ||
          decoded.startsWith(GO_KEYRING_B64_PREFIX) ||
          decoded.includes("token"))
      ) {
        return decoded;
      }
    } catch {
      // Fall through to literal output
    }
  }
  return trimmed;
}

const WIN_CRED_CSHARP = `
using System;
using System.Runtime.InteropServices;
using System.Text;

public class OrbitWinCred {
    [DllImport("Advapi32.dll", EntryPoint = "CredReadW", CharSet = CharSet.Unicode, SetLastError = true)]
    public static extern bool CredRead(string target, int type, int reservedFlag, out IntPtr credentialPtr);

    [DllImport("Advapi32.dll", EntryPoint = "CredWriteW", CharSet = CharSet.Unicode, SetLastError = true)]
    public static extern bool CredWrite([In] ref CREDENTIAL userCredential, [In] uint flags);

    [DllImport("Advapi32.dll", EntryPoint = "CredDeleteW", CharSet = CharSet.Unicode, SetLastError = true)]
    public static extern bool CredDelete(string target, int type, int flags);

    [DllImport("Advapi32.dll", EntryPoint = "CredFree", SetLastError = true)]
    public static extern void CredFree(IntPtr cred);

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct CREDENTIAL {
        public int Flags;
        public int Type;
        public string TargetName;
        public string Comment;
        public long LastWritten;
        public int CredentialBlobSize;
        public IntPtr CredentialBlob;
        public int Persist;
        public int AttributeCount;
        public IntPtr Attributes;
        public string TargetAlias;
        public string UserName;
    }

    public static bool Exists(string target) {
        IntPtr credPtr;
        if (!CredRead(target, 1, 0, out credPtr)) return false;
        CredFree(credPtr);
        return true;
    }

    public static string ReadB64(string target) {
        IntPtr credPtr;
        if (!CredRead(target, 1, 0, out credPtr)) return "";
        try {
            CREDENTIAL cred = (CREDENTIAL)Marshal.PtrToStructure(credPtr, typeof(CREDENTIAL));
            if (cred.CredentialBlobSize <= 0 || cred.CredentialBlob == IntPtr.Zero) return "";
            byte[] blob = new byte[cred.CredentialBlobSize];
            Marshal.Copy(cred.CredentialBlob, blob, 0, cred.CredentialBlobSize);
            return Convert.ToBase64String(blob);
        } finally {
            CredFree(credPtr);
        }
    }

    public static bool WriteB64(string target, string user, string b64) {
        byte[] blob = Convert.FromBase64String(b64);
        IntPtr blobPtr = Marshal.AllocHGlobal(blob.Length);
        try {
            Marshal.Copy(blob, 0, blobPtr, blob.Length);
            CREDENTIAL cred = new CREDENTIAL();
            cred.Type = 1;
            cred.TargetName = target;
            cred.UserName = user;
            cred.CredentialBlob = blobPtr;
            cred.CredentialBlobSize = blob.Length;
            cred.Persist = 2;
            return CredWrite(ref cred, 0);
        } finally {
            Marshal.FreeHGlobal(blobPtr);
        }
    }

    public static bool DeleteTarget(string target) {
        if (CredDelete(target, 1, 0)) return true;
        int err = Marshal.GetLastWin32Error();
        // ERROR_NOT_FOUND = 1168
        return err == 1168;
    }
}
`;

function readActiveCredential(options = {}) {
  const platform = options.platform || process.platform;

  if (platform === "win32") {
    const psScript = `
$ErrorActionPreference = 'Stop'
Add-Type -TypeDefinition @"
${WIN_CRED_CSHARP}
"@
$b64 = [OrbitWinCred]::ReadB64('${WIN_PRIMARY_TARGET}')
if (-not $b64) {
  $b64 = [OrbitWinCred]::ReadB64('${WIN_LEGACY_TARGET}')
}
Write-Output $b64
`.trim();
    const out = execFileSync(
      "powershell.exe",
      ["-NoProfile", "-NonInteractive", "-Command", psScript],
      { encoding: "utf8", timeout: 10000, windowsHide: true }
    ).trim();
    if (!out) return null;
    const decoded = decodeWinCredBlob(Buffer.from(out, "base64")).trim();
    return decoded || null;
  }

  if (platform === "linux") {
    try {
      const out = execFileSync(
        "secret-tool",
        ["lookup", "service", "gemini", "account", "antigravity"],
        { encoding: "utf8", timeout: 5000 }
      ).trim();
      return out || null;
    } catch (err) {
      if (err && err.code === "ENOENT") {
        throw new Error(
          "libsecret-tools ('secret-tool') is required on Linux to read/switch Antigravity credentials."
        );
      }
      return null;
    }
  }

  if (platform === "darwin") {
    try {
      const out = execFileSync(
        "/usr/bin/security",
        ["find-generic-password", "-s", "gemini", "-a", "antigravity", "-w"],
        { encoding: "utf8", timeout: 5000 }
      );
      return decodeDarwinSecurityPasswordOutput(out);
    } catch {
      return null;
    }
  }

  return null;
}

function writeActiveCredential(rawJsonString, options = {}) {
  const platform = options.platform || process.platform;
  const skipVerify = Boolean(options.skipVerify);
  const payloadStr =
    typeof rawJsonString === "string"
      ? rawJsonString.trim()
      : JSON.stringify(rawJsonString);

  if (!payloadStr) {
    throw new Error("Refusing to write empty credential payload.");
  }

  const verifyOrThrow = () => {
    if (skipVerify) return true;
    const readBack = readActiveCredential({ platform });
    const check = verifyWrittenCredential(payloadStr, readBack);
    if (!check.ok) {
      throw new Error(check.reason);
    }
    return true;
  };

  if (platform === "win32") {
    const b64 = Buffer.from(payloadStr, "utf8").toString("base64");
    const psScript = `
$ErrorActionPreference = 'Stop'
Add-Type -TypeDefinition @"
${WIN_CRED_CSHARP}
"@
$okPrimary = [OrbitWinCred]::WriteB64('${WIN_PRIMARY_TARGET}', 'antigravity', $env:ORBIT_CRED_B64)
if ([OrbitWinCred]::Exists('${WIN_LEGACY_TARGET}')) {
  [void][OrbitWinCred]::WriteB64('${WIN_LEGACY_TARGET}', 'antigravity', $env:ORBIT_CRED_B64)
}
Write-Output $okPrimary
`.trim();
    const out = execFileSync(
      "powershell.exe",
      ["-NoProfile", "-NonInteractive", "-Command", psScript],
      {
        encoding: "utf8",
        timeout: 10000,
        windowsHide: true,
        env: { ...process.env, ORBIT_CRED_B64: b64 },
      }
    ).trim();
    if (!out.toLowerCase().includes("true")) {
      throw new Error("Windows Credential Manager rejected credential write.");
    }
    return verifyOrThrow();
  }

  if (platform === "linux") {
    try {
      execFileSync(
        "secret-tool",
        [
          "store",
          "--label=Antigravity",
          "service",
          "gemini",
          "account",
          "antigravity",
        ],
        { input: payloadStr, encoding: "utf8", timeout: 5000 }
      );
      return verifyOrThrow();
    } catch (err) {
      if (err && err.code === "ENOENT") {
        throw new Error(
          "libsecret-tools ('secret-tool') is required on Linux to switch Antigravity credentials."
        );
      }
      throw new Error(`Failed to write Linux keyring credential: ${err.message}`);
    }
  }

  if (platform === "darwin") {
    const runDarwinWrite = () => {
      const interactiveCmd = buildDarwinSecurityInteractiveAddCommand(payloadStr);
      if (interactiveCmd) {
        execFileSync("/usr/bin/security", ["-i"], {
          input: interactiveCmd,
          encoding: "utf8",
          timeout: 5000,
        });
      } else {
        const hexPayload = Buffer.from(payloadStr, "utf8").toString("hex");
        execFileSync(
          "/usr/bin/security",
          ["add-generic-password", "-U", "-s", "gemini", "-a", "antigravity", "-X", hexPayload],
          { encoding: "utf8", timeout: 5000 }
        );
      }
    };

    try {
      runDarwinWrite();
    } catch {
      // Heal incompatible Keychain item ACLs by deleting and recreating via /usr/bin/security
      try {
        clearActiveCredential({ platform: "darwin" });
      } catch {
        // ignore delete error
      }
      runDarwinWrite();
    }

    if (!skipVerify) {
      const firstCheck = verifyWrittenCredential(
        payloadStr,
        readActiveCredential({ platform: "darwin" })
      );
      if (!firstCheck.ok) {
        try {
          clearActiveCredential({ platform: "darwin" });
        } catch {
          // ignore
        }
        runDarwinWrite();
        return verifyOrThrow();
      }
    }
    return true;
  }

  throw new Error(`Unsupported platform for credential write: ${platform}`);
}

function clearActiveCredential(options = {}) {
  const platform = options.platform || process.platform;

  if (platform === "win32") {
    const psScript = `
$ErrorActionPreference = 'Stop'
Add-Type -TypeDefinition @"
${WIN_CRED_CSHARP}
"@
$ok1 = [OrbitWinCred]::DeleteTarget('${WIN_PRIMARY_TARGET}')
$ok2 = [OrbitWinCred]::DeleteTarget('${WIN_LEGACY_TARGET}')
Write-Output ($ok1 -and $ok2)
`.trim();
    execFileSync(
      "powershell.exe",
      ["-NoProfile", "-NonInteractive", "-Command", psScript],
      { encoding: "utf8", timeout: 10000, windowsHide: true }
    );
    return true;
  }

  if (platform === "linux") {
    try {
      execFileSync(
        "secret-tool",
        ["clear", "service", "gemini", "account", "antigravity"],
        { encoding: "utf8", timeout: 5000 }
      );
      return true;
    } catch (err) {
      if (err && err.code === "ENOENT") {
        throw new Error(
          "libsecret-tools ('secret-tool') is required on Linux to clear Antigravity credentials."
        );
      }
      return true;
    }
  }

  if (platform === "darwin") {
    try {
      execFileSync(
        "/usr/bin/security",
        ["delete-generic-password", "-s", "gemini", "-a", "antigravity"],
        { encoding: "utf8", timeout: 5000 }
      );
      return true;
    } catch (err) {
      // Exit status 44 = errSecItemNotFound
      if (err && (err.status === 44 || String(err.stderr || "").includes("could not be found"))) {
        return true;
      }
      return false;
    }
  }

  return false;
}

function readAppStorageEmail(appStoragePath = getAppStoragePath()) {
  try {
    if (!fs.existsSync(appStoragePath)) return null;
    const data = JSON.parse(fs.readFileSync(appStoragePath, "utf8"));
    if (!data || typeof data !== "object") return null;
    for (const key of APP_STORAGE_EMAIL_KEYS) {
      const val = data[key];
      if (typeof val === "string" && val.trim()) {
        return val.trim();
      }
    }
    return null;
  } catch {
    return null;
  }
}

function writeAppStorageEmail(email, appStoragePath = getAppStoragePath()) {
  const clean = typeof email === "string" ? email.trim() : "";
  if (!fs.existsSync(appStoragePath)) return false;
  try {
    const data = JSON.parse(fs.readFileSync(appStoragePath, "utf8"));
    if (!data || typeof data !== "object") return false;
    if (clean) {
      data[APP_STORAGE_PRIMARY_EMAIL_KEY] = clean;
      if (Object.prototype.hasOwnProperty.call(data, APP_STORAGE_LEGACY_EMAIL_KEY)) {
        data[APP_STORAGE_LEGACY_EMAIL_KEY] = clean;
      }
    } else {
      delete data[APP_STORAGE_PRIMARY_EMAIL_KEY];
      delete data[APP_STORAGE_LEGACY_EMAIL_KEY];
    }
    fs.writeFileSync(appStoragePath, JSON.stringify(data, null, 2), "utf8");
    return true;
  } catch {
    return false;
  }
}

module.exports = {
  WIN_TARGETS,
  APP_STORAGE_PRIMARY_EMAIL_KEY,
  APP_STORAGE_LEGACY_EMAIL_KEY,
  getAntigravityAppDataDir,
  getAppStoragePath,
  getDevToolsPortPath,
  parseSessionPayload,
  decodeWinCredBlob,
  decodeDarwinSecurityPasswordOutput,
  buildDarwinSecurityInteractiveAddCommand,
  verifyWrittenCredential,
  readActiveCredential,
  writeActiveCredential,
  clearActiveCredential,
  readAppStorageEmail,
  writeAppStorageEmail,
};
