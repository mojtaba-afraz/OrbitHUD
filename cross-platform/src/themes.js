"use strict";

const THEME_OPTIONS = [
  { id: "obsidian", label: "Obsidian" },
  { id: "frost", label: "Frost" },
  { id: "midnight", label: "Midnight" },
  { id: "auto", label: "Auto (System)" },
];

const DEFAULT_THEME = "obsidian";

function sanitizeTheme(raw) {
  if (typeof raw !== "string") return DEFAULT_THEME;
  const normalized = raw.trim().toLowerCase();
  if (THEME_OPTIONS.some((t) => t.id === normalized)) {
    return normalized;
  }
  return DEFAULT_THEME;
}

function resolveTheme(theme, isSystemDark = true) {
  const clean = sanitizeTheme(theme);
  if (clean === "auto") {
    return isSystemDark ? "obsidian" : "frost";
  }
  return clean;
}

module.exports = {
  THEME_OPTIONS,
  DEFAULT_THEME,
  sanitizeTheme,
  resolveTheme,
};
