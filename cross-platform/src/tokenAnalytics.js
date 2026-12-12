"use strict";

const fs = require("node:fs");
const path = require("node:path");
const os = require("node:os");

function formatTokenCount(count) {
  const n = Number(count) || 0;
  if (n >= 1_000_000) return `${(n / 1_000_000).toFixed(1)}M`;
  if (n >= 1_000) return `${(n / 1_000).toFixed(1)}K`;
  return String(Math.round(n));
}

function humanReadableModelName(raw) {
  const str = String(raw || "unknown");
  const lower = str.toLowerCase();
  if (lower.includes("argon")) return "Gemini 4 Argon";
  if (lower.includes("gemini-2.5-pro") || lower.includes("gemini-pro")) return "Gemini Pro";
  if (lower.includes("flash-lite")) return "Gemini Flash Lite";
  if (lower.includes("flash")) return "Gemini Flash";
  if (lower.includes("claude") && lower.includes("sonnet")) return "Claude Sonnet";
  if (lower.includes("claude") && lower.includes("opus")) return "Claude Opus";
  return str
    .replace(/[-_]+/g, " ")
    .replace(/\b\w/g, (c) => c.toUpperCase());
}

function localDayKey(date) {
  const y = date.getFullYear();
  const m = String(date.getMonth() + 1).padStart(2, "0");
  const d = String(date.getDate()).padStart(2, "0");
  return `${y}-${m}-${d}`;
}

function utcDayKey(date) {
  const y = date.getUTCFullYear();
  const m = String(date.getUTCMonth() + 1).padStart(2, "0");
  const d = String(date.getUTCDate()).padStart(2, "0");
  return `${y}-${m}-${d}`;
}

/**
 * @param {string} content transcript.jsonl text
 * @param {number} [fallbackMs] timestamp for steps without a parseable `created_at`. Pass the
 *   file's mtime so re-parsing never moves old steps into "today".
 */
function parseTranscriptJSONL(content, fallbackMs = Date.now()) {
  if (!content || typeof content !== "string") return [];
  const steps = [];
  for (const line of content.split(/\r?\n/)) {
    if (!line.includes('"input_tokens"') && !line.includes('"output_tokens"')) {
      continue;
    }
    let obj;
    try {
      obj = JSON.parse(line);
    } catch {
      continue;
    }
    if (!obj || typeof obj !== "object") continue;
    const inputTokens = Number(obj.input_tokens) || 0;
    const outputTokens = Number(obj.output_tokens) || 0;
    const cacheReadTokens = Number(obj.cache_read_tokens) || 0;
    if (inputTokens <= 0 && outputTokens <= 0 && cacheReadTokens <= 0) continue;

    const parsedDate = obj.created_at ? Date.parse(obj.created_at) : NaN;
    steps.push({
      createdAtMs: Number.isFinite(parsedDate) ? parsedDate : fallbackMs,
      model: typeof obj.model === "string" && obj.model ? obj.model : "unknown",
      inputTokens,
      outputTokens,
      cacheReadTokens,
    });
  }
  return steps;
}

function aggregateTranscriptSteps(
  steps = [],
  scannedConversationsCount = 0,
  referenceDateMs = Date.now(),
  options = {}
) {
  const useUTC = Boolean(options.useUTC);
  const keyFn = useUTC ? utcDayKey : localDayKey;
  const refDate = new Date(referenceDateMs);
  const todayKey = keyFn(refDate);

  const bucketsByKey = new Map();
  const orderedKeys = [];
  const weekdayNames = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];

  for (let offset = 6; offset >= 0; offset--) {
    const d = new Date(referenceDateMs);
    if (useUTC) {
      d.setUTCHours(0, 0, 0, 0);
      d.setUTCDate(d.getUTCDate() - offset);
    } else {
      d.setHours(0, 0, 0, 0);
      d.setDate(d.getDate() - offset);
    }
    const key = keyFn(d);
    const dayLabel = weekdayNames[useUTC ? d.getUTCDay() : d.getDay()];
    orderedKeys.push(key);
    bucketsByKey.set(key, {
      id: key,
      dayLabel,
      inputTokens: 0,
      outputTokens: 0,
      cacheReadTokens: 0,
      totalTokens: 0,
      stepCount: 0,
    });
  }

  let todayInputTokens = 0;
  let todayOutputTokens = 0;
  let todayCacheReadTokens = 0;
  let todayStepCount = 0;
  let sevenDayTotalTokens = 0;
  const modelsByKey = new Map();
  let latestStep = null;

  for (const step of steps) {
    if (!latestStep || step.createdAtMs > latestStep.createdAtMs) {
      latestStep = step;
    }
    const stepKey = keyFn(new Date(step.createdAtMs));
    const stepTotal = step.inputTokens + step.outputTokens + step.cacheReadTokens;

    if (stepKey === todayKey) {
      todayInputTokens += step.inputTokens;
      todayOutputTokens += step.outputTokens;
      todayCacheReadTokens += step.cacheReadTokens;
      todayStepCount += 1;
    }

    const bucket = bucketsByKey.get(stepKey);
    if (bucket) {
      bucket.inputTokens += step.inputTokens;
      bucket.outputTokens += step.outputTokens;
      bucket.cacheReadTokens += step.cacheReadTokens;
      bucket.totalTokens += stepTotal;
      bucket.stepCount += 1;
      sevenDayTotalTokens += stepTotal;

      const modelName = humanReadableModelName(step.model);
      const entry = modelsByKey.get(modelName) || {
        id: modelName,
        modelName,
        inputTokens: 0,
        outputTokens: 0,
        cacheReadTokens: 0,
        totalTokens: 0,
        stepCount: 0,
      };
      entry.inputTokens += step.inputTokens;
      entry.outputTokens += step.outputTokens;
      entry.cacheReadTokens += step.cacheReadTokens;
      entry.totalTokens += stepTotal;
      entry.stepCount += 1;
      modelsByKey.set(modelName, entry);
    }
  }

  const dailyBuckets = orderedKeys.map((k) => bucketsByKey.get(k));
  const modelBreakdowns = Array.from(modelsByKey.values()).sort(
    (a, b) => b.totalTokens - a.totalTokens
  );

  return {
    todayInputTokens,
    todayOutputTokens,
    todayCacheReadTokens,
    todayTotalTokens: todayInputTokens + todayOutputTokens + todayCacheReadTokens,
    todayStepCount,
    sevenDayTotalTokens,
    activeModelName: latestStep ? humanReadableModelName(latestStep.model) : null,
    dailyBuckets,
    modelBreakdowns,
    scannedConversationsCount,
  };
}

class TranscriptUsageAggregator {
  constructor(brainDir = path.join(os.homedir(), ".gemini", "antigravity", "brain")) {
    this.brainDir = brainDir;
    this.fileCache = new Map(); // path -> { mtimeMs, size, steps }
    this.lastCacheKey = null;
    this.lastSummary = null;
  }

  collectUsageSummary(referenceDateMs = Date.now(), options = {}) {
    const useUTC = Boolean(options.useUTC);
    const keyFn = useUTC ? utcDayKey : localDayKey;
    const todayKey = keyFn(new Date(referenceDateMs));

    const transcriptFiles = [];
    try {
      const dirs = fs.readdirSync(this.brainDir, { withFileTypes: true });
      for (const entry of dirs) {
        if (!entry.isDirectory() || entry.name.startsWith(".")) continue;
        const tPath = path.join(
          this.brainDir,
          entry.name,
          ".system_generated",
          "logs",
          "transcript.jsonl"
        );
        if (fs.existsSync(tPath)) {
          transcriptFiles.push(tPath);
        }
      }
    } catch {
      // brain dir missing or unreadable
    }

    const fileMetaList = [];
    const signatures = [];
    const activePaths = new Set();
    for (const filePath of transcriptFiles) {
      try {
        const st = fs.statSync(filePath);
        fileMetaList.push({ filePath, mtimeMs: st.mtimeMs, size: st.size });
        signatures.push(`${filePath}|${st.mtimeMs}|${st.size}`);
        activePaths.add(filePath);
      } catch {
        // ignore unreadable transcript file
      }
    }
    signatures.sort();
    const cacheKey = JSON.stringify([useUTC, todayKey, signatures]);
    if (cacheKey === this.lastCacheKey && this.lastSummary) {
      return this.lastSummary;
    }

    for (const cachedPath of this.fileCache.keys()) {
      if (!activePaths.has(cachedPath)) {
        this.fileCache.delete(cachedPath);
      }
    }

    const allSteps = [];
    for (const item of fileMetaList) {
      try {
        const cached = this.fileCache.get(item.filePath);
        if (cached && cached.mtimeMs === item.mtimeMs && cached.size === item.size) {
          allSteps.push(...cached.steps);
          continue;
        }
        const raw = fs.readFileSync(item.filePath, "utf8");
        const parsed = parseTranscriptJSONL(raw, item.mtimeMs);
        this.fileCache.set(item.filePath, {
          mtimeMs: item.mtimeMs,
          size: item.size,
          steps: parsed,
        });
        allSteps.push(...parsed);
      } catch {
        // ignore unreadable transcript file
      }
    }

    const summary = aggregateTranscriptSteps(
      allSteps,
      transcriptFiles.length,
      referenceDateMs,
      options
    );
    this.lastCacheKey = cacheKey;
    this.lastSummary = summary;
    return summary;
  }
}

module.exports = {
  formatTokenCount,
  humanReadableModelName,
  parseTranscriptJSONL,
  aggregateTranscriptSteps,
  TranscriptUsageAggregator,
};
