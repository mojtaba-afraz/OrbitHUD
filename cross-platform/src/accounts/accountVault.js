"use strict";

const fs = require("node:fs");
const path = require("node:path");
const os = require("node:os");
const defaultBridge = require("./credentialBridge");

const ACCOUNT_ICON_PRESETS = [
  { id: "person", label: "Personal" },
  { id: "briefcase", label: "Work" },
  { id: "building", label: "Company" },
  { id: "graduationcap", label: "Study" },
  { id: "laptop", label: "Dev" },
  { id: "terminal", label: "CLI" },
  { id: "cpu", label: "Compute" },
  { id: "sparkles", label: "AI" },
  { id: "bolt", label: "Fast" },
  { id: "flame", label: "Heavy" },
  { id: "rocket", label: "Launch" },
  { id: "star", label: "Primary" },
  { id: "crown", label: "VIP" },
  { id: "shield", label: "Backup" },
  { id: "globe", label: "Cloud" },
  { id: "gamecontroller", label: "Side" },
];

const ACCOUNT_COLOR_PRESETS = [
  { id: "emerald", label: "Emerald", hex: "#3DDB94" },
  { id: "cyan", label: "Cyan", hex: "#38BDF8" },
  { id: "indigo", label: "Indigo", hex: "#818CF8" },
  { id: "amber", label: "Amber", hex: "#FAB838" },
  { id: "rose", label: "Rose", hex: "#FB7185" },
  { id: "slate", label: "Slate", hex: "#94A3B8" },
];

const VALID_ICON_IDS = new Set(ACCOUNT_ICON_PRESETS.map((p) => p.id));
const VALID_COLOR_IDS = new Set(ACCOUNT_COLOR_PRESETS.map((p) => p.id));

function sanitizeIconName(iconName) {
  if (typeof iconName !== "string") return null;
  const clean = iconName.trim();
  return VALID_ICON_IDS.has(clean) ? clean : null;
}

function sanitizeIconColor(iconColor) {
  if (typeof iconColor !== "string") return null;
  const clean = iconColor.trim().toLowerCase();
  return VALID_COLOR_IDS.has(clean) ? clean : null;
}

function getDefaultIndexPath() {
  return path.join(
    os.homedir(),
    ".gemini",
    "antigravity-usage-widget",
    "accounts_index.json"
  );
}

function getDefaultSessionsPath() {
  return path.join(
    os.homedir(),
    ".gemini",
    "antigravity-usage-widget",
    "accounts_sessions.enc.json"
  );
}

function getElectronSafeStorage() {
  try {
    const electron = require("electron");
    if (
      electron &&
      electron.safeStorage &&
      electron.safeStorage.isEncryptionAvailable()
    ) {
      return electron.safeStorage;
    }
  } catch {
    // Outside Electron
  }
  return null;
}

function extractDualQuota(groups = []) {
  const agyGroups = (groups || []).filter(
    (g) => !g.providerId || g.providerId === "antigravity"
  );
  const primary =
    agyGroups.find((g) => {
      const l = (g.displayName || "").toLowerCase();
      return l.includes("gemini") && !l.includes("argon");
    }) || agyGroups[0];

  if (!primary || !Array.isArray(primary.buckets)) {
    return {
      fiveHourFraction: null,
      fiveHourResetTime: null,
      weeklyFraction: null,
      weeklyResetTime: null,
    };
  }

  const fh = primary.buckets.find((b) => {
    const w = (b.window || "").toLowerCase();
    return w === "5h" || w === "5hr" || w === "five_hour" || String(b.id || "").toLowerCase().includes("5h");
  });
  const wk = primary.buckets.find((b) => {
    const w = (b.window || "").toLowerCase();
    return w === "weekly" || String(b.id || "").toLowerCase().includes("weekly");
  });

  return {
    fiveHourFraction: typeof fh?.remainingFraction === "number" ? fh.remainingFraction : null,
    fiveHourResetTime: fh?.resetTime || null,
    weeklyFraction: typeof wk?.remainingFraction === "number" ? wk.remainingFraction : null,
    weeklyResetTime: wk?.resetTime || null,
  };
}

function formatResetCountdown(resetIso, nowMs = Date.now()) {
  if (!resetIso) return "Ready";
  const resetMs = Date.parse(resetIso);
  if (!Number.isFinite(resetMs)) return "Ready";
  const diff = resetMs - nowMs;
  if (diff <= 0) return "Ready (Refilled)";
  const totalMins = Math.floor(diff / 60000);
  const days = Math.floor(totalMins / (60 * 24));
  const hours = Math.floor((totalMins % (60 * 24)) / 60);
  const mins = totalMins % 60;
  if (days > 0) return `Resets in ${days}d ${hours}h`;
  if (hours > 0) return `Resets in ${hours}h ${mins}m`;
  return `Resets in ${Math.max(mins, 1)}m`;
}

/**
 * Compact countdown for narrow columns, same format as the quota rows:
 * "4d 3h", "1h 11m", "52m", or "full" once the limit is at 100% / has refilled.
 */
function formatShortCountdown(percent, resetIso, nowMs = Date.now()) {
  if (Number(percent) >= 100) return "full";
  return formatCompactResetDuration(resetIso, nowMs) || "full";
}

function computeEffectiveProfile(profile, nowMs = Date.now()) {
  let fhFrac = typeof profile.fiveHourFraction === "number" ? profile.fiveHourFraction : 1.0;
  const fhResetMs = profile.fiveHourResetTime ? Date.parse(profile.fiveHourResetTime) : null;
  const fhExpired = fhResetMs !== null && Number.isFinite(fhResetMs) && fhResetMs <= nowMs;
  if (fhExpired && fhFrac < 1.0) fhFrac = 1.0;
  fhFrac = Math.min(Math.max(fhFrac, 0), 1);

  let wkFrac = typeof profile.weeklyFraction === "number" ? profile.weeklyFraction : 1.0;
  const wkResetMs = profile.weeklyResetTime ? Date.parse(profile.weeklyResetTime) : null;
  const wkExpired = wkResetMs !== null && Number.isFinite(wkResetMs) && wkResetMs <= nowMs;
  if (wkExpired && wkFrac < 1.0) wkFrac = 1.0;
  wkFrac = Math.min(Math.max(wkFrac, 0), 1);

  const fiveHourPercent = Math.round(fhFrac * 100);
  const weeklyPercent = Math.round(wkFrac * 100);

  let status = "ready";
  if (profile.needsRelogin) {
    status = "needs_relogin";
  } else if (profile.isActive) {
    status = "active";
  } else if (
    fiveHourPercent === 0 ||
    (!fhExpired && profile.fiveHourResetTime && fiveHourPercent < 10) ||
    weeklyPercent === 0 ||
    (!wkExpired && profile.weeklyResetTime && weeklyPercent < 10)
  ) {
    status = "cooldown";
  }

  return {
    ...profile,
    iconName: sanitizeIconName(profile.iconName),
    iconColor: sanitizeIconColor(profile.iconColor),
    effectiveFiveHourFraction: fhFrac,
    effectiveFiveHourPercent: fiveHourPercent,
    fiveHourCountdownText: formatResetCountdown(profile.fiveHourResetTime, nowMs),
    fiveHourShortCountdown: formatShortCountdown(fiveHourPercent, profile.fiveHourResetTime, nowMs),
    effectiveWeeklyFraction: wkFrac,
    effectiveWeeklyPercent: weeklyPercent,
    weeklyCountdownText: formatResetCountdown(profile.weeklyResetTime, nowMs),
    weeklyShortCountdown: formatShortCountdown(weeklyPercent, profile.weeklyResetTime, nowMs),
    status,
  };
}

/**
 * Usability tier for pure worthwhileness ranking:
 *   2 = Healthy & usable right now (!needsRelogin && 5h > 0 && weekly > 0)
 *   1 = Cooldown / 0% quota (!needsRelogin && (5h == 0 || weekly == 0))
 *   0 = Needs re-login
 */
function usabilityTier(effProfile) {
  if (effProfile.needsRelogin) return 0;
  if (effProfile.effectiveFiveHourPercent <= 0 || effProfile.effectiveWeeklyPercent <= 0) {
    return 1;
  }
  return 2;
}

/**
 * Returns the soonest blocking or active reset timestamp (in ms) for tie-breaking / cooldown wake-up.
 */
function blockingOrSoonestResetMs(effProfile, nowMs = Date.now()) {
  const fhMs = effProfile.fiveHourResetTime ? Date.parse(effProfile.fiveHourResetTime) : NaN;
  const wkMs = effProfile.weeklyResetTime ? Date.parse(effProfile.weeklyResetTime) : NaN;
  const fhFuture = Number.isFinite(fhMs) && fhMs > nowMs ? fhMs : null;
  const wkFuture = Number.isFinite(wkMs) && wkMs > nowMs ? wkMs : null;

  // For cooldown (0%) accounts, determine when the account actually becomes usable again.
  // If BOTH 5h and Weekly are 0%, the account cannot be used until the LATER of the two resets.
  const fhDepleted = effProfile.effectiveFiveHourPercent <= 0;
  const wkDepleted = effProfile.effectiveWeeklyPercent <= 0;
  if (fhDepleted && wkDepleted) {
    if (fhFuture !== null && wkFuture !== null) return Math.max(fhFuture, wkFuture);
    return wkFuture ?? fhFuture ?? Number.POSITIVE_INFINITY;
  }
  if (fhDepleted) {
    return fhFuture ?? wkFuture ?? Number.POSITIVE_INFINITY;
  }
  if (wkDepleted) {
    return wkFuture ?? fhFuture ?? Number.POSITIVE_INFINITY;
  }

  // For healthy usable accounts, return soonest upcoming reset window
  if (fhFuture !== null && wkFuture !== null) return Math.min(fhFuture, wkFuture);
  return fhFuture ?? wkFuture ?? Number.POSITIVE_INFINITY;
}

/**
 * Worthwhileness score ("الان به صرفه‌تره از کدوم اکانت استفاده کنم") for Tier-2 usable accounts:
 * Combines bottleneck usable quota min(5h, Weekly) with reset-window urgency so quota that is
 * about to reset (Weekly within 72h/24h or active 5h window) gets consumed before expiring.
 * No Free vs Pro tier discrimination.
 */
function worthwhilenessScore(effProfile, nowMs = Date.now()) {
  if (usabilityTier(effProfile) < 2) return -1;

  const fhPct = effProfile.effectiveFiveHourPercent;
  const wkPct = effProfile.effectiveWeeklyPercent;
  const usablePct = Math.min(fhPct, wkPct);
  const usableScale = usablePct / 100;

  let weeklyUrgencyBonus = 0;
  if (effProfile.weeklyResetTime) {
    const wkMs = Date.parse(effProfile.weeklyResetTime);
    if (Number.isFinite(wkMs) && wkMs > nowMs) {
      const hoursLeft = (wkMs - nowMs) / 3600000;
      if (hoursLeft <= 72) {
        // 0..18 pts across 72h window
        weeklyUrgencyBonus += ((72 - hoursLeft) / 72) * 18;
      }
      if (hoursLeft <= 24) {
        // Extra 0..28 pts in the final 24h before weekly reset
        weeklyUrgencyBonus += ((24 - hoursLeft) / 24) * 28;
      }
    }
  }
  weeklyUrgencyBonus *= usableScale;

  let fiveHourUrgencyBonus = 0;
  if (fhPct < 100 && effProfile.fiveHourResetTime) {
    const fhMs = Date.parse(effProfile.fiveHourResetTime);
    if (Number.isFinite(fhMs) && fhMs > nowMs) {
      const hoursLeft = (fhMs - nowMs) / 3600000;
      if (hoursLeft <= 5) {
        fiveHourUrgencyBonus = ((5 - hoursLeft) / 5) * 14 * usableScale;
      }
    }
  }

  const reserveBonus = Math.max(fhPct, wkPct) * 0.08;
  return usablePct + weeklyUrgencyBonus + fiveHourUrgencyBonus + reserveBonus;
}

function compareProfilesForCurrentUse(a, b, nowMs = Date.now()) {
  const tierA = usabilityTier(a);
  const tierB = usabilityTier(b);
  if (tierA !== tierB) {
    return tierB - tierA; // Higher tier first (2 > 1 > 0)
  }

  if (tierA === 2) {
    const scoreA = worthwhilenessScore(a, nowMs);
    const scoreB = worthwhilenessScore(b, nowMs);
    if (Math.abs(scoreA - scoreB) > 0.5) {
      return scoreB - scoreA;
    }
    // Avoid needless churn if current Active account is within 0.5 pts of tied candidate
    if (Boolean(a.isActive) !== Boolean(b.isActive)) {
      return a.isActive ? -1 : 1;
    }
    const resetA = blockingOrSoonestResetMs(a, nowMs);
    const resetB = blockingOrSoonestResetMs(b, nowMs);
    if (resetA !== resetB) {
      return resetA - resetB;
    }
  } else if (tierA === 1) {
    // Cooldown accounts: soonest blocking reset wakes up first
    const resetA = blockingOrSoonestResetMs(a, nowMs);
    const resetB = blockingOrSoonestResetMs(b, nowMs);
    if (resetA !== resetB) {
      return resetA - resetB;
    }
    const maxA = Math.max(a.effectiveFiveHourPercent, a.effectiveWeeklyPercent);
    const maxB = Math.max(b.effectiveFiveHourPercent, b.effectiveWeeklyPercent);
    if (maxA !== maxB) {
      return maxB - maxA;
    }
  }

  const addedA = a.addedAt ? Date.parse(a.addedAt) : 0;
  const addedB = b.addedAt ? Date.parse(b.addedAt) : 0;
  if (Number.isFinite(addedA) && Number.isFinite(addedB) && addedA !== addedB) {
    return addedA - addedB;
  }
  return String(a.label || a.email || "").localeCompare(
    String(b.label || b.email || ""),
    undefined,
    { sensitivity: "base" }
  );
}

/**
 * Pure value-sorted effective profiles (Active is NOT pinned to row #1 if depleted),
 * tagging the #1 Tier-2 usable account with `isRecommended = true` (`Best` badge).
 */
function sortProfilesByWorthwhileness(profiles, nowMs = Date.now()) {
  if (!Array.isArray(profiles) || profiles.length === 0) return [];
  const effective = profiles.map((p) => computeEffectiveProfile(p, nowMs));
  effective.sort((a, b) => compareProfilesForCurrentUse(a, b, nowMs));

  let recommendedAssigned = false;
  return effective.map((p) => {
    const tier = usabilityTier(p);
    const score = tier === 2 ? Math.round(worthwhilenessScore(p, nowMs) * 10) / 10 : 0;
    const isRecommended = !recommendedAssigned && tier === 2;
    if (isRecommended) recommendedAssigned = true;
    return {
      ...p,
      usabilityTier: tier,
      worthwhilenessScore: score,
      isRecommended,
    };
  });
}

class AntigravityAccountVault {
  constructor(options = {}) {
    this.indexPath = options.indexPath || getDefaultIndexPath();
    this.sessionsPath = options.sessionsPath || getDefaultSessionsPath();
    this.credentialBridge = options.credentialBridge || defaultBridge;
    this.safeStorageProvider = options.safeStorageProvider || getElectronSafeStorage;
    this.allowUnencryptedForTests = Boolean(options.allowUnencryptedForTests);
    this.appStoragePath = options.appStoragePath;
  }

  _readIndex() {
    try {
      const raw = fs.readFileSync(this.indexPath, "utf8");
      const parsed = JSON.parse(raw);
      return Array.isArray(parsed) ? parsed : [];
    } catch {
      return [];
    }
  }

  _writeIndex(profiles) {
    fs.mkdirSync(path.dirname(this.indexPath), { recursive: true });
    fs.writeFileSync(this.indexPath, JSON.stringify(profiles, null, 2), "utf8");
  }

  _readSessionsStore() {
    try {
      const raw = fs.readFileSync(this.sessionsPath, "utf8");
      const parsed = JSON.parse(raw);
      return parsed && typeof parsed === "object" ? parsed : {};
    } catch {
      return {};
    }
  }

  _writeSessionsStore(store) {
    fs.mkdirSync(path.dirname(this.sessionsPath), { recursive: true });
    fs.writeFileSync(this.sessionsPath, JSON.stringify(store, null, 2), {
      encoding: "utf8",
      mode: 0o600,
    });
    try {
      fs.chmodSync(this.sessionsPath, 0o600);
    } catch {
      // ignore on Windows
    }
  }

  _encryptSession(rawJson) {
    const safeStorage = this.safeStorageProvider();
    if (safeStorage) {
      return {
        encrypted: true,
        value: safeStorage.encryptString(rawJson).toString("base64"),
      };
    }
    if (this.allowUnencryptedForTests) {
      return { encrypted: false, value: rawJson };
    }
    throw new Error(
      "OS secure encryption (Electron safeStorage / keyring) is unavailable; refusing to store account tokens in plaintext."
    );
  }

  _decryptSession(entry) {
    if (!entry || typeof entry.value !== "string" || !entry.value) return null;
    if (entry.encrypted) {
      const safeStorage = this.safeStorageProvider();
      if (!safeStorage) return null;
      try {
        return safeStorage.decryptString(Buffer.from(entry.value, "base64"));
      } catch {
        return null;
      }
    }
    if (this.allowUnencryptedForTests) {
      return entry.value;
    }
    return null;
  }

  _writeVaultSession(profileId, rawJson) {
    const store = this._readSessionsStore();
    store[profileId] = this._encryptSession(rawJson);
    this._writeSessionsStore(store);
  }

  _readVaultSession(profileId) {
    const store = this._readSessionsStore();
    return this._decryptSession(store[profileId]);
  }

  _deleteVaultSession(profileId) {
    const store = this._readSessionsStore();
    if (Object.prototype.hasOwnProperty.call(store, profileId)) {
      delete store[profileId];
      this._writeSessionsStore(store);
    }
  }

  listProfiles(nowMs = Date.now()) {
    return sortProfilesByWorthwhileness(this._readIndex(), nowMs);
  }

  snapshotCurrentAccount({ label = null, userStatus = null, quotaGroups = [], nowMs = Date.now() } = {}) {
    const rawCred = this.credentialBridge.readActiveCredential();
    const payload = defaultBridge.parseSessionPayload(rawCred);
    if (!payload || !payload.hasToken) {
      throw new Error(
        "No active Antigravity Google session found in OS credential store."
      );
    }

    const payloadEmail = (payload.email || "").trim();
    const liveStatusEmail = (userStatus?.email || "").trim();
    if (
      payloadEmail &&
      liveStatusEmail &&
      payloadEmail.toLowerCase() !== liveStatusEmail.toLowerCase()
    ) {
      throw new Error(
        `Saved session mismatch: live Antigravity is ${liveStatusEmail}, but OS credential belongs to ${payloadEmail}. Restart Antigravity or sign in again before saving.`
      );
    }

    const email = [
      payloadEmail,
      liveStatusEmail,
      this.credentialBridge.readAppStorageEmail(this.appStoragePath),
    ]
      .map((v) => (typeof v === "string" ? v.trim() : ""))
      .find(Boolean);

    if (!email) {
      throw new Error("Could not determine active account email.");
    }

    const index = this._readIndex();
    const quota = extractDualQuota(quotaGroups);
    const existingIdx = index.findIndex(
      (p) => p.email && p.email.toLowerCase() === email.toLowerCase()
    );

    const id = existingIdx !== -1 ? index[existingIdx].id : `acc_${nowMs}_${Math.random().toString(16).slice(2, 6)}`;
    const cleanLabel = typeof label === "string" && label.trim() ? label.trim() : null;

    const profile =
      existingIdx !== -1
        ? { ...index[existingIdx], ...(cleanLabel ? { label: cleanLabel } : {}) }
        : {
            id,
            providerId: "antigravity",
            label: cleanLabel || email,
            email,
            name: userStatus?.name || "",
            plan: userStatus?.plan || "Free",
            profilePictureUrl: userStatus?.profilePictureUrl || "",
            iconName: null,
            iconColor: null,
            isActive: true,
            fiveHourFraction: 1.0,
            fiveHourResetTime: null,
            weeklyFraction: 1.0,
            weeklyResetTime: null,
            needsRelogin: false,
            lastQuotaCheck: null,
            addedAt: new Date(nowMs).toISOString(),
          };

    if (userStatus) {
      if (userStatus.name) profile.name = userStatus.name;
      if (userStatus.plan) profile.plan = userStatus.plan;
      if (userStatus.profilePictureUrl) profile.profilePictureUrl = userStatus.profilePictureUrl;
    }
    if (quota.fiveHourFraction !== null) profile.fiveHourFraction = quota.fiveHourFraction;
    if (quota.fiveHourResetTime) profile.fiveHourResetTime = quota.fiveHourResetTime;
    if (quota.weeklyFraction !== null) profile.weeklyFraction = quota.weeklyFraction;
    if (quota.weeklyResetTime) profile.weeklyResetTime = quota.weeklyResetTime;
    if (Array.isArray(quotaGroups) && quotaGroups.length > 0) {
      profile.lastQuotaCheck = new Date(nowMs).toISOString();
    }
    profile.isActive = true;
    profile.needsRelogin = false;

    this._writeVaultSession(id, payload.rawJson);

    for (let i = 0; i < index.length; i++) {
      index[i].isActive = index[i].id === id;
    }
    if (existingIdx !== -1) {
      index[existingIdx] = profile;
    } else {
      index.push(profile);
    }
    this._writeIndex(index);

    return computeEffectiveProfile(profile, nowMs);
  }

  syncActiveSession(options = {}) {
    return this.syncActiveSessionDetailed(options).profiles;
  }

  syncActiveSessionDetailed({ userStatus = null, quotaGroups = [], syncCredentialFromOS = false, nowMs = Date.now() } = {}) {
    const index = this._readIndex();
    let email = (userStatus?.email || "").trim();
    let livePayload = null;
    let credentialOutcome = "skipped";
    const appStorageEmail =
      this.credentialBridge.readAppStorageEmail(this.appStoragePath) || "";

    if (syncCredentialFromOS || !email) {
      try {
        const rawCred = this.credentialBridge.readActiveCredential();
        const parsed = defaultBridge.parseSessionPayload(rawCred);
        if (!parsed) {
          credentialOutcome = "not_found";
        } else {
          const osStoredEmail = (parsed.email || appStorageEmail || "").trim();
          if (
            email &&
            osStoredEmail &&
            osStoredEmail.toLowerCase() !== email.toLowerCase()
          ) {
            // OS credential / app_storage belongs to a different account than live LS email;
            // do not overwrite vault token with mismatched session.
            credentialOutcome = "stale_email";
          } else {
            livePayload = parsed;
            if (!email && osStoredEmail) {
              email = osStoredEmail;
            }
          }
        }
      } catch {
        credentialOutcome = "error";
      }
    }

    if (!email) {
      email = appStorageEmail;
    }
    if (!email) {
      return {
        profiles: this.listProfiles(nowMs),
        savedEmailInVault: false,
        credentialOutcome,
      };
    }

    const quota = extractDualQuota(quotaGroups);
    const existingIdx = index.findIndex(
      (p) => p.email && p.email.toLowerCase() === email.toLowerCase()
    );
    let savedEmailInVault = existingIdx !== -1;

    if (existingIdx !== -1) {
      const updated = { ...index[existingIdx] };
      if (userStatus) {
        if (userStatus.name) updated.name = userStatus.name;
        if (userStatus.plan) updated.plan = userStatus.plan;
        if (userStatus.profilePictureUrl) updated.profilePictureUrl = userStatus.profilePictureUrl;
      }
      if (quota.fiveHourFraction !== null) updated.fiveHourFraction = quota.fiveHourFraction;
      if (quota.fiveHourResetTime) updated.fiveHourResetTime = quota.fiveHourResetTime;
      if (quota.weeklyFraction !== null) updated.weeklyFraction = quota.weeklyFraction;
      if (quota.weeklyResetTime) updated.weeklyResetTime = quota.weeklyResetTime;
      if (Array.isArray(quotaGroups) && quotaGroups.length > 0) {
        updated.lastQuotaCheck = new Date(nowMs).toISOString();
      }
      updated.needsRelogin = false;
      updated.isActive = true;

      for (let i = 0; i < index.length; i++) {
        index[i].isActive = i === existingIdx;
      }
      index[existingIdx] = updated;

      if (livePayload && syncCredentialFromOS) {
        this._writeVaultSession(updated.id, livePayload.rawJson);
        credentialOutcome = "saved";
      }
      this._writeIndex(index);
    } else if (livePayload) {
      const newId = `acc_${nowMs}_${Math.random().toString(16).slice(2, 6)}`;
      const created = {
        id: newId,
        providerId: "antigravity",
        label: email,
        email,
        name: userStatus?.name || "",
        plan: userStatus?.plan || "Free",
        profilePictureUrl: userStatus?.profilePictureUrl || "",
        iconName: null,
        iconColor: null,
        isActive: true,
        fiveHourFraction: quota.fiveHourFraction ?? 1.0,
        fiveHourResetTime: quota.fiveHourResetTime,
        weeklyFraction: quota.weeklyFraction ?? 1.0,
        weeklyResetTime: quota.weeklyResetTime,
        needsRelogin: false,
        lastQuotaCheck: quotaGroups?.length ? new Date(nowMs).toISOString() : null,
        addedAt: new Date(nowMs).toISOString(),
      };
      this._writeVaultSession(newId, livePayload.rawJson);
      for (const p of index) p.isActive = false;
      index.push(created);
      this._writeIndex(index);
      savedEmailInVault = true;
      credentialOutcome = "saved";
    }

    return {
      profiles: this.listProfiles(nowMs),
      savedEmailInVault,
      credentialOutcome,
    };
  }

  markActiveNeedsRelogin() {
    const index = this._readIndex();
    let changed = false;
    for (const p of index) {
      if (p.isActive && !p.needsRelogin) {
        p.needsRelogin = true;
        changed = true;
      }
    }
    if (changed) this._writeIndex(index);
  }

  markProfileNeedsRelogin(id) {
    const index = this._readIndex();
    const target = index.find((p) => p.id === id);
    if (!target) return;
    if (!target.needsRelogin || target.isActive) {
      target.needsRelogin = true;
      target.isActive = false;
      this._writeIndex(index);
    }
  }

  setActiveProfileByEmail(email, nowMs = Date.now()) {
    const clean = typeof email === "string" ? email.trim().toLowerCase() : "";
    const index = this._readIndex();
    if (!clean) return this.listProfiles(nowMs);
    const matchIdx = index.findIndex(
      (p) => p.email && p.email.toLowerCase() === clean
    );
    if (matchIdx === -1) return this.listProfiles(nowMs);
    let changed = false;
    for (let i = 0; i < index.length; i++) {
      const shouldBeActive = i === matchIdx;
      if (Boolean(index[i].isActive) !== shouldBeActive) {
        index[i].isActive = shouldBeActive;
        changed = true;
      }
    }
    if (changed) this._writeIndex(index);
    return this.listProfiles(nowMs);
  }

  renameProfile(id, newLabel) {
    const clean = typeof newLabel === "string" ? newLabel.trim() : "";
    if (!clean) return null;
    const index = this._readIndex();
    const target = index.find((p) => p.id === id);
    if (!target) return null;
    target.label = clean;
    this._writeIndex(index);
    return computeEffectiveProfile(target);
  }

  updateProfileAppearance(id, { label, iconName, iconColor } = {}) {
    const index = this._readIndex();
    const target = index.find((p) => p.id === id);
    if (!target) return null;

    if (typeof label === "string") {
      const cleanLabel = label.trim();
      target.label = cleanLabel || target.email;
    }
    if (iconName !== undefined) {
      target.iconName = sanitizeIconName(iconName);
    }
    if (iconColor !== undefined) {
      target.iconColor = sanitizeIconColor(iconColor);
    }

    this._writeIndex(index);
    return computeEffectiveProfile(target);
  }

  removeProfile(id) {
    const index = this._readIndex();
    const target = index.find((p) => p.id === id);
    if (!target) {
      throw new Error("Profile not found in vault.");
    }
    if (target.isActive) {
      throw new Error(
        "Cannot delete currently active account. Switch to another account first."
      );
    }
    const next = index.filter((p) => p.id !== id);
    this._writeIndex(next);
    this._deleteVaultSession(id);
    return true;
  }

  performAtomicCredentialSwitch(targetId) {
    const index = this._readIndex();
    const targetIdx = index.findIndex((p) => p.id === targetId);
    if (targetIdx === -1) {
      throw new Error("Selected account profile not found in vault.");
    }
    const targetProfile = index[targetIdx];
    const currentActive = index.find((p) => p.isActive);

    if (currentActive && currentActive.id === targetId) {
      return { profile: computeEffectiveProfile(targetProfile), alreadyActive: true };
    }

    // 1. Outgoing backup with email cross-check (supporting go-keyring payloads via app_storage fallback)
    try {
      const liveRaw = this.credentialBridge.readActiveCredential();
      const livePayload = defaultBridge.parseSessionPayload(liveRaw);
      if (livePayload && livePayload.hasToken) {
        const outgoingEmail = (
          livePayload.email ||
          this.credentialBridge.readAppStorageEmail(this.appStoragePath) ||
          ""
        ).trim();
        let outgoingOwner = null;
        if (outgoingEmail) {
          outgoingOwner =
            index.find(
              (p) => p.email && p.email.toLowerCase() === outgoingEmail.toLowerCase()
            ) || null;
        } else if (currentActive && currentActive.id !== targetId) {
          outgoingOwner = currentActive;
        }
        if (outgoingOwner && outgoingOwner.id !== targetId) {
          this._writeVaultSession(outgoingOwner.id, livePayload.rawJson);
        }
      }
    } catch {
      // non-fatal
    }

    // 2. Load & validate target session (including strict id_token_email integrity check)
    const targetRaw = this._readVaultSession(targetId);
    const targetPayload = defaultBridge.parseSessionPayload(targetRaw);
    if (!targetPayload || !targetPayload.hasToken) {
      index[targetIdx].needsRelogin = true;
      this._writeIndex(index);
      throw new Error(
        "Saved session for this account is missing or corrupted. Please re-login."
      );
    }
    if (
      targetPayload.email &&
      targetProfile.email &&
      targetPayload.email.toLowerCase() !== targetProfile.email.toLowerCase()
    ) {
      index[targetIdx].needsRelogin = true;
      this._writeIndex(index);
      throw new Error(
        `Saved session mismatch: expected ${targetProfile.email}, but vaulted credential belongs to ${targetPayload.email}. Use Add Account to sign into ${targetProfile.email} again.`
      );
    }

    // 3. Write target session to OS credential store
    this.credentialBridge.writeActiveCredential(targetPayload.rawJson);

    // 4. Update app_storage.json
    this.credentialBridge.writeAppStorageEmail(
      targetProfile.email,
      this.appStoragePath
    );

    // 5. Flip active flags and clear stale needsRelogin on target
    index[targetIdx].needsRelogin = false;
    for (let i = 0; i < index.length; i++) {
      index[i].isActive = i === targetIdx;
    }
    this._writeIndex(index);

    return {
      profile: computeEffectiveProfile(index[targetIdx]),
      alreadyActive: false,
    };
  }

  /**
   * Re-writes the stored vault session for `targetId` into the active OS keyring
   * and `app_storage.json` while Antigravity is closed (preventing shutdown flush overwrite).
   */
  reapplyVaultSessionToActive(targetId) {
    const index = this._readIndex();
    const targetIdx = index.findIndex((p) => p.id === targetId);
    if (targetIdx === -1) {
      throw new Error("Target account profile not found in vault.");
    }
    const targetRaw = this._readVaultSession(targetId);
    const targetPayload = defaultBridge.parseSessionPayload(targetRaw);
    if (!targetPayload || !targetPayload.hasToken) {
      index[targetIdx].needsRelogin = true;
      this._writeIndex(index);
      throw new Error("Saved session for this account is missing or corrupted.");
    }
    if (
      targetPayload.email &&
      index[targetIdx].email &&
      targetPayload.email.toLowerCase() !== index[targetIdx].email.toLowerCase()
    ) {
      index[targetIdx].needsRelogin = true;
      this._writeIndex(index);
      throw new Error(
        `Saved session mismatch: expected ${index[targetIdx].email}, but vaulted credential belongs to ${targetPayload.email}. Use Add Account to sign into ${index[targetIdx].email} again.`
      );
    }

    this.credentialBridge.writeActiveCredential(targetPayload.rawJson);
    this.credentialBridge.writeAppStorageEmail(
      index[targetIdx].email,
      this.appStoragePath
    );

    index[targetIdx].needsRelogin = false;
    for (let i = 0; i < index.length; i++) {
      index[i].isActive = i === targetIdx;
    }
    this._writeIndex(index);
    return computeEffectiveProfile(index[targetIdx]);
  }

  /**
   * Clears the active OS credential and `app_storage.json` username locally
   * WITHOUT calling server-side AuthLogout (preserving Google OAuth refresh tokens in vault).
   */
  clearActiveLocalSession() {
    if (typeof this.credentialBridge.clearActiveCredential === "function") {
      this.credentialBridge.clearActiveCredential();
    }
    this.credentialBridge.writeAppStorageEmail(null, this.appStoragePath);

    const index = this._readIndex();
    let changed = false;
    for (const p of index) {
      if (p.isActive) {
        p.isActive = false;
        changed = true;
      }
    }
    if (changed) {
      this._writeIndex(index);
    }
    return true;
  }

  static selectBestStandbyCandidate(
    profiles,
    nowMs = Date.now(),
    { minFiveHourPercent = 15, minWeeklyPercent = 10 } = {}
  ) {
    const sorted = sortProfilesByWorthwhileness(profiles || [], nowMs);
    const candidates = sorted.filter(
      (p) =>
        !p.isActive &&
        !p.needsRelogin &&
        p.status === "ready" &&
        p.effectiveFiveHourPercent > minFiveHourPercent &&
        p.effectiveWeeklyPercent > minWeeklyPercent
    );
    return candidates[0] || null;
  }
}

function formatAccountUnits(value) {
  const rounded = Math.round((Number(value) || 0) * 10) / 10;
  const intVal = Math.round(rounded);
  if (Math.abs(rounded - intVal) < 0.05) {
    return String(intVal);
  }
  return rounded.toFixed(1);
}

function formatCompactResetDuration(resetIso, nowMs = Date.now()) {
  if (!resetIso) return null;
  const resetMs = Date.parse(resetIso);
  if (!Number.isFinite(resetMs)) return null;
  const diff = resetMs - nowMs;
  if (diff <= 0) return null;
  const totalMinutes = Math.floor(diff / 60000);
  const days = Math.floor(totalMinutes / (60 * 24));
  const hours = Math.floor((totalMinutes % (60 * 24)) / 60);
  const mins = totalMinutes % 60;
  if (days > 0) return hours > 0 ? `${days}d ${hours}h` : `${days}d`;
  if (hours > 0) return mins > 0 ? `${hours}h ${mins}m` : `${hours}h`;
  return `${Math.max(mins, 1)}m`;
}

function computeAggregatedAccountsUsage(profiles, nowMs = Date.now()) {
  if (!Array.isArray(profiles) || profiles.length === 0) {
    return null;
  }

  const sortedProfiles = sortProfilesByWorthwhileness(profiles, nowMs);
  const totalAccounts = sortedProfiles.length;
  let activeCount = 0;
  let readyCount = 0;
  let cooldownCount = 0;
  let needsReloginCount = 0;
  let usableAccountsCount = 0;
  let fiveHourRemainingSum = 0;
  let weeklyRemainingSum = 0;
  let nextFiveHourResetMs = null;
  let nextWeeklyResetMs = null;
  const accounts = [];

  for (const eff of sortedProfiles) {
    const status = eff.status;
    if (status === "active") activeCount += 1;
    else if (status === "ready") readyCount += 1;
    else if (status === "cooldown") cooldownCount += 1;
    else if (status === "needs_relogin") needsReloginCount += 1;

    if (
      !eff.needsRelogin &&
      eff.effectiveFiveHourPercent > 0 &&
      eff.effectiveWeeklyPercent > 0
    ) {
      usableAccountsCount += 1;
    }

    if (!eff.needsRelogin) {
      fiveHourRemainingSum += eff.effectiveFiveHourFraction;
      weeklyRemainingSum += eff.effectiveWeeklyFraction;

      if (eff.effectiveFiveHourFraction < 1 && eff.fiveHourResetTime) {
        const fhMs = Date.parse(eff.fiveHourResetTime);
        if (Number.isFinite(fhMs) && fhMs > nowMs) {
          if (nextFiveHourResetMs === null || fhMs < nextFiveHourResetMs) {
            nextFiveHourResetMs = fhMs;
          }
        }
      }

      if (eff.effectiveWeeklyFraction < 1 && eff.weeklyResetTime) {
        const wkMs = Date.parse(eff.weeklyResetTime);
        if (Number.isFinite(wkMs) && wkMs > nowMs) {
          if (nextWeeklyResetMs === null || wkMs < nextWeeklyResetMs) {
            nextWeeklyResetMs = wkMs;
          }
        }
      }
    }

    const shortReset =
      eff.effectiveFiveHourFraction < 1
        ? formatCompactResetDuration(eff.fiveHourResetTime, nowMs)
        : null;
    const weeklyShortReset =
      eff.effectiveWeeklyFraction < 1
        ? formatCompactResetDuration(eff.weeklyResetTime, nowMs)
        : null;

    accounts.push({
      id: eff.id,
      label: eff.label,
      email: eff.email,
      plan: eff.plan || "Free",
      iconName: eff.iconName || null,
      iconColor: eff.iconColor || null,
      isActive: Boolean(eff.isActive),
      isRecommended: Boolean(eff.isRecommended),
      worthwhilenessScore: eff.worthwhilenessScore || 0,
      status,
      fiveHourFraction: eff.effectiveFiveHourFraction,
      fiveHourPercent: eff.effectiveFiveHourPercent,
      weeklyFraction: eff.effectiveWeeklyFraction,
      weeklyPercent: eff.effectiveWeeklyPercent,
      fiveHourResetCountdown: eff.fiveHourCountdownText,
      fiveHourShortReset: shortReset,
      weeklyShortReset,
    });
  }

  const fhAvgFrac = Math.min(Math.max(fiveHourRemainingSum / totalAccounts, 0), 1);
  const wkAvgFrac = Math.min(Math.max(weeklyRemainingSum / totalAccounts, 0), 1);
  const nextFiveHourResetTime =
    nextFiveHourResetMs !== null ? new Date(nextFiveHourResetMs).toISOString() : null;
  const nextWeeklyResetTime =
    nextWeeklyResetMs !== null ? new Date(nextWeeklyResetMs).toISOString() : null;

  return {
    totalAccounts,
    activeCount,
    readyCount,
    cooldownCount,
    needsReloginCount,
    usableAccountsCount,
    fiveHourRemainingSum,
    weeklyRemainingSum,
    fiveHourAverageFraction: fhAvgFrac,
    weeklyAverageFraction: wkAvgFrac,
    fiveHourAveragePercent: Math.round(fhAvgFrac * 100),
    weeklyAveragePercent: Math.round(wkAvgFrac * 100),
    fiveHourTotalPercent: Math.round(fiveHourRemainingSum * 100),
    weeklyTotalPercent: Math.round(weeklyRemainingSum * 100),
    maxTotalPercent: totalAccounts * 100,
    formattedFiveHourPool: `${formatAccountUnits(fiveHourRemainingSum)}/${totalAccounts}`,
    formattedWeeklyPool: `${formatAccountUnits(weeklyRemainingSum)}/${totalAccounts}`,
    nextFiveHourResetTime,
    nextWeeklyResetTime,
    formattedNextFiveHourReset: formatCompactResetDuration(nextFiveHourResetTime, nowMs),
    formattedNextWeeklyReset: formatCompactResetDuration(nextWeeklyResetTime, nowMs),
    accounts,
  };
}

module.exports = {
  ACCOUNT_ICON_PRESETS,
  ACCOUNT_COLOR_PRESETS,
  AntigravityAccountVault,
  computeEffectiveProfile,
  usabilityTier,
  worthwhilenessScore,
  sortProfilesByWorthwhileness,
  extractDualQuota,
  formatResetCountdown,
  formatShortCountdown,
  computeAggregatedAccountsUsage,
  formatAccountUnits,
};
