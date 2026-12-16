"use strict";

const fs = require("node:fs");
const path = require("node:path");
const os = require("node:os");
const { execFileSync, spawn } = require("node:child_process");

function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

function isOrbitHudSelfCommand(text = "") {
  const lower = String(text || "").toLowerCase();
  return (
    lower.includes("orbithud") ||
    lower.includes("antigravity-usage") ||
    lower.includes("antigravityusagewidget")
  );
}

function findDefaultExecutablePath(platform = process.platform, env = process.env, homeDir = os.homedir()) {
  if (platform === "win32") {
    const candidates = [
      env.LOCALAPPDATA ? path.join(env.LOCALAPPDATA, "Programs", "Antigravity", "Antigravity.exe") : "",
      path.join(homeDir, "AppData", "Local", "Programs", "Antigravity", "Antigravity.exe"),
      env.ProgramFiles ? path.join(env.ProgramFiles, "Antigravity", "Antigravity.exe") : "",
    ].filter(Boolean);
    return candidates.find((p) => fs.existsSync(p)) || null;
  }

  if (platform === "darwin") {
    const candidates = [
      "/Applications/Antigravity.app",
      path.join(homeDir, "Applications", "Antigravity.app"),
    ];
    return candidates.find((p) => fs.existsSync(p)) || null;
  }

  if (platform === "linux") {
    try {
      const whichOut = execFileSync("which", ["antigravity"], {
        encoding: "utf8",
        timeout: 2500,
      }).trim();
      if (whichOut && fs.existsSync(whichOut)) return whichOut;
    } catch {
      // Check common Linux installation locations below
    }
    const candidates = [
      "/usr/bin/antigravity",
      "/usr/local/bin/antigravity",
      "/opt/Antigravity/antigravity",
      "/opt/antigravity/antigravity",
      path.join(homeDir, ".local", "bin", "antigravity"),
    ];
    return candidates.find((p) => fs.existsSync(p)) || null;
  }

  return null;
}

function listRunningAntigravityProcesses(platform = process.platform) {
  const selfPids = new Set([process.pid, process.ppid].filter(Boolean));

  if (platform === "win32") {
    try {
      const psScript = `
$procs = Get-Process -Name 'Antigravity','Antigravity IDE' -ErrorAction SilentlyContinue
foreach ($p in $procs) {
  $exe = ''
  try { $exe = $p.Path } catch {}
  Write-Output ("{0}|{1}" -f $p.Id, $exe)
}
`.trim();
      const out = execFileSync(
        "powershell.exe",
        ["-NoProfile", "-NonInteractive", "-Command", psScript],
        { encoding: "utf8", timeout: 6000, windowsHide: true }
      ).trim();
      if (!out) return [];
      return out
        .split(/\r?\n/)
        .map((line) => line.trim())
        .filter(Boolean)
        .map((line) => {
          const sepIdx = line.indexOf("|");
          const pid = Number(sepIdx >= 0 ? line.slice(0, sepIdx) : line);
          const exePath = sepIdx >= 0 ? line.slice(sepIdx + 1).trim() : "";
          return { pid, exePath: exePath || null };
        })
        .filter((item) => Number.isFinite(item.pid) && item.pid > 0 && !selfPids.has(item.pid) && !isOrbitHudSelfCommand(item.exePath));
    } catch {
      return [];
    }
  }

  if (platform === "darwin") {
    try {
      const out = execFileSync("ps", ["-axo", "pid=,comm="], {
        encoding: "utf8",
        timeout: 4000,
      });
      const matches = [];
      for (const line of out.split(/\r?\n/)) {
        const trimmed = line.trim();
        if (!trimmed) continue;
        const m = trimmed.match(/^(\d+)\s+(.+)$/);
        if (!m) continue;
        const pid = Number(m[1]);
        const comm = m[2].trim();
        if (!Number.isFinite(pid) || selfPids.has(pid)) continue;
        if (isOrbitHudSelfCommand(comm)) continue;
        if (
          comm.includes("/Antigravity.app/Contents/MacOS/Antigravity") ||
          comm.includes("/Antigravity IDE.app/Contents/MacOS/") ||
          comm.endsWith("/MacOS/Antigravity") ||
          comm === "Antigravity"
        ) {
          const appIdx = comm.indexOf(".app/");
          const bundlePath = appIdx > 0 ? comm.slice(0, appIdx + 4) : null;
          matches.push({ pid, exePath: bundlePath || comm });
        }
      }
      return matches;
    } catch {
      return [];
    }
  }

  if (platform === "linux") {
    try {
      const out = execFileSync("ps", ["-axo", "pid=,comm=,args="], {
        encoding: "utf8",
        timeout: 4000,
      });
      const matches = [];
      for (const line of out.split(/\r?\n/)) {
        const trimmed = line.trim();
        if (!trimmed) continue;
        const m = trimmed.match(/^(\d+)\s+(\S+)\s*(.*)$/);
        if (!m) continue;
        const pid = Number(m[1]);
        const comm = m[2] || "";
        const args = m[3] || "";
        if (!Number.isFinite(pid) || selfPids.has(pid)) continue;
        if (isOrbitHudSelfCommand(comm) || isOrbitHudSelfCommand(args)) continue;
        // Skip child renderer/zygote/gpu helpers and language_server when identifying main app processes
        if (args.includes("--type=") || comm.includes("language_server")) continue;

        const baseComm = path.basename(comm).toLowerCase();
        const firstArgBase = path.basename((args.split(/\s+/)[0] || "")).toLowerCase();
        if (
          baseComm === "antigravity" ||
          baseComm === "antigravity-ide" ||
          firstArgBase === "antigravity" ||
          firstArgBase === "antigravity-ide"
        ) {
          let exePath = null;
          try {
            const procExe = fs.readlinkSync(`/proc/${pid}/exe`);
            if (procExe && !procExe.includes("(deleted)") && fs.existsSync(procExe)) {
              exePath = procExe;
            }
          } catch {
            // Fall back to first arg path if absolute
          }
          if (!exePath) {
            const firstToken = (args.split(/\s+/)[0] || "").trim();
            if (firstToken.startsWith("/") && fs.existsSync(firstToken)) {
              exePath = firstToken;
            }
          }
          matches.push({ pid, exePath });
        }
      }
      return matches;
    } catch {
      return [];
    }
  }

  return [];
}

function parseLanguageServerProcesses(output = "", selfPids = new Set()) {
  const matches = [];
  const seen = new Set();
  for (const rawLine of String(output || "").split(/\r?\n/)) {
    const trimmed = rawLine.trim();
    if (!trimmed) continue;
    const m = trimmed.match(/^(\d+)\s+(.+)$/);
    if (!m) continue;
    const pid = Number(m[1]);
    const rest = m[2].trim();
    if (!Number.isFinite(pid) || pid <= 1 || selfPids.has(pid) || seen.has(pid)) {
      continue;
    }
    if (isOrbitHudSelfCommand(rest)) continue;
    const lower = rest.toLowerCase();
    if (!lower.includes("language_server")) continue;
    const isAntigravityOwned =
      lower.includes("/antigravity.app/") ||
      lower.includes("/antigravity ide.app/") ||
      lower.includes("\\antigravity\\") ||
      lower.includes("--override_ide_name antigravity") ||
      lower.includes("--override_ide_name=antigravity") ||
      lower.includes("--app_data_dir antigravity") ||
      lower.includes("--app_data_dir=antigravity") ||
      lower.includes("antigravity/bin/language_server");
    if (isAntigravityOwned) {
      seen.add(pid);
      matches.push({ pid, command: rest });
    }
  }
  return matches;
}

function listRunningLanguageServerProcesses(platform = process.platform) {
  const selfPids = new Set([process.pid, process.ppid].filter(Boolean));
  if (platform === "win32") {
    try {
      const psScript = `
$procs = Get-CimInstance Win32_Process | Where-Object { $_.Name -match 'language_server' -and ($_.CommandLine -match 'antigravity' -or $_.ExecutablePath -match 'Antigravity') }
foreach ($p in $procs) {
  Write-Output ("{0} {1}" -f $p.ProcessId, ($p.CommandLine -or $p.ExecutablePath))
}
`.trim();
      const out = execFileSync(
        "powershell.exe",
        ["-NoProfile", "-NonInteractive", "-Command", psScript],
        { encoding: "utf8", timeout: 5000, windowsHide: true }
      );
      return parseLanguageServerProcesses(out, selfPids);
    } catch {
      return [];
    }
  }

  try {
    const out = execFileSync("ps", ["-axo", "pid=,comm=,args="], {
      encoding: "utf8",
      timeout: 4000,
    });
    return parseLanguageServerProcesses(out, selfPids);
  } catch {
    return [];
  }
}

async function waitForLanguageServersToExit(platform = process.platform) {
  const naturalDeadline = Date.now() + 2500;
  let lsProcs = listRunningLanguageServerProcesses(platform);
  while (lsProcs.length > 0 && Date.now() < naturalDeadline) {
    await sleep(180);
    lsProcs = listRunningLanguageServerProcesses(platform);
  }

  if (lsProcs.length === 0) return;

  // All Antigravity GUI apps have already exited; send graceful termination to lingering
  // orphaned language_server hubs so they cannot hold the old session or clobber credentials.
  for (const proc of lsProcs) {
    try {
      if (platform === "win32") {
        execFileSync("taskkill.exe", ["/PID", String(proc.pid)], {
          encoding: "utf8",
          timeout: 3000,
          windowsHide: true,
        });
      } else {
        process.kill(proc.pid, "SIGTERM");
      }
    } catch {
      // Ignore already exited
    }
  }

  const termDeadline = Date.now() + 2500;
  lsProcs = listRunningLanguageServerProcesses(platform);
  while (lsProcs.length > 0 && Date.now() < termDeadline) {
    await sleep(180);
    lsProcs = listRunningLanguageServerProcesses(platform);
  }
}

function requestGracefulQuit(procs, platform = process.platform) {
  if (platform === "win32") {
    // Request graceful window close first (no /F force flag so unsaved files prompt safely)
    try {
      const psScript = `
$procs = Get-Process -Name 'Antigravity','Antigravity IDE' -ErrorAction SilentlyContinue
foreach ($p in $procs) {
  try { [void]$p.CloseMainWindow() } catch {}
}
`.trim();
      execFileSync(
        "powershell.exe",
        ["-NoProfile", "-NonInteractive", "-Command", psScript],
        { encoding: "utf8", timeout: 5000, windowsHide: true }
      );
    } catch {
      try {
        execFileSync("taskkill.exe", ["/IM", "Antigravity.exe"], {
          encoding: "utf8",
          timeout: 5000,
          windowsHide: true,
        });
      } catch {
        // Ignore if already exiting
      }
    }
    return;
  }

  if (platform === "darwin") {
    const appNames = new Set();
    for (const p of procs || []) {
      const exe = String(p.exePath || "");
      if (exe.includes("Antigravity IDE.app")) {
        appNames.add("Antigravity IDE");
      } else {
        appNames.add("Antigravity");
      }
    }
    if (appNames.size === 0) appNames.add("Antigravity");
    let anyOsascriptFailed = false;
    for (const appName of appNames) {
      try {
        execFileSync(
          "/usr/bin/osascript",
          ["-e", `tell application "${appName}" to quit`],
          { encoding: "utf8", timeout: 4000 }
        );
      } catch {
        anyOsascriptFailed = true;
      }
    }
    if (anyOsascriptFailed) {
      for (const p of procs) {
        try {
          process.kill(p.pid, "SIGTERM");
        } catch {
          // Ignore ESRCH
        }
      }
    }
    return;
  }

  if (platform === "linux") {
    for (const p of procs) {
      try {
        process.kill(p.pid, "SIGTERM");
      } catch {
        // Ignore ESRCH
      }
    }
  }
}

function relaunchAntigravity(launchPath, platform = process.platform) {
  if (platform === "darwin") {
    const args = launchPath && launchPath.endsWith(".app")
      ? ["-a", launchPath]
      : ["-a", "Antigravity"];
    const child = spawn("/usr/bin/open", args, {
      detached: true,
      stdio: "ignore",
    });
    child.unref();
    return true;
  }

  if (!launchPath) {
    return false;
  }

  const child = spawn(launchPath, [], {
    detached: true,
    stdio: "ignore",
    windowsHide: false,
  });
  child.unref();
  return true;
}

/**
 * Gracefully quits Antigravity Desktop (never force-killing unsaved work),
 * waits for all main processes to exit, runs `betweenQuitAndRelaunch()` while
 * Antigravity is stopped so shutdown flush cannot overwrite credentials,
 * and relaunches Antigravity.
 */
async function restartAntigravityApp({
  betweenQuitAndRelaunch = null,
  timeoutMs = 8000,
  platform = process.platform,
} = {}) {
  const initialProcs = listRunningAntigravityProcesses(platform);
  const wasRunning = initialProcs.length > 0;
  const discoveredPaths = [];
  for (const p of initialProcs) {
    if (p.exePath && !discoveredPaths.includes(p.exePath)) {
      discoveredPaths.push(p.exePath);
    }
  }
  if (discoveredPaths.length === 0) {
    const fallback = findDefaultExecutablePath(platform);
    if (fallback) discoveredPaths.push(fallback);
  }
  const discoveredPath = discoveredPaths[0] || null;

  if (wasRunning) {
    requestGracefulQuit(initialProcs, platform);

    const deadline = Date.now() + Math.max(1500, Number(timeoutMs) || 8000);
    let remaining = listRunningAntigravityProcesses(platform);
    while (remaining.length > 0 && Date.now() < deadline) {
      await sleep(220);
      remaining = listRunningAntigravityProcesses(platform);
    }

    if (remaining.length > 0) {
      return {
        ok: false,
        wasRunning: true,
        relaunched: false,
        reason: "timeout_waiting_for_exit",
        error:
          "Antigravity is still open (check for an unsaved-file prompt), so OrbitHUD did not force-close it.",
      };
    }
  }

  // Ensure any lingering Antigravity language_server / hub process has exited before mutating credentials
  await waitForLanguageServersToExit(platform);
  await sleep(250);

  if (typeof betweenQuitAndRelaunch === "function") {
    await betweenQuitAndRelaunch();
  }

  let relaunched = false;
  try {
    if (discoveredPaths.length > 0) {
      for (const lp of discoveredPaths) {
        if (relaunchAntigravity(lp, platform)) {
          relaunched = true;
        }
      }
    } else {
      relaunched = relaunchAntigravity(null, platform);
    }
  } catch (err) {
    return {
      ok: false,
      wasRunning,
      relaunched: false,
      reason: "relaunch_failed",
      error: `Credentials updated, but automatic relaunch failed (${err.message}). Please open Antigravity manually.`,
    };
  }

  if (!relaunched) {
    return {
      ok: true,
      wasRunning,
      relaunched: false,
      reason: "executable_not_found",
      warning:
        "Credentials updated while Antigravity was closed. Open Antigravity to continue.",
    };
  }

  return {
    ok: true,
    wasRunning,
    relaunched: true,
    launchPath: discoveredPath,
    launchPaths: discoveredPaths,
  };
}

module.exports = {
  findDefaultExecutablePath,
  listRunningAntigravityProcesses,
  parseLanguageServerProcesses,
  listRunningLanguageServerProcesses,
  restartAntigravityApp,
};
