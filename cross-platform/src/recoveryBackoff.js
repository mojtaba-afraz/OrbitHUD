"use strict";

/**
 * Recovery poll interval while the local Antigravity server is signed out or unreachable:
 * 3s, 6s, 12s, … capped at 10s while signed out (sign-in is not observable on disk) and 30s
 * while disconnected (daemon-file watchers catch the restart), and never slower than the
 * user's own interval. Mirrors UsageViewModel.fastRecoveryInterval on macOS.
 */
function fastRecoveryIntervalMs(streak, userIntervalMs, { holdFastest = false, signedOut = false } = {}) {
  const baseMs = 3000;
  if (holdFastest) return baseMs;
  const capMs = Math.min(signedOut ? 10_000 : 30_000, Math.max(userIntervalMs, baseMs));
  const exponent = Math.min(Math.max(streak, 0), 8);
  return Math.min(baseMs * 2 ** exponent, capMs);
}

module.exports = { fastRecoveryIntervalMs };
