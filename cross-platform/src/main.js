"use strict";

const {
  app,
  BrowserWindow,
  Tray,
  Menu,
  Notification,
  globalShortcut,
  nativeTheme,
  ipcMain,
  screen,
  nativeImage,
  shell,
  dialog,
} = require("electron");
const path = require("node:path");
const fs = require("node:fs");
const os = require("node:os");
const { ProviderManager } = require("./providers/providerManager");
const { PROVIDER_META, PROVIDER_ORDER } = require("./providers/types");
const { getWatchedDirsForProviders } = require("./watchedPaths");
const { fastRecoveryIntervalMs } = require("./recoveryBackoff");
const {
  checkForUpdate,
  downloadFileWithProgress,
  installDownloadedUpdate,
  fetchText,
  parseSha256Sums,
  verifyFileSha256,
} = require("./autoUpdater");
const { resolveWindowPosition } = require("./windowBounds");
const { QuotaAlertEvaluator, THRESHOLD_PRESETS } = require("./quotaAlerts");
const {
  AUTO_LOWEST_SELECTION,
  LOWEST_PER_PROVIDER_SELECTION,
  DEFAULT_PRIMARY_SELECTION,
  PRIMARY_SELECTION_VERSION,
  MENU_BAR_WINDOWS,
  DEFAULT_MENU_BAR_WINDOW,
  migratePrimaryQuotaSelection,
  sanitizeMenuBarWindow,
  resolveTrayQuotas,
  REFRESH_INTERVAL_PRESETS,
  DEFAULT_REFRESH_INTERVAL_SECONDS,
  sanitizeRefreshIntervalSeconds,
  sanitizePrimaryQuotaSelection,
  listPrimaryQuotaOptions,
  resolvePrimaryQuota,
} = require("./primaryQuota");
const {
  HOTKEY_PRESETS,
  DEFAULT_HOTKEYS,
  sanitizeHotkeyPreset,
  getHotkeyMeta,
  registerGlobalHotkeys,
} = require("./hotkeys");
const { QuotaBurnRateTracker } = require("./burnRate");
const {
  normalizeSectionOrder,
  providerOrderFromSections,
  reorderVisible,
  orderGroups,
  orderRingItems,
} = require("./layoutOrder");
const {
  badgeText,
  renderBadgeBitmap,
  trayTooltip,
  trayTitleStrip,
} = require("./trayIcons");
const { TranscriptUsageAggregator } = require("./tokenAnalytics");
const {
  saveProviderSecret,
  listConfiguredSecretStatus,
} = require("./providers/providerSecrets");
const {
  THEME_OPTIONS,
  DEFAULT_THEME,
  sanitizeTheme,
  resolveTheme,
} = require("./themes");
const {
  ACCOUNT_ICON_PRESETS,
  ACCOUNT_COLOR_PRESETS,
  AntigravityAccountVault,
  computeAggregatedAccountsUsage,
} = require("./accounts/accountVault");
const { reloadActiveAntigravityWindow } = require("./accounts/cdpReloader");
const { restartAntigravityApp } = require("./accounts/appLifecycle");
const {
  fetchLiveQuotaStatus,
  fetchUserStatus,
  requestLanguageServerRestart,
  clearCachedConnection: clearAgyCachedConnection,
} = require("./quotaFetcher");

const providerManager = new ProviderManager();
const quotaAlertEvaluator = new QuotaAlertEvaluator();
const burnRateTracker = new QuotaBurnRateTracker();
const transcriptAggregator = new TranscriptUsageAggregator();
const accountVault = new AntigravityAccountVault();

let widgetWindow = null;
let credentialsWindow = null;
let settingsWindow = null;
let settingsRequestedTab = "general";
let tray = null; // primary (logo / single metric) tray icon
const providerTrays = new Map(); // providerId -> Tray, Windows/Linux per-provider badges
let isArrangingLayout = false; // not persisted: drag-to-reorder mode in the widget
let refreshTimer = null;
let activeRefreshIntervalMs = 0;
let updateCheckTimer = null;
let isRefreshingQuota = false;
let pendingQuotaRefresh = false;
let pendingQuotaForce = false;
let pendingQuotaUserInitiated = false;
let consecutiveAgyDisconnects = 0;
const fsWatchers = [];
let watcherDebounceTimer = null;
let fastRecoveryStreak = 0; // consecutive fast-recovery polls; drives the exponential backoff
let saveStateTimer = null;
let isWindowHiddenByHotkey = false;
let hotkeyStatuses = {
  toggleVisibility: "disabled",
  toggleCompactLayout: "disabled",
};

let updateState = {
  status: "idle", // "idle" | "checking" | "available" | "downloading" | "installing" | "error"
  latestVersion: null,
  progress: 0,
  error: null,
  dismissed: false,
  asset: null,
  checksumAsset: null,
  releaseUrl: null,
};

const STATE_PATH = path.join(
  os.homedir(),
  ".gemini",
  "antigravity-usage-widget",
  "widget_state.json"
);

const DEFAULT_STATE = {
  mode: "floating", // "floating" | "desktop"
  compact: false, // false = Bento Glass (dynamic height), true = Compact Pill (height 52)
  locked: false,
  opacity: 0.96,
  x: null,
  y: null,
  enabledProviders: ["antigravity"],
  activeProviderFilter: "all",
  hiddenGroupIds: [],
  refreshIntervalSeconds: DEFAULT_REFRESH_INTERVAL_SECONDS,
  primaryQuotaSelection: DEFAULT_PRIMARY_SELECTION,
  primaryQuotaSelectionVersion: PRIMARY_SELECTION_VERSION,
  menuBarWindow: DEFAULT_MENU_BAR_WINDOW,
  sectionOrder: normalizeSectionOrder([]),
  groupOrder: [],
  hudWidthPreset: "regular", // "narrow" | "regular" | "wide"
  hudDensity: "comfortable", // "compact" | "comfortable"
  showHeroSummary: false,
  hotkeyToggleVisibility: DEFAULT_HOTKEYS.toggleVisibility,
  hotkeyToggleCompact: DEFAULT_HOTKEYS.toggleCompactLayout,
  analyticsDrawerOpen: false,
  theme: DEFAULT_THEME,
  alertsEnabled: false,
  lowQuotaThreshold: 20,
  notifyOnReset: true,
  accountSwitcherEnabled: false,
  accountSwitchMode: "off",
  accountSwitchThresholdPercent: 5,
  lastQuotaData: null,
};

let state = loadState();
let measuredBentoHeight = null;
let latestAnalytics = {
  burnRates: [],
  tokenUsage: {
    todayInputTokens: 0,
    todayOutputTokens: 0,
    todayCacheReadTokens: 0,
    todayTotalTokens: 0,
    todayStepCount: 0,
    sevenDayTotalTokens: 0,
    activeModelName: null,
    dailyBuckets: [],
    modelBreakdowns: [],
    scannedConversationsCount: 0,
  },
};

let accountRuntime = {
  savedAccounts: [],
  activeUserStatus: null,
  isSwitching: false,
  isRestarting: false,
  isAwaitingNewLogin: false,
  pendingRestartAction: null,
  newAccountRetryCount: 0,
  newAccountRetryTimer: null,
  notice: null,
  error: null,
  suggestedTarget: null,
  lastAutoSwitchAt: 0,
  dismissedSuggestionKey: null,
};

function scheduleNewAccountCredentialRetry() {
  if (accountRuntime.newAccountRetryCount >= 4) return;
  accountRuntime.newAccountRetryCount += 1;
  if (accountRuntime.newAccountRetryTimer) {
    clearTimeout(accountRuntime.newAccountRetryTimer);
  }
  accountRuntime.newAccountRetryTimer = setTimeout(() => {
    accountRuntime.newAccountRetryTimer = null;
    if (accountRuntime.isAwaitingNewLogin) {
      refreshQuota(false);
    }
  }, 1500);
}

function loadSavedAccountsSafe() {
  if (!state.accountSwitcherEnabled) return [];
  try {
    return accountVault.listProfiles();
  } catch {
    return [];
  }
}

function getCurrentAntigravityGroupIds() {
  return (state.lastQuotaData?.groups || [])
    .filter((g) => !g.providerId || g.providerId === "antigravity")
    .map((g) => g.id);
}

function resetAntigravityAlertAndBurnRateState() {
  const groupIds = getCurrentAntigravityGroupIds();
  if (groupIds.length === 0) return;
  quotaAlertEvaluator.resetGroupIds(groupIds);
  burnRateTracker.clearSamplesForGroupIds(groupIds, true);
}

function classifyLiveSwitchVerification(expectedEmail, quotaRes, userStatus) {
  if (!quotaRes || quotaRes.status === "disconnected") {
    return { status: "disconnected" };
  }
  if (quotaRes.status === "auth_required") {
    return { status: "auth_required" };
  }
  if (quotaRes.status === "connected") {
    const liveEmail = (userStatus?.email || "").trim();
    if (!liveEmail) {
      return { status: "disconnected" };
    }
    if (
      expectedEmail &&
      liveEmail.toLowerCase() === String(expectedEmail).trim().toLowerCase()
    ) {
      return {
        status: "verified",
        userStatus,
        groups: Array.isArray(quotaRes.groups) ? quotaRes.groups : [],
      };
    }
    return { status: "different_account", userStatus };
  }
  return { status: "disconnected" };
}

async function pollUntilVerifiedAccount(
  expectedEmail,
  { maxAttempts = 3, initialDelayMs = 550, retryDelayMs = 750 } = {}
) {
  clearAgyCachedConnection();
  let last = { status: "disconnected" };
  for (let attempt = 0; attempt < maxAttempts; attempt++) {
    await new Promise((r) => setTimeout(r, attempt === 0 ? initialDelayMs : retryDelayMs));
    const quotaRes = await fetchLiveQuotaStatus(true, {
      forceProcessScan: attempt >= 1,
    });
    let userStatus = null;
    if (quotaRes?.status === "connected") {
      userStatus = await fetchUserStatus();
    }
    const classified = classifyLiveSwitchVerification(expectedEmail, quotaRes, userStatus);
    last = classified;
    if (classified.status === "verified") {
      return classified;
    }
    if (classified.status === "auth_required" && attempt >= 2) {
      return classified;
    }
  }
  return last;
}

async function applyVerifiedSwitchSuccess(profile, verification, reloadedViaCDP = false) {
  accountRuntime.activeUserStatus = verification.userStatus;
  accountRuntime.pendingRestartAction = null;
  accountRuntime.error = null;
  const syncRes = accountVault.syncActiveSessionDetailed({
    userStatus: verification.userStatus,
    quotaGroups: verification.groups || [],
    syncCredentialFromOS: false,
    nowMs: Date.now(),
  });
  accountRuntime.savedAccounts = syncRes.profiles;
  accountRuntime.notice = `Switched to ${profile.label}`;
  sendStateToRenderer();
  updateTrayMenu();
  await refreshQuota(false);
  return {
    ok: true,
    profile,
    reloadedViaCDP,
    requiresRestart: false,
  };
}

async function finalizePostRestartVerification(target, verification) {
  if (verification.status === "verified") {
    return applyVerifiedSwitchSuccess(target, verification, false);
  }
  if (verification.status === "auth_required") {
    accountRuntime.pendingRestartAction = null;
    accountVault.markProfileNeedsRelogin(target.id);
    accountRuntime.savedAccounts = loadSavedAccountsSafe();
    accountRuntime.notice = null;
    accountRuntime.error = `Saved session for ${target.label} has expired or was revoked. Sign into ${target.email} inside Antigravity to restore it.`;
    sendStateToRenderer();
    updateTrayMenu();
    await refreshQuota(false);
    return { ok: false, error: accountRuntime.error };
  }
  if (verification.status === "different_account") {
    const actualEmail = verification.userStatus?.email || "the previous account";
    accountRuntime.pendingRestartAction = null;
    accountRuntime.activeUserStatus = verification.userStatus;
    accountRuntime.savedAccounts = accountVault.setActiveProfileByEmail(actualEmail);
    accountRuntime.notice = null;
    accountRuntime.error = `Switch did not take effect: Antigravity restarted as ${actualEmail} instead of ${target.email}. Re-save ${target.label} via Add Account if its token is outdated.`;
    sendStateToRenderer();
    updateTrayMenu();
    await refreshQuota(false);
    return { ok: false, error: accountRuntime.error };
  }
  accountRuntime.pendingRestartAction = null;
  accountRuntime.notice = null;
  accountRuntime.error = `Antigravity restarted, but OrbitHUD could not verify ${target.email} yet. Check Antigravity and click Refresh once it finishes loading.`;
  sendStateToRenderer();
  updateTrayMenu();
  await refreshQuota(false);
  return { ok: false, error: accountRuntime.error };
}

async function performAccountSwitch(targetId) {
  if (accountRuntime.isSwitching || accountRuntime.isRestarting) {
    return { ok: false, error: "An account switch or restart is already in progress." };
  }
  accountRuntime.isSwitching = true;
  accountRuntime.error = null;
  accountRuntime.notice = null;
  sendStateToRenderer();

  try {
    const res = accountVault.performAtomicCredentialSwitch(targetId);
    accountRuntime.savedAccounts = loadSavedAccountsSafe();
    accountRuntime.suggestedTarget = null;
    accountRuntime.dismissedSuggestionKey = null;

    if (res.alreadyActive && !accountRuntime.pendingRestartAction) {
      const liveStatus = await fetchUserStatus();
      if (
        liveStatus?.email &&
        res.profile.email &&
        liveStatus.email.toLowerCase() === res.profile.email.toLowerCase()
      ) {
        accountRuntime.notice = `${res.profile.label} is already active.`;
        sendStateToRenderer();
        updateTrayMenu();
        return { ok: true, alreadyActive: true, profile: res.profile };
      }
      // Vault marked active, but live Antigravity is not on this account yet: write & verify Keychain
      accountVault.reapplyVaultSessionToActive(res.profile.id);
      accountRuntime.savedAccounts = loadSavedAccountsSafe();
    }

    resetAntigravityAlertAndBurnRateState();
    accountRuntime.isAwaitingNewLogin = false;
    accountRuntime.pendingRestartAction = null;
    accountRuntime.notice = `Switching to ${res.profile.label}…`;
    sendStateToRenderer();

    // Phase 1: Fast live hot-swap attempt (~2.2s) with strict live GetUserStatus verification
    await requestLanguageServerRestart();
    await new Promise((r) => setTimeout(r, 250));
    const reloadedViaCDP = await reloadActiveAntigravityWindow();

    const hotVerification = await pollUntilVerifiedAccount(res.profile.email, {
      maxAttempts: 3,
      initialDelayMs: 550,
      retryDelayMs: 750,
    });
    if (hotVerification.status === "verified") {
      return await applyVerifiedSwitchSuccess(res.profile, hotVerification, reloadedViaCDP);
    }

    // Phase 2: Automatic graceful Antigravity restart (never force-killing unsaved work)
    accountRuntime.isRestarting = true;
    accountRuntime.notice = `Restarting Antigravity to switch to ${res.profile.label}…`;
    sendStateToRenderer();

    const restartRes = await restartAntigravityApp({
      timeoutMs: 8000,
      betweenQuitAndRelaunch: async () => {
        accountVault.reapplyVaultSessionToActive(res.profile.id);
      },
    });
    accountRuntime.savedAccounts = loadSavedAccountsSafe();
    clearAgyCachedConnection();

    if (!restartRes.ok) {
      accountRuntime.pendingRestartAction = {
        type: "switch",
        profileId: res.profile.id,
        label: res.profile.label || res.profile.email,
        email: res.profile.email,
      };
      accountRuntime.notice = null;
      accountRuntime.error =
        restartRes.error ||
        `Antigravity stayed open. Save any unsaved dialogs and click Restart to finish switching to ${res.profile.label}.`;
      sendStateToRenderer();
      updateTrayMenu();
      return { ok: false, requiresRestart: true, error: accountRuntime.error };
    }

    if (!restartRes.relaunched) {
      accountRuntime.pendingRestartAction = null;
      accountRuntime.notice =
        restartRes.warning ||
        `Credentials applied for ${res.profile.label}. Open Antigravity manually to complete the switch.`;
      sendStateToRenderer();
      updateTrayMenu();
      return { ok: true, profile: res.profile, requiresRestart: false, relaunched: false };
    }

    accountRuntime.notice = `Verifying ${res.profile.label} in Antigravity…`;
    sendStateToRenderer();

    const postRestartVerification = await pollUntilVerifiedAccount(res.profile.email, {
      maxAttempts: 12,
      initialDelayMs: 1500,
      retryDelayMs: 1200,
    });
    return await finalizePostRestartVerification(res.profile, postRestartVerification);
  } catch (err) {
    accountRuntime.savedAccounts = loadSavedAccountsSafe();
    accountRuntime.notice = null;
    accountRuntime.error = err?.message || "Failed to switch account.";
    sendStateToRenderer();
    return { ok: false, error: accountRuntime.error };
  } finally {
    accountRuntime.isSwitching = false;
    accountRuntime.isRestarting = false;
    sendStateToRenderer();
  }
}

async function restartAntigravityToApplyPendingAction() {
  if (accountRuntime.isRestarting || accountRuntime.isSwitching) {
    return { ok: false, error: "An operation is already in progress." };
  }
  const pending = accountRuntime.pendingRestartAction;
  accountRuntime.isRestarting = true;
  accountRuntime.error = null;
  accountRuntime.notice =
    pending?.type === "switch"
      ? `Restarting Antigravity to switch to ${pending.label}…`
      : "Restarting Antigravity…";
  sendStateToRenderer();

  try {
    const result = await restartAntigravityApp({
      timeoutMs: 8000,
      betweenQuitAndRelaunch: async () => {
        if (pending && pending.type === "switch" && pending.profileId) {
          accountVault.reapplyVaultSessionToActive(pending.profileId);
        } else if (pending && pending.type === "add") {
          accountVault.clearActiveLocalSession();
        }
      },
    });

    accountRuntime.savedAccounts = loadSavedAccountsSafe();
    clearAgyCachedConnection();

    if (!result.ok) {
      accountRuntime.notice = null;
      accountRuntime.error =
        result.error || "Could not restart Antigravity automatically.";
      sendStateToRenderer();
      return { ok: false, error: accountRuntime.error };
    }

    if (pending?.type === "switch") {
      if (!result.relaunched) {
        accountRuntime.pendingRestartAction = null;
        accountRuntime.notice =
          result.warning ||
          `Credentials applied for ${pending.label}. Open Antigravity to continue.`;
        sendStateToRenderer();
        updateTrayMenu();
        return { ok: true, relaunched: false };
      }

      accountRuntime.notice = `Restarted Antigravity — verifying ${pending.label}…`;
      sendStateToRenderer();

      const verification = await pollUntilVerifiedAccount(pending.email, {
        maxAttempts: 12,
        initialDelayMs: 1500,
        retryDelayMs: 1200,
      });
      return await finalizePostRestartVerification(
        { id: pending.profileId, label: pending.label, email: pending.email },
        verification
      );
    } else if (pending?.type === "add") {
      accountRuntime.pendingRestartAction = null;
      accountRuntime.notice = result.relaunched
        ? "Antigravity restarted for new sign-in. Sign in with your next Google account — OrbitHUD will save it automatically."
        : result.warning || "Local session cleared. Open Antigravity and sign in with your next account.";
      sendStateToRenderer();
      updateTrayMenu();
      await refreshQuota(false);
    }

    return { ok: true, relaunched: result.relaunched };
  } catch (err) {
    accountRuntime.notice = null;
    accountRuntime.error = err?.message || "Failed to restart Antigravity.";
    sendStateToRenderer();
    return { ok: false, error: accountRuntime.error };
  } finally {
    accountRuntime.isRestarting = false;
    sendStateToRenderer();
  }
}

function evaluateSmartAccountSwitch(nowMs = Date.now()) {
  if (
    !state.accountSwitcherEnabled ||
    state.accountSwitchMode === "off" ||
    accountRuntime.isSwitching ||
    accountRuntime.isRestarting ||
    accountRuntime.isAwaitingNewLogin ||
    accountRuntime.pendingRestartAction !== null
  ) {
    accountRuntime.suggestedTarget = null;
    return;
  }

  const active = accountRuntime.savedAccounts.find((p) => p.isActive);
  if (!active) {
    accountRuntime.suggestedTarget = null;
    return;
  }

  if (active.effectiveFiveHourPercent > state.accountSwitchThresholdPercent) {
    accountRuntime.suggestedTarget = null;
    return;
  }

  const candidate = AntigravityAccountVault.selectBestStandbyCandidate(
    accountRuntime.savedAccounts,
    nowMs,
    { minFiveHourPercent: 15, minWeeklyPercent: 10 }
  );
  if (!candidate) {
    accountRuntime.suggestedTarget = null;
    return;
  }

  if (state.accountSwitchMode === "auto") {
    if (nowMs - accountRuntime.lastAutoSwitchAt < 60000) return;
    accountRuntime.lastAutoSwitchAt = nowMs;
    performAccountSwitch(candidate.id);
  } else if (state.accountSwitchMode === "suggest") {
    const cycleKey = `${active.id}->${candidate.id}`;
    if (accountRuntime.dismissedSuggestionKey !== cycleKey) {
      accountRuntime.suggestedTarget = candidate;
    }
  }
}

function loadState() {
  try {
    const raw = fs.readFileSync(STATE_PATH, "utf8");
    const parsed = JSON.parse(raw);
    const merged = { ...DEFAULT_STATE, ...parsed };
    merged.hiddenGroupIds = Array.isArray(merged.hiddenGroupIds)
      ? merged.hiddenGroupIds.filter((id) => typeof id === "string")
      : [];
    merged.enabledProviders = Array.isArray(merged.enabledProviders)
      ? PROVIDER_ORDER.filter((id) => merged.enabledProviders.includes(id))
      : ["antigravity"];
    if (merged.enabledProviders.length === 0) {
      merged.enabledProviders = ["antigravity"];
    }
    if (
      merged.activeProviderFilter !== "all" &&
      !merged.enabledProviders.includes(merged.activeProviderFilter)
    ) {
      merged.activeProviderFilter = "all";
    }
    merged.refreshIntervalSeconds = sanitizeRefreshIntervalSeconds(
      merged.refreshIntervalSeconds
    );
    merged.primaryQuotaSelection = migratePrimaryQuotaSelection(
      merged.primaryQuotaSelection,
      merged.primaryQuotaSelectionVersion
    );
    merged.primaryQuotaSelectionVersion = PRIMARY_SELECTION_VERSION;
    merged.menuBarWindow = sanitizeMenuBarWindow(merged.menuBarWindow);
    merged.sectionOrder = normalizeSectionOrder(merged.sectionOrder);
    merged.groupOrder = Array.isArray(merged.groupOrder)
      ? merged.groupOrder.filter((id) => typeof id === "string")
      : [];
    merged.hudWidthPreset = sanitizeWidthPreset(merged.hudWidthPreset);
    merged.hudDensity = sanitizeDensity(merged.hudDensity);
    merged.showHeroSummary = Boolean(merged.showHeroSummary);
    merged.hotkeyToggleVisibility = sanitizeHotkeyPreset(
      "toggleVisibility",
      merged.hotkeyToggleVisibility
    );
    merged.hotkeyToggleCompact = sanitizeHotkeyPreset(
      "toggleCompactLayout",
      merged.hotkeyToggleCompact
    );
    merged.analyticsDrawerOpen = Boolean(merged.analyticsDrawerOpen);
    merged.theme = sanitizeTheme(merged.theme);
    merged.alertsEnabled = Boolean(merged.alertsEnabled);
    merged.lowQuotaThreshold = THRESHOLD_PRESETS.includes(merged.lowQuotaThreshold)
      ? merged.lowQuotaThreshold
      : 20;
    merged.notifyOnReset = merged.notifyOnReset !== false;
    merged.accountSwitcherEnabled = Boolean(merged.accountSwitcherEnabled);
    merged.accountSwitchMode = ["off", "suggest", "auto"].includes(merged.accountSwitchMode)
      ? merged.accountSwitchMode
      : "off";
    merged.accountSwitchThresholdPercent = [5, 10, 15].includes(
      Number(merged.accountSwitchThresholdPercent)
    )
      ? Number(merged.accountSwitchThresholdPercent)
      : 5;
    return merged;
  } catch {
    return { ...DEFAULT_STATE };
  }
}

const HUD_WIDTHS = { narrow: 320, regular: 360, wide: 420 };

function sanitizeWidthPreset(value) {
  return Object.prototype.hasOwnProperty.call(HUD_WIDTHS, value) ? value : "regular";
}

function sanitizeDensity(value) {
  return value === "compact" ? "compact" : "comfortable";
}

function currentProviderOrder() {
  return providerOrderFromSections(state.sectionOrder);
}

/** Last quota data with groups and pill items in the user's display order. */
function orderedQuotaData() {
  const data = state.lastQuotaData;
  if (!data) return data;
  const groups = orderGroups(data.groups || [], state.sectionOrder, state.groupOrder);
  return {
    ...data,
    groups,
    ringItems: orderRingItems(data.ringItems || [], data.groups || [], state.sectionOrder, state.groupOrder),
  };
}

function currentTrayQuotas() {
  return resolveTrayQuotas({
    groups: state.lastQuotaData?.groups || [],
    selection: state.primaryQuotaSelection,
    enabledProviders: state.enabledProviders,
    providerOrder: currentProviderOrder(),
    hiddenGroupIds: state.hiddenGroupIds,
    menuBarWindow: state.menuBarWindow,
  });
}

function applySectionOrder(visibleNewOrder) {
  if (!Array.isArray(visibleNewOrder)) return;
  state.sectionOrder = normalizeSectionOrder(reorderVisible(state.sectionOrder, visibleNewOrder));
  saveState();
  sendStateToRenderer();
  updateTrayMenu();
}

function applyGroupOrder(visibleNewOrder) {
  if (!Array.isArray(visibleNewOrder)) return;
  const known = orderGroups(state.lastQuotaData?.groups || [], state.sectionOrder, state.groupOrder).map((g) => g.id);
  const base = [...state.groupOrder, ...known.filter((id) => !state.groupOrder.includes(id))];
  state.groupOrder = reorderVisible(base, visibleNewOrder.filter((id) => typeof id === "string"));
  saveState();
  sendStateToRenderer();
  updateTrayMenu();
}

function setArrangingLayout(on) {
  isArrangingLayout = Boolean(on);
  if (isArrangingLayout) {
    // Reordering is about the whole list: show everything, in the full layout.
    if (state.activeProviderFilter !== "all") state.activeProviderFilter = "all";
    if (state.compact) state.compact = false;
    measuredBentoHeight = null;
    saveState();
  }
  if (widgetWindow && !widgetWindow.isDestroyed()) {
    widgetWindow.setMovable(!isArrangingLayout && !state.locked);
  }
  applyWindowMode();
  sendStateToRenderer();
}

function getVisibleGroups() {
  const groups = state.lastQuotaData?.groups || [];
  const hidden = new Set(state.hiddenGroupIds || []);
  const filter = state.activeProviderFilter || "all";
  return groups.filter((g) => {
    if (hidden.has(g.id)) return false;
    const pid = g.providerId || "antigravity";
    if (!state.enabledProviders.includes(pid)) return false;
    if (filter !== "all" && pid !== filter) return false;
    return true;
  });
}

function getVisibleRingItems() {
  const items = orderedQuotaData()?.ringItems || [];
  const hidden = new Set(state.hiddenGroupIds || []);
  const filter = state.activeProviderFilter || "all";
  return items.filter((it) => {
    if (it.groupId && hidden.has(it.groupId)) return false;
    const pid = it.providerId || "antigravity";
    if (!state.enabledProviders.includes(pid)) return false;
    if (filter !== "all" && pid !== filter) return false;
    return true;
  });
}

function toggleProvider(providerId) {
  if (!PROVIDER_ORDER.includes(providerId)) return;
  const set = new Set(state.enabledProviders || ["antigravity"]);
  if (set.has(providerId)) {
    if (set.size <= 1) return; // Always keep at least one provider enabled
    set.delete(providerId);
  } else {
    set.add(providerId);
  }
  state.enabledProviders = PROVIDER_ORDER.filter((id) => set.has(id));
  if (
    state.activeProviderFilter !== "all" &&
    !state.enabledProviders.includes(state.activeProviderFilter)
  ) {
    state.activeProviderFilter = "all";
  }
  measuredBentoHeight = null;
  saveState();
  setupAuthAndDaemonWatchers();
  applyWindowMode();
  sendStateToRenderer();
  refreshQuota(true);
}

function setProviderFilter(filterId) {
  if (filterId !== "all" && !state.enabledProviders.includes(filterId)) {
    return;
  }
  state.activeProviderFilter = filterId;
  measuredBentoHeight = null;
  saveState();
  applyWindowMode();
  sendStateToRenderer();
}

function toggleGroupVisibility(groupId) {
  if (!groupId || typeof groupId !== "string") return;
  const set = new Set(state.hiddenGroupIds || []);
  if (set.has(groupId)) {
    set.delete(groupId);
  } else {
    set.add(groupId);
  }
  state.hiddenGroupIds = Array.from(set);
  measuredBentoHeight = null;
  saveState();
  applyWindowMode();
  sendStateToRenderer();
}

function showAllGroups() {
  state.hiddenGroupIds = [];
  measuredBentoHeight = null;
  saveState();
  applyWindowMode();
  sendStateToRenderer();
}

/** Coalesces frequent background writes (every poll) into at most one write per 15s. */
function saveStateSoon() {
  if (saveStateTimer) return;
  saveStateTimer = setTimeout(() => {
    saveStateTimer = null;
    saveState();
  }, 15_000);
}

function saveState() {
  if (saveStateTimer) {
    clearTimeout(saveStateTimer);
    saveStateTimer = null;
  }
  try {
    fs.mkdirSync(path.dirname(STATE_PATH), { recursive: true });
    fs.writeFileSync(STATE_PATH, JSON.stringify(state, null, 2), "utf8");
  } catch {
    // ignore
  }
}

function hasVisibleUpdateBanner() {
  if (updateState.dismissed) return false;
  return (
    updateState.status === "available" ||
    updateState.status === "downloading" ||
    updateState.status === "installing" ||
    updateState.status === "error"
  );
}

// 12px transparent halo around the rounded card so CSS drop-shadow never clips at window edges
const WINDOW_SHADOW_PAD = 12;

function computeEstimatedBentoHeight() {
  const allGroups = state.lastQuotaData?.groups || [];
  const visibleGroups = getVisibleGroups();
  const bannerExtra = hasVisibleUpdateBanner() ? 42 : 0;
  const tabsExtra = (state.enabledProviders || []).length > 1 ? 30 : 0;
  const analyticsExtra = state.analyticsDrawerOpen ? 210 : 0;

  if (allGroups.length === 0 || visibleGroups.length === 0) {
    return Math.min(108 + bannerExtra + tabsExtra + analyticsExtra, 640);
  }

  // Outer card padding (28) + header (22) + gap (10)
  let h = 60 + bannerExtra + tabsExtra + analyticsExtra;
  visibleGroups.forEach((group, idx) => {
    const isDual = Array.isArray(group.buckets) && group.buckets.length >= 2;
    h += isDual ? 80 : 72;
    if (idx > 0) h += 10;
  });
  return Math.min(Math.max(h, 108), 640);
}

function getTargetDimensions() {
  if (state.compact) {
    const visibleCount = getVisibleRingItems().length;
    let cardWidth = 368;
    if (visibleCount === 0) {
      cardWidth = 276;
    } else if (visibleCount <= 2) {
      cardWidth = 256;
    } else if (visibleCount === 3) {
      cardWidth = 316;
    } else if (visibleCount <= 5) {
      cardWidth = 368;
    } else {
      cardWidth = 428;
    }
    return {
      width: cardWidth + WINDOW_SHADOW_PAD * 2,
      height: 52 + WINDOW_SHADOW_PAD * 2,
    };
  }
  const cardHeight =
    typeof measuredBentoHeight === "number"
      ? measuredBentoHeight
      : computeEstimatedBentoHeight();
  return {
    width: HUD_WIDTHS[sanitizeWidthPreset(state.hudWidthPreset)] + WINDOW_SHADOW_PAD * 2,
    height: cardHeight + WINDOW_SHADOW_PAD * 2,
  };
}

function getAppIconImage() {
  const candidates = [
    path.join(__dirname, "..", "assets", "tray-icon.png"),
    path.join(__dirname, "..", "assets", "icon.png"),
  ];
  for (const p of candidates) {
    if (fs.existsSync(p)) {
      const img = nativeImage.createFromPath(p);
      if (!img.isEmpty()) {
        return img;
      }
    }
  }
  return nativeImage.createEmpty();
}

function getLinuxAutostartPath() {
  const configHome =
    process.env.XDG_CONFIG_HOME || path.join(os.homedir(), ".config");
  return path.join(configHome, "autostart", "orbithud.desktop");
}

function getLaunchAtLogin() {
  try {
    if (process.platform === "linux") {
      return fs.existsSync(getLinuxAutostartPath());
    }
    return Boolean(app.getLoginItemSettings().openAtLogin);
  } catch {
    return false;
  }
}

function setLaunchAtLogin(enabled) {
  const target = Boolean(enabled);
  try {
    if (process.platform === "linux") {
      const desktopFile = getLinuxAutostartPath();
      if (target) {
        const execTarget = process.env.APPIMAGE || process.execPath;
        const desktopEntry = [
          "[Desktop Entry]",
          "Type=Application",
          "Name=OrbitHUD",
          "Comment=Zero-Gravity AI Usage & Quota HUD",
          `Exec="${execTarget}"`,
          "Terminal=false",
          "X-GNOME-Autostart-enabled=true",
          "",
        ].join("\n");
        fs.mkdirSync(path.dirname(desktopFile), { recursive: true });
        fs.writeFileSync(desktopFile, desktopEntry, "utf8");
      } else if (fs.existsSync(desktopFile)) {
        fs.unlinkSync(desktopFile);
      }
    } else {
      app.setLoginItemSettings({ openAtLogin: target });
    }
  } catch {
    // ignore OS-level permission failures and re-sync menu state below
  }
  updateTrayMenu();
}

function ensureWidgetOnScreen() {
  if (!widgetWindow || widgetWindow.isDestroyed()) return;
  const [curX, curY] = widgetWindow.getPosition();
  const [curW, curH] = widgetWindow.getSize();
  const resolved = resolveWindowPosition({
    savedX: curX,
    savedY: curY,
    width: curW,
    height: curH,
    displays: screen.getAllDisplays(),
    primaryDisplay: screen.getPrimaryDisplay(),
  });
  if (resolved.wasReset) {
    widgetWindow.setPosition(resolved.x, resolved.y, false);
    state.x = resolved.x;
    state.y = resolved.y;
    saveState();
  }
}

function createWidgetWindow() {
  const { width, height } = getTargetDimensions();
  const resolvedPos = resolveWindowPosition({
    savedX: typeof state.x === "number" ? state.x : null,
    savedY: typeof state.y === "number" ? state.y : null,
    width,
    height,
    displays: screen.getAllDisplays(),
    primaryDisplay: screen.getPrimaryDisplay(),
  });

  if (resolvedPos.wasReset && (state.x !== null || state.y !== null)) {
    state.x = resolvedPos.x;
    state.y = resolvedPos.y;
    saveState();
  }

  widgetWindow = new BrowserWindow({
    width,
    height,
    minWidth: width,
    maxWidth: width,
    minHeight: height,
    maxHeight: height,
    useContentSize: true,
    x: resolvedPos.x,
    y: resolvedPos.y,
    frame: false,
    transparent: true,
    resizable: false,
    maximizable: false,
    minimizable: false,
    fullscreenable: false,
    skipTaskbar: true,
    hasShadow: false,
    icon: getAppIconImage(),
    backgroundColor: "#00000000",
    ...(process.platform === "darwin"
      ? { vibrancy: "hud", visualEffectState: "active" }
      : {}),
    webPreferences: {
      preload: path.join(__dirname, "preload.js"),
      contextIsolation: true,
      nodeIntegration: false,
    },
  });

  if (process.platform === "win32") {
    // Suppress Windows native titlebar context menu on -webkit-app-region: drag areas
    // and open OrbitHUD's control menu instead.
    const WM_INITMENU = 0x0116;
    widgetWindow.hookWindowMessage(WM_INITMENU, () => {
      if (!widgetWindow || widgetWindow.isDestroyed()) return;
      widgetWindow.setEnabled(false);
      widgetWindow.setEnabled(true);
      const menu = Menu.buildFromTemplate(buildControlMenuTemplate());
      menu.popup({ window: widgetWindow });
    });
  }

  widgetWindow.loadFile(path.join(__dirname, "index.html"));

  widgetWindow.on("moved", () => {
    if (!widgetWindow) return;
    const [x, y] = widgetWindow.getPosition();
    state.x = x;
    state.y = y;
    saveState();
  });

  widgetWindow.webContents.on("did-finish-load", () => {
    applyWindowMode();
    sendStateToRenderer();
    refreshQuota();
  });
}

function applyWindowMode() {
  if (!widgetWindow || widgetWindow.isDestroyed()) return;

  const { width, height } = getTargetDimensions();
  const [curW, curH] = widgetWindow.getContentSize();
  if (curW !== width || curH !== height) {
    widgetWindow.setResizable(true);
    widgetWindow.setMinimumSize(width, height);
    widgetWindow.setMaximumSize(width, height);
    widgetWindow.setContentSize(width, height, false);
    widgetWindow.setResizable(false);
  }

  widgetWindow.setOpacity(state.opacity);
  widgetWindow.setMovable(!state.locked && !isArrangingLayout);
  widgetWindow.setSkipTaskbar(true);

  if (state.mode === "floating") {
    widgetWindow.setAlwaysOnTop(true, "floating");
    widgetWindow.setVisibleOnAllWorkspaces(true, { visibleOnFullScreen: true });
  } else {
    if (process.platform === "darwin") {
      widgetWindow.setAlwaysOnTop(false, "normal", -1);
    } else {
      widgetWindow.setAlwaysOnTop(false);
      widgetWindow.blur();
    }
    widgetWindow.setVisibleOnAllWorkspaces(true, { visibleOnFullScreen: false });
  }

  updateTrayMenu();
}

function buildSettingsSnapshot(requestedTab = null) {
  const groups = state.lastQuotaData?.groups || [];
  return {
    requestedTab,
    mode: state.mode,
    compact: Boolean(state.compact),
    locked: Boolean(state.locked),
    opacity: state.opacity ?? 0.96,
    enabledProviders: state.enabledProviders || ["antigravity"],
    providerOrder: currentProviderOrder(),
    sectionOrder: state.sectionOrder,
    providerMeta: PROVIDER_META,
    providerStatuses: state.lastQuotaData?.providerStatuses || {},
    secretStatus: listConfiguredSecretStatus([
      "openrouter",
      "cursor",
      "github-copilot",
      "gemini",
    ]),
    groups,
    hiddenGroupIds: state.hiddenGroupIds || [],
    primaryQuotaSelection: state.primaryQuotaSelection,
    primaryQuotaOptions: listPrimaryQuotaOptions(groups, state.enabledProviders),
    menuBarWindow: state.menuBarWindow,
    menuBarWindows: MENU_BAR_WINDOWS,
    hudWidthPreset: state.hudWidthPreset,
    hudDensity: state.hudDensity,
    showHeroSummary: Boolean(state.showHeroSummary),
    refreshIntervalSeconds: sanitizeRefreshIntervalSeconds(state.refreshIntervalSeconds),
    hotkeyToggleVisibility: state.hotkeyToggleVisibility,
    hotkeyToggleCompact: state.hotkeyToggleCompact,
    hotkeyPresets: HOTKEY_PRESETS,
    hotkeyStatuses,
    theme: state.theme,
    resolvedTheme: resolveTheme(state.theme, nativeTheme.shouldUseDarkColors),
    alertsEnabled: Boolean(state.alertsEnabled),
    lowQuotaThreshold: state.lowQuotaThreshold,
    notifyOnReset: state.notifyOnReset !== false,
    accountSwitcherEnabled: Boolean(state.accountSwitcherEnabled),
    accountSwitchMode: state.accountSwitchMode || "off",
    accountSwitchThresholdPercent: state.accountSwitchThresholdPercent || 5,
    savedAccounts: state.accountSwitcherEnabled ? accountRuntime.savedAccounts : [],
    bestAccountId:
      state.accountSwitcherEnabled
        ? accountRuntime.savedAccounts.find((p) => p.isRecommended)?.id || null
        : null,
    accountIconPresets: ACCOUNT_ICON_PRESETS,
    accountColorPresets: ACCOUNT_COLOR_PRESETS,
    isSwitchingAccount: accountRuntime.isSwitching,
    isRestartingAntigravity: accountRuntime.isRestarting,
    pendingRestartAction: accountRuntime.pendingRestartAction,
    isAwaitingNewAccountLogin: accountRuntime.isAwaitingNewLogin,
    accountSwitcherNotice: accountRuntime.notice,
    accountSwitcherError: accountRuntime.error,
    launchAtLogin: getLaunchAtLogin(),
    appVersion: app.getVersion(),
    updateState,
  };
}

function sendStateToSettings(requestedTab = null) {
  if (!settingsWindow || settingsWindow.isDestroyed()) return;
  settingsWindow.webContents.send("settings:state", buildSettingsSnapshot(requestedTab));
}

function sendStateToRenderer() {
  if (widgetWindow && !widgetWindow.isDestroyed()) {
    widgetWindow.webContents.send("widget:state", {
      mode: state.mode,
      compact: state.compact,
      locked: state.locked,
      opacity: state.opacity,
      enabledProviders: currentProviderOrder().filter((id) => state.enabledProviders.includes(id)),
      activeProviderFilter: state.activeProviderFilter,
      providerMeta: PROVIDER_META,
      sectionOrder: state.sectionOrder,
      groupOrder: state.groupOrder,
      hudWidthPreset: state.hudWidthPreset,
      hudDensity: state.hudDensity,
      showHeroSummary: Boolean(state.showHeroSummary),
      isArranging: isArrangingLayout,
      hiddenGroupIds: state.hiddenGroupIds,
      analyticsDrawerOpen: Boolean(state.analyticsDrawerOpen),
      theme: state.theme,
      resolvedTheme: resolveTheme(state.theme, nativeTheme.shouldUseDarkColors),
      analytics: latestAnalytics,
      quotaData: orderedQuotaData(),
      accountSwitcher: {
        enabled: Boolean(state.accountSwitcherEnabled),
        activeAccount: state.accountSwitcherEnabled
          ? accountRuntime.savedAccounts.find((p) => p.isActive) || null
          : null,
        bestAccountId: state.accountSwitcherEnabled
          ? accountRuntime.savedAccounts.find((p) => p.isRecommended)?.id || null
          : null,
        accountCount: state.accountSwitcherEnabled
          ? accountRuntime.savedAccounts.length
          : 0,
        isSwitching: accountRuntime.isSwitching,
        isRestarting: accountRuntime.isRestarting,
        notice: state.accountSwitcherEnabled ? accountRuntime.notice : null,
        error: state.accountSwitcherEnabled ? accountRuntime.error : null,
        pendingRestartAction: state.accountSwitcherEnabled
          ? accountRuntime.pendingRestartAction
          : null,
        suggestedTarget: state.accountSwitcherEnabled
          ? accountRuntime.suggestedTarget
          : null,
        aggregateUsage:
          state.accountSwitcherEnabled && accountRuntime.savedAccounts.length >= 2
            ? computeAggregatedAccountsUsage(accountRuntime.savedAccounts, Date.now())
            : null,
      },
      appVersion: app.getVersion(),
      update: {
        status: updateState.status,
        latestVersion: updateState.latestVersion,
        progress: updateState.progress,
        error: updateState.error,
        dismissed: updateState.dismissed,
      },
    });
  }
  sendStateToSettings();
}

async function runUpdateCheck(manual = false) {
  if (
    updateState.status === "downloading" ||
    updateState.status === "installing"
  ) {
    return updateState;
  }
  if (manual) {
    updateState.status = "checking";
    updateState.error = null;
    sendStateToRenderer();
    updateTrayMenu();
  }
  try {
    const info = await checkForUpdate(app.getVersion());
    if (info && info.available) {
      updateState = {
        status: "available",
        latestVersion: info.latestVersion,
        progress: 0,
        error: null,
        dismissed: false,
        asset: info.asset,
        checksumAsset: info.checksumAsset || null,
        releaseUrl: info.releaseUrl,
      };
    } else {
      updateState.status = "idle";
      updateState.error = null;
    }
  } catch (err) {
    if (manual) {
      updateState.status = "error";
      updateState.error = err?.message || "Update check failed";
      updateState.dismissed = false;
    }
  }
  applyWindowMode();
  sendStateToRenderer();
  updateTrayMenu();
  return updateState;
}

async function startAutoUpdateDownload() {
  if (
    !updateState.asset ||
    !updateState.asset.url ||
    updateState.status === "downloading" ||
    updateState.status === "installing"
  ) {
    return;
  }

  updateState.status = "downloading";
  updateState.progress = 0;
  updateState.error = null;
  updateState.dismissed = false;
  applyWindowMode();
  sendStateToRenderer();
  updateTrayMenu();

  try {
    const destDir = path.join(os.tmpdir(), "orbithud-updates");
    const destPath = path.join(destDir, updateState.asset.name);
    await downloadFileWithProgress(updateState.asset.url, destPath, (pct) => {
      updateState.progress = pct;
      sendStateToRenderer();
    });

    // Fail-closed SHA256 verification against SHA256SUMS.txt before executing installer
    if (!updateState.checksumAsset || !updateState.checksumAsset.url) {
      try {
        if (fs.existsSync(destPath)) fs.unlinkSync(destPath);
      } catch {
        // ignore cleanup errors
      }
      throw new Error("Update aborted: SHA256SUMS.txt missing from release");
    }

    const checksumText = await fetchText(updateState.checksumAsset.url);
    const sums = parseSha256Sums(checksumText);
    const expectedHash = sums[updateState.asset.name];
    if (!expectedHash) {
      try {
        if (fs.existsSync(destPath)) fs.unlinkSync(destPath);
      } catch {
        // ignore cleanup errors
      }
      throw new Error(
        `Update aborted: no SHA256 checksum found for ${updateState.asset.name}`
      );
    }

    await verifyFileSha256(destPath, expectedHash);

    updateState.status = "installing";
    updateState.progress = 100;
    sendStateToRenderer();
    updateTrayMenu();

    const result = installDownloadedUpdate(destPath, process.platform, process.env, {
      execPath: process.execPath,
      pid: process.pid,
    });
    if (result && result.relaunching) {
      setTimeout(() => {
        app.quit();
        // Safety fallback so Windows file handles are always released for the updater
        const forceExitTimer = setTimeout(() => app.exit(0), 1500);
        if (forceExitTimer && typeof forceExitTimer.unref === "function") {
          forceExitTimer.unref();
        }
      }, 250);
    } else if (result && result.openPath) {
      await shell.openPath(result.openPath);
    } else if (updateState.releaseUrl) {
      await shell.openExternal(updateState.releaseUrl);
    }
  } catch (err) {
    updateState.status = "error";
    updateState.error = err?.message || "Download failed";
    sendStateToRenderer();
    updateTrayMenu();
  }
}

function scheduleRefreshTimer(intervalMs) {
  const clamped = Math.max(intervalMs, 2000);
  if (refreshTimer && activeRefreshIntervalMs === clamped) {
    return;
  }
  if (refreshTimer) {
    clearInterval(refreshTimer);
  }
  activeRefreshIntervalMs = clamped;
  refreshTimer = setInterval(() => {
    refreshQuota(false);
  }, clamped);
}

function updateAdaptivePolling(providerStatuses) {
  const statuses = providerStatuses || {};
  // Only the local Antigravity server needs fast recovery. External providers are cached until
  // their own backoff expires, so polling faster for them only re-ran the local discovery.
  const agyStatus = (state.enabledProviders || ["antigravity"]).includes("antigravity")
    ? statuses.antigravity?.status
    : null;
  const awaitingLogin = Boolean(state.accountSwitcherEnabled && accountRuntime.isAwaitingNewLogin);
  const needsFastRecovery =
    awaitingLogin || agyStatus === "auth_required" || agyStatus === "disconnected";
  const baseIntervalMs = sanitizeRefreshIntervalSeconds(state.refreshIntervalSeconds) * 1000;
  if (!needsFastRecovery) {
    fastRecoveryStreak = 0;
    scheduleRefreshTimer(baseIntervalMs);
    return;
  }
  const intervalMs = fastRecoveryIntervalMs(fastRecoveryStreak, baseIntervalMs, {
    holdFastest: awaitingLogin,
    signedOut: agyStatus === "auth_required",
  });
  fastRecoveryStreak += 1;
  scheduleRefreshTimer(intervalMs);
}

function toggleWindowVisibilityByHotkey() {
  if (!widgetWindow || widgetWindow.isDestroyed()) return;
  if (widgetWindow.isVisible()) {
    isWindowHiddenByHotkey = true;
    widgetWindow.hide();
  } else {
    isWindowHiddenByHotkey = false;
    widgetWindow.showInactive();
  }
  updateTrayMenu();
}

function toggleCompactByHotkey() {
  state.compact = !state.compact;
  measuredBentoHeight = null;
  saveState();
  applyWindowMode();
  sendStateToRenderer();
  if (widgetWindow && !widgetWindow.isDestroyed() && !widgetWindow.isVisible()) {
    isWindowHiddenByHotkey = false;
    widgetWindow.showInactive();
    updateTrayMenu();
  }
}

function applyGlobalHotkeys() {
  hotkeyStatuses = registerGlobalHotkeys(
    globalShortcut,
    {
      toggleVisibility: state.hotkeyToggleVisibility,
      toggleCompactLayout: state.hotkeyToggleCompact,
    },
    {
      toggleVisibility: toggleWindowVisibilityByHotkey,
      toggleCompactLayout: toggleCompactByHotkey,
    }
  );
  updateTrayMenu();
}

function setupAuthAndDaemonWatchers() {
  for (const w of fsWatchers) {
    try {
      w.close();
    } catch {
      // ignore
    }
  }
  fsWatchers.length = 0;

  const watchedEntries = getWatchedDirsForProviders(state.enabledProviders, {
    home: os.homedir(),
    env: process.env,
    platform: process.platform,
  });

  // File events never force external API calls: busy directories change on every prompt and a
  // forced fetch would skip rate-limit backoff. Login/logout changes the credential fingerprint,
  // which already bypasses the provider cache.
  const triggerDebouncedRefresh = () => {
    // Something changed on disk (e.g. Antigravity wrote a daemon file): retry quickly again.
    fastRecoveryStreak = 0;
    if (watcherDebounceTimer) {
      clearTimeout(watcherDebounceTimer);
    }
    watcherDebounceTimer = setTimeout(() => {
      watcherDebounceTimer = null;
      refreshQuota(false);
    }, 500);
  };

  for (const entry of watchedEntries) {
    try {
      if (!fs.existsSync(entry.dir)) continue;
      const watcher = fs.watch(entry.dir, { persistent: false }, () => {
        triggerDebouncedRefresh();
      });
      watcher.on("error", () => {});
      fsWatchers.push(watcher);
    } catch {
      // ignore unwatched dirs
    }
  }
}

async function refreshQuota(force = false, userInitiated = false) {
  if (userInitiated) fastRecoveryStreak = 0;
  if (isRefreshingQuota) {
    pendingQuotaRefresh = true;
    pendingQuotaForce = pendingQuotaForce || Boolean(force);
    pendingQuotaUserInitiated = pendingQuotaUserInitiated || Boolean(userInitiated);
    return;
  }
  isRefreshingQuota = true;

  try {
    let nextForce = Boolean(force);
    let nextUserInitiated = Boolean(userInitiated);
    do {
      pendingQuotaRefresh = false;
      pendingQuotaForce = false;
      pendingQuotaUserInitiated = false;

      const prevCount = state.lastQuotaData?.groups?.length || 0;
      const prevStatusKey = JSON.stringify(state.lastQuotaData?.providerStatuses || {});
      const merged = await providerManager.refresh(state.enabledProviders, {
        force: nextForce,
        userInitiated: nextUserInitiated,
        userPollMs: sanitizeRefreshIntervalSeconds(state.refreshIntervalSeconds) * 1000,
      });
      if (merged) {
        const agyStatus = merged.providerStatuses?.antigravity?.status;
        if (state.enabledProviders.includes("antigravity")) {
          if (agyStatus === "connected") {
            consecutiveAgyDisconnects = 0;
            if (
              state.accountSwitcherEnabled &&
              !accountRuntime.isSwitching &&
              !accountRuntime.isRestarting
            ) {
              const userStatus = await fetchUserStatus();
              const prevEmail =
                accountRuntime.activeUserStatus?.email ||
                accountRuntime.savedAccounts.find((p) => p.isActive)?.email ||
                "";
              const newEmail = userStatus?.email || "";
              const emailChanged =
                Boolean(newEmail) &&
                (!prevEmail || newEmail.toLowerCase() !== prevEmail.toLowerCase());
              const activeEmailInVault =
                Boolean(newEmail) &&
                accountRuntime.savedAccounts.some(
                  (p) => p.email && p.email.toLowerCase() === newEmail.toLowerCase()
                );

              if (emailChanged) {
                resetAntigravityAlertAndBurnRateState();
                accountRuntime.suggestedTarget = null;
                accountRuntime.dismissedSuggestionKey = null;
              }
              if (userStatus) {
                accountRuntime.activeUserStatus = userStatus;
              }
              const pendingSwitch =
                accountRuntime.pendingRestartAction?.type === "switch"
                  ? accountRuntime.pendingRestartAction
                  : null;
              if (
                pendingSwitch &&
                newEmail &&
                pendingSwitch.email &&
                newEmail.toLowerCase() === pendingSwitch.email.toLowerCase()
              ) {
                accountRuntime.pendingRestartAction = null;
                accountRuntime.notice = `Switched to ${pendingSwitch.label}`;
              }

              const stillPendingDifferentSwitch =
                accountRuntime.pendingRestartAction?.type === "switch" &&
                newEmail &&
                accountRuntime.pendingRestartAction.email &&
                newEmail.toLowerCase() !==
                  accountRuntime.pendingRestartAction.email.toLowerCase();

              const agyGroups = (merged.groups || []).filter(
                (g) => !g.providerId || g.providerId === "antigravity"
              );
              if (!stillPendingDifferentSwitch && accountRuntime.pendingRestartAction?.type !== "add") {
                const syncRes = accountVault.syncActiveSessionDetailed({
                  userStatus,
                  quotaGroups: agyGroups,
                  syncCredentialFromOS:
                    emailChanged ||
                    accountRuntime.isAwaitingNewLogin ||
                    accountRuntime.savedAccounts.length === 0 ||
                    !activeEmailInVault ||
                    nextForce,
                  nowMs: Date.now(),
                });
                accountRuntime.savedAccounts = syncRes.profiles;

                if (
                  accountRuntime.isAwaitingNewLogin &&
                  newEmail &&
                  (emailChanged || !activeEmailInVault)
                ) {
                  if (syncRes.savedEmailInVault) {
                    if (accountRuntime.newAccountRetryTimer) {
                      clearTimeout(accountRuntime.newAccountRetryTimer);
                      accountRuntime.newAccountRetryTimer = null;
                    }
                    accountRuntime.newAccountRetryCount = 0;
                    accountRuntime.isAwaitingNewLogin = false;
                    accountRuntime.pendingRestartAction = null;
                    accountRuntime.error = null;
                    accountRuntime.notice = `Detected & saved new account: ${newEmail}`;
                  } else {
                    accountRuntime.notice = `Signed in as ${newEmail} — waiting for OS credential...`;
                    scheduleNewAccountCredentialRetry();
                  }
                } else if (
                  !accountRuntime.isAwaitingNewLogin &&
                  !activeEmailInVault &&
                  syncRes.savedEmailInVault &&
                  newEmail
                ) {
                  accountRuntime.notice = `Detected & saved account: ${newEmail}`;
                }
              } else if (
                accountRuntime.pendingRestartAction?.type === "add" &&
                newEmail &&
                (emailChanged || !activeEmailInVault)
              ) {
                // User manually restarted and signed in with a brand-new account!
                const syncRes = accountVault.syncActiveSessionDetailed({
                  userStatus,
                  quotaGroups: agyGroups,
                  syncCredentialFromOS: true,
                  nowMs: Date.now(),
                });
                accountRuntime.savedAccounts = syncRes.profiles;
                if (syncRes.savedEmailInVault) {
                  accountRuntime.isAwaitingNewLogin = false;
                  accountRuntime.pendingRestartAction = null;
                  accountRuntime.error = null;
                  accountRuntime.notice = `Detected & saved new account: ${newEmail}`;
                }
              }
              evaluateSmartAccountSwitch(Date.now());
            }
          } else if (agyStatus === "auth_required") {
            // Immediately clear previous account's Antigravity groups on logout
            consecutiveAgyDisconnects = 0;
            if (
              state.accountSwitcherEnabled &&
              !accountRuntime.isSwitching &&
              !accountRuntime.isRestarting &&
              !accountRuntime.isAwaitingNewLogin &&
              accountRuntime.pendingRestartAction === null
            ) {
              accountVault.markActiveNeedsRelogin();
              accountRuntime.savedAccounts = loadSavedAccountsSafe();
            }
          } else if (agyStatus === "disconnected") {
            consecutiveAgyDisconnects += 1;
            // Preserve last known Antigravity groups only for 1 transient cycle (brief IDE restart)
            if (
              consecutiveAgyDisconnects <= 1 &&
              !merged.groups.some((g) => (g.providerId || "antigravity") === "antigravity") &&
              state.lastQuotaData?.groups?.some((g) => (g.providerId || "antigravity") === "antigravity")
            ) {
              const prevAgyGroups = state.lastQuotaData.groups.filter(
                (g) => (g.providerId || "antigravity") === "antigravity"
              );
              const prevAgyRings = (state.lastQuotaData.ringItems || []).filter(
                (it) => (it.providerId || "antigravity") === "antigravity"
              );
              merged.groups = [...prevAgyGroups, ...merged.groups];
              merged.ringItems = [...prevAgyRings, ...merged.ringItems];
            }
          }
        }

        state.lastQuotaData = merged;

        // Record burn-rate history & update 7-day token usage analytics
        const nowMs = Date.now();
        burnRateTracker.record(merged.groups || [], nowMs);
        latestAnalytics = {
          burnRates: burnRateTracker.computeInsights(merged.groups || [], nowMs),
          tokenUsage: transcriptAggregator.collectUsageSummary(nowMs),
        };

        // Evaluate Smart Quota Alerts for all enabled & non-hidden models
        const hiddenSetForAlerts = new Set(state.hiddenGroupIds || []);
        const alertableGroups = (merged.groups || []).filter((g) => {
          if (hiddenSetForAlerts.has(g.id)) return false;
          const pid = g.providerId || "antigravity";
          return state.enabledProviders.includes(pid);
        });
        const alertEvents = quotaAlertEvaluator.evaluate(alertableGroups, {
          enabled: state.alertsEnabled,
          lowThresholdPercent: state.lowQuotaThreshold,
          notifyOnReset: state.notifyOnReset,
        });
        if (alertEvents.length > 0 && Notification.isSupported()) {
          const iconImg = getAppIconImage();
          for (const ev of alertEvents) {
            try {
              const notif = new Notification({
                title: ev.title,
                body: ev.body,
                icon: iconImg.isEmpty() ? undefined : iconImg,
              });
              notif.show();
            } catch {
              // ignore OS notification delivery errors
            }
          }
        }

        const newStatusKey = JSON.stringify(merged.providerStatuses || {});
        if ((merged.groups?.length || 0) !== prevCount || newStatusKey !== prevStatusKey) {
          measuredBentoHeight = null;
          applyWindowMode();
        }
        // Refresh results only seed the next launch; batch them instead of a sync write per poll.
        saveStateSoon();
        updateAdaptivePolling(merged.providerStatuses);
      }
      sendStateToRenderer();
      updateTrayMenu();

      nextForce = pendingQuotaForce;
      nextUserInitiated = pendingQuotaUserInitiated;
    } while (pendingQuotaRefresh);
  } finally {
    isRefreshingQuota = false;
  }
}

function buildControlMenuTemplate() {
  const allGroups = state.lastQuotaData?.groups || [];
  const hiddenSet = new Set(state.hiddenGroupIds || []);
  const enabledSet = new Set(state.enabledProviders || ["antigravity"]);
  const items = getVisibleRingItems();
  const summaryLines =
    items.length > 0
      ? items.map((it) => ({
          label: `${it.title}: ${it.remainingPercentage}% (${it.subtitle})`,
          enabled: false,
        }))
      : [
          {
            label:
              allGroups.length > 0
                ? "All models hidden (enable in Visible Models)"
                : "Waiting for live quota...",
            enabled: false,
          },
        ];

  const providersSubmenu = [
    ...PROVIDER_ORDER.map((id) => {
      const meta = PROVIDER_META[id];
      const isEnabled = enabledSet.has(id);
      const statusObj = state.lastQuotaData?.providerStatuses?.[id];
      const statusTag =
        isEnabled && statusObj?.status === "auth_required"
          ? " (Login needed)"
          : isEnabled && statusObj?.status === "rate_limited"
          ? " (Rate limited)"
          : "";
      return {
        label: `${meta.name}${statusTag}`,
        type: "checkbox",
        checked: isEnabled,
        enabled: !(isEnabled && enabledSet.size <= 1),
        click: () => toggleProvider(id),
      };
    }),
    { type: "separator" },
    {
      label: "Configure API Keys & Tokens...",
      click: () => openCredentialsWindow(),
    },
  ];

  const multiProvider = enabledSet.size > 1;
  const visibleModelsSubmenu =
    allGroups.length > 0
      ? [
          ...allGroups.map((g) => {
            const pid = g.providerId || "antigravity";
            const prefix = multiProvider ? `[${PROVIDER_META[pid]?.shortName || pid}] ` : "";
            return {
              label: `${prefix}${g.displayName}`,
              type: "checkbox",
              checked: !hiddenSet.has(g.id),
              click: () => toggleGroupVisibility(g.id),
            };
          }),
          ...(hiddenSet.size > 0
            ? [
                { type: "separator" },
                {
                  label: "Show All Models",
                  click: () => showAllGroups(),
                },
              ]
            : []),
        ]
      : [{ label: "No models detected yet", enabled: false }];

  const resolvedPrimary = resolvePrimaryQuota(
    allGroups,
    state.primaryQuotaSelection,
    state.enabledProviders,
    state.hiddenGroupIds
  );
  const primaryOptions = listPrimaryQuotaOptions(allGroups, state.enabledProviders);
  const setSelection = (value) => {
    state.primaryQuotaSelection = value;
    saveState();
    updateTrayMenu();
    sendStateToSettings();
  };
  const primaryMetricSubmenu = [
    {
      label: "Lowest per Provider",
      type: "radio",
      checked: state.primaryQuotaSelection === LOWEST_PER_PROVIDER_SELECTION,
      click: () => setSelection(LOWEST_PER_PROVIDER_SELECTION),
    },
    {
      label: "Lowest Overall",
      type: "radio",
      checked: state.primaryQuotaSelection === AUTO_LOWEST_SELECTION,
      click: () => setSelection(AUTO_LOWEST_SELECTION),
    },
    ...(state.primaryQuotaSelection.startsWith("pinned:")
      ? []
      : [
          { type: "separator" },
          ...MENU_BAR_WINDOWS.map((win) => ({
            label: `Window: ${win === "lowest" ? "Lowest" : win === "5h" ? "5h" : "Weekly"}`,
            type: "radio",
            checked: state.menuBarWindow === win,
            click: () => {
              state.menuBarWindow = win;
              saveState();
              updateTrayMenu();
              sendStateToSettings();
            },
          })),
        ]),
    ...(primaryOptions.length > 0 ? [{ type: "separator" }] : []),
    ...primaryOptions.map((opt) => ({
      label: `Pin: ${opt.label}`,
      type: "radio",
      checked: state.primaryQuotaSelection === opt.id,
      click: () => setSelection(opt.id),
    })),
  ];

  const refreshIntervalSubmenu = REFRESH_INTERVAL_PRESETS.map((preset) => ({
    label: preset.label,
    type: "radio",
    checked: state.refreshIntervalSeconds === preset.seconds,
    click: () => {
      state.refreshIntervalSeconds = preset.seconds;
      saveState();
      updateAdaptivePolling(state.lastQuotaData?.providerStatuses);
      sendStateToRenderer();
      updateTrayMenu();
    },
  }));

  const visHotkeyMeta = getHotkeyMeta("toggleVisibility", state.hotkeyToggleVisibility);
  const compactHotkeyMeta = getHotkeyMeta("toggleCompactLayout", state.hotkeyToggleCompact);
  const hotkeysSubmenu = [
    {
      label:
        hotkeyStatuses.toggleVisibility === "conflict"
          ? `Show / Hide HUD (${visHotkeyMeta.label} — In use)`
          : `Show / Hide HUD (${visHotkeyMeta.label})`,
      submenu: HOTKEY_PRESETS.toggleVisibility.map((preset) => ({
        label: preset.label,
        type: "radio",
        checked: state.hotkeyToggleVisibility === preset.id,
        click: () => {
          state.hotkeyToggleVisibility = preset.id;
          saveState();
          applyGlobalHotkeys();
        },
      })),
    },
    {
      label:
        hotkeyStatuses.toggleCompactLayout === "conflict"
          ? `Compact Pill Layout (${compactHotkeyMeta.label} — In use)`
          : `Compact Pill Layout (${compactHotkeyMeta.label})`,
      submenu: HOTKEY_PRESETS.toggleCompactLayout.map((preset) => ({
        label: preset.label,
        type: "radio",
        checked: state.hotkeyToggleCompact === preset.id,
        click: () => {
          state.hotkeyToggleCompact = preset.id;
          saveState();
          applyGlobalHotkeys();
        },
      })),
    },
  ];

  const trayItems = currentTrayQuotas();
  const headerLabel =
    trayItems.length > 0
      ? `OrbitHUD · ${trayItems
          .map((it) => `${PROVIDER_META[it.providerId]?.shortName || it.providerId} ${
            it.isExhausted ? "used up" : `${it.percentage}%`
          }`)
          .join(" · ")}`
      : resolvedPrimary
      ? `OrbitHUD · ${resolvedPrimary.shortTitle}: ${resolvedPrimary.percentage}%`
      : "OrbitHUD — AI Usage HUD";

  const isVisibleNow =
    widgetWindow && !widgetWindow.isDestroyed() ? widgetWindow.isVisible() : !isWindowHiddenByHotkey;

  return [
    { label: headerLabel, enabled: false },
    { type: "separator" },
    ...summaryLines,
    { type: "separator" },
    {
      label: `${isVisibleNow ? "Hide HUD" : "Show HUD"}${visHotkeyMeta.accelerator ? ` (${visHotkeyMeta.label})` : ""}`,
      click: () => toggleWindowVisibilityByHotkey(),
    },
    {
      label: "Settings...",
      click: () => openSettingsWindow("general"),
    },
    { type: "separator" },
    {
      label: "Providers",
      submenu: providersSubmenu,
    },
    ...(state.accountSwitcherEnabled
      ? [
          {
            label: "Antigravity Accounts",
            submenu: [
              ...(accountRuntime.savedAccounts.length > 0
                ? accountRuntime.savedAccounts.map((acc) => ({
                    label: `${acc.label} (${acc.effectiveFiveHourPercent}% 5h)`,
                    type: "radio",
                    checked: Boolean(acc.isActive),
                    enabled: !accountRuntime.isSwitching,
                    click: async () => {
                      if (acc.isActive) return;
                      const resp = await dialog.showMessageBox({
                        type: "question",
                        buttons: ["Switch", "Cancel"],
                        defaultId: 0,
                        cancelId: 1,
                        title: "Switch Antigravity Account",
                        message: `Switch Antigravity to ${acc.label} (${acc.email})?`,
                      });
                      if (resp.response === 0) {
                        await performAccountSwitch(acc.id);
                      }
                    },
                  }))
                : [{ label: "No saved accounts yet", enabled: false }]),
              { type: "separator" },
              {
                label: "Manage Accounts...",
                click: () => openSettingsWindow("accounts"),
              },
            ],
          },
        ]
      : []),
    {
      label: "Visible Models",
      submenu: visibleModelsSubmenu,
    },
    {
      label: "Tray Metric",
      submenu: primaryMetricSubmenu,
    },
    {
      label: "Refresh Interval",
      submenu: refreshIntervalSubmenu,
    },
    {
      label: "Global Shortcuts",
      submenu: hotkeysSubmenu,
    },
    { type: "separator" },
    {
      label: "Floating Mode (Always on Top)",
      type: "radio",
      checked: state.mode === "floating",
      click: () => {
        state.mode = "floating";
        saveState();
        applyWindowMode();
        sendStateToRenderer();
      },
    },
    {
      label: "Desktop Widget Mode (Pinned to Wallpaper)",
      type: "radio",
      checked: state.mode === "desktop",
      click: () => {
        state.mode = "desktop";
        saveState();
        applyWindowMode();
        sendStateToRenderer();
      },
    },
    { type: "separator" },
    {
      label: "Compact Coding Pill Layout",
      type: "checkbox",
      checked: state.compact,
      click: () => {
        state.compact = !state.compact;
        measuredBentoHeight = null;
        saveState();
        applyWindowMode();
        sendStateToRenderer();
      },
    },
    {
      label: "Arrange Items...",
      enabled: !isArrangingLayout,
      click: () => setArrangingLayout(true),
    },
    {
      label: "Widget Width",
      submenu: Object.keys(HUD_WIDTHS).map((id) => ({
        label: id[0].toUpperCase() + id.slice(1),
        type: "radio",
        checked: state.hudWidthPreset === id,
        click: () => {
          state.hudWidthPreset = id;
          measuredBentoHeight = null;
          saveState();
          applyWindowMode();
          sendStateToRenderer();
        },
      })),
    },
    {
      label: "Density",
      submenu: ["comfortable", "compact"].map((id) => ({
        label: id === "compact" ? "Compact" : "Comfortable",
        type: "radio",
        checked: state.hudDensity === id,
        click: () => {
          state.hudDensity = id;
          measuredBentoHeight = null;
          saveState();
          applyWindowMode();
          sendStateToRenderer();
        },
      })),
    },
    {
      label: "Burn Rate & 7-Day Analytics Drawer",
      type: "checkbox",
      checked: Boolean(state.analyticsDrawerOpen),
      click: () => {
        state.analyticsDrawerOpen = !state.analyticsDrawerOpen;
        if (state.analyticsDrawerOpen && state.compact) {
          state.compact = false;
        }
        measuredBentoHeight = null;
        saveState();
        applyWindowMode();
        sendStateToRenderer();
      },
    },
    {
      label: "Lock Widget Position",
      type: "checkbox",
      checked: state.locked,
      click: () => {
        state.locked = !state.locked;
        saveState();
        applyWindowMode();
        sendStateToRenderer();
      },
    },
    {
      label: "Launch at Login",
      type: "checkbox",
      checked: getLaunchAtLogin(),
      click: () => {
        setLaunchAtLogin(!getLaunchAtLogin());
      },
    },
    {
      label: "Smart Quota Alerts",
      submenu: [
        {
          label: "Enable Quota Alerts",
          type: "checkbox",
          checked: Boolean(state.alertsEnabled),
          click: () => {
            state.alertsEnabled = !state.alertsEnabled;
            if (!state.alertsEnabled) {
              quotaAlertEvaluator.reset();
            }
            saveState();
            updateTrayMenu();
          },
        },
        { type: "separator" },
        {
          label: "Low Quota Threshold",
          submenu: THRESHOLD_PRESETS.map((pct) => ({
            label: `${pct}%`,
            type: "radio",
            checked: state.lowQuotaThreshold === pct,
            click: () => {
              state.lowQuotaThreshold = pct;
              saveState();
              updateTrayMenu();
            },
          })),
        },
        {
          label: "Notify on Quota Reset (100%)",
          type: "checkbox",
          checked: state.notifyOnReset !== false,
          click: () => {
            state.notifyOnReset = !state.notifyOnReset;
            saveState();
            updateTrayMenu();
          },
        },
      ],
    },
    {
      label: "Theme",
      submenu: THEME_OPTIONS.map((t) => ({
        label: t.label,
        type: "radio",
        checked: state.theme === t.id,
        click: () => {
          state.theme = t.id;
          saveState();
          sendStateToRenderer();
          updateTrayMenu();
        },
      })),
    },
    {
      label: "Window Opacity",
      submenu: [1.0, 0.95, 0.85, 0.75, 0.65].map((op) => ({
        label: `${Math.round(op * 100)}%`,
        type: "radio",
        checked: Math.abs(state.opacity - op) < 0.03,
        click: () => {
          state.opacity = op;
          saveState();
          applyWindowMode();
          sendStateToRenderer();
        },
      })),
    },
    {
      label: "Refresh Usage Now",
      click: () => refreshQuota(true, true),
    },
    ...(updateState.status === "available"
      ? [
          {
            label: `Install Update (v${updateState.latestVersion})`,
            click: () => startAutoUpdateDownload(),
          },
        ]
      : [
          {
            label:
              updateState.status === "downloading"
                ? `Downloading Update (${updateState.progress}%)...`
                : updateState.status === "checking"
                ? "Checking for Updates..."
                : `Check for Updates (v${app.getVersion()})`,
            enabled:
              updateState.status !== "downloading" &&
              updateState.status !== "installing",
            click: () => runUpdateCheck(true),
          },
        ]),
    { type: "separator" },
    {
      label: "Quit OrbitHUD",
      click: () => app.quit(),
    },
  ];
}

// Windows/Linux trays cannot show text next to the icon, so in "per provider" mode each
// provider gets its own tray icon with the number drawn on it. macOS keeps one icon and
// shows the numbers as the tray title. ORBITHUD_TRAY_STYLE=badges forces the badge path
// (useful for checking it on a Mac).
function usesBadgeTrays() {
  if (process.env.ORBITHUD_TRAY_STYLE === "badges") return true;
  if (process.env.ORBITHUD_TRAY_STYLE === "title") return false;
  return process.platform !== "darwin";
}

function showWidgetForProvider(providerId) {
  if (!widgetWindow || widgetWindow.isDestroyed()) return;
  if (providerId && state.enabledProviders.includes(providerId) && !isArrangingLayout) {
    setProviderFilter(providerId);
  }
  widgetWindow.show();
  widgetWindow.focus();
}

function makeBadgeImage(item) {
  const accent = PROVIDER_META[item.providerId]?.accentColor || "#3DDB94";
  const text = badgeText(item);
  const image = nativeImage.createEmpty();
  for (const scale of [1, 2]) {
    const bmp = renderBadgeBitmap({ text, accentHex: accent, exhausted: item.isExhausted, size: 16 * scale });
    image.addRepresentation({ scaleFactor: scale, width: bmp.width, height: bmp.height, buffer: bmp.buffer });
  }
  return image;
}

function createTrayIcon() {
  try {
    const img = getAppIconImage();
    if (img.isEmpty()) return;
    tray = new Tray(img.resize({ width: 16, height: 16 }));
    tray.setToolTip("OrbitHUD — AI Usage & Quota HUD");
    tray.on("click", () => showWidgetForProvider(null));
    updateTrayMenu();
  } catch {
    // ignore tray failure on headless environments
  }
}

function destroyProviderTrays(keep = new Set()) {
  for (const [pid, t] of providerTrays) {
    if (keep.has(pid)) continue;
    try {
      if (!t.isDestroyed()) t.destroy();
    } catch {
      // ignore
    }
    providerTrays.delete(pid);
  }
}

function updateTrayMenu() {
  const items = currentTrayQuotas();
  const menu = Menu.buildFromTemplate(buildControlMenuTemplate());
  const nameOf = (pid) => PROVIDER_META[pid]?.name || pid;
  const badgeMode = usesBadgeTrays() && items.length > 0;

  if (badgeMode) {
    // One badge per item, created/updated/removed in place so icons do not flicker.
    const keep = new Set(items.map((it) => it.providerId));
    destroyProviderTrays(keep);
    if (tray && !tray.isDestroyed()) {
      tray.destroy();
      tray = null;
    }
    for (const item of items) {
      let t = providerTrays.get(item.providerId);
      if (!t || t.isDestroyed()) {
        try {
          t = new Tray(makeBadgeImage(item));
        } catch {
          continue;
        }
        const pid = item.providerId;
        t.on("click", () => showWidgetForProvider(pid));
        providerTrays.set(pid, t);
      } else {
        t.setImage(makeBadgeImage(item));
      }
      t.setToolTip(`OrbitHUD — ${trayTooltip(item, nameOf(item.providerId))}`);
      t.setContextMenu(menu);
    }
    return;
  }

  // Single icon: the logo (Windows/Linux with no data) or the macOS title strip.
  destroyProviderTrays();
  if (!tray || tray.isDestroyed()) {
    try {
      const img = getAppIconImage();
      if (img.isEmpty()) return;
      tray = new Tray(img.resize({ width: 16, height: 16 }));
      tray.on("click", () => showWidgetForProvider(null));
    } catch {
      return;
    }
  }
  if (items.length > 0) {
    tray.setToolTip(
      ["OrbitHUD", ...items.map((it) => trayTooltip(it, nameOf(it.providerId)))].join("\n")
    );
  } else {
    tray.setToolTip("OrbitHUD — AI Usage & Quota HUD");
  }
  if (process.platform === "darwin" && typeof tray.setTitle === "function") {
    tray.setTitle(trayTitleStrip(items, (pid) => PROVIDER_META[pid]?.shortName || pid));
  }
  tray.setContextMenu(menu);
}

// IPC handlers for renderer controls, context menu, and Quit
ipcMain.handle("widget:toggle-mode", () => {
  state.mode = state.mode === "floating" ? "desktop" : "floating";
  saveState();
  applyWindowMode();
  sendStateToRenderer();
  return state;
});

ipcMain.handle("widget:toggle-compact", () => {
  state.compact = !state.compact;
  measuredBentoHeight = null;
  saveState();
  applyWindowMode();
  sendStateToRenderer();
  return state;
});

ipcMain.handle("widget:toggle-analytics", () => {
  state.analyticsDrawerOpen = !state.analyticsDrawerOpen;
  measuredBentoHeight = null;
  saveState();
  applyWindowMode();
  sendStateToRenderer();
  return state;
});

ipcMain.handle("widget:toggle-group-visibility", (_event, groupId) => {
  toggleGroupVisibility(groupId);
  return state;
});

ipcMain.handle("widget:show-all-groups", () => {
  showAllGroups();
  return state;
});

/** The card never grows past 75% of the work area (capped at 760); the list scrolls instead. */
function maxCardHeight() {
  try {
    const display =
      widgetWindow && !widgetWindow.isDestroyed()
        ? screen.getDisplayMatching(widgetWindow.getBounds())
        : screen.getPrimaryDisplay();
    return Math.max(240, Math.min(760, Math.floor(display.workAreaSize.height * 0.75)));
  } catch {
    return 680;
  }
}

ipcMain.on("widget:sync-height", (_event, cardHeight) => {
  if (state.compact) return;
  if (typeof cardHeight !== "number" || !Number.isFinite(cardHeight)) return;
  const clamped = Math.min(Math.max(Math.ceil(cardHeight), 84), maxCardHeight());
  if (measuredBentoHeight === null || Math.abs(measuredBentoHeight - clamped) > 2) {
    measuredBentoHeight = clamped;
    applyWindowMode();
  }
});

ipcMain.handle("widget:toggle-provider", (_event, providerId) => {
  toggleProvider(providerId);
  return state;
});

ipcMain.handle("widget:set-provider-filter", (_event, filterId) => {
  setProviderFilter(filterId);
  return state;
});

ipcMain.handle("widget:refresh", async () => {
  await refreshQuota(true, true);
  return state;
});

ipcMain.on("widget:show-menu", (_event, context) => {
  if (!widgetWindow || widgetWindow.isDestroyed()) return;
  const groupId = typeof context?.groupId === "string" ? context.groupId : null;
  const group = groupId ? (state.lastQuotaData?.groups || []).find((g) => g.id === groupId) : null;
  const rowItems = group
    ? [
        { label: group.displayName, enabled: false },
        ...(group.buckets || []).map((b) => {
          const id = `pinned:${group.id}::${b.id}`;
          return {
            label: `Pin ${b.windowLabel || b.window || b.displayName} to Tray`,
            type: "radio",
            checked: state.primaryQuotaSelection === id,
            click: () => {
              state.primaryQuotaSelection = id;
              saveState();
              updateTrayMenu();
              sendStateToSettings();
            },
          };
        }),
        {
          label: "Tray: Lowest per Provider",
          type: "radio",
          checked: state.primaryQuotaSelection === LOWEST_PER_PROVIDER_SELECTION,
          click: () => {
            state.primaryQuotaSelection = LOWEST_PER_PROVIDER_SELECTION;
            saveState();
            updateTrayMenu();
            sendStateToSettings();
          },
        },
        { type: "separator" },
        {
          label: `Show Only ${PROVIDER_META[group.providerId || "antigravity"]?.name || "Provider"}`,
          click: () => setProviderFilter(group.providerId || "antigravity"),
        },
        { label: "Hide This Model", click: () => toggleGroupVisibility(group.id) },
        { label: "Arrange Items...", click: () => setArrangingLayout(true) },
        { type: "separator" },
      ]
    : [];
  const menu = Menu.buildFromTemplate([...rowItems, ...buildControlMenuTemplate()]);
  menu.popup({ window: widgetWindow });
});

ipcMain.handle("widget:set-arranging", (_event, on) => {
  setArrangingLayout(Boolean(on));
  return isArrangingLayout;
});

ipcMain.handle("widget:apply-section-order", (_event, order) => {
  applySectionOrder(order);
  return state.sectionOrder;
});

ipcMain.handle("widget:apply-group-order", (_event, order) => {
  applyGroupOrder(order);
  return state.groupOrder;
});

ipcMain.on("widget:open-settings", (_event, tab) => {
  openSettingsWindow(typeof tab === "string" ? tab : "general");
});

function openSettingsWindow(initialTab = "general") {
  settingsRequestedTab = initialTab || "general";
  if (settingsWindow && !settingsWindow.isDestroyed()) {
    settingsWindow.show();
    settingsWindow.focus();
    sendStateToSettings(settingsRequestedTab);
    return;
  }
  settingsWindow = new BrowserWindow({
    width: 780,
    height: 580,
    minWidth: 720,
    minHeight: 500,
    resizable: true,
    minimizable: false,
    maximizable: false,
    title: "OrbitHUD Settings",
    backgroundColor:
      resolveTheme(state.theme, nativeTheme.shouldUseDarkColors) === "frost" ? "#f2f4f8" : "#16181d",
    icon: getAppIconImage(),
    webPreferences: {
      preload: path.join(__dirname, "settingsPreload.js"),
      contextIsolation: true,
      nodeIntegration: false,
    },
  });
  settingsWindow.setMenuBarVisibility(false);
  settingsWindow.loadFile(path.join(__dirname, "settings.html"));
  settingsWindow.on("closed", () => {
    settingsWindow = null;
  });
}

ipcMain.handle("settings:get-snapshot", () => {
  return buildSettingsSnapshot(settingsRequestedTab);
});

ipcMain.handle("settings:update", (_event, payload) => {
  const key = payload?.key;
  const value = payload?.value;
  const persist = payload?.persist !== false;

  switch (key) {
    case "mode":
      if (value === "floating" || value === "desktop") {
        state.mode = value;
      }
      break;
    case "compact":
      state.compact = Boolean(value);
      measuredBentoHeight = null;
      break;
    case "locked":
      state.locked = Boolean(value);
      break;
    case "opacity":
      if (typeof value === "number" && Number.isFinite(value)) {
        state.opacity = Math.min(Math.max(value, 0.45), 1.0);
        if (widgetWindow && !widgetWindow.isDestroyed()) {
          widgetWindow.setOpacity(state.opacity);
        }
        if (!persist) return true;
      }
      break;
    case "refreshIntervalSeconds":
      state.refreshIntervalSeconds = sanitizeRefreshIntervalSeconds(value);
      updateAdaptivePolling(state.lastQuotaData?.providerStatuses);
      break;
    case "primaryQuotaSelection":
      state.primaryQuotaSelection = sanitizePrimaryQuotaSelection(value);
      break;
    case "menuBarWindow":
      state.menuBarWindow = sanitizeMenuBarWindow(value);
      break;
    case "hudWidthPreset":
      state.hudWidthPreset = sanitizeWidthPreset(value);
      measuredBentoHeight = null;
      break;
    case "hudDensity":
      state.hudDensity = sanitizeDensity(value);
      measuredBentoHeight = null;
      break;
    case "showHeroSummary":
      state.showHeroSummary = Boolean(value);
      measuredBentoHeight = null;
      break;
    case "providerOrder":
      if (Array.isArray(value)) {
        // Providers moved in Settings: keep the Accounts section where it was.
        const providers = value.filter((id) => PROVIDER_ORDER.includes(id));
        state.sectionOrder = normalizeSectionOrder(
          reorderVisible(state.sectionOrder, providers)
        );
      }
      break;
    case "hotkeyToggleVisibility":
      state.hotkeyToggleVisibility = sanitizeHotkeyPreset("toggleVisibility", value);
      applyGlobalHotkeys();
      break;
    case "hotkeyToggleCompact":
      state.hotkeyToggleCompact = sanitizeHotkeyPreset("toggleCompactLayout", value);
      applyGlobalHotkeys();
      break;
    case "theme":
      state.theme = sanitizeTheme(value);
      break;
    case "alertsEnabled":
      state.alertsEnabled = Boolean(value);
      if (!state.alertsEnabled) quotaAlertEvaluator.reset();
      break;
    case "lowQuotaThreshold":
      if (THRESHOLD_PRESETS.includes(Number(value))) {
        state.lowQuotaThreshold = Number(value);
      }
      break;
    case "notifyOnReset":
      state.notifyOnReset = Boolean(value);
      break;
    case "accountSwitcherEnabled":
      state.accountSwitcherEnabled = Boolean(value);
      if (state.accountSwitcherEnabled) {
        accountRuntime.savedAccounts = loadSavedAccountsSafe();
        fetchUserStatus()
          .then((userStatus) => {
            const agyGroups = (state.lastQuotaData?.groups || []).filter(
              (g) => !g.providerId || g.providerId === "antigravity"
            );
            accountVault.snapshotCurrentAccount({ userStatus, quotaGroups: agyGroups });
            accountRuntime.savedAccounts = loadSavedAccountsSafe();
            sendStateToRenderer();
            updateTrayMenu();
          })
          .catch((err) => {
            accountRuntime.error = err?.message || "Could not snapshot active account.";
            sendStateToRenderer();
          });
      } else {
        accountRuntime.suggestedTarget = null;
        accountRuntime.isAwaitingNewLogin = false;
        accountRuntime.notice = null;
        accountRuntime.error = null;
      }
      updateTrayMenu();
      break;
    case "accountSwitchMode":
      if (["off", "suggest", "auto"].includes(value)) {
        state.accountSwitchMode = value;
        if (value === "off") accountRuntime.suggestedTarget = null;
      }
      break;
    case "accountSwitchThresholdPercent":
      if ([5, 10, 15].includes(Number(value))) {
        state.accountSwitchThresholdPercent = Number(value);
      }
      break;
    case "launchAtLogin":
      setLaunchAtLogin(Boolean(value));
      sendStateToSettings();
      return true;
    default:
      return false;
  }

  saveState();
  applyWindowMode();
  sendStateToRenderer();
  return true;
});

ipcMain.on("settings:close", () => {
  if (settingsWindow && !settingsWindow.isDestroyed()) {
    settingsWindow.close();
  }
});

ipcMain.on("widget:quit", () => {
  app.quit();
});

ipcMain.handle("widget:check-update", async () => {
  return runUpdateCheck(true);
});

ipcMain.on("widget:start-update", () => {
  startAutoUpdateDownload();
});

function openCredentialsWindow() {
  openSettingsWindow("providers");
}

ipcMain.handle("credentials:get-status", () => {
  return listConfiguredSecretStatus([
    "openrouter",
    "cursor",
    "github-copilot",
    "gemini",
  ]);
});

ipcMain.handle("credentials:save-key", (_event, payload) => {
  const providerId = payload?.providerId;
  const key = payload?.key || "";
  if (!providerId || !PROVIDER_ORDER.includes(providerId)) return false;
  saveProviderSecret(providerId, key);
  providerManager.cache.delete(providerId);
  if (key.trim() && !state.enabledProviders.includes(providerId)) {
    state.enabledProviders = PROVIDER_ORDER.filter(
      (id) => state.enabledProviders.includes(id) || id === providerId
    );
    saveState();
    setupAuthAndDaemonWatchers();
    applyWindowMode();
    sendStateToRenderer();
  }
  refreshQuota(true);
  return true;
});

ipcMain.on("credentials:close", () => {
  if (credentialsWindow && !credentialsWindow.isDestroyed()) {
    credentialsWindow.close();
  }
});

ipcMain.on("widget:dismiss-update", () => {
  updateState.dismissed = true;
  measuredBentoHeight = null;
  applyWindowMode();
  sendStateToRenderer();
});

ipcMain.handle("accounts:snapshot", async (_event, label) => {
  accountRuntime.error = null;
  accountRuntime.notice = null;
  try {
    const userStatus = await fetchUserStatus();
    const agyGroups = (state.lastQuotaData?.groups || []).filter(
      (g) => !g.providerId || g.providerId === "antigravity"
    );
    const profile = accountVault.snapshotCurrentAccount({
      label,
      userStatus,
      quotaGroups: agyGroups,
    });
    accountRuntime.savedAccounts = loadSavedAccountsSafe();
    accountRuntime.notice = `Saved snapshot for ${profile.label}`;
    sendStateToRenderer();
    updateTrayMenu();
    return { ok: true, profile };
  } catch (err) {
    accountRuntime.error = err?.message || "Snapshot failed.";
    sendStateToRenderer();
    return { ok: false, error: accountRuntime.error };
  }
});

ipcMain.handle("accounts:switch", async (_event, id) => {
  return performAccountSwitch(id);
});

ipcMain.handle("accounts:add", async () => {
  if (accountRuntime.isSwitching || accountRuntime.isRestarting) {
    return { ok: false, error: "Switch or restart in progress" };
  }
  accountRuntime.error = null;
  accountRuntime.notice = null;
  try {
    const userStatus = await fetchUserStatus();
    const agyGroups = (state.lastQuotaData?.groups || []).filter(
      (g) => !g.providerId || g.providerId === "antigravity"
    );
    accountVault.snapshotCurrentAccount({ userStatus, quotaGroups: agyGroups });
  } catch (err) {
    // Allow continuing if current account is already disconnected/signed-out and vault already has accounts
    if (accountVault.listProfiles().length === 0) {
      accountRuntime.error = `Could not back up current account before adding new account: ${err?.message || err}`;
      sendStateToRenderer();
      return { ok: false, error: accountRuntime.error };
    }
  }

  // IMPORTANT: Clear ONLY local OS keyring & app_storage username — NEVER call requestAuthLogout(),
  // because server-side AuthLogout revokes Google's OAuth refresh token for the backed-up account!
  try {
    accountVault.clearActiveLocalSession();
  } catch (err) {
    accountRuntime.error = `Could not clear local session: ${err?.message || err}`;
    sendStateToRenderer();
    return { ok: false, error: accountRuntime.error };
  }

  accountRuntime.savedAccounts = loadSavedAccountsSafe();
  if (accountRuntime.newAccountRetryTimer) {
    clearTimeout(accountRuntime.newAccountRetryTimer);
    accountRuntime.newAccountRetryTimer = null;
  }
  accountRuntime.newAccountRetryCount = 0;
  accountRuntime.isAwaitingNewLogin = true;
  accountRuntime.pendingRestartAction = { type: "add" };
  accountRuntime.notice =
    "Current account safely backed up (token preserved). Click 'Restart Antigravity' to open a fresh sign-in screen for your next Google account.";
  sendStateToRenderer();
  updateTrayMenu();
  return { ok: true, requiresRestart: true };
});

ipcMain.handle("accounts:cancel-add", () => {
  if (accountRuntime.newAccountRetryTimer) {
    clearTimeout(accountRuntime.newAccountRetryTimer);
    accountRuntime.newAccountRetryTimer = null;
  }
  accountRuntime.newAccountRetryCount = 0;
  accountRuntime.isAwaitingNewLogin = false;
  if (accountRuntime.pendingRestartAction?.type === "add") {
    accountRuntime.pendingRestartAction = null;
  }
  accountRuntime.notice = null;
  sendStateToRenderer();
  return { ok: true };
});

ipcMain.handle("accounts:restart-antigravity", async () => {
  return restartAntigravityToApplyPendingAction();
});

ipcMain.handle("accounts:rename", (_event, payload) => {
  const updated = accountVault.renameProfile(payload?.id, payload?.label);
  accountRuntime.savedAccounts = loadSavedAccountsSafe();
  sendStateToRenderer();
  updateTrayMenu();
  return { ok: Boolean(updated), profile: updated };
});

ipcMain.handle("accounts:update-appearance", (_event, payload) => {
  const updated = accountVault.updateProfileAppearance(payload?.id, {
    label: payload?.label,
    iconName: payload?.iconName,
    iconColor: payload?.iconColor,
  });
  accountRuntime.savedAccounts = loadSavedAccountsSafe();
  sendStateToRenderer();
  updateTrayMenu();
  return { ok: Boolean(updated), profile: updated };
});

ipcMain.handle("accounts:delete", (_event, id) => {
  accountRuntime.error = null;
  try {
    accountVault.removeProfile(id);
    accountRuntime.savedAccounts = loadSavedAccountsSafe();
    if (accountRuntime.suggestedTarget?.id === id) {
      accountRuntime.suggestedTarget = null;
    }
    sendStateToRenderer();
    updateTrayMenu();
    return { ok: true };
  } catch (err) {
    accountRuntime.error = err?.message || "Could not delete account.";
    sendStateToRenderer();
    return { ok: false, error: accountRuntime.error };
  }
});

ipcMain.handle("accounts:dismiss-suggestion", () => {
  const active = accountRuntime.savedAccounts.find((p) => p.isActive);
  if (accountRuntime.suggestedTarget) {
    accountRuntime.dismissedSuggestionKey = `${active?.id || "none"}->${accountRuntime.suggestedTarget.id}`;
  }
  accountRuntime.suggestedTarget = null;
  sendStateToRenderer();
  return { ok: true };
});

ipcMain.handle("accounts:clear-banner", () => {
  accountRuntime.notice = null;
  accountRuntime.error = null;
  sendStateToRenderer();
  return { ok: true };
});

app.whenReady().then(() => {
  if (process.platform === "win32") {
    app.setAppUserModelId("com.orbithud.antigravity");
  }
  if (process.platform === "darwin" && app.dock) {
    app.dock.hide();
  }
  if (state.accountSwitcherEnabled) {
    accountRuntime.savedAccounts = loadSavedAccountsSafe();
  }
  createTrayIcon();
  createWidgetWindow();
  screen.on("display-removed", ensureWidgetOnScreen);
  screen.on("display-metrics-changed", ensureWidgetOnScreen);
  nativeTheme.on("updated", () => {
    if (state.theme === "auto") {
      sendStateToRenderer();
    }
  });
  setupAuthAndDaemonWatchers();
  applyGlobalHotkeys();
  scheduleRefreshTimer(sanitizeRefreshIntervalSeconds(state.refreshIntervalSeconds) * 1000);
  setTimeout(() => runUpdateCheck(false), 5000);
  updateCheckTimer = setInterval(
    () => runUpdateCheck(false),
    4 * 60 * 60 * 1000
  );
});

app.on("will-quit", () => {
  try {
    globalShortcut.unregisterAll();
  } catch {
    // ignore
  }
});

app.on("before-quit", () => {
  if (saveStateTimer) saveState();
  if (refreshTimer) {
    clearInterval(refreshTimer);
    refreshTimer = null;
  }
  if (updateCheckTimer) {
    clearInterval(updateCheckTimer);
    updateCheckTimer = null;
  }
  if (watcherDebounceTimer) {
    clearTimeout(watcherDebounceTimer);
    watcherDebounceTimer = null;
  }
  for (const w of fsWatchers) {
    try {
      w.close();
    } catch {
      // ignore
    }
  }
  fsWatchers.length = 0;
  destroyProviderTrays();
  if (tray && !tray.isDestroyed()) {
    try {
      tray.destroy();
    } catch {
      // ignore
    }
    tray = null;
  }
});

app.on("window-all-closed", (e) => {
  e.preventDefault();
});
