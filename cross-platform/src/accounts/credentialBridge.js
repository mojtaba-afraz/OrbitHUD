"use strict";

const fs = require("node:fs");
const path = require("node:path");
const os = require("node:os");
const { execFileSync } = require("node:child_process");

const WIN_TARGET = "LegacyGeneric:target=gemini:antigravity";
const APP_STORAGE_EMAIL_KEY = "jetski.onboarding.lastLoginUsername";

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

function parseSessionPayload(rawInput) {
  if (!rawInput) return null;
  let obj = null;
  let rawJson = "";
  if (typeof rawInput === "string") {
    rawJson = rawInput.trim();
    if (!rawJson) return null;
    try {
      obj = JSON.parse(rawJson);
    } catch {
      return null;
    }
  } else if (typeof rawInput === "object") {
    obj = rawInput;
    rawJson = JSON.stringify(obj);
  } else {
    return null;
  }
  if (!obj || typeof obj !== "object") return null;

  const email = [obj.id_token_email, obj.email, obj.user?.email]
    .map((v) => (typeof v === "string" ? v.trim() : ""))
    .find(Boolean) || null;

  const hasToken = [
    obj.token,
    obj.access_token,
    obj.accessToken,
    obj.refresh_token,
    obj.refreshToken,
  ].some((v) => typeof v === "string" && v.trim().length > 0);

  return { rawJson, parsed: obj, email, hasToken };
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

    public static string ReadB64(string target) {
        IntPtr credPtr;
        if (!CredRead(target, 1, 0, out credPtr)) return "";
        try {
            CREDENTIAL cred = (CREDENTIAL)Marshal.PtrToStructure(credPtr, typeof(CREDENTIAL));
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
Write-Output ([OrbitWinCred]::ReadB64('${WIN_TARGET}'))
`.trim();
    const out = execFileSync(
      "powershell.exe",
      ["-NoProfile", "-NonInteractive", "-Command", psScript],
      { encoding: "utf8", timeout: 10000, windowsHide: true }
    ).trim();
    if (!out) return null;
    return Buffer.from(out, "base64").toString("utf8");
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
      ).trim();
      return out || null;
    } catch {
      return null;
    }
  }

  return null;
}

function writeActiveCredential(rawJsonString, options = {}) {
  const platform = options.platform || process.platform;
  const payloadStr =
    typeof rawJsonString === "string"
      ? rawJsonString
      : JSON.stringify(rawJsonString);

  if (platform === "win32") {
    const b64 = Buffer.from(payloadStr, "utf8").toString("base64");
    const psScript = `
$ErrorActionPreference = 'Stop'
Add-Type -TypeDefinition @"
${WIN_CRED_CSHARP}
"@
$ok = [OrbitWinCred]::WriteB64('${WIN_TARGET}', 'antigravity', $env:ORBIT_CRED_B64)
Write-Output $ok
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
    return true;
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
      return true;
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
    execFileSync(
      "/usr/bin/security",
      [
        "add-generic-password",
        "-U",
        "-s",
        "gemini",
        "-a",
        "antigravity",
        "-w",
        payloadStr,
      ],
      { encoding: "utf8", timeout: 5000 }
    );
    return true;
  }

  throw new Error(`Unsupported platform for credential write: ${platform}`);
}

function readAppStorageEmail(appStoragePath = getAppStoragePath()) {
  try {
    if (!fs.existsSync(appStoragePath)) return null;
    const data = JSON.parse(fs.readFileSync(appStoragePath, "utf8"));
    const val = data && data[APP_STORAGE_EMAIL_KEY];
    return typeof val === "string" && val.trim() ? val.trim() : null;
  } catch {
    return null;
  }
}

function writeAppStorageEmail(email, appStoragePath = getAppStoragePath()) {
  const clean = typeof email === "string" ? email.trim() : "";
  if (!clean || !fs.existsSync(appStoragePath)) return false;
  try {
    const data = JSON.parse(fs.readFileSync(appStoragePath, "utf8"));
    if (!data || typeof data !== "object") return false;
    data[APP_STORAGE_EMAIL_KEY] = clean;
    fs.writeFileSync(appStoragePath, JSON.stringify(data, null, 2), "utf8");
    return true;
  } catch {
    return false;
  }
}

module.exports = {
  getAntigravityAppDataDir,
  getAppStoragePath,
  getDevToolsPortPath,
  parseSessionPayload,
  readActiveCredential,
  writeActiveCredential,
  readAppStorageEmail,
  writeAppStorageEmail,
};
