import Foundation
import Combine
import ServiceManagement

public enum SettingsTab: String, CaseIterable, Identifiable {
    case general = "general"
    case providers = "providers"
    case accounts = "accounts"
    case appearance = "appearance"
    case alerts = "alerts"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .general: return "General"
        case .providers: return "Providers"
        case .accounts: return "Accounts"
        case .appearance: return "Appearance"
        case .alerts: return "Alerts & Shortcuts"
        }
    }

    public var iconName: String {
        switch self {
        case .general: return "slider.horizontal.3"
        case .providers: return "square.grid.2x2"
        case .accounts: return "person.2.circle"
        case .appearance: return "paintbrush"
        case .alerts: return "bell.badge"
        }
    }
}

@MainActor
public final class UsageViewModel: ObservableObject {
    @Published public var snapshot: AntigravityUsageSnapshot
    @Published public var displayMode: WidgetDisplayMode {
        didSet {
            UserDefaults.standard.set(displayMode.rawValue, forKey: "displayMode_v3")
            if displayMode != .menuBarOnly {
                lastVisibleDisplayMode = displayMode
                if isHudHiddenByHotkey {
                    isHudHiddenByHotkey = false
                }
            }
            onWindowConfigChanged?()
        }
    }
    @Published public var isHudHiddenByHotkey: Bool = false {
        didSet {
            if oldValue != isHudHiddenByHotkey {
                onWindowConfigChanged?()
            }
        }
    }
    /// False = Wide 1x4 iOS widget, True = Square 2x2 iOS widget
    @Published public var isCompactMode: Bool {
        didSet {
            UserDefaults.standard.set(isCompactMode, forKey: "isCompactMode_v3")
            onWindowConfigChanged?()
        }
    }
    @Published public var isDesktopPositionLocked: Bool {
        didSet {
            UserDefaults.standard.set(isDesktopPositionLocked, forKey: "isDesktopPositionLocked_v3")
            onWindowConfigChanged?()
        }
    }
    @Published public var windowOpacity: Double {
        didSet {
            onOpacityChanged?(windowOpacity)
        }
    }
    @Published public var refreshIntervalSeconds: Int {
        didSet {
            // Assigning inside didSet does not re-trigger the observer, so continue with the clean value.
            let clean = RefreshIntervalPreset.sanitized(refreshIntervalSeconds)
            if clean != refreshIntervalSeconds {
                refreshIntervalSeconds = clean
            }
            UserDefaults.standard.set(clean, forKey: "refreshIntervalSeconds")
            updateAdaptivePollingInterval()
        }
    }
    @Published public var primaryQuotaSelection: PrimaryQuotaSelection {
        didSet {
            UserDefaults.standard.set(primaryQuotaSelection.storageValue, forKey: "primaryQuotaSelection_v2")
        }
    }
    @Published public var toggleVisibilityHotkey: GlobalHotkeyPreset {
        didSet {
            UserDefaults.standard.set(toggleVisibilityHotkey.rawValue, forKey: GlobalHotkeyAction.toggleVisibility.userDefaultsKey)
            onHotkeysConfigChanged?()
        }
    }
    @Published public var toggleCompactHotkey: GlobalHotkeyPreset {
        didSet {
            UserDefaults.standard.set(toggleCompactHotkey.rawValue, forKey: GlobalHotkeyAction.toggleCompactLayout.userDefaultsKey)
            onHotkeysConfigChanged?()
        }
    }
    @Published public var hotkeyStatuses: [GlobalHotkeyAction: GlobalHotkeyStatus] = [:]
    @Published public var isAnalyticsDrawerOpen: Bool {
        didSet {
            UserDefaults.standard.set(isAnalyticsDrawerOpen, forKey: "isAnalyticsDrawerOpen_v1")
            onWindowConfigChanged?()
        }
    }
    @Published public var selectedTheme: HUDTheme {
        didSet {
            UserDefaults.standard.set(selectedTheme.rawValue, forKey: "hudTheme_v1")
            onWindowConfigChanged?()
            onThemeChanged?()
        }
    }
    @Published public var isSystemDarkAppearance: Bool = true {
        didSet {
            if oldValue != isSystemDarkAppearance && selectedTheme == .auto {
                onWindowConfigChanged?()
                onThemeChanged?()
            }
        }
    }
    @Published public var burnRateInsights: [BucketBurnRateInsight] = []
    @Published public var widthPreset: HUDWidthPreset {
        didSet {
            UserDefaults.standard.set(widthPreset.rawValue, forKey: "hudWidthPreset_v1")
            onWindowConfigChanged?()
        }
    }
    @Published public var density: HUDDensity {
        didSet {
            UserDefaults.standard.set(density.rawValue, forKey: "hudDensity_v1")
            onWindowConfigChanged?()
        }
    }
    /// Which window the automatic menu bar modes read: lowest of all, 5h only or weekly only.
    @Published public var menuBarWindow: MenuBarWindowPreference {
        didSet {
            UserDefaults.standard.set(menuBarWindow.rawValue, forKey: "menuBarWindow_v1")
        }
    }

    @Published public var showHeroSummary: Bool {
        didSet {
            UserDefaults.standard.set(showHeroSummary, forKey: "hudShowHero_v1")
            onWindowConfigChanged?()
        }
    }
    /// Order of top-level sections in the HUD / popover: `accountsSectionId` plus provider raw values.
    @Published public var sectionOrder: [String] {
        didSet {
            UserDefaults.standard.set(sectionOrder, forKey: "sectionOrder_v1")
            onWindowConfigChanged?()
        }
    }
    /// User order of quota groups (by group id). Groups not listed keep their data order, after listed ones.
    @Published public var groupOrder: [String] {
        didSet {
            UserDefaults.standard.set(groupOrder, forKey: "groupOrder_v1")
            onWindowConfigChanged?()
        }
    }
    /// Drag-to-reorder edit mode for the HUD and popover (not persisted).
    @Published public var isArrangingLayout: Bool = false {
        didSet {
            guard oldValue != isArrangingLayout else { return }
            if isArrangingLayout {
                // Arrange the full list: no provider filter, no collapsed pill.
                if activeProviderFilter != "all" { activeProviderFilter = "all" }
                if isCompactMode { isCompactMode = false }
            }
            onWindowConfigChanged?()
        }
    }

    public var resolvedTheme: ResolvedHUDTheme {
        selectedTheme.resolved(isSystemDark: isSystemDarkAppearance)
    }
    @Published public var hiddenGroupIds: Set<String> {
        didSet {
            UserDefaults.standard.set(Array(hiddenGroupIds), forKey: "hiddenGroupIds_v1")
            onWindowConfigChanged?()
        }
    }
    @Published public var enabledProviders: Set<QuotaProviderID> {
        didSet {
            UserDefaults.standard.set(enabledProviders.map(\.rawValue), forKey: "enabledProviders_v1")
            if didFinishInit {
                setupAuthAndDaemonWatchers()
            }
            onWindowConfigChanged?()
        }
    }
    @Published public var activeProviderFilter: String {
        didSet {
            UserDefaults.standard.set(activeProviderFilter, forKey: "activeProviderFilter_v1")
            onWindowConfigChanged?()
        }
    }
    @Published public var providerStatuses: [QuotaProviderID: ProviderStatusInfo] = [:]
    @Published public private(set) var isManualRefreshing: Bool = false
    @Published public private(set) var configuredManualKeyProviders: Set<QuotaProviderID> = []
    @Published public private(set) var launchAtLogin: Bool = false
    @Published public var quotaAlertsEnabled: Bool {
        didSet {
            UserDefaults.standard.set(quotaAlertsEnabled, forKey: "quotaAlertsEnabled_v1")
            if quotaAlertsEnabled {
                onQuotaAlertsEnabled?()
            } else {
                alertEvaluator.reset()
            }
        }
    }
    @Published public var lowQuotaAlertThreshold: Int {
        didSet {
            UserDefaults.standard.set(lowQuotaAlertThreshold, forKey: "lowQuotaAlertThreshold_v1")
        }
    }
    @Published public var notifyOnQuotaReset: Bool {
        didSet {
            UserDefaults.standard.set(notifyOnQuotaReset, forKey: "notifyOnQuotaReset_v1")
        }
    }
    @Published public var updateState: UpdateState = .idle {
        didSet {
            if oldValue.isBannerRelevant != updateState.isBannerRelevant {
                onWindowConfigChanged?()
            }
        }
    }
    @Published public var isUpdateBannerDismissed: Bool = false {
        didSet {
            if oldValue != isUpdateBannerDismissed {
                onWindowConfigChanged?()
            }
        }
    }

    // MARK: - Antigravity Account Switcher (Strictly Opt-In)
    @Published public var accountSwitcherEnabled: Bool {
        didSet {
            UserDefaults.standard.set(accountSwitcherEnabled, forKey: "accountSwitcherEnabled_v1")
            if !accountSwitcherEnabled {
                suggestedSwitchTarget = nil
                isAwaitingNewAccountLogin = false
                accountSwitcherNotice = nil
                accountSwitcherError = nil
            } else {
                isAccountPoolExpanded = true
            }
            onWindowConfigChanged?()
        }
    }
    @Published public var isAccountPoolExpanded: Bool = true {
        didSet {
            if oldValue != isAccountPoolExpanded {
                onWindowConfigChanged?()
            }
        }
    }
    @Published public private(set) var savedAccounts: [AntigravityAccountProfile] = [] {
        didSet {
            if (oldValue.count >= 2) != (savedAccounts.count >= 2)
                || (isAccountPoolExpanded && oldValue.count != savedAccounts.count) {
                onWindowConfigChanged?()
            }
        }
    }
    @Published public private(set) var activeAccountStatus: AntigravityUserStatus? = nil
    @Published public var accountSwitchMode: AccountSwitchMode {
        didSet {
            UserDefaults.standard.set(accountSwitchMode.rawValue, forKey: "accountSwitchMode_v1")
            if accountSwitchMode == .off {
                suggestedSwitchTarget = nil
            }
        }
    }
    @Published public var accountSwitchThresholdPercent: Int {
        didSet {
            let valid = [5, 10, 15].contains(accountSwitchThresholdPercent) ? accountSwitchThresholdPercent : 5
            if valid != accountSwitchThresholdPercent {
                accountSwitchThresholdPercent = valid
            }
            UserDefaults.standard.set(valid, forKey: "accountSwitchThresholdPercent_v1")
        }
    }
    @Published public private(set) var isSwitchingAccount: Bool = false {
        didSet {
            if oldValue != isSwitchingAccount {
                onWindowConfigChanged?()
            }
        }
    }
    @Published public private(set) var isAwaitingNewAccountLogin: Bool = false
    @Published public private(set) var isRestartingAntigravity: Bool = false {
        didSet {
            if oldValue != isRestartingAntigravity {
                onWindowConfigChanged?()
            }
        }
    }
    @Published public private(set) var pendingRestartAction: PendingAntigravityRestartAction? = nil {
        didSet {
            if (oldValue == nil) != (pendingRestartAction == nil) {
                onWindowConfigChanged?()
            }
        }
    }
    @Published public var accountSwitcherNotice: String? = nil
    @Published public var accountSwitcherError: String? = nil {
        didSet {
            if (oldValue == nil) != (accountSwitcherError == nil) {
                onWindowConfigChanged?()
            }
        }
    }
    @Published public var suggestedSwitchTarget: AntigravityAccountProfile? = nil {
        didSet {
            if (oldValue == nil) != (suggestedSwitchTarget == nil) || oldValue?.id != suggestedSwitchTarget?.id {
                onWindowConfigChanged?()
            }
        }
    }

    public var activeAccountProfile: AntigravityAccountProfile? {
        savedAccounts.first(where: \.isActive)
    }

    public func sortedSavedAccounts(relativeTo now: Date = Date()) -> [AntigravityAccountProfile] {
        AntigravityAccountVault.sortProfilesByWorthwhileness(savedAccounts, now: now)
    }

    public func bestAccountId(relativeTo now: Date = Date()) -> String? {
        sortedSavedAccounts(relativeTo: now)
            .first(where: { $0.usabilityTier(now: now) == 0 })?
            .id
    }

    public var shouldShowAccountHeaderBadge: Bool {
        accountSwitcherEnabled && savedAccounts.count > 1 && activeAccountProfile != nil
    }

    public var shouldShowAggregatedAccountsCard: Bool {
        accountSwitcherEnabled
            && savedAccounts.count >= 2
            && enabledProviders.contains(.antigravity)
            && (activeProviderFilter == "all" || activeProviderFilter == QuotaProviderID.antigravity.rawValue)
    }

    public func aggregatedAccountsUsage(relativeTo now: Date = Date()) -> AggregatedAccountsUsage? {
        guard shouldShowAggregatedAccountsCard else { return nil }
        return AggregatedAccountsUsage.compute(from: savedAccounts, now: now)
    }

    public var isUpdateBannerVisible: Bool {
        !isUpdateBannerDismissed && updateState.isBannerRelevant
    }

    public var currentAppVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "0.0.0"
    }

    public var onRequestAppTerminate: (() -> Void)?
    public var onQuotaAlertsEnabled: (() -> Void)?
    public var onQuotaAlertsTriggered: (([QuotaAlertEvent]) -> Void)?
    public var onHotkeysConfigChanged: (() -> Void)?
    public var onOpenSettings: ((SettingsTab) -> Void)?
    public var onOpacityChanged: ((Double) -> Void)?
    public var onThemeChanged: (() -> Void)?

    public func openSettings(tab: SettingsTab = .general) {
        onOpenSettings?(tab)
    }

    public func persistWindowOpacity() {
        UserDefaults.standard.set(windowOpacity, forKey: "windowOpacity")
    }

    public var resolvedPrimaryQuota: ResolvedPrimaryQuota? {
        PrimaryQuotaResolver.resolve(
            groups: snapshot.quotaGroups,
            selection: primaryQuotaSelection,
            enabledProviders: enabledProviders,
            hiddenGroupIds: hiddenGroupIds
        )
    }

    public var primaryQuotaOptions: [PrimaryQuotaOption] {
        PrimaryQuotaResolver.availableOptions(
            groups: snapshot.quotaGroups,
            enabledProviders: enabledProviders
        )
    }

    public var currentHotkeyBindings: [GlobalHotkeyAction: GlobalHotkeyPreset] {
        [
            .toggleVisibility: toggleVisibilityHotkey,
            .toggleCompactLayout: toggleCompactHotkey
        ]
    }

    public func toggleHUDVisibilityByHotkey() {
        if displayMode == .menuBarOnly {
            isHudHiddenByHotkey = false
            displayMode = lastVisibleDisplayMode == .menuBarOnly ? .floatingHUD : lastVisibleDisplayMode
        } else {
            isHudHiddenByHotkey.toggle()
        }
    }

    public func toggleCompactLayoutByHotkey() {
        isCompactMode.toggle()
        if isHudHiddenByHotkey {
            isHudHiddenByHotkey = false
        }
    }

    public static let accountsSectionId = "accounts"

    /// Provider order derived from `sectionOrder`. Setting it keeps the Accounts section where it is.
    public var providerOrder: [QuotaProviderID] {
        get { sectionOrder.compactMap(QuotaProviderID.init(rawValue:)) }
        set {
            let providers = Self.normalizedProviderOrder(newValue).map(\.rawValue)
            sectionOrder = Self.reorder(full: sectionOrder, visibleNewOrder: providers)
        }
    }

    /// All providers in the user's preferred order.
    public var orderedAllProviders: [QuotaProviderID] {
        Self.normalizedProviderOrder(providerOrder)
    }

    public static func normalizedSectionOrder(_ order: [String]) -> [String] {
        let valid = [accountsSectionId] + QuotaProviderID.allCases.map(\.rawValue)
        var seen = Set<String>()
        var result = order.filter { valid.contains($0) && seen.insert($0).inserted }
        result.append(contentsOf: valid.filter { !seen.contains($0) })
        return result
    }

    /// Writes `visibleNewOrder` back into the slots its items occupy in `full`, leaving every other
    /// entry where it was. Items missing from `full` are appended first.
    public static func reorder(full: [String], visibleNewOrder: [String]) -> [String] {
        var result = full + visibleNewOrder.filter { !full.contains($0) }
        let visibleSet = Set(visibleNewOrder)
        var next = visibleNewOrder.makeIterator()
        for index in result.indices where visibleSet.contains(result[index]) {
            if let item = next.next() { result[index] = item }
        }
        return result
    }

    /// Applies a new on-screen order of sections (from drag & drop).
    public func applySectionOrder(_ visibleNewOrder: [String]) {
        sectionOrder = Self.normalizedSectionOrder(Self.reorder(full: sectionOrder, visibleNewOrder: visibleNewOrder))
    }

    /// Applies a new on-screen order of groups within one section (from drag & drop).
    public func applyGroupOrder(_ visibleNewOrder: [String]) {
        groupOrder = Self.reorder(full: groupOrder, visibleNewOrder: visibleNewOrder)
    }

    /// Groups sorted by the user's `groupOrder`; unknown groups keep their data order after known ones.
    public func orderedGroups(_ groups: [QuotaGroup]) -> [QuotaGroup] {
        Self.ordered(groups, by: groupOrder)
    }

    public static func ordered(_ groups: [QuotaGroup], by groupOrder: [String]) -> [QuotaGroup] {
        let rank = Dictionary(groupOrder.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return groups.enumerated().sorted { lhs, rhs in
            let l = rank[lhs.element.id] ?? Int.max
            let r = rank[rhs.element.id] ?? Int.max
            return l != r ? l < r : lhs.offset < rhs.offset
        }.map(\.element)
    }

    /// Compact Pill items in section order, then group order (window order inside a group is fixed).
    public func orderedRingItems() -> [QuotaRingItem] {
        let items = snapshot.iosRingItems(relativeTo: snapshot.timestamp).filter { isRingItemVisible($0) }
        let sectionRank = Dictionary(sectionOrder.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        let groupRank = Dictionary(orderedGroups(snapshot.quotaGroups).enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        return items.enumerated().sorted { lhs, rhs in
            let ls = sectionRank[lhs.element.providerId] ?? Int.max
            let rs = sectionRank[rhs.element.providerId] ?? Int.max
            if ls != rs { return ls < rs }
            let lg = groupRank[lhs.element.groupId] ?? Int.max
            let rg = groupRank[rhs.element.groupId] ?? Int.max
            if lg != rg { return lg < rg }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    /// Items shown in the macOS menu bar.
    public var menuBarQuotas: [ResolvedPrimaryQuota] {
        if case .lowestPerProvider = primaryQuotaSelection {
            return PrimaryQuotaResolver.resolvePerProvider(
                groups: snapshot.quotaGroups,
                enabledProviders: enabledProviders,
                providerOrder: orderedAllProviders,
                hiddenGroupIds: hiddenGroupIds,
                window: menuBarWindow
            )
        }
        if case .autoLowest = primaryQuotaSelection, menuBarWindow != .lowest {
            // Restrict per provider so one without that window still competes with all its buckets.
            let byProvider = Dictionary(grouping: snapshot.quotaGroups, by: \.providerId)
            let restricted = byProvider.values.flatMap { PrimaryQuotaResolver.restrict($0, to: menuBarWindow) }
            let ordered = snapshot.quotaGroups.compactMap { g in restricted.first { $0.id == g.id && $0.providerId == g.providerId } }
            return PrimaryQuotaResolver.resolve(
                groups: ordered,
                selection: .autoLowest,
                enabledProviders: enabledProviders,
                hiddenGroupIds: hiddenGroupIds
            ).map { [$0] } ?? []
        }
        return resolvedPrimaryQuota.map { [$0] } ?? []
    }

    public var orderedEnabledProviders: [QuotaProviderID] {
        orderedAllProviders.filter { enabledProviders.contains($0) }
    }

    public func moveProviders(fromOffsets source: IndexSet, toOffset destination: Int) {
        var order = orderedAllProviders
        let moving = source.sorted().map { order[$0] }
        for index in source.sorted(by: >) { order.remove(at: index) }
        let adjusted = destination - source.filter { $0 < destination }.count
        order.insert(contentsOf: moving, at: min(max(adjusted, 0), order.count))
        providerOrder = order
    }

    public static func normalizedProviderOrder(_ order: [QuotaProviderID]) -> [QuotaProviderID] {
        var seen = Set<QuotaProviderID>()
        var result = order.filter { seen.insert($0).inserted }
        result.append(contentsOf: QuotaProviderID.allCases.filter { !seen.contains($0) })
        return result
    }

    public var visibleQuotaGroups: [QuotaGroup] {
        orderedGroups(snapshot.quotaGroups).filter { group in
            guard !hiddenGroupIds.contains(group.id) else { return false }
            guard let pid = QuotaProviderID(rawValue: group.providerId),
                  enabledProviders.contains(pid) else { return false }
            if activeProviderFilter != "all" && group.providerId != activeProviderFilter {
                return false
            }
            return true
        }
    }

    public var visibleBurnRateInsights: [BucketBurnRateInsight] {
        let visibleGroupIds = Set(visibleQuotaGroups.map(\.id))
        return burnRateInsights.filter { visibleGroupIds.contains($0.groupId) }
    }

    public var visibleStatusCards: [ProviderStatusInfo] {
        orderedEnabledProviders.compactMap { pid in
            if activeProviderFilter != "all" && pid.rawValue != activeProviderFilter {
                return nil
            }
            guard let status = providerStatuses[pid], status.state != .connected else { return nil }
            let hasLiveCards = visibleQuotaGroups.contains { $0.providerId == pid.rawValue }
            if hasLiveCards && status.state != .rateLimited { return nil }
            if status.state == .authRequired || status.state == .rateLimited || activeProviderFilter == pid.rawValue {
                return status
            }
            return nil
        }
    }

    public func isGroupVisible(_ groupId: String) -> Bool {
        groupId.isEmpty || !hiddenGroupIds.contains(groupId)
    }

    public func isRingItemVisible(_ item: QuotaRingItem) -> Bool {
        guard isGroupVisible(item.groupId) else { return false }
        guard let pid = QuotaProviderID(rawValue: item.providerId),
              enabledProviders.contains(pid) else { return false }
        if activeProviderFilter != "all" && item.providerId != activeProviderFilter {
            return false
        }
        return true
    }

    public func toggleProvider(_ provider: QuotaProviderID) {
        if enabledProviders.contains(provider) {
            guard enabledProviders.count > 1 else { return }
            enabledProviders.remove(provider)
            if activeProviderFilter == provider.rawValue {
                activeProviderFilter = "all"
            }
        } else {
            enabledProviders.insert(provider)
            if provider == .claudeCode {
                claudeFetcher.clearKeychainDenial()
            } else if provider == .githubCopilot {
                copilotFetcher.clearKeychainDenial()
            }
        }
        Task { await refreshNow(forceExternal: true) }
    }

    public func saveManualProviderKey(_ key: String, for provider: QuotaProviderID) {
        let cleaned = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty {
            configuredManualKeyProviders.remove(provider)
        } else {
            configuredManualKeyProviders.insert(provider)
        }
        externalCache.removeValue(forKey: provider)
        if !cleaned.isEmpty && !enabledProviders.contains(provider) {
            enabledProviders.insert(provider)
        }
        Self.persistenceQueue.async { [weak self] in
            ProviderCredentialStore.saveKey(cleaned, for: provider)
            Task { @MainActor [weak self] in
                await self?.refreshNow(forceExternal: true)
            }
        }
    }

    public func hasManualProviderKey(for provider: QuotaProviderID) -> Bool {
        configuredManualKeyProviders.contains(provider)
    }

    private func loadConfiguredManualKeysAsync() {
        let manualProviders = QuotaProviderID.allCases.filter(\.supportsManualKey)
        Task.detached(priority: .utility) { [weak self] in
            var found: Set<QuotaProviderID> = []
            for provider in manualProviders {
                if ProviderCredentialStore.hasKey(for: provider) {
                    found.insert(provider)
                }
            }
            await MainActor.run {
                self?.configuredManualKeyProviders = found
            }
        }
    }

    public func setProviderFilter(_ filter: String) {
        activeProviderFilter = filter
    }

    public func toggleGroupVisibility(_ groupId: String) {
        if hiddenGroupIds.contains(groupId) {
            hiddenGroupIds.remove(groupId)
        } else {
            hiddenGroupIds.insert(groupId)
        }
    }

    public func showAllGroups() {
        hiddenGroupIds.removeAll()
    }

    public func refreshLaunchAtLoginStatus() {
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    public func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                if SMAppService.mainApp.status != .enabled {
                    try SMAppService.mainApp.register()
                }
            } else {
                if SMAppService.mainApp.status == .enabled {
                    try SMAppService.mainApp.unregister()
                }
            }
        } catch {
            // Re-sync with actual system status below (e.g. unbundled dev binary or user-denied permission)
        }
        refreshLaunchAtLoginStatus()
    }

    public var onWindowConfigChanged: (() -> Void)?

    private let quotaFetcher = LanguageServerQuotaFetcher()
    private let claudeFetcher = ClaudeCodeQuotaFetcher()
    private let codexFetcher = CodexQuotaFetcher()
    private let cursorFetcher = CursorQuotaFetcher()
    private let copilotFetcher = GitHubCopilotQuotaFetcher()
    private let openRouterFetcher = OpenRouterQuotaFetcher()
    private let geminiFetcher = GeminiQuotaFetcher()
    private let transcriptAggregator = TranscriptUsageAggregator()
    private let alertEvaluator = QuotaAlertEvaluator()
    private let burnRateTracker = QuotaBurnRateTracker()
    private let accountCredentialStore = MacOSAntigravityCredentialStore()
    private lazy var accountVault = AntigravityAccountVault(credentialStore: accountCredentialStore)
    private var lastAutoSwitchAttemptAt: Date?
    private var dismissedSuggestionKey: String?
    private var refreshTimer: Timer?
    private var updateCheckTimer: Timer?
    private var initialUpdateCheckWorkItem: DispatchWorkItem?
    private var latestAvailableUpdate: UpdateReleaseInfo?
    private var activeTimerInterval: TimeInterval = 0
    private var lastVisibleDisplayMode: WidgetDisplayMode = .floatingHUD
    private static let persistenceQueue = DispatchQueue(label: "com.orbithud.persistence", qos: .utility)

    private var didFinishInit: Bool = false
    private var isRefreshInFlight: Bool = false
    private var lastRefreshCompletedAt: Date?
    private var consecutiveAgyDisconnects: Int = 0
    private var pendingRefresh: Bool = false
    private var pendingForceExternal: Bool = false
    private var pendingUserInitiated: Bool = false
    private var pendingNewAccountRetryCount: Int = 0
    private var pendingNewAccountRetryWorkItem: DispatchWorkItem?
    private var watcherSources: [DispatchSourceFileSystemObject] = []
    private var watcherDebounceWorkItem: DispatchWorkItem?
    /// Consecutive polls spent in fast-recovery mode; drives the exponential backoff.
    private var fastRecoveryStreak: Int = 0
    private var lastPersistedSnapshotGroups: [QuotaGroup]?
    private var lastSnapshotPersistAt: Date?
    private var externalCache: [QuotaProviderID: (groups: [QuotaGroup], status: ProviderStatusInfo, nextAllowedAt: Date, credentialFingerprint: String?)] = [:]

    public init() {
        let savedMode = UserDefaults.standard.string(forKey: "displayMode_v3")
            .flatMap(WidgetDisplayMode.init(rawValue:)) ?? .floatingHUD
        self.displayMode = savedMode
        self.lastVisibleDisplayMode = savedMode == .menuBarOnly ? .floatingHUD : savedMode
        self.isCompactMode = UserDefaults.standard.bool(forKey: "isCompactMode_v3")
        self.isDesktopPositionLocked = UserDefaults.standard.bool(forKey: "isDesktopPositionLocked_v3")
        let savedOpacity = UserDefaults.standard.double(forKey: "windowOpacity")
        self.windowOpacity = savedOpacity > 0.2 ? savedOpacity : 0.96
        let savedInterval = UserDefaults.standard.integer(forKey: "refreshIntervalSeconds")
        self.refreshIntervalSeconds = RefreshIntervalPreset.sanitized(savedInterval)
        self.primaryQuotaSelection = PrimaryQuotaSelection.migrated(
            v2: UserDefaults.standard.string(forKey: "primaryQuotaSelection_v2"),
            v1: UserDefaults.standard.string(forKey: "primaryQuotaSelection_v1")
        )
        self.toggleVisibilityHotkey = GlobalHotkeyPreset.sanitized(
            UserDefaults.standard.string(forKey: GlobalHotkeyAction.toggleVisibility.userDefaultsKey),
            for: .toggleVisibility
        )
        self.toggleCompactHotkey = GlobalHotkeyPreset.sanitized(
            UserDefaults.standard.string(forKey: GlobalHotkeyAction.toggleCompactLayout.userDefaultsKey),
            for: .toggleCompactLayout
        )
        self.isAnalyticsDrawerOpen = UserDefaults.standard.bool(forKey: "isAnalyticsDrawerOpen_v1")
        self.selectedTheme = HUDTheme.sanitized(UserDefaults.standard.string(forKey: "hudTheme_v1"))
        self.widthPreset = HUDWidthPreset.sanitized(UserDefaults.standard.string(forKey: "hudWidthPreset_v1"))
        self.density = HUDDensity.sanitized(UserDefaults.standard.string(forKey: "hudDensity_v1"))
        self.showHeroSummary = (UserDefaults.standard.object(forKey: "hudShowHero_v1") as? Bool) ?? false
        self.menuBarWindow = MenuBarWindowPreference.sanitized(UserDefaults.standard.string(forKey: "menuBarWindow_v1"))
        if let savedSections = UserDefaults.standard.stringArray(forKey: "sectionOrder_v1") {
            self.sectionOrder = Self.normalizedSectionOrder(savedSections)
        } else {
            // Migrate the earlier provider-only ordering; Accounts stays on top.
            let legacy = (UserDefaults.standard.stringArray(forKey: "providerOrder_v1") ?? [])
            self.sectionOrder = Self.normalizedSectionOrder([Self.accountsSectionId] + legacy)
        }
        self.groupOrder = UserDefaults.standard.stringArray(forKey: "groupOrder_v1") ?? []
        let savedHidden = UserDefaults.standard.stringArray(forKey: "hiddenGroupIds_v1") ?? []
        self.hiddenGroupIds = Set(savedHidden)
        let savedProvidersRaw = UserDefaults.standard.stringArray(forKey: "enabledProviders_v1") ?? [QuotaProviderID.antigravity.rawValue]
        let parsedProviders = Set(savedProvidersRaw.compactMap(QuotaProviderID.init(rawValue:)))
        let initialProviders: Set<QuotaProviderID> = parsedProviders.isEmpty ? [.antigravity] : parsedProviders
        self.enabledProviders = initialProviders
        let savedFilter = UserDefaults.standard.string(forKey: "activeProviderFilter_v1") ?? "all"
        if savedFilter == "all" || (QuotaProviderID(rawValue: savedFilter).map({ initialProviders.contains($0) }) ?? false) {
            self.activeProviderFilter = savedFilter
        } else {
            self.activeProviderFilter = "all"
        }

        if let loaded = SharedSnapshotStorage.load(), !loaded.quotaGroups.isEmpty {
            self.snapshot = loaded
        } else {
            self.snapshot = AntigravityUsageSnapshot(
                quotaGroups: [],
                statusMessage: "Syncing..."
            )
        }

        self.launchAtLogin = SMAppService.mainApp.status == .enabled
        self.quotaAlertsEnabled = UserDefaults.standard.bool(forKey: "quotaAlertsEnabled_v1")
        let savedThreshold = UserDefaults.standard.integer(forKey: "lowQuotaAlertThreshold_v1")
        self.lowQuotaAlertThreshold = QuotaAlertConfig.thresholdPresets.contains(savedThreshold) ? savedThreshold : 20
        if UserDefaults.standard.object(forKey: "notifyOnQuotaReset_v1") != nil {
            self.notifyOnQuotaReset = UserDefaults.standard.bool(forKey: "notifyOnQuotaReset_v1")
        } else {
            self.notifyOnQuotaReset = true
        }

        let switcherEnabled = UserDefaults.standard.bool(forKey: "accountSwitcherEnabled_v1")
        self.accountSwitcherEnabled = switcherEnabled
        self.accountSwitchMode = AccountSwitchMode.sanitized(UserDefaults.standard.string(forKey: "accountSwitchMode_v1"))
        let savedSwitchThreshold = UserDefaults.standard.integer(forKey: "accountSwitchThresholdPercent_v1")
        self.accountSwitchThresholdPercent = [5, 10, 15].contains(savedSwitchThreshold) ? savedSwitchThreshold : 5

        didFinishInit = true
        if switcherEnabled {
            self.savedAccounts = accountVault.listProfiles()
        }
        restartTimer()
        setupAuthAndDaemonWatchers()
        loadConfiguredManualKeysAsync()
        scheduleAutomaticUpdateChecks()
        Task {
            await refreshNow()
        }
    }

    private init(
        previewSnapshot: AntigravityUsageSnapshot,
        enabledProviders: Set<QuotaProviderID>,
        activeProviderFilter: String,
        isCompactMode: Bool,
        selectedTheme: HUDTheme,
        accountSwitcherEnabled: Bool,
        isAccountPoolExpanded: Bool,
        savedAccounts: [AntigravityAccountProfile],
        suggestedSwitchTarget: AntigravityAccountProfile?,
        providerStatuses: [QuotaProviderID: ProviderStatusInfo]
    ) {
        self.snapshot = previewSnapshot
        self.displayMode = .floatingHUD
        self.lastVisibleDisplayMode = .floatingHUD
        self.isCompactMode = isCompactMode
        self.isDesktopPositionLocked = false
        self.windowOpacity = 0.96
        self.refreshIntervalSeconds = RefreshIntervalPreset.defaultSeconds
        self.primaryQuotaSelection = .lowestPerProvider
        self.toggleVisibilityHotkey = .optionShiftO
        self.toggleCompactHotkey = .off
        self.isAnalyticsDrawerOpen = false
        self.selectedTheme = selectedTheme
        self.widthPreset = .regular
        self.density = .comfortable
        self.showHeroSummary = true
        self.menuBarWindow = .lowest
        self.sectionOrder = Self.normalizedSectionOrder([])
        self.groupOrder = []
        self.hiddenGroupIds = []
        self.enabledProviders = enabledProviders
        self.activeProviderFilter = activeProviderFilter
        self.providerStatuses = providerStatuses
        self.launchAtLogin = false
        self.quotaAlertsEnabled = false
        self.lowQuotaAlertThreshold = 20
        self.notifyOnQuotaReset = true
        self.accountSwitcherEnabled = accountSwitcherEnabled
        self.isAccountPoolExpanded = isAccountPoolExpanded
        self.savedAccounts = savedAccounts
        self.accountSwitchMode = .suggest
        self.accountSwitchThresholdPercent = 10
        self.suggestedSwitchTarget = suggestedSwitchTarget
        self.didFinishInit = true
    }

    public static func makePreview(
        snapshot: AntigravityUsageSnapshot,
        enabledProviders: Set<QuotaProviderID>,
        activeProviderFilter: String = "all",
        isCompactMode: Bool = false,
        selectedTheme: HUDTheme = .obsidian,
        accountSwitcherEnabled: Bool = true,
        isAccountPoolExpanded: Bool = true,
        savedAccounts: [AntigravityAccountProfile] = [],
        suggestedSwitchTarget: AntigravityAccountProfile? = nil,
        providerStatuses: [QuotaProviderID: ProviderStatusInfo] = [:]
    ) -> UsageViewModel {
        UsageViewModel(
            previewSnapshot: snapshot,
            enabledProviders: enabledProviders,
            activeProviderFilter: activeProviderFilter,
            isCompactMode: isCompactMode,
            selectedTheme: selectedTheme,
            accountSwitcherEnabled: accountSwitcherEnabled,
            isAccountPoolExpanded: isAccountPoolExpanded,
            savedAccounts: savedAccounts,
            suggestedSwitchTarget: suggestedSwitchTarget,
            providerStatuses: providerStatuses
        )
    }

    deinit {
        refreshTimer?.invalidate()
        updateCheckTimer?.invalidate()
        initialUpdateCheckWorkItem?.cancel()
        watcherDebounceWorkItem?.cancel()
        pendingNewAccountRetryWorkItem?.cancel()
        for source in watcherSources {
            source.cancel()
        }
    }

    // MARK: - Auto-Updater

    private func scheduleAutomaticUpdateChecks() {
        let initialWork = DispatchWorkItem { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                await self.checkForUpdates(userInitiated: false)
            }
        }
        initialUpdateCheckWorkItem = initialWork
        DispatchQueue.main.asyncAfter(deadline: .now() + 10.0, execute: initialWork)

        updateCheckTimer?.invalidate()
        updateCheckTimer = Timer.scheduledTimer(withTimeInterval: 6 * 60 * 60, repeats: true) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                await self.checkForUpdates(userInitiated: false)
            }
        }
    }

    public func checkForUpdates(userInitiated: Bool = false) async {
        switch updateState {
        case .checking, .downloading, .verifying, .installing:
            return
        default:
            break
        }

        if userInitiated {
            isUpdateBannerDismissed = false
            updateState = .checking
        }

        do {
            if let release = try await AutoUpdater.checkForUpdate(currentVersion: currentAppVersion) {
                if latestAvailableUpdate?.latestVersion != release.latestVersion {
                    isUpdateBannerDismissed = false
                }
                latestAvailableUpdate = release
                updateState = .available(release)
            } else {
                latestAvailableUpdate = nil
                if userInitiated {
                    updateState = .upToDate(version: currentAppVersion)
                } else {
                    updateState = .idle
                }
            }
        } catch {
            if userInitiated {
                updateState = .error(
                    message: error.localizedDescription,
                    releaseURL: AutoUpdater.fallbackReleasePageURL
                )
            }
        }
    }

    public func installAvailableUpdate() async {
        let release: UpdateReleaseInfo? = {
            if case .available(let info) = updateState { return info }
            return latestAvailableUpdate
        }()
        guard let release else { return }

        isUpdateBannerDismissed = false
        updateState = .downloading(version: release.latestVersion, progress: 0)

        let downloadDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("orbithud-download-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let destinationURL = downloadDir.appendingPathComponent(release.asset.name)

        do {
            let downloadedURL = try await AutoUpdater.downloadAsset(
                from: release.asset.downloadURL,
                to: destinationURL
            ) { [weak self] pct in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if case .downloading(let ver, _) = self.updateState {
                        self.updateState = .downloading(version: ver, progress: pct)
                    }
                }
            }

            updateState = .verifying(version: release.latestVersion)

            guard let checksumAsset = release.checksumAsset else {
                try? FileManager.default.removeItem(at: downloadedURL)
                throw AutoUpdaterError.missingChecksumAsset
            }

            let sumsText = try await AutoUpdater.fetchText(from: checksumAsset.downloadURL)
            let sums = AutoUpdater.parseSha256Sums(sumsText)
            guard let expectedHash = sums[release.asset.name] else {
                try? FileManager.default.removeItem(at: downloadedURL)
                throw AutoUpdaterError.missingChecksumEntry(release.asset.name)
            }

            try AutoUpdater.verifyFileSha256(at: downloadedURL, expectedHash: expectedHash)

            updateState = .installing(version: release.latestVersion)
            try AutoUpdater.launchDetachedMacOSInstaller(downloadedZipURL: downloadedURL)
            try? await Task.sleep(nanoseconds: 150_000_000)
            onRequestAppTerminate?()
        } catch {
            try? FileManager.default.removeItem(at: downloadDir)
            updateState = .error(
                message: error.localizedDescription,
                releaseURL: release.releaseURL
            )
        }
    }

    public func dismissUpdateBanner() {
        isUpdateBannerDismissed = true
    }

    public func setSingleMode(_ mode: WidgetDisplayMode) {
        displayMode = mode
    }

    public func restartTimer() {
        scheduleTimer(interval: TimeInterval(refreshIntervalSeconds))
    }

    private func scheduleTimer(interval: TimeInterval) {
        let clamped = max(interval, 2.0)
        if refreshTimer != nil && abs(activeTimerInterval - clamped) < 0.1 {
            return
        }
        refreshTimer?.invalidate()
        activeTimerInterval = clamped
        refreshTimer = Timer.scheduledTimer(withTimeInterval: clamped, repeats: true) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                await self.refreshNow()
            }
        }
    }

    private func updateAdaptivePollingInterval() {
        let needsFastRecovery: Bool = {
            if accountSwitcherEnabled && isAwaitingNewAccountLogin {
                return true
            }
            guard enabledProviders.contains(.antigravity),
                  let state = providerStatuses[.antigravity]?.state else {
                return false
            }
            return state == .authRequired || state == .disconnected
        }()
        let userInterval = TimeInterval(refreshIntervalSeconds)
        guard needsFastRecovery else {
            fastRecoveryStreak = 0
            scheduleTimer(interval: userInterval)
            return
        }
        let signedOut = providerStatuses[.antigravity]?.state == .authRequired
        let interval = Self.fastRecoveryInterval(
            streak: fastRecoveryStreak,
            userInterval: userInterval,
            // An active add-account flow stays at the fastest rate: the user is signing in right now.
            holdFastest: accountSwitcherEnabled && isAwaitingNewAccountLogin,
            signedOut: signedOut
        )
        fastRecoveryStreak += 1
        scheduleTimer(interval: interval)
    }

    /// Recovery poll interval: 3s, 6s, 12s, … capped at 10s while signed out (sign-in is not
    /// observable on disk) and 30s while disconnected (daemon-file watchers catch the restart),
    /// and never slower than the user's own interval.
    public static func fastRecoveryInterval(
        streak: Int,
        userInterval: TimeInterval,
        holdFastest: Bool,
        signedOut: Bool
    ) -> TimeInterval {
        let base: TimeInterval = 3.0
        if holdFastest { return base }
        let cap = min(signedOut ? 10.0 : 30.0, max(userInterval, base))
        let exponent = Double(min(max(streak, 0), 8))
        return min(base * pow(2.0, exponent), cap)
    }

    /// Home-relative directories to watch for the enabled providers. A file event only triggers a
    /// normal refresh: busy directories (e.g. `~/.claude`, `~/.codex`, Cursor's globalStorage) change
    /// on every prompt, so events never force external API calls; a login or logout changes the
    /// provider's credential fingerprint, which already bypasses the cache.
    public static func watchedDirectoryRelativePaths(
        for enabledProviders: Set<QuotaProviderID>
    ) -> [String] {
        var orderedPaths: [String] = []
        func append(_ path: String) {
            if !orderedPaths.contains(path) { orderedPaths.append(path) }
        }

        for provider in QuotaProviderID.allCases where enabledProviders.contains(provider) {
            switch provider {
            case .antigravity:
                append(".gemini/antigravity/daemon")
                append(".gemini/antigravity-ide/daemon")
                append(".gemini/antigravity-cli/daemon")
            case .claudeCode:
                append(".claude")
            case .codex:
                append(".codex")
            case .githubCopilot:
                append(".config/gh")
                append(".config/github-copilot")
            case .cursor:
                append("Library/Application Support/Cursor/User/globalStorage")
            case .gemini:
                append(".gemini")
            case .openRouter:
                break
            }
        }

        return orderedPaths
    }

    private func setupAuthAndDaemonWatchers() {
        for source in watcherSources {
            source.cancel()
        }
        watcherSources.removeAll()

        let home = FileManager.default.homeDirectoryForCurrentUser
        let watchedPaths = Self.watchedDirectoryRelativePaths(for: enabledProviders)

        for relativePath in watchedPaths {
            let dir = home.appendingPathComponent(relativePath)
            guard FileManager.default.fileExists(atPath: dir.path) else { continue }
            let fd = open(dir.path, O_EVTONLY)
            guard fd >= 0 else { continue }

            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd,
                eventMask: [.write, .delete, .rename, .extend, .attrib],
                queue: DispatchQueue.global(qos: .utility)
            )
            source.setEventHandler { [weak self] in
                Task { @MainActor [weak self] in
                    self?.scheduleDebouncedWatcherRefresh()
                }
            }
            source.setCancelHandler {
                close(fd)
            }
            source.resume()
            watcherSources.append(source)
        }
    }

    /// File events never force external API calls: busy directories such as `~/.claude` change on
    /// every prompt, and a forced fetch would skip rate-limit backoff. A login or logout changes the
    /// provider's credential fingerprint, which already bypasses the cache.
    private func scheduleDebouncedWatcherRefresh() {
        // Something changed on disk (e.g. Antigravity wrote a daemon file): retry quickly again.
        fastRecoveryStreak = 0
        watcherDebounceWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                await self.refreshNow()
            }
        }
        watcherDebounceWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    public func refreshIfStale(maxAge: TimeInterval = 5.0) async {
        if let last = lastRefreshCompletedAt, Date().timeIntervalSince(last) < maxAge {
            return
        }
        await refreshNow()
    }

    public func refreshNow(forceExternal: Bool = false, userInitiated: Bool = false) async {
        if userInitiated {
            fastRecoveryStreak = 0
            isManualRefreshing = true
            claudeFetcher.clearKeychainDenial()
            copilotFetcher.clearKeychainDenial()
            ProviderCredentialStore.clearDeniedKeys()
            if accountSwitcherEnabled {
                accountCredentialStore.clearKeychainDenial()
            }
        }
        if isRefreshInFlight {
            pendingRefresh = true
            pendingForceExternal = pendingForceExternal || forceExternal
            pendingUserInitiated = pendingUserInitiated || userInitiated
            return
        }
        isRefreshInFlight = true

        repeat {
            let effectiveForceExternal = forceExternal || pendingForceExternal
            let effectiveUserInitiated = userInitiated || pendingUserInitiated
            pendingRefresh = false
            pendingForceExternal = false
            pendingUserInitiated = false

            await performRefresh(forceExternal: effectiveForceExternal, userInitiated: effectiveUserInitiated)
        } while pendingRefresh

        isRefreshInFlight = false
        if isManualRefreshing {
            isManualRefreshing = false
        }
    }

    private func performRefresh(forceExternal: Bool, userInitiated: Bool = false) async {
        let now = Date()
        let activeProviders = self.enabledProviders
        let cacheSnapshot = self.externalCache

        let agyFetcher = self.quotaFetcher
        let claudeFetcher = self.claudeFetcher
        let codexFetcher = self.codexFetcher
        let cursorFetcher = self.cursorFetcher
        let copilotFetcher = self.copilotFetcher
        let openRouterFetcher = self.openRouterFetcher
        let geminiFetcher = self.geminiFetcher

        let agyEnabled = activeProviders.contains(.antigravity)
        let shouldFetchAgyUserStatus = self.accountSwitcherEnabled && agyEnabled

        let agyTask: Task<(quota: AntigravityQuotaFetchResult, userStatus: AntigravityUserStatus?)?, Never> = Task.detached(priority: .utility) {
            guard agyEnabled else { return nil }
            let quotaRes = await agyFetcher.fetchLiveQuotaResult(forceProcessScan: userInitiated)
            var userStatus: AntigravityUserStatus? = nil
            if shouldFetchAgyUserStatus, case .connected = quotaRes {
                userStatus = await agyFetcher.fetchUserStatus()
            }
            return (quotaRes, userStatus)
        }

        let claudeTask: Task<(result: ExternalProviderFetchResult, fingerprint: String?, fromCache: Bool)?, Never> = Task.detached(priority: .utility) {
            guard activeProviders.contains(.claudeCode) else { return nil }
            let currentFingerprint = claudeFetcher.credentialFingerprint()
            let cached = cacheSnapshot[.claudeCode]
            let credentialsChanged = cached != nil && cached?.credentialFingerprint != currentFingerprint
            if !forceExternal && !credentialsChanged, let cached, now < cached.nextAllowedAt {
                return (ExternalProviderFetchResult(groups: cached.groups, status: cached.status), currentFingerprint, true)
            }
            let res = await claudeFetcher.fetchLiveQuota(userInitiated: userInitiated)
            return (res, currentFingerprint, false)
        }

        let codexTask: Task<(result: ExternalProviderFetchResult, fingerprint: String?, fromCache: Bool)?, Never> = Task.detached(priority: .utility) {
            guard activeProviders.contains(.codex) else { return nil }
            let currentFingerprint = codexFetcher.credentialFingerprint()
            let cached = cacheSnapshot[.codex]
            let credentialsChanged = cached != nil && cached?.credentialFingerprint != currentFingerprint
            if !forceExternal && !credentialsChanged, let cached, now < cached.nextAllowedAt {
                return (ExternalProviderFetchResult(groups: cached.groups, status: cached.status), currentFingerprint, true)
            }
            let res = await codexFetcher.fetchLiveQuota()
            return (res, currentFingerprint, false)
        }

        let cursorTask: Task<(result: ExternalProviderFetchResult, fingerprint: String?, fromCache: Bool)?, Never> = Task.detached(priority: .utility) {
            guard activeProviders.contains(.cursor) else { return nil }
            let currentFingerprint = cursorFetcher.credentialFingerprint()
            let cached = cacheSnapshot[.cursor]
            let credentialsChanged = cached != nil && cached?.credentialFingerprint != currentFingerprint
            if !forceExternal && !credentialsChanged, let cached, now < cached.nextAllowedAt {
                return (ExternalProviderFetchResult(groups: cached.groups, status: cached.status), currentFingerprint, true)
            }
            let res = await cursorFetcher.fetchLiveQuota()
            return (res, currentFingerprint, false)
        }

        let copilotTask: Task<(result: ExternalProviderFetchResult, fingerprint: String?, fromCache: Bool)?, Never> = Task.detached(priority: .utility) {
            guard activeProviders.contains(.githubCopilot) else { return nil }
            let currentFingerprint = copilotFetcher.credentialFingerprint()
            let cached = cacheSnapshot[.githubCopilot]
            let credentialsChanged = cached != nil && cached?.credentialFingerprint != currentFingerprint
            if !forceExternal && !credentialsChanged, let cached, now < cached.nextAllowedAt {
                return (ExternalProviderFetchResult(groups: cached.groups, status: cached.status), currentFingerprint, true)
            }
            let res = await copilotFetcher.fetchLiveQuota(userInitiated: userInitiated)
            return (res, currentFingerprint, false)
        }

        let openRouterTask: Task<(result: ExternalProviderFetchResult, fingerprint: String?, fromCache: Bool)?, Never> = Task.detached(priority: .utility) {
            guard activeProviders.contains(.openRouter) else { return nil }
            let currentFingerprint = openRouterFetcher.credentialFingerprint()
            let cached = cacheSnapshot[.openRouter]
            let credentialsChanged = cached != nil && cached?.credentialFingerprint != currentFingerprint
            if !forceExternal && !credentialsChanged, let cached, now < cached.nextAllowedAt {
                return (ExternalProviderFetchResult(groups: cached.groups, status: cached.status), currentFingerprint, true)
            }
            let res = await openRouterFetcher.fetchLiveQuota()
            return (res, currentFingerprint, false)
        }

        let geminiTask: Task<(result: ExternalProviderFetchResult, fingerprint: String?, fromCache: Bool)?, Never> = Task.detached(priority: .utility) {
            guard activeProviders.contains(.gemini) else { return nil }
            let currentFingerprint = geminiFetcher.credentialFingerprint()
            let cached = cacheSnapshot[.gemini]
            let credentialsChanged = cached != nil && cached?.credentialFingerprint != currentFingerprint
            if !forceExternal && !credentialsChanged, let cached, now < cached.nextAllowedAt {
                return (ExternalProviderFetchResult(groups: cached.groups, status: cached.status), currentFingerprint, true)
            }
            let res = await geminiFetcher.fetchLiveQuota()
            return (res, currentFingerprint, false)
        }

        let aggregator = self.transcriptAggregator
        let tokenUsageTask = Task.detached(priority: .utility) {
            aggregator.collectUsageSummary()
        }

        let agyOut = await agyTask.value
        let agyResult = agyOut?.quota
        let fetchedAgyUserStatus = agyOut?.userStatus
        let claudeOut = await claudeTask.value
        let codexOut = await codexTask.value
        let cursorOut = await cursorTask.value
        let copilotOut = await copilotTask.value
        let openRouterOut = await openRouterTask.value
        let geminiOut = await geminiTask.value
        let tokenUsage = await tokenUsageTask.value

        var mergedGroups: [QuotaGroup] = []
        var newStatuses: [QuotaProviderID: ProviderStatusInfo] = [:]
        var agyConnected = false

        if activeProviders.contains(.antigravity), let agyResult {
            switch agyResult {
            case .connected(let liveAgyGroups):
                agyConnected = true
                consecutiveAgyDisconnects = 0
                mergedGroups.append(contentsOf: liveAgyGroups)
                newStatuses[.antigravity] = ProviderStatusInfo(providerId: .antigravity, state: .connected)
                if accountSwitcherEnabled {
                    handleConnectedAntigravityAccountSync(
                        userStatus: fetchedAgyUserStatus,
                        liveGroups: liveAgyGroups,
                        now: now,
                        userInitiated: userInitiated
                    )
                }

            case .authRequired(let message):
                // Immediately clear stale quota from previous account on logout
                consecutiveAgyDisconnects = 0
                newStatuses[.antigravity] = ProviderStatusInfo(
                    providerId: .antigravity,
                    state: .authRequired,
                    message: message
                )
                if accountSwitcherEnabled
                    && !isAwaitingNewAccountLogin
                    && !isSwitchingAccount
                    && !isRestartingAntigravity
                    && pendingRestartAction == nil {
                    accountVault.markActiveNeedsRelogin()
                    savedAccounts = accountVault.listProfiles()
                }

            case .disconnected(let message):
                consecutiveAgyDisconnects += 1
                // Keep previous groups only for a single transient disconnect (e.g. brief IDE restart)
                if consecutiveAgyDisconnects <= 1 {
                    let cachedAgy = self.snapshot.quotaGroups.filter { $0.providerId == QuotaProviderID.antigravity.rawValue }
                    mergedGroups.append(contentsOf: cachedAgy)
                }
                newStatuses[.antigravity] = ProviderStatusInfo(
                    providerId: .antigravity,
                    state: .disconnected,
                    message: message
                )
            }
        }

        let externalOutputs: [(QuotaProviderID, (result: ExternalProviderFetchResult, fingerprint: String?, fromCache: Bool)?)] = [
            (.claudeCode, claudeOut),
            (.codex, codexOut),
            (.cursor, cursorOut),
            (.githubCopilot, copilotOut),
            (.openRouter, openRouterOut),
            (.gemini, geminiOut)
        ]
        for (pid, out) in externalOutputs {
            guard activeProviders.contains(pid), let out else { continue }
            let res = out.result
            var groupsToUse = res.groups
            if !out.fromCache {
                if res.status.state == .rateLimited, groupsToUse.isEmpty, let prev = externalCache[pid],
                   prev.credentialFingerprint == out.fingerprint, !prev.groups.isEmpty {
                    groupsToUse = prev.groups
                }
                let backoff = res.retryAfterSeconds > 0
                    ? res.retryAfterSeconds
                    : RefreshIntervalPreset.effectiveExternalPollInterval(
                        baseInterval: pid.defaultPollInterval,
                        userIntervalSeconds: self.refreshIntervalSeconds
                    )
                externalCache[pid] = (groupsToUse, res.status, Date().addingTimeInterval(backoff), out.fingerprint)
            }
            newStatuses[pid] = res.status
            mergedGroups.append(contentsOf: groupsToUse)
        }

        let prevIds = self.snapshot.quotaGroups.map(\.id)
        let prevStatusCards = self.visibleStatusCards
        if self.providerStatuses != newStatuses {
            self.providerStatuses = newStatuses
        }

        let statusMsg: String = {
            if agyConnected { return "Live" }
            if newStatuses[.antigravity]?.state == .authRequired { return "Not signed in" }
            if newStatuses.values.contains(where: { $0.state == .connected }) { return "Synced" }
            return "Disconnected"
        }()

        let newSnapshot = AntigravityUsageSnapshot(
            timestamp: Date(),
            isLanguageServerConnected: agyConnected || newStatuses.values.contains(where: { $0.state == .connected }),
            quotaGroups: mergedGroups,
            modelQuotas: [],
            tokenUsage: tokenUsage,
            statusMessage: statusMsg
        )
        self.snapshot = newSnapshot

        let didMutateHistory = burnRateTracker.record(groups: mergedGroups, now: now, persist: false)
        let historyDataToPersist = didMutateHistory ? burnRateTracker.encodeHistoryData() : nil
        let tracker = burnRateTracker

        // The snapshot only seeds the next launch: write it when quota changed, or once a minute.
        let snapshotChanged = lastPersistedSnapshotGroups != mergedGroups
        let snapshotStale = lastSnapshotPersistAt.map { now.timeIntervalSince($0) >= 60 } ?? true
        let shouldPersistSnapshot = snapshotChanged || snapshotStale
        if shouldPersistSnapshot {
            lastPersistedSnapshotGroups = mergedGroups
            lastSnapshotPersistAt = now
        }

        Self.persistenceQueue.async {
            if shouldPersistSnapshot {
                SharedSnapshotStorage.save(newSnapshot)
            }
            if let historyDataToPersist {
                tracker.writeHistoryData(historyDataToPersist)
            }
        }

        let newInsights = burnRateTracker.computeInsights(for: mergedGroups, now: now)
        if self.burnRateInsights != newInsights {
            self.burnRateInsights = newInsights
        }
        self.lastRefreshCompletedAt = Date()

        let alertableGroups = mergedGroups.filter { group in
            guard !hiddenGroupIds.contains(group.id) else { return false }
            guard let pid = QuotaProviderID(rawValue: group.providerId),
                  enabledProviders.contains(pid) else { return false }
            return true
        }
        let alertConfig = QuotaAlertConfig(
            enabled: quotaAlertsEnabled,
            lowThresholdPercent: lowQuotaAlertThreshold,
            notifyOnReset: notifyOnQuotaReset
        )
        let triggeredAlerts = alertEvaluator.evaluate(groups: alertableGroups, config: alertConfig, now: now)
        if !triggeredAlerts.isEmpty {
            onQuotaAlertsTriggered?(triggeredAlerts)
        }

        updateAdaptivePollingInterval()

        if mergedGroups.map(\.id) != prevIds || self.visibleStatusCards != prevStatusCards {
            onWindowConfigChanged?()
        }
    }

    // MARK: - Antigravity Account Switcher

    private var currentAntigravityGroupIds: Set<String> {
        Set(
            snapshot.quotaGroups
                .filter { $0.providerId == QuotaProviderID.antigravity.rawValue || $0.providerId.isEmpty }
                .map(\.id)
        )
    }

    private func resetAntigravityAlertAndBurnRateState() {
        let groupIds = currentAntigravityGroupIds
        guard !groupIds.isEmpty else { return }
        alertEvaluator.reset(groupIds: groupIds)
        burnRateTracker.clearSamples(forGroupIds: groupIds)
    }

    public func setAccountSwitcherEnabled(_ enabled: Bool) {
        accountSwitcherEnabled = enabled
        if enabled {
            accountCredentialStore.clearKeychainDenial()
            savedAccounts = accountVault.listProfiles()
            Task {
                await snapshotCurrentAccount(silent: true)
            }
        }
    }

    public func clearAccountBannerMessages() {
        accountSwitcherNotice = nil
        accountSwitcherError = nil
        pendingRestartAction = nil
    }

    public func dismissSuggestedSwitch() {
        if let target = suggestedSwitchTarget {
            dismissedSuggestionKey = "\(activeAccountProfile?.id ?? "none")->\(target.id)"
        }
        suggestedSwitchTarget = nil
    }

    public func snapshotCurrentAccount(label: String? = nil, silent: Bool = false) async {
        if !silent {
            accountSwitcherError = nil
            accountSwitcherNotice = nil
        }
        accountCredentialStore.clearKeychainDenial()

        let userStatus = await quotaFetcher.fetchUserStatus()
        let agyGroups = snapshot.quotaGroups.filter { $0.providerId == QuotaProviderID.antigravity.rawValue }

        do {
            let profile = try accountVault.snapshotCurrentAccount(
                label: label,
                userStatus: userStatus,
                quotaGroups: agyGroups
            )
            self.activeAccountStatus = userStatus
            self.savedAccounts = accountVault.listProfiles()
            if !silent {
                self.accountSwitcherNotice = "Saved snapshot for \(profile.label)"
            }
        } catch {
            if !silent {
                self.accountSwitcherError = error.localizedDescription
            }
        }
    }

    public func renameAccount(id: String, label: String) {
        if accountVault.renameProfile(id: id, newLabel: label) != nil {
            savedAccounts = accountVault.listProfiles()
        }
    }

    public func updateAccountAppearance(
        id: String,
        label: String?,
        iconName: String?,
        iconColor: String?
    ) {
        if accountVault.updateProfileAppearance(
            id: id,
            label: label,
            iconName: iconName,
            iconColor: iconColor
        ) != nil {
            savedAccounts = accountVault.listProfiles()
        }
    }

    public func deleteAccount(id: String) {
        accountSwitcherError = nil
        do {
            try accountVault.removeProfile(id: id)
            savedAccounts = accountVault.listProfiles()
            if suggestedSwitchTarget?.id == id {
                suggestedSwitchTarget = nil
            }
        } catch {
            accountSwitcherError = error.localizedDescription
        }
    }

    public enum LiveAccountVerificationResult: Equatable {
        case verified(AntigravityUserStatus, [QuotaGroup])
        case authRequired
        case differentAccount(AntigravityUserStatus)
        case disconnected
    }

    /// Pure classification helper for strict post-switch / post-restart verification.
    /// Guarantees `.disconnected`, `nil` userStatus, `.authRequired`, or a different live email
    /// NEVER produces `.verified`.
    nonisolated public static func classifyLiveSwitchVerification(
        expectedEmail: String,
        quotaResult: AntigravityQuotaFetchResult,
        userStatus: AntigravityUserStatus?
    ) -> LiveAccountVerificationResult {
        switch quotaResult {
        case .authRequired:
            return .authRequired
        case .disconnected:
            return .disconnected
        case .connected(let groups):
            guard let status = userStatus, !status.email.isEmpty else {
                return .disconnected
            }
            if status.email.caseInsensitiveCompare(expectedEmail) == .orderedSame {
                return .verified(status, groups)
            }
            return .differentAccount(status)
        }
    }

    private func pollUntilVerifiedAccount(
        expectedEmail: String,
        maxAttempts: Int,
        initialDelayNs: UInt64,
        retryDelayNs: UInt64
    ) async -> LiveAccountVerificationResult {
        quotaFetcher.resetCachedConnection()
        var lastResult: LiveAccountVerificationResult = .disconnected

        for attempt in 0..<maxAttempts {
            let delayNs = attempt == 0 ? initialDelayNs : retryDelayNs
            try? await Task.sleep(nanoseconds: delayNs)

            let fetcher = self.quotaFetcher
            let forceScan = attempt >= 1
            let probe = await Task.detached(priority: .utility) { () -> (AntigravityQuotaFetchResult, AntigravityUserStatus?) in
                let q = await fetcher.fetchLiveQuotaResult(forceProcessScan: forceScan)
                var u: AntigravityUserStatus? = nil
                if case .connected = q {
                    u = await fetcher.fetchUserStatus()
                }
                return (q, u)
            }.value

            let classified = Self.classifyLiveSwitchVerification(
                expectedEmail: expectedEmail,
                quotaResult: probe.0,
                userStatus: probe.1
            )
            lastResult = classified

            switch classified {
            case .verified:
                return classified
            case .authRequired:
                // Only treat authRequired as final after giving startup a couple polls
                if attempt >= 2 {
                    return .authRequired
                }
            case .differentAccount:
                // Keep retrying briefly in case LS is still restarting into the new session
                continue
            case .disconnected:
                continue
            }
        }
        return lastResult
    }

    private func applyVerifiedSwitchSuccess(
        profile: AntigravityAccountProfile,
        liveStatus: AntigravityUserStatus,
        liveGroups: [QuotaGroup],
        reloadedViaCDP: Bool
    ) async -> AccountSwitchOutcome {
        activeAccountStatus = liveStatus
        pendingRestartAction = nil
        accountSwitcherError = nil
        let synced = accountVault.syncActiveSessionDetailed(
            userStatus: liveStatus,
            quotaGroups: liveGroups,
            syncCredentialFromOS: false,
            now: Date()
        )
        savedAccounts = synced.profiles
        accountSwitcherNotice = "Switched to \(profile.label)"
        await refreshNow(forceExternal: false)
        return .switched(profile: profile, reloadedViaCDP: reloadedViaCDP)
    }

    private func handleFailedPostRestartVerification(
        targetId: String,
        targetLabel: String,
        targetEmail: String,
        verification: LiveAccountVerificationResult
    ) async -> AccountSwitchOutcome {
        switch verification {
        case .verified(let liveStatus, let liveGroups):
            let profile = savedAccounts.first(where: { $0.id == targetId })
                ?? AntigravityAccountProfile(id: targetId, label: targetLabel, email: targetEmail, isActive: true)
            return await applyVerifiedSwitchSuccess(
                profile: profile,
                liveStatus: liveStatus,
                liveGroups: liveGroups,
                reloadedViaCDP: false
            )
        case .authRequired:
            pendingRestartAction = nil
            accountVault.markProfileNeedsRelogin(id: targetId)
            savedAccounts = accountVault.listProfiles()
            let msg = "Saved session for \(targetLabel) has expired or was revoked. Sign into \(targetEmail) inside Antigravity to restore it."
            accountSwitcherNotice = nil
            accountSwitcherError = msg
            await refreshNow(forceExternal: false)
            return .failed(message: msg)
        case .differentAccount(let actualStatus):
            pendingRestartAction = nil
            activeAccountStatus = actualStatus
            savedAccounts = accountVault.setActiveProfileByEmail(actualStatus.email)
            let msg = "Switch did not take effect: Antigravity restarted as \(actualStatus.email) instead of \(targetEmail). Re-save \(targetLabel) via Add Account if its token is outdated."
            accountSwitcherNotice = nil
            accountSwitcherError = msg
            await refreshNow(forceExternal: false)
            return .failed(message: msg)
        case .disconnected:
            pendingRestartAction = nil
            let msg = "Antigravity restarted, but OrbitHUD could not verify \(targetEmail) yet. Check Antigravity and click Refresh once it finishes loading."
            accountSwitcherNotice = nil
            accountSwitcherError = msg
            await refreshNow(forceExternal: false)
            return .failed(message: msg)
        }
    }

    @discardableResult
    public func switchToAccount(id: String) async -> AccountSwitchOutcome {
        guard !isSwitchingAccount && !isRestartingAntigravity else {
            let msg = AntigravityAccountError.switchInProgress.localizedDescription
            accountSwitcherError = msg
            return .failed(message: msg)
        }

        isSwitchingAccount = true
        accountSwitcherError = nil
        accountSwitcherNotice = nil
        accountCredentialStore.clearKeychainDenial()

        defer {
            isSwitchingAccount = false
        }

        do {
            let result = try accountVault.performAtomicCredentialSwitch(to: id)
            savedAccounts = accountVault.listProfiles()
            suggestedSwitchTarget = nil
            dismissedSuggestionKey = nil

            if result.alreadyActive && pendingRestartAction == nil {
                // Verify live LS actually matches before claiming already active
                let liveStatus = await quotaFetcher.fetchUserStatus()
                if let liveStatus,
                   liveStatus.email.caseInsensitiveCompare(result.profile.email) == .orderedSame {
                    accountSwitcherNotice = "\(result.profile.label) is already active."
                    return .alreadyActive(profile: result.profile)
                }
                // Vault marked active, but Antigravity is not actually running this account yet:
                // explicitly write & verify the vaulted session into Keychain before proceeding.
                _ = try accountVault.reapplyVaultSessionToActive(profileId: id)
                savedAccounts = accountVault.listProfiles()
            }

            // Prevent false "Quota Reset 100%" alerts and mixed burn-rate samples across accounts
            resetAntigravityAlertAndBurnRateState()
            isAwaitingNewAccountLogin = false
            pendingRestartAction = nil

            // Phase 1: Fast live hot-swap attempt (~2.2s) with strict GetUserStatus verification.
            // NEVER optimistically overwrite `activeAccountStatus` before LS confirms the target email.
            accountSwitcherNotice = "Switching to \(result.profile.label)…"
            _ = await quotaFetcher.requestRestart()
            try? await Task.sleep(nanoseconds: 250_000_000)
            let reloadedViaCDP = await AntigravityCDPReloader.reloadActiveAntigravityWindow()

            let hotVerification = await pollUntilVerifiedAccount(
                expectedEmail: result.profile.email,
                maxAttempts: 3,
                initialDelayNs: 550_000_000,
                retryDelayNs: 750_000_000
            )
            if case .verified(let liveStatus, let liveGroups) = hotVerification {
                return await applyVerifiedSwitchSuccess(
                    profile: result.profile,
                    liveStatus: liveStatus,
                    liveGroups: liveGroups,
                    reloadedViaCDP: reloadedViaCDP
                )
            }

            // Phase 2: Antigravity Desktop still holds the previous session in memory.
            // Automatically perform a graceful restart (never kill -9) and re-write + verify credentials while stopped.
            isRestartingAntigravity = true
            defer { isRestartingAntigravity = false }
            accountSwitcherNotice = "Restarting Antigravity to switch to \(result.profile.label)…"

            let vault = accountVault
            let targetId = result.profile.id
            let restartRes = await AntigravityAppLifecycle.restartAntigravityApp {
                _ = try vault.reapplyVaultSessionToActive(profileId: targetId)
            }
            quotaFetcher.resetCachedConnection()

            switch restartRes {
            case .restarted:
                accountSwitcherNotice = "Verifying \(result.profile.label) in Antigravity…"
                let postRestartVerification = await pollUntilVerifiedAccount(
                    expectedEmail: result.profile.email,
                    maxAttempts: 12,
                    initialDelayNs: 1_500_000_000,
                    retryDelayNs: 1_200_000_000
                )
                return await handleFailedPostRestartVerification(
                    targetId: result.profile.id,
                    targetLabel: result.profile.label,
                    targetEmail: result.profile.email,
                    verification: postRestartVerification
                )
            case .userCancelledOrTimedOut:
                pendingRestartAction = .switchToProfile(
                    id: result.profile.id,
                    label: result.profile.label,
                    email: result.profile.email
                )
                let msg = "Antigravity stayed open (check for unsaved dialogs). Save and click \"Restart\" to finish switching to \(result.profile.label)."
                accountSwitcherNotice = nil
                accountSwitcherError = msg
                return .requiresRestart(profile: result.profile, reason: msg)
            case .appNotFound:
                pendingRestartAction = nil
                let msg = "Credentials applied for \(result.profile.label). Open Antigravity manually to complete the switch."
                accountSwitcherNotice = msg
                return .requiresRestart(profile: result.profile, reason: msg)
            case .failed(let detail):
                pendingRestartAction = .switchToProfile(
                    id: result.profile.id,
                    label: result.profile.label,
                    email: result.profile.email
                )
                let msg = "Could not restart Antigravity for \(result.profile.label): \(detail)"
                accountSwitcherNotice = nil
                accountSwitcherError = msg
                return .failed(message: msg)
            }
        } catch {
            savedAccounts = accountVault.listProfiles()
            accountSwitcherNotice = nil
            accountSwitcherError = error.localizedDescription
            return .failed(message: error.localizedDescription)
        }
    }

    public func beginAddAccountFlow() async {
        guard !isSwitchingAccount, !isRestartingAntigravity else { return }
        accountSwitcherError = nil
        accountSwitcherNotice = nil
        pendingRestartAction = nil
        accountCredentialStore.clearKeychainDenial()

        let userStatus = await quotaFetcher.fetchUserStatus()
        let agyGroups = snapshot.quotaGroups.filter { $0.providerId == QuotaProviderID.antigravity.rawValue }

        do {
            _ = try accountVault.snapshotCurrentAccount(
                userStatus: userStatus,
                quotaGroups: agyGroups
            )
            savedAccounts = accountVault.listProfiles()
        } catch {
            accountSwitcherError = "Could not back up current account before switching: \(error.localizedDescription)"
            return
        }

        // IMPORTANT: Do NOT call server-side AuthLogout here, as that revokes the backed-up
        // account's OAuth refresh token on Google's servers! Clear ONLY the local Keychain entry
        // and let Antigravity restart cleanly into the Sign-In screen.
        _ = accountVault.clearActiveLocalSession()
        pendingNewAccountRetryWorkItem?.cancel()
        pendingNewAccountRetryCount = 0
        isAwaitingNewAccountLogin = true
        pendingRestartAction = .addNewAccount
        updateAdaptivePollingInterval()
        accountSwitcherNotice = "Current account backed up safely. Click \"Restart Antigravity\" to sign in with your next account (avoid clicking Sign Out inside Antigravity so your saved session stays valid)."
    }

    public func restartAntigravityToApplyPendingAction() async {
        guard !isRestartingAntigravity, !isSwitchingAccount, let action = pendingRestartAction else { return }
        isRestartingAntigravity = true
        accountSwitcherError = nil
        accountCredentialStore.clearKeychainDenial()

        defer {
            isRestartingAntigravity = false
        }

        let vault = accountVault
        let result = await AntigravityAppLifecycle.restartAntigravityApp {
            switch action {
            case .switchToProfile(let profileId, _, _):
                _ = try vault.reapplyVaultSessionToActive(profileId: profileId)
            case .addNewAccount:
                _ = vault.clearActiveLocalSession()
            }
        }

        quotaFetcher.resetCachedConnection()

        switch result {
        case .restarted:
            pendingRestartAction = nil
            savedAccounts = accountVault.listProfiles()
            switch action {
            case .switchToProfile(let profileId, let label, let email):
                accountSwitcherNotice = "Restarted Antigravity — verifying \(label)…"
                let verification = await pollUntilVerifiedAccount(
                    expectedEmail: email,
                    maxAttempts: 12,
                    initialDelayNs: 1_500_000_000,
                    retryDelayNs: 1_200_000_000
                )
                _ = await handleFailedPostRestartVerification(
                    targetId: profileId,
                    targetLabel: label,
                    targetEmail: email,
                    verification: verification
                )
            case .addNewAccount:
                accountSwitcherNotice = "Antigravity restarted. Sign in with your next Google account — OrbitHUD will save it automatically."
                await refreshNow(forceExternal: false)
            }
        case .userCancelledOrTimedOut:
            accountSwitcherError = "Antigravity did not quit in time. Save any open dialogs in Antigravity and click \"Restart\" again."
        case .appNotFound:
            pendingRestartAction = nil
            accountSwitcherNotice = "Credentials applied. Reopen Antigravity manually to complete the switch."
        case .failed(let detail):
            accountSwitcherError = "Could not restart Antigravity: \(detail)"
        }
    }

    public func cancelAddAccountFlow() {
        pendingNewAccountRetryWorkItem?.cancel()
        pendingNewAccountRetryCount = 0
        isAwaitingNewAccountLogin = false
        if case .addNewAccount = pendingRestartAction {
            pendingRestartAction = nil
        }
        accountSwitcherNotice = nil
        updateAdaptivePollingInterval()
    }

    private func scheduleNewAccountCredentialRetry() {
        guard pendingNewAccountRetryCount < 4 else { return }
        pendingNewAccountRetryCount += 1
        pendingNewAccountRetryWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isAwaitingNewAccountLogin else { return }
            Task { @MainActor [weak self] in
                await self?.refreshNow(forceExternal: false)
            }
        }
        pendingNewAccountRetryWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    private func handleConnectedAntigravityAccountSync(
        userStatus: AntigravityUserStatus?,
        liveGroups: [QuotaGroup],
        now: Date,
        userInitiated: Bool
    ) {
        // Never let background polling race with an active account switch or restart
        guard !isSwitchingAccount && !isRestartingAntigravity else {
            return
        }

        let prevEmail = activeAccountStatus?.email ?? activeAccountProfile?.email
        let newEmail = userStatus?.email
        let emailChanged: Bool = {
            guard let newEmail, !newEmail.isEmpty else { return false }
            guard let prevEmail, !prevEmail.isEmpty else { return true }
            return newEmail.caseInsensitiveCompare(prevEmail) != .orderedSame
        }()

        let activeEmailInVault: Bool = {
            guard let newEmail, !newEmail.isEmpty else { return false }
            return savedAccounts.contains { $0.email.caseInsensitiveCompare(newEmail) == .orderedSame }
        }()

        if emailChanged {
            resetAntigravityAlertAndBurnRateState()
            suggestedSwitchTarget = nil
            dismissedSuggestionKey = nil
        }

        if let userStatus {
            activeAccountStatus = userStatus
        }

        if case .switchToProfile(_, let stagedLabel, let stagedEmail) = pendingRestartAction,
           let newEmail, !newEmail.isEmpty {
            if stagedEmail.caseInsensitiveCompare(newEmail) == .orderedSame {
                pendingRestartAction = nil
                accountSwitcherError = nil
                accountSwitcherNotice = "Switched to \(stagedLabel)"
            } else {
                // Antigravity is still running the old session while a switch restart is pending;
                // do not flip vault active flags or overwrite staged credentials until restart completes.
                return
            }
        }

        let shouldReadOSCred = emailChanged || isAwaitingNewAccountLogin || savedAccounts.isEmpty || !activeEmailInVault || userInitiated
        if userInitiated || (isAwaitingNewAccountLogin && (emailChanged || !activeEmailInVault)) {
            accountCredentialStore.clearKeychainDenial()
        }

        let syncResult = accountVault.syncActiveSessionDetailed(
            userStatus: userStatus,
            quotaGroups: liveGroups,
            syncCredentialFromOS: shouldReadOSCred,
            now: now
        )
        savedAccounts = syncResult.profiles

        if isAwaitingNewAccountLogin, let newEmail, !newEmail.isEmpty, (emailChanged || !activeEmailInVault) {
            if syncResult.savedEmailInVault {
                pendingNewAccountRetryWorkItem?.cancel()
                pendingNewAccountRetryCount = 0
                isAwaitingNewAccountLogin = false
                if case .addNewAccount = pendingRestartAction {
                    pendingRestartAction = nil
                }
                accountSwitcherError = nil
                accountSwitcherNotice = "Detected & saved new account: \(newEmail)"
                updateAdaptivePollingInterval()
            } else if case .denied(let status) = syncResult.credentialOutcome {
                pendingNewAccountRetryWorkItem?.cancel()
                isAwaitingNewAccountLogin = false
                accountSwitcherError = "Signed in as \(newEmail), but Keychain access was denied (\(status)). Click Snapshot to grant access and save it."
                updateAdaptivePollingInterval()
            } else {
                accountSwitcherNotice = "Signed in as \(newEmail) — waiting for Keychain session..."
                scheduleNewAccountCredentialRetry()
            }
        } else if !isAwaitingNewAccountLogin, !activeEmailInVault, syncResult.savedEmailInVault, let newEmail, !newEmail.isEmpty {
            accountSwitcherNotice = "Detected & saved account: \(newEmail)"
        }

        evaluateSmartAccountSwitch(now: now)
    }

    private func evaluateSmartAccountSwitch(now: Date) {
        guard accountSwitchMode != .off,
              !isSwitchingAccount,
              !isRestartingAntigravity,
              !isAwaitingNewAccountLogin,
              pendingRestartAction == nil,
              let active = activeAccountProfile else {
            suggestedSwitchTarget = nil
            return
        }

        let activeFiveHourPct = active.effectiveFiveHourPercent(now: now)
        guard activeFiveHourPct <= accountSwitchThresholdPercent else {
            if suggestedSwitchTarget != nil {
                suggestedSwitchTarget = nil
            }
            return
        }

        guard let candidate = AntigravityAccountVault.selectBestStandbyCandidate(
            from: savedAccounts,
            now: now,
            minFiveHourPercent: 15,
            minWeeklyPercent: 10
        ) else {
            suggestedSwitchTarget = nil
            return
        }

        if accountSwitchMode == .auto {
            if let last = lastAutoSwitchAttemptAt, now.timeIntervalSince(last) < 60.0 {
                return
            }
            lastAutoSwitchAttemptAt = now
            Task { [weak self] in
                await self?.switchToAccount(id: candidate.id)
            }
        } else if accountSwitchMode == .suggest {
            let cycleKey = "\(active.id)->\(candidate.id)"
            if dismissedSuggestionKey != cycleKey {
                suggestedSwitchTarget = candidate
            }
        }
    }
}
