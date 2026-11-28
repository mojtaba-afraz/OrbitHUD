"use strict";

const HOTKEY_PRESETS = {
  toggleVisibility: [
    { id: "alt+shift+o", accelerator: "Alt+Shift+O", label: "Alt+Shift+O" },
    { id: "ctrl+alt+o", accelerator: "Control+Alt+O", label: "Ctrl+Alt+O" },
    { id: "cmd+shift+o", accelerator: "CommandOrControl+Shift+O", label: "Ctrl/Cmd+Shift+O" },
    { id: "off", accelerator: null, label: "Off" },
  ],
  toggleCompactLayout: [
    { id: "alt+shift+p", accelerator: "Alt+Shift+P", label: "Alt+Shift+P" },
    { id: "ctrl+alt+p", accelerator: "Control+Alt+P", label: "Ctrl+Alt+P" },
    { id: "cmd+shift+p", accelerator: "CommandOrControl+Shift+P", label: "Ctrl/Cmd+Shift+P" },
    { id: "off", accelerator: null, label: "Off" },
  ],
};

const DEFAULT_HOTKEYS = {
  toggleVisibility: "alt+shift+o",
  toggleCompactLayout: "alt+shift+p",
};

function sanitizeHotkeyPreset(action, raw) {
  const presets = HOTKEY_PRESETS[action];
  if (!presets) return "off";
  if (typeof raw === "string" && presets.some((p) => p.id === raw)) {
    return raw;
  }
  return DEFAULT_HOTKEYS[action] || "off";
}

function getHotkeyMeta(action, presetId) {
  const presets = HOTKEY_PRESETS[action] || [];
  const cleanId = sanitizeHotkeyPreset(action, presetId);
  return presets.find((p) => p.id === cleanId) || { id: "off", accelerator: null, label: "Off" };
}

function registerGlobalHotkeys(globalShortcut, bindings, handlers) {
  const statuses = {};
  if (!globalShortcut) {
    return {
      toggleVisibility: "disabled",
      toggleCompactLayout: "disabled",
    };
  }

  try {
    globalShortcut.unregisterAll();
  } catch {
    // ignore cleanup failures
  }

  for (const action of ["toggleVisibility", "toggleCompactLayout"]) {
    const meta = getHotkeyMeta(action, bindings?.[action]);
    if (!meta.accelerator) {
      statuses[action] = "disabled";
      continue;
    }
    const handler = handlers?.[action];
    if (typeof handler !== "function") {
      statuses[action] = "disabled";
      continue;
    }
    try {
      const ok = globalShortcut.register(meta.accelerator, handler);
      statuses[action] = ok ? "registered" : "conflict";
    } catch {
      statuses[action] = "conflict";
    }
  }

  return statuses;
}

module.exports = {
  HOTKEY_PRESETS,
  DEFAULT_HOTKEYS,
  sanitizeHotkeyPreset,
  getHotkeyMeta,
  registerGlobalHotkeys,
};
