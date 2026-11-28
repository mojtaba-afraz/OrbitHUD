"use strict";

const assert = require("node:assert/strict");
const { THEME_OPTIONS, DEFAULT_THEME, sanitizeTheme, resolveTheme } = require("../src/themes");

console.log("Running Glassmorphic Themes & Auto Adaptation tests (#8)...");

assert.deepEqual(
  THEME_OPTIONS.map((t) => t.id),
  ["obsidian", "frost", "midnight", "auto"]
);
assert.equal(DEFAULT_THEME, "obsidian");
assert.equal(sanitizeTheme("obsidian"), "obsidian");
assert.equal(sanitizeTheme("FROST"), "frost");
assert.equal(sanitizeTheme("midnight"), "midnight");
assert.equal(sanitizeTheme("auto"), "auto");
assert.equal(sanitizeTheme("neon"), "obsidian");
assert.equal(sanitizeTheme(null), "obsidian");

assert.equal(resolveTheme("obsidian", false), "obsidian");
assert.equal(resolveTheme("frost", true), "frost");
assert.equal(resolveTheme("midnight", false), "midnight");
assert.equal(resolveTheme("auto", true), "obsidian");
assert.equal(resolveTheme("auto", false), "frost");

console.log("  ✓ Theme options, sanitization, and Auto light/dark resolution passed");
console.log("✅ All Glassmorphic Themes tests passed!");
