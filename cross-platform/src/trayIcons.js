"use strict";

// Draws the per-provider tray badges (a rounded square in the provider colour with
// the percentage on it) straight into a pixel buffer. Windows and Linux trays cannot
// show text next to the icon, so the number has to live inside the icon itself.
// Pure: no canvas, no Electron, so it is unit-testable.

const EXHAUSTED_HEX = "#FF5252";

// 3×5 glyphs, one string per row ("#" = ink).
const GLYPHS = {
  0: ["###", "#.#", "#.#", "#.#", "###"],
  1: [".#.", "##.", ".#.", ".#.", "###"],
  2: ["###", "..#", "###", "#..", "###"],
  3: ["###", "..#", "###", "..#", "###"],
  4: ["#.#", "#.#", "###", "..#", "..#"],
  5: ["###", "#..", "###", "..#", "###"],
  6: ["###", "#..", "###", "#.#", "###"],
  7: ["###", "..#", ".#.", ".#.", ".#."],
  8: ["###", "#.#", "###", "#.#", "###"],
  9: ["###", "#.#", "###", "..#", "###"],
  // hourglass for a provider whose limits are all used up
  X: ["###", "#.#", ".#.", "#.#", "###"],
  "-": ["...", "...", "###", "...", "..."],
};

function hexToRgb(hex) {
  const clean = String(hex || "").replace("#", "");
  const full = clean.length === 3 ? clean.split("").map((c) => c + c).join("") : clean;
  const num = parseInt(full, 16);
  if (!Number.isFinite(num) || full.length !== 6) return { r: 61, g: 219, b: 148 };
  return { r: (num >> 16) & 255, g: (num >> 8) & 255, b: num & 255 };
}

function relativeLuminance({ r, g, b }) {
  const ch = (v) => {
    const c = v / 255;
    return c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4;
  };
  return 0.2126 * ch(r) + 0.7152 * ch(g) + 0.0722 * ch(b);
}

/** Text shown on a badge: the percentage, or the hourglass glyph when used up. */
function badgeText(item) {
  if (!item) return "-";
  if (item.isExhausted) return "X";
  const pct = Math.max(0, Math.min(100, Math.round(Number(item.percentage) || 0)));
  return String(pct);
}

/** Largest integer glyph scale (and its gap) that fits `count` glyphs into `inner` px. */
function fitScale(count, inner) {
  for (let scale = 8; scale >= 1; scale--) {
    const gap = Math.max(1, Math.floor(scale / 2));
    const width = count * 3 * scale + (count - 1) * gap;
    if (width <= inner && 5 * scale <= inner) return { scale, gap, width, height: 5 * scale };
  }
  return { scale: 1, gap: 1, width: count * 3 + (count - 1), height: 5 };
}

/**
 * @returns {{ width:number, height:number, buffer:Buffer }} BGRA pixels (the byte
 * order nativeImage.createFromBitmap expects).
 */
function renderBadgeBitmap({ text = "-", accentHex = "#3DDB94", exhausted = false, size = 16 } = {}) {
  const px = Math.max(8, Math.round(size));
  const buffer = Buffer.alloc(px * px * 4);
  const bg = hexToRgb(exhausted ? EXHAUSTED_HEX : accentHex);
  const ink = relativeLuminance(bg) > 0.45 ? { r: 15, g: 23, b: 42 } : { r: 255, g: 255, b: 255 };
  const radius = px * 0.28;

  const put = (x, y, color, alpha) => {
    if (x < 0 || y < 0 || x >= px || y >= px || alpha <= 0) return;
    const i = (y * px + x) * 4;
    buffer[i] = color.b;
    buffer[i + 1] = color.g;
    buffer[i + 2] = color.r;
    buffer[i + 3] = Math.round(Math.min(1, alpha) * 255);
  };

  // Rounded square with a soft (anti-aliased) edge.
  for (let y = 0; y < px; y++) {
    for (let x = 0; x < px; x++) {
      const cx = x + 0.5;
      const cy = y + 0.5;
      const dx = Math.max(radius - cx, 0, cx - (px - radius));
      const dy = Math.max(radius - cy, 0, cy - (px - radius));
      const dist = Math.hypot(dx, dy);
      const coverage = Math.max(0, Math.min(1, radius - dist + 0.5));
      put(x, y, bg, coverage);
    }
  }

  const chars = String(text).split("").filter((c) => GLYPHS[c]);
  if (chars.length === 0) return { width: px, height: px, buffer };
  const pad = Math.max(1, Math.round(px * 0.09));
  const { scale, gap, width, height } = fitScale(chars.length, px - pad * 2);
  let originX = Math.floor((px - width) / 2);
  const originY = Math.floor((px - height) / 2);

  for (const ch of chars) {
    const glyph = GLYPHS[ch];
    for (let row = 0; row < 5; row++) {
      for (let col = 0; col < 3; col++) {
        if (glyph[row][col] !== "#") continue;
        for (let sy = 0; sy < scale; sy++) {
          for (let sx = 0; sx < scale; sx++) {
            put(originX + col * scale + sx, originY + row * scale + sy, ink, 1);
          }
        }
      }
    }
    originX += 3 * scale + gap;
  }
  return { width: px, height: px, buffer };
}

/** Tooltip line for one tray item, e.g. "Claude Code · 5h: 12% · resets in 1h 15m". */
function trayTooltip(item, providerName) {
  if (!item) return "OrbitHUD";
  const name = providerName || item.providerId;
  const head = `${name} · ${item.fullLabel || item.shortTitle}`;
  if (item.isExhausted) {
    return `${head}: used up${item.resetDuration ? ` · back in ${item.resetDuration}` : ""}`;
  }
  return `${head}: ${item.percentage}%${
    item.resetDuration && item.percentage < 100 ? ` · resets in ${item.resetDuration}` : ""
  }`;
}

/** Text strip for the macOS tray title, e.g. "AGY 11%  CC 12%" or "CC ↻52m". */
function trayTitleStrip(items, shortNameFor) {
  if (!items || items.length === 0) return "";
  const multi = new Set(items.map((i) => i.providerId)).size > 1;
  return items
    .map((item) => {
      const label = multi ? `${shortNameFor(item.providerId)} ` : "";
      const value = item.isExhausted ? `↻${item.resetDuration || "–"}` : `${item.percentage}%`;
      return `${label}${value}`;
    })
    .join("  ");
}

module.exports = {
  GLYPHS,
  badgeText,
  fitScale,
  renderBadgeBitmap,
  trayTooltip,
  trayTitleStrip,
};
