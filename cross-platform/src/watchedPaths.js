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

  // A file event only triggers a normal refresh: busy directories (~/.claude, ~/.codex, Cursor's
  // globalStorage) change on every prompt, so events never force external API calls; a login or
  // logout changes the provider's credential fingerprint, which already bypasses the cache.
  const ordered = [];
  function add(dir) {
    if (!dir) return;
    const normalized = path.normalize(dir);
    if (!ordered.includes(normalized)) ordered.push(normalized);
  }

  if (enabled.has("antigravity")) {
    for (const dir of getCandidateDaemonDirs(home)) {
      add(dir);
    }
  }
  if (enabled.has("claude-code")) {
    add(env.CLAUDE_CONFIG_DIR || path.join(home, ".claude"));
  }
  if (enabled.has("codex")) {
    add(env.CODEX_HOME || path.join(home, ".codex"));
  }
  if (enabled.has("github-copilot")) {
    add(path.join(home, ".config", "gh"));
    add(path.join(home, ".config", "github-copilot"));
  }
  if (enabled.has("cursor")) {
    add(path.dirname(getCursorStateDbPath(platform, home, env)));
  }
  if (enabled.has("gemini")) {
    add(path.join(home, ".gemini"));
  }

  return ordered.map((dir) => ({ dir }));
}

module.exports = {
  getWatchedDirsForProviders,
};
