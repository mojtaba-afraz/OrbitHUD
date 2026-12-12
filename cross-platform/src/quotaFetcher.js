"use strict";

const fs = require("node:fs");
const path = require("node:path");
const os = require("node:os");
const http = require("node:http");
const https = require("node:https");
const { execFile } = require("node:child_process");

/**
 * Async `execFile` returning stdout ("" on any failure). Process discovery used to run with
 * `execFileSync`, which froze the Electron main process (and the UI) for the whole scan.
 */
function runCommand(file, args, options = {}) {
  return new Promise((resolve) => {
    execFile(file, args, { encoding: "utf8", ...options }, (err, stdout) => {
      resolve(err ? "" : String(stdout || ""));
    });
  });
}

/** Minimum gap between OS process scans when a fast candidate already answered (signed out). */
const PROCESS_SCAN_MIN_INTERVAL_MS = 30_000;
let lastProcessScanAt = 0;

const PORT_PATTERNS = [
  /ANTIGRAVITY_LS_ADDRESS=(?:https?:\/\/)?(?:localhost|127\.0\.0\.1):(\d+)/gi,
  /--hub-port=(\d+)/gi,
  /--hub-port\s+(\d+)/gi,
  /--https_server_port=(\d+)/gi,
  /--https_server_port\s+(\d+)/gi,
  /--http_server_port=(\d+)/gi,
  /--http_server_port\s+(\d+)/gi,
];

const TOKEN_PATTERNS = [
  /ANTIGRAVITY_SERVER_CSRF_TOKEN=([A-Za-z0-9_-]+)/gi,
  /ANTIGRAVITY_CSRF_TOKEN=([A-Za-z0-9_-]+)/gi,
  /--csrf_token=([A-Za-z0-9_-]+)/gi,
  /--csrf_token\s+([A-Za-z0-9_-]+)/gi,
];

function getCacheFilePath() {
  const dir = path.join(os.homedir(), ".gemini", "antigravity-usage-widget");
  try {
    fs.mkdirSync(dir, { recursive: true });
  } catch {
    // ignore
  }
  return path.join(dir, "ls_connection.json");
}

function saveCachedConnection(conn) {
  try {
    fs.writeFileSync(getCacheFilePath(), JSON.stringify(conn, null, 2), "utf8");
  } catch {
    // ignore
  }
}

function loadCachedConnection() {
  try {
    const raw = fs.readFileSync(getCacheFilePath(), "utf8");
    const parsed = JSON.parse(raw);
    if (parsed && typeof parsed.port === "number" && typeof parsed.csrfToken === "string") {
      return parsed;
    }
  } catch {
    // ignore
  }
  return null;
}

function clearCachedConnection() {
  try {
    fs.unlinkSync(getCacheFilePath());
  } catch {
    // ignore
  }
}

/**
 * Extracts candidate ports from a daemon discovery JSON object (`hub_<port>.json` or `ls_<id>.json`).
 */
function extractPortsFromDiscoveryObject(obj, filename = "") {
  if (!obj || typeof obj !== "object") return [];
  const candidatePorts = [];
  for (const key of ["httpsPort", "httpPort", "port", "hubPort", "lspPort", "https_port", "http_port"]) {
    const val = obj[key];
    if (typeof val === "number" && val > 1024 && !candidatePorts.includes(val)) {
      candidatePorts.push(val);
    } else if (typeof val === "string" && /^\d+$/.test(val)) {
      const p = parseInt(val, 10);
      if (p > 1024 && !candidatePorts.includes(p)) candidatePorts.push(p);
    }
  }

  const nameMatch = /hub_(\d+)\.json$/i.exec(filename);
  if (nameMatch) {
    const p = parseInt(nameMatch[1], 10);
    if (p > 1024 && !candidatePorts.includes(p)) {
      candidatePorts.push(p);
    }
  }
  return candidatePorts;
}

/**
 * Parses a single Antigravity daemon discovery JSON file (`hub_<port>.json` or `ls_<id>.json`).
 */
function parseDiscoveryJsonObject(obj, filename = "") {
  if (!obj || typeof obj !== "object") return [];

  const csrfToken =
    obj.csrfToken ||
    obj.csrf_token ||
    obj.token ||
    obj.extensionServerCsrfToken ||
    "";
  if (
    typeof csrfToken !== "string" ||
    !csrfToken.trim() ||
    csrfToken.trim() === "REDACTED"
  ) {
    return [];
  }

  const candidatePorts = extractPortsFromDiscoveryObject(obj, filename);
  return candidatePorts.map((port) => ({
    port,
    csrfToken: csrfToken.trim(),
  }));
}

function getCandidateDaemonDirs(homeDir = os.homedir()) {
  const dirs = new Set([
    path.join(homeDir, ".gemini", "antigravity", "daemon"),
    path.join(homeDir, ".gemini", "antigravity-ide", "daemon"),
    path.join(homeDir, ".gemini", "antigravity-cli", "daemon"),
    path.join(homeDir, ".gemini", "antigravity-dev", "daemon"),
    path.join(homeDir, ".codeium", "antigravity", "daemon"),
  ]);

  const roots = [homeDir];
  if (process.env.USERPROFILE && process.env.USERPROFILE !== homeDir) {
    roots.push(process.env.USERPROFILE);
  }
  for (const root of roots) {
    const geminiRoot = path.join(root, ".gemini");
    try {
      for (const sub of fs.readdirSync(geminiRoot)) {
        dirs.add(path.join(geminiRoot, sub, "daemon"));
      }
    } catch {
      // ignore
    }
  }

  if (process.env.APPDATA) {
    dirs.add(path.join(process.env.APPDATA, "Antigravity", "daemon"));
    dirs.add(path.join(process.env.APPDATA, "Antigravity IDE", "daemon"));
    dirs.add(path.join(process.env.APPDATA, ".gemini", "antigravity", "daemon"));
  }
  if (process.env.LOCALAPPDATA) {
    dirs.add(path.join(process.env.LOCALAPPDATA, "Antigravity", "daemon"));
    dirs.add(path.join(process.env.LOCALAPPDATA, "Antigravity IDE", "daemon"));
  }

  return Array.from(dirs);
}

/**
 * Cross-platform discovery from Antigravity's official daemon discovery directory:
 * `~/.gemini/antigravity/daemon/hub_*.json` & `ls_*.json` (works on Windows, Linux, and macOS).
 */
function discoverFromDaemonFiles(homeDir = os.homedir()) {
  const results = [];
  const candidateDirs = getCandidateDaemonDirs(homeDir);

  for (const dir of candidateDirs) {
    let entries = [];
    try {
      entries = fs.readdirSync(dir);
    } catch {
      continue;
    }

    // Sort newest first by mtime so most recently started hub/ls is tried first
    const jsonFiles = entries
      .filter((f) => f.endsWith(".json"))
      .map((f) => {
        const fullPath = path.join(dir, f);
        let mtimeMs = 0;
        try {
          mtimeMs = fs.statSync(fullPath).mtimeMs;
        } catch {
          // ignore
        }
        return { name: f, fullPath, mtimeMs };
      })
      .sort((a, b) => b.mtimeMs - a.mtimeMs);

    for (const file of jsonFiles) {
      try {
        const raw = fs.readFileSync(file.fullPath, "utf8");
        const parsed = JSON.parse(raw);
        for (const conn of parseDiscoveryJsonObject(parsed, file.name)) {
          results.push(conn);
        }
      } catch {
        // ignore malformed file
      }
    }
  }

  return results;
}

/**
 * Collects all ports mentioned in `daemon/*.json` even when `csrfToken` is redacted,
 * so they can be paired with CSRF tokens discovered from OS process environments.
 */
function discoverPortsFromDaemonFiles(homeDir = os.homedir()) {
  const ports = [];
  for (const dir of getCandidateDaemonDirs(homeDir)) {
    let entries = [];
    try {
      entries = fs.readdirSync(dir);
    } catch {
      continue;
    }
    for (const f of entries) {
      if (!f.endsWith(".json")) continue;
      try {
        const raw = fs.readFileSync(path.join(dir, f), "utf8");
        const parsed = JSON.parse(raw);
        for (const p of extractPortsFromDiscoveryObject(parsed, f)) {
          if (!ports.includes(p)) ports.push(p);
        }
      } catch {
        // ignore
      }
    }
  }
  return ports;
}

/**
 * Extracts all `{ port, csrfToken }` combinations from process command line / environment strings.
 */
function parseConnectionsFromText(text) {
  if (!text || typeof text !== "string") {
    return [];
  }

  const allPorts = [];
  const allTokens = [];
  const paired = [];
  const seenKey = new Set();

  const addPair = (port, csrfToken) => {
    const key = `${port}:${csrfToken}`;
    if (!seenKey.has(key)) {
      seenKey.add(key);
      paired.push({ port, csrfToken });
    }
  };

  for (const line of text.split(/\r?\n/)) {
    if (
      !line.includes("ANTIGRAVITY") &&
      !line.includes("agy") &&
      !line.includes("language_server") &&
      !line.includes("csrf_token") &&
      !line.includes("hub-port")
    ) {
      continue;
    }

    const linePorts = [];
    const lineTokens = [];

    for (const regex of PORT_PATTERNS) {
      regex.lastIndex = 0;
      let m;
      while ((m = regex.exec(line)) !== null) {
        const p = parseInt(m[1], 10);
        if (p > 1024) {
          if (!linePorts.includes(p)) linePorts.push(p);
          if (!allPorts.includes(p)) allPorts.push(p);
        }
      }
    }

    for (const regex of TOKEN_PATTERNS) {
      regex.lastIndex = 0;
      let m;
      while ((m = regex.exec(line)) !== null) {
        const tok = m[1];
        if (tok && tok !== "REDACTED") {
          if (!lineTokens.includes(tok)) lineTokens.push(tok);
          if (!allTokens.includes(tok)) allTokens.push(tok);
        }
      }
    }

    for (const p of linePorts) {
      for (const t of lineTokens) {
        addPair(p, t);
      }
    }
  }

  for (const p of allPorts) {
    for (const t of allTokens) {
      addPair(p, t);
    }
  }

  return paired;
}

async function discoverOnLinux() {
  const lines = [];
  try {
    const entries = fs.readdirSync("/proc");
    for (const entry of entries) {
      if (!/^\d+$/.test(entry)) continue;
      try {
        const cmdline = fs
          .readFileSync(`/proc/${entry}/cmdline`, "utf8")
          .replace(/\0/g, " ");
        if (
          !cmdline.includes("agy") &&
          !cmdline.includes("language_server") &&
          !cmdline.includes("antigravity")
        ) {
          continue;
        }
        let environ = "";
        try {
          environ = fs
            .readFileSync(`/proc/${entry}/environ`, "utf8")
            .replace(/\0/g, " ");
        } catch {
          // ignore
        }
        lines.push(`${cmdline} ${environ}`);
      } catch {
        // ignore
      }
    }
  } catch {
    // ignore
  }

  const psOut = await runCommand("/bin/ps", ["auxeww"], {
    timeout: 3000,
    maxBuffer: 16 * 1024 * 1024,
  });
  if (psOut) lines.push(psOut);

  return parseConnectionsFromText(lines.join("\n"));
}

async function discoverOnMacOS() {
  const chunks = await Promise.all(
    // BSD `ps` rejects `efww` ("illegal option -- f"); `auxeww` already includes environments.
    [["auxeww"]].map((args) =>
      runCommand("/bin/ps", args, { timeout: 3000, maxBuffer: 16 * 1024 * 1024 })
    )
  );
  return parseConnectionsFromText(chunks.filter(Boolean).join("\n"));
}

async function discoverOnWindows() {
  const chunks = [];

  // Include any ports from daemon/*.json in case csrfToken was redacted on disk
  for (const p of discoverPortsFromDaemonFiles()) {
    chunks.push(`agy --https_server_port=${p}`);
  }

  try {
    const psScript = `
$ErrorActionPreference = 'SilentlyContinue'
$pebCode = @"
using System;
using System.Runtime.InteropServices;
using System.Text;
public class AgyPebReader {
    [StructLayout(LayoutKind.Sequential)]
    public struct PROCESS_BASIC_INFORMATION {
        public IntPtr Reserved1;
        public IntPtr PebBaseAddress;
        public IntPtr Reserved2_0;
        public IntPtr Reserved2_1;
        public IntPtr UniqueProcessId;
        public IntPtr Reserved3;
    }
    [DllImport("kernel32.dll")]
    public static extern IntPtr OpenProcess(uint access, bool inherit, int pid);
    [DllImport("kernel32.dll")]
    public static extern bool CloseHandle(IntPtr h);
    [DllImport("ntdll.dll")]
    public static extern int NtQueryInformationProcess(IntPtr h, int cls, ref PROCESS_BASIC_INFORMATION pbi, int len, out int retLen);
    [DllImport("kernel32.dll")]
    public static extern bool ReadProcessMemory(IntPtr h, IntPtr addr, byte[] buf, int size, out int read);

    public static string GetEnv(int pid) {
        if (IntPtr.Size != 8) return "";
        IntPtr h = OpenProcess(0x0410, false, pid);
        if (h == IntPtr.Zero) return "";
        try {
            PROCESS_BASIC_INFORMATION pbi = new PROCESS_BASIC_INFORMATION();
            int retLen;
            if (NtQueryInformationProcess(h, 0, ref pbi, Marshal.SizeOf(pbi), out retLen) != 0 || pbi.PebBaseAddress == IntPtr.Zero) return "";
            byte[] ptrBuf = new byte[8];
            int read;
            if (!ReadProcessMemory(h, IntPtr.Add(pbi.PebBaseAddress, 0x20), ptrBuf, 8, out read) || read != 8) return "";
            long procParams = BitConverter.ToInt64(ptrBuf, 0);
            if (procParams == 0) return "";
            if (!ReadProcessMemory(h, new IntPtr(procParams + 0x80), ptrBuf, 8, out read) || read != 8) return "";
            long envPtr = BitConverter.ToInt64(ptrBuf, 0);
            if (envPtr == 0) return "";
            int envSize = 65536;
            if (ReadProcessMemory(h, new IntPtr(procParams + 0x3F0), ptrBuf, 8, out read) && read == 8) {
                long sz = BitConverter.ToInt64(ptrBuf, 0);
                if (sz > 0 && sz < 524288) envSize = (int)sz;
            }
            byte[] envBuf = new byte[envSize];
            if (!ReadProcessMemory(h, new IntPtr(envPtr), envBuf, envSize, out read) || read <= 0) return "";
            return Encoding.Unicode.GetString(envBuf, 0, read).Replace('\\0', ' ');
        } catch {
            return "";
        } finally {
            CloseHandle(h);
        }
    }
}
"@
try { Add-Type -TypeDefinition $pebCode -ErrorAction SilentlyContinue } catch {}

$procs = Get-CimInstance Win32_Process | Where-Object { $_.Name -match 'agy|language_server|antigravity' }
foreach ($p in $procs) {
    $cmd = $p.CommandLine
    $portArgs = ""
    if ($p.Name -match 'agy|language_server') {
        $conns = Get-NetTCPConnection -State Listen -OwningProcess $p.ProcessId -ErrorAction SilentlyContinue
        foreach ($c in $conns) {
            if ($c.LocalPort -gt 1024) {
                $portArgs += " --https_server_port=" + $c.LocalPort
            }
        }
    }
    $envStr = ""
    try { $envStr = [AgyPebReader]::GetEnv([int]$p.ProcessId) } catch {}
    Write-Output ("agy " + $cmd + " " + $portArgs + " " + $envStr)
}
`.trim();
    const out = await runCommand(
      "powershell.exe",
      ["-NoProfile", "-NonInteractive", "-Command", psScript],
      {
        timeout: 8000,
        maxBuffer: 16 * 1024 * 1024,
        windowsHide: true,
      }
    );
    if (out) chunks.push(out);
  } catch {
    // ignore
  }
  return parseConnectionsFromText(chunks.join("\n"));
}

function discoverFastConnections() {
  const candidates = [];
  const seen = new Set();
  const pushUnique = (conn) => {
    if (!conn || !conn.port || !conn.csrfToken) return;
    const key = `${conn.port}:${conn.csrfToken}`;
    if (!seen.has(key)) {
      seen.add(key);
      candidates.push(conn);
    }
  };

  // 1. Check current environment variables
  const addr = process.env.ANTIGRAVITY_LS_ADDRESS;
  const token =
    process.env.ANTIGRAVITY_CSRF_TOKEN || process.env.ANTIGRAVITY_SERVER_CSRF_TOKEN;
  if (addr && token) {
    const portMatch = /:(\d+)$/.exec(addr.trim());
    if (portMatch) {
      pushUnique({ port: parseInt(portMatch[1], 10), csrfToken: token.trim() });
    }
  }

  // 2. Check Antigravity's official daemon discovery files (`~/.gemini/antigravity/daemon/hub_*.json` & `ls_*.json`)
  for (const daemonConn of discoverFromDaemonFiles()) {
    pushUnique(daemonConn);
  }

  // 3. Check cached connection on disk
  const cached = loadCachedConnection();
  if (cached) {
    pushUnique(cached);
  }

  return candidates;
}

async function discoverConnections(platform = process.platform) {
  const candidates = discoverFastConnections();
  const seen = new Set(candidates.map((c) => `${c.port}:${c.csrfToken}`));
  const pushUnique = (conn) => {
    if (!conn || !conn.port || !conn.csrfToken) return;
    const key = `${conn.port}:${conn.csrfToken}`;
    if (!seen.has(key)) {
      seen.add(key);
      candidates.push(conn);
    }
  };

  // 4. OS-specific live process discovery fallback
  let osConns = [];
  if (platform === "linux") {
    osConns = await discoverOnLinux();
  } else if (platform === "win32") {
    osConns = await discoverOnWindows();
  } else {
    osConns = await discoverOnMacOS();
  }

  for (const c of osConns) {
    pushUnique(c);
  }

  return candidates;
}

function formatResetDuration(resetTimeISO, nowMs = Date.now()) {
  if (!resetTimeISO) return null;
  const resetMs = Date.parse(resetTimeISO);
  if (Number.isNaN(resetMs)) return null;
  const totalSeconds = Math.floor((resetMs - nowMs) / 1000);
  if (totalSeconds <= 0) return "soon";

  const days = Math.floor(totalSeconds / 86400);
  const hours = Math.floor((totalSeconds % 86400) / 3600);
  const minutes = Math.floor((totalSeconds % 3600) / 60);

  if (days > 0) {
    return hours > 0 ? `${days}d ${hours}h` : `${days}d`;
  }
  if (hours > 0) {
    return minutes > 0 ? `${hours}h ${minutes}m` : `${hours}h`;
  }
  return `${Math.max(minutes, 1)}m`;
}

function formatWindowLabel(window, fallbackDisplayName = "") {
  const lower = (window || "").toLowerCase();
  if (lower === "weekly") return "Weekly limit";
  if (lower === "5h" || lower === "5hr" || lower === "five_hour") return "5h limit";
  if (lower === "daily") return "Daily limit";
  if (lower) return `${window} limit`;
  return fallbackDisplayName || "Limit";
}

function shortWindowTag(window) {
  const lower = (window || "").toLowerCase();
  if (lower === "5h" || lower === "5hr" || lower === "five_hour") return "5h";
  if (lower === "weekly") return "Wk";
  if (lower === "daily") return "1d";
  return window || "";
}

function parseQuotaSummaryResponse(rawJson, nowMs = Date.now()) {
  const root = typeof rawJson === "string" ? JSON.parse(rawJson) : rawJson;
  if (!root || typeof root !== "object") return null;

  const responseObj = root.response || root;
  const rawGroups = Array.isArray(responseObj.groups) ? responseObj.groups : [];
  if (rawGroups.length === 0) return null;

  const groups = [];
  for (let i = 0; i < rawGroups.length; i++) {
    const g = rawGroups[i];
    const displayName = g.displayName || g.display_name || `Group ${i + 1}`;
    const rawBuckets = Array.isArray(g.buckets) ? g.buckets : [];
    const buckets = [];

    for (let j = 0; j < rawBuckets.length; j++) {
      const b = rawBuckets[j];
      const id = b.bucketId || b.bucket_id || `${displayName}-${j}`;
      const window = (b.window || "").toLowerCase();
      let remainingFraction = 1.0;
      if (typeof b.remainingFraction === "number") {
        remainingFraction = b.remainingFraction;
      } else if (typeof b.remaining_fraction === "number") {
        remainingFraction = b.remaining_fraction;
      } else if (b.disabled === true) {
        remainingFraction = 0.0;
      }
      remainingFraction = Math.min(Math.max(remainingFraction, 0.0), 1.0);
      const remainingPercentage = Math.round(remainingFraction * 100);
      const resetTime = b.resetTime || b.reset_time || null;
      const resetDuration = formatResetDuration(resetTime, nowMs);
      const bucketDisplayName = b.displayName || b.display_name || id;

      buckets.push({
        id,
        displayName: bucketDisplayName,
        window,
        windowLabel: formatWindowLabel(window, bucketDisplayName),
        remainingFraction,
        remainingPercentage,
        resetTime,
        resetDuration,
      });
    }

    if (buckets.length > 0) {
      groups.push({
        id: displayName,
        displayName,
        description: g.description || null,
        buckets,
      });
    }
  }

  if (groups.length === 0) return null;

  const ringItems = [];
  for (const group of groups) {
    const lower = group.displayName.toLowerCase();
    if (lower.includes("gemini models") || (lower.includes("gemini") && !lower.includes("argon") && group.buckets.some((b) => b.window === "5h"))) {
      const sorted = [...group.buckets].sort((a, b) => (a.window === "5h" ? -1 : b.window === "5h" ? 1 : 0));
      for (const bucket of sorted) {
        const is5h = bucket.window === "5h";
        const title = is5h ? "Gemini 5h" : "Gemini Wk";
        const subtitle =
          bucket.remainingPercentage < 100 && bucket.resetDuration
            ? `↻ ${bucket.resetDuration}`
            : is5h
            ? "5h limit"
            : "Weekly";
        ringItems.push({
          id: bucket.id,
          groupId: group.id,
          title,
          subtitle,
          remainingFraction: bucket.remainingFraction,
          remainingPercentage: bucket.remainingPercentage,
          category: "gemini",
        });
      }
    } else if (lower.includes("argon")) {
      const bucket = group.buckets[0];
      const subtitle =
        bucket.remainingPercentage < 100 && bucket.resetDuration
          ? `↻ ${bucket.resetDuration}`
          : "Weekly";
      ringItems.push({
        id: bucket.id,
        groupId: group.id,
        title: "Argon 4",
        subtitle,
        remainingFraction: bucket.remainingFraction,
        remainingPercentage: bucket.remainingPercentage,
        category: "argon",
      });
    } else if (lower.includes("claude") || lower.includes("gpt")) {
      const sorted = [...group.buckets].sort((a, b) => (a.window === "5h" ? -1 : b.window === "5h" ? 1 : 0));
      for (const bucket of sorted) {
        const is5h = bucket.window === "5h";
        const title = is5h ? "Claude 5h" : "Claude Wk";
        const subtitle =
          bucket.remainingPercentage < 100 && bucket.resetDuration
            ? `↻ ${bucket.resetDuration}`
            : "Full";
        ringItems.push({
          id: bucket.id,
          groupId: group.id,
          title,
          subtitle,
          remainingFraction: bucket.remainingFraction,
          remainingPercentage: bucket.remainingPercentage,
          category: "claude",
        });
      }
    } else {
      const sorted = [...group.buckets].sort((a, b) => (a.window === "5h" ? -1 : b.window === "5h" ? 1 : 0));
      for (const bucket of sorted) {
        const tag = shortWindowTag(bucket.window);
        const title =
          sorted.length > 1 && tag ? `${group.displayName} ${tag}` : group.displayName;
        const subtitle =
          bucket.remainingPercentage < 100 && bucket.resetDuration
            ? `↻ ${bucket.resetDuration}`
            : bucket.windowLabel || bucket.window;
        ringItems.push({
          id: bucket.id,
          groupId: group.id,
          title,
          subtitle,
          remainingFraction: bucket.remainingFraction,
          remainingPercentage: bucket.remainingPercentage,
          category: "other",
        });
      }
    }
  }

  return {
    timestamp: new Date(nowMs).toISOString(),
    groups,
    ringItems,
  };
}

function classifyQuotaHttpResponse(statusCode, body) {
  if (statusCode === 401 || statusCode === 403) {
    return { status: "auth_required", message: "Not signed in to Antigravity" };
  }

  // A parseable quota payload wins: auth keywords may legitimately appear inside
  // group/bucket descriptions of a successful response.
  if (statusCode >= 200 && statusCode < 300) {
    try {
      const parsed = parseQuotaSummaryResponse(body);
      if (parsed && Array.isArray(parsed.groups) && parsed.groups.length > 0) {
        return { status: "connected", ...parsed };
      }
    } catch {
      // fall through to the auth / empty-payload checks below
    }
  }

  if (typeof body === "string" && body.length > 0) {
    const lower = body.toLowerCase();
    if (
      lower.includes("unauthenticated") ||
      lower.includes("not signed in") ||
      lower.includes("not logged in") ||
      lower.includes("logged out") ||
      lower.includes("no active user") ||
      lower.includes("login required")
    ) {
      return { status: "auth_required", message: "Not signed in to Antigravity" };
    }
  }

  if (statusCode < 200 || statusCode >= 300) {
    return null;
  }

  try {
    const parsed = parseQuotaSummaryResponse(body);
    if (parsed && Array.isArray(parsed.groups) && parsed.groups.length > 0) {
      return { status: "connected", ...parsed };
    }
    const root = typeof body === "string" ? JSON.parse(body) : body;
    if (root && typeof root === "object") {
      const responseObj = root.response || root;
      if (
        (Array.isArray(responseObj.groups) && responseObj.groups.length === 0) ||
        Object.keys(root).length === 0 ||
        Object.keys(responseObj).length === 0
      ) {
        return { status: "auth_required", message: "Not signed in to Antigravity" };
      }
    }
  } catch {
    // ignore parse errors
  }

  return null;
}

function requestQuotaSummary(scheme, port, csrfToken, forceRefresh = true) {
  return new Promise((resolve) => {
    const client = scheme === "https" ? https : http;
    const payload = forceRefresh ? '{"forceRefresh":true}' : "{}";
    const req = client.request(
      {
        protocol: `${scheme}:`,
        hostname: "127.0.0.1",
        port,
        path: "/exa.language_server_pb.LanguageServerService/RetrieveUserQuotaSummary",
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          "x-codeium-csrf-token": csrfToken,
        },
        rejectUnauthorized: false,
        timeout: 1500,
      },
      (res) => {
        let body = "";
        res.setEncoding("utf8");
        res.on("data", (chunk) => {
          body += chunk;
        });
        res.on("end", () => {
          resolve(classifyQuotaHttpResponse(res.statusCode || 0, body));
        });
      }
    );

    req.on("error", () => resolve(null));
    req.on("timeout", () => {
      req.destroy();
      resolve(null);
    });
    req.write(payload);
    req.end();
  });
}

async function fetchQuotaWithFallback(scheme, port, csrfToken, forceRefresh = true) {
  const fresh = await requestQuotaSummary(scheme, port, csrfToken, forceRefresh);
  if (fresh) return fresh;
  if (forceRefresh) {
    return requestQuotaSummary(scheme, port, csrfToken, false);
  }
  return null;
}

/**
 * @param {boolean} forceRefresh ask the language server to refresh its quota
 * @param {{forceProcessScan?: boolean}} options forceProcessScan bypasses the OS scan throttle
 */
async function fetchLiveQuotaStatus(forceRefresh = true, options = {}) {
  const tried = new Set();
  let sawAuthRequired = null;

  // 1. Try fast candidates first (env, daemon/*.json, cached connection) without spawning ps/powershell
  for (const candidate of discoverFastConnections()) {
    const key = `${candidate.port}:${candidate.csrfToken}`;
    tried.add(key);
    for (const scheme of ["https", "http"]) {
      const result = await fetchQuotaWithFallback(scheme, candidate.port, candidate.csrfToken, forceRefresh);
      if (result?.status === "connected") {
        saveCachedConnection(candidate);
        return result;
      }
      if (result?.status === "auth_required") {
        sawAuthRequired = result;
      }
    }
  }

  // 2. Fallback to full OS process & PEB environment discovery. When a fast candidate already
  // reported "signed out", the live server is known, so rescanning every poll only burns CPU.
  const nowMs = Date.now();
  const scanThrottled =
    sawAuthRequired &&
    !options.forceProcessScan &&
    nowMs - lastProcessScanAt < PROCESS_SCAN_MIN_INTERVAL_MS;
  let osCandidates = [];
  if (!scanThrottled) {
    lastProcessScanAt = nowMs;
    osCandidates = await discoverConnections();
  }
  for (const candidate of osCandidates) {
    const key = `${candidate.port}:${candidate.csrfToken}`;
    if (tried.has(key)) continue;
    tried.add(key);
    for (const scheme of ["https", "http"]) {
      const result = await fetchQuotaWithFallback(scheme, candidate.port, candidate.csrfToken, forceRefresh);
      if (result?.status === "connected") {
        saveCachedConnection(candidate);
        return result;
      }
      if (result?.status === "auth_required") {
        sawAuthRequired = result;
      }
    }
  }

  clearCachedConnection();

  if (sawAuthRequired) {
    return sawAuthRequired;
  }
  return { status: "disconnected", message: "Waiting for Antigravity live quota..." };
}

async function fetchLiveQuotaSummary(forceRefresh = true) {
  const res = await fetchLiveQuotaStatus(forceRefresh);
  return res?.status === "connected" ? res : null;
}

function parseGetUserStatusResponse(rawJson) {
  let root = rawJson;
  if (typeof rawJson === "string") {
    try {
      root = JSON.parse(rawJson);
    } catch {
      return null;
    }
  }
  if (!root || typeof root !== "object") return null;
  const u = root.userStatus || root.response?.userStatus || root;
  const email = typeof u.email === "string" ? u.email.trim() : "";
  if (!email) return null;

  const name = typeof u.name === "string" ? u.name.trim() : "";
  const profilePictureUrl =
    typeof u.profilePictureUrl === "string"
      ? u.profilePictureUrl.trim()
      : typeof u.profile_picture_url === "string"
      ? u.profile_picture_url.trim()
      : "";

  // Prioritize userStatus.userTier (e.g. "free-tier", "g1-pro-tier", "g1-ultra-tier")
  // because planStatus.planInfo frequently reports TEAMS_TIER_PRO / "Pro" even on Free accounts.
  const userTier = u.userTier || {};
  const tierId = typeof userTier.id === "string" ? userTier.id.trim() : "";
  const tierName = typeof userTier.name === "string" ? userTier.name.trim() : "";
  const tierCombined = `${tierId} ${tierName}`.trim().toLowerCase();

  let plan = "";
  if (tierCombined) {
    if (tierCombined.includes("ultra")) plan = "Ultra";
    else if (tierCombined.includes("pro")) plan = "Pro";
    else if (tierCombined.includes("plus")) plan = "Plus";
    else if (tierCombined.includes("enterprise") || tierCombined.includes("business")) {
      plan = "Enterprise";
    } else if (tierCombined.includes("team")) plan = "Teams";
    else if (
      tierCombined.includes("free") ||
      tierCombined.includes("standard") ||
      tierCombined.includes("basic")
    ) {
      plan = "Free";
    } else if (tierName) {
      plan = tierName;
    }
  }

  if (!plan) {
    const planInfo = u.planStatus?.planInfo || {};
    const explicitPlan = [
      planInfo.planDisplayName,
      planInfo.displayName,
      planInfo.planName,
      planInfo.tierName,
    ]
      .map((v) => (typeof v === "string" ? v.trim() : ""))
      .find(Boolean) || "";
    const tier = String(planInfo.teamsTier || "").toUpperCase();

    plan = explicitPlan;
    if (!plan) {
      if (tier.includes("ULTRA")) plan = "Ultra";
      else if (tier.includes("PRO") || tier.includes("PLUS")) plan = "Pro";
      else if (tier.includes("TEAMS")) plan = "Teams";
      else if (tier.includes("ENTERPRISE")) plan = "Enterprise";
      else plan = "Free";
    }
  }

  return { email, name, plan, profilePictureUrl };
}

function postLanguageServerRpc(scheme, port, csrfToken, methodName, timeoutMs = 2000) {
  return new Promise((resolve) => {
    const client = scheme === "https" ? https : http;
    const req = client.request(
      {
        protocol: `${scheme}:`,
        hostname: "127.0.0.1",
        port,
        path: `/exa.language_server_pb.LanguageServerService/${methodName}`,
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          "x-codeium-csrf-token": csrfToken,
        },
        rejectUnauthorized: false,
        timeout: timeoutMs,
      },
      (res) => {
        let body = "";
        res.setEncoding("utf8");
        res.on("data", (chunk) => {
          body += chunk;
        });
        res.on("end", () => {
          resolve({ statusCode: res.statusCode || 0, body });
        });
      }
    );
    req.on("error", (err) => resolve({ error: err?.code || err?.message || "error" }));
    req.on("timeout", () => {
      req.destroy();
      resolve({ error: "timeout" });
    });
    req.write("{}");
    req.end();
  });
}

async function fetchUserStatus() {
  for (const candidate of discoverFastConnections()) {
    for (const scheme of ["https", "http"]) {
      const res = await postLanguageServerRpc(
        scheme,
        candidate.port,
        candidate.csrfToken,
        "GetUserStatus",
        1500
      );
      if (res.statusCode >= 200 && res.statusCode < 300) {
        const parsed = parseGetUserStatusResponse(res.body);
        if (parsed) return parsed;
      }
    }
  }
  return null;
}

async function requestLanguageServerRestart() {
  for (const candidate of discoverFastConnections()) {
    for (const scheme of ["https", "http"]) {
      const res = await postLanguageServerRpc(
        scheme,
        candidate.port,
        candidate.csrfToken,
        "Restart",
        2500
      );
      if (
        (res.statusCode >= 200 && res.statusCode < 300) ||
        res.error === "ECONNRESET"
      ) {
        return true;
      }
    }
  }
  return false;
}

async function requestAuthLogout() {
  for (const candidate of discoverFastConnections()) {
    for (const scheme of ["https", "http"]) {
      const res = await postLanguageServerRpc(
        scheme,
        candidate.port,
        candidate.csrfToken,
        "AuthLogout",
        3000
      );
      if (res.statusCode >= 200 && res.statusCode < 300) {
        return true;
      }
    }
  }
  return false;
}

module.exports = {
  parseDiscoveryJsonObject,
  discoverFromDaemonFiles,
  getCandidateDaemonDirs,
  parseConnectionsFromText,
  formatResetDuration,
  formatWindowLabel,
  parseQuotaSummaryResponse,
  classifyQuotaHttpResponse,
  discoverConnections,
  fetchLiveQuotaStatus,
  fetchLiveQuotaSummary,
  parseGetUserStatusResponse,
  fetchUserStatus,
  requestLanguageServerRestart,
  requestAuthLogout,
  clearCachedConnection,
};
