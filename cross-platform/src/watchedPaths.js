"use strict";

const path = require("node:path");
const os = require("node:os");
const { getCandidateDaemonDirs } = require("./quotaFetcher");
const { getCursorStateDbPath } = require("./providers/cursorProvider");

/**
 * Returns only the auth/daemon directories relevant to currently enabled providers,
 * avoiding unnecessary OS watcher churn (e.g. watching all of ~/.gemini when only Antigravity is enabled).
 */
function getWatchedDirsForProviders(enabledProviders = ["antigravity"], options = {}) {
  const home = options.home || os.homedir();
  const env = options.env || process.env;
  const platform = options.platform || process.platform;
  const enabled = new Set(Array.isArray(enabledProviders) ? enabledProviders : ["antigravity"]);

  const ordered = [];
  const forceMap = new Map();

  function add(dir, triggersExternalRefresh) {
    if (!dir) return;
    const normalized = path.normalize(dir);
    if (forceMap.has(normalized)) {
      forceMap.set(normalized, forceMap.get(normalized) || Boolean(triggersExternalRefresh));
    } else {
      ordered.push(normalized);
      forceMap.set(normalized, Boolean(triggersExternalRefresh));
    }
  }

  if (enabled.has("antigravity")) {
    for (const dir of getCandidateDaemonDirs(home)) {
      add(dir, false);
    }
  }
  if (enabled.has("claude-code")) {
    // Claude Code appends to ~/.claude/history.jsonl etc. on every prompt. Those writes must not
    // force an API/credential refresh; login changes are caught by the credential fingerprint.
    add(env.CLAUDE_CONFIG_DIR || path.join(home, ".claude"), false);
  }
  if (enabled.has("codex")) {
    // Codex appends to history.jsonl on every prompt; auth.json changes are caught by the
    // credential fingerprint, so these writes must not force an API refresh.
    add(env.CODEX_HOME || path.join(home, ".codex"), false);
  }
  if (enabled.has("github-copilot")) {
    add(path.join(home, ".config", "gh"), true);
    add(path.join(home, ".config", "github-copilot"), true);
  }
  if (enabled.has("cursor")) {
    add(path.dirname(getCursorStateDbPath(platform, home, env)), true);
  }
  if (enabled.has("gemini")) {
    add(path.join(home, ".gemini"), true);
  }

  return ordered.map((dir) => ({
    dir,
    triggersExternalRefresh: forceMap.get(dir) === true,
  }));
}

module.exports = {
  getWatchedDirsForProviders,
};
