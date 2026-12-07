"use strict";

const fs = require("node:fs");
const { getDevToolsPortPath } = require("./credentialBridge");

function readDevToolsPort(portFilePath = getDevToolsPortPath()) {
  try {
    if (!fs.existsSync(portFilePath)) return null;
    const firstLine = fs
      .readFileSync(portFilePath, "utf8")
      .split(/\r?\n/)[0]
      .trim();
    const port = parseInt(firstLine, 10);
    return Number.isFinite(port) && port > 1024 ? port : null;
  } catch {
    return null;
  }
}

async function reloadActiveAntigravityWindow(portFilePath = getDevToolsPortPath()) {
  if (typeof WebSocket !== "function") {
    return false;
  }
  const port = readDevToolsPort(portFilePath);
  if (!port) return false;

  let targets = [];
  try {
    const res = await fetch(`http://127.0.0.1:${port}/json/list`, {
      signal: AbortSignal.timeout(1500),
    });
    if (!res.ok) return false;
    targets = await res.json();
  } catch {
    return false;
  }

  const target =
    (Array.isArray(targets) &&
      targets.find(
        (t) =>
          t.type === "page" &&
          (String(t.url || "").includes("127.0.0.1") ||
            String(t.title || "").includes("Antigravity"))
      )) ||
    (Array.isArray(targets) && targets.find((t) => t.type === "page"));

  if (!target || !target.webSocketDebuggerUrl) {
    return false;
  }

  return await new Promise((resolve) => {
    let settled = false;
    let ws = null;
    const finish = (val) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      try {
        ws?.close();
      } catch {
        // ignore
      }
      resolve(val);
    };

    const timer = setTimeout(() => finish(false), 1800);

    try {
      ws = new WebSocket(target.webSocketDebuggerUrl);
      ws.onopen = () => {
        try {
          ws.send(
            JSON.stringify({
              id: 1,
              method: "Page.reload",
              params: { ignoreCache: true },
            })
          );
          setTimeout(() => finish(true), 250);
        } catch {
          finish(false);
        }
      };
      ws.onerror = () => finish(false);
    } catch {
      finish(false);
    }
  });
}

module.exports = {
  readDevToolsPort,
  reloadActiveAntigravityWindow,
};
