import Foundation

public struct AntigravityUserStatus: Codable, Equatable, Sendable {
    public let email: String
    public let name: String
    public let plan: String
    public let profilePictureUrl: String

    public init(
        email: String,
        name: String = "",
        plan: String = "Free",
        profilePictureUrl: String = ""
    ) {
        self.email = email.trimmingCharacters(in: .whitespacesAndNewlines)
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.plan = plan.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Free" : plan.trimmingCharacters(in: .whitespacesAndNewlines)
        self.profilePictureUrl = profilePictureUrl.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public enum AccountSwitchMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case off = "off"
    case suggest = "suggest"
    case auto = "auto"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .off: return "Off"
        case .suggest: return "Suggest (1-Click)"
        case .auto: return "Auto-Switch"
        }
    }

    public var subtitle: String {
        switch self {
        case .off: return "Manual switching only"
        case .suggest: return "Show 1-click switch banner when 5h quota drops low"
        case .auto: return "Automatically switch to highest ready backup account"
        }
    }

    public static func sanitized(_ raw: String?) -> AccountSwitchMode {
        guard let raw, let parsed = AccountSwitchMode(rawValue: raw) else {
            return .off
        }
        return parsed
    }
}

public enum AccountIconPreset: String, CaseIterable, Codable, Identifiable, Sendable {
    case briefcase = "briefcase.fill"
    case house = "house.fill"
    case terminal = "terminal.fill"
    case bolt = "bolt.fill"
    case rocket = "paperplane.fill"
    case crown = "crown.fill"
    case sparkles = "sparkles"
    case star = "star.fill"
    case flame = "flame.fill"
    case shield = "shield.fill"
    case globe = "globe"
    case gradcap = "graduationcap.fill"
    case cpu = "cpu.fill"
    case folder = "folder.fill"
    case leaf = "leaf.fill"
    case heart = "heart.fill"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .briefcase: return "Work"
        case .house: return "Home"
        case .terminal: return "Dev"
        case .bolt: return "Fast"
        case .rocket: return "Launch"
        case .crown: return "VIP"
        case .sparkles: return "AI"
        case .star: return "Star"
        case .flame: return "Hot"
        case .shield: return "Safe"
        case .globe: return "Web"
        case .gradcap: return "Study"
        case .cpu: return "Core"
        case .folder: return "Project"
        case .leaf: return "Eco"
        case .heart: return "Fav"
        }
    }
}

public enum AccountColorPreset: String, CaseIterable, Codable, Identifiable, Sendable {
    case emerald = "emerald"
    case cyan = "cyan"
    case indigo = "indigo"
    case amber = "amber"
    case rose = "rose"
    case slate = "slate"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .emerald: return "Emerald"
        case .cyan: return "Cyan"
        case .indigo: return "Indigo"
        case .amber: return "Amber"
        case .rose: return "Rose"
        case .slate: return "Slate"
        }
    }
}

public enum AccountProfileStatus: String, Codable, Equatable, Sendable {
    case active = "active"
    case ready = "ready"
    case cooldown = "cooldown"
    case needsRelogin = "needs_relogin"

    public var displayTitle: String {
        switch self {
        case .active: return "Active"
        case .ready: return "Ready"
        case .cooldown: return "Cooldown"
        case .needsRelogin: return "Re-login"
        }
    }
}

public struct AntigravityAccountProfile: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public var providerId: String
    public var label: String
    public var iconName: String?
    public var iconColor: String?
    public var email: String
    public var name: String
    public var plan: String
    public var profilePictureUrl: String
    public var isActive: Bool
    public var fiveHourFraction: Double
    public var fiveHourResetTime: Date?
    public var weeklyFraction: Double
    public var weeklyResetTime: Date?
    public var needsRelogin: Bool
    public var lastQuotaCheck: Date?
    public let addedAt: Date

    public init(
        id: String,
        providerId: String = "antigravity",
        label: String,
        iconName: String? = nil,
        iconColor: String? = nil,
        email: String,
        name: String = "",
        plan: String = "Free",
        profilePictureUrl: String = "",
        isActive: Bool = false,
        fiveHourFraction: Double = 1.0,
        fiveHourResetTime: Date? = nil,
        weeklyFraction: Double = 1.0,
        weeklyResetTime: Date? = nil,
        needsRelogin: Bool = false,
        lastQuotaCheck: Date? = nil,
        addedAt: Date = Date()
    ) {
        self.id = id
        self.providerId = providerId
        self.label = label
        let trimmedIcon = iconName?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.iconName = (trimmedIcon?.isEmpty == false) ? trimmedIcon : nil
        let trimmedColor = iconColor?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.iconColor = (trimmedColor?.isEmpty == false) ? trimmedColor : nil
        self.email = email
        self.name = name
        self.plan = plan
        self.profilePictureUrl = profilePictureUrl
        self.isActive = isActive
        self.fiveHourFraction = min(max(fiveHourFraction, 0.0), 1.0)
        self.fiveHourResetTime = fiveHourResetTime
        self.weeklyFraction = min(max(weeklyFraction, 0.0), 1.0)
        self.weeklyResetTime = weeklyResetTime
        self.needsRelogin = needsRelogin
        self.lastQuotaCheck = lastQuotaCheck
        self.addedAt = addedAt
    }

    public func effectiveFiveHourFraction(now: Date = Date()) -> Double {
        if let reset = fiveHourResetTime, reset <= now, fiveHourFraction < 1.0 {
            return 1.0
        }
        return min(max(fiveHourFraction, 0.0), 1.0)
    }

    public func effectiveWeeklyFraction(now: Date = Date()) -> Double {
        if let reset = weeklyResetTime, reset <= now, weeklyFraction < 1.0 {
            return 1.0
        }
        return min(max(weeklyFraction, 0.0), 1.0)
    }

    public func effectiveFiveHourPercent(now: Date = Date()) -> Int {
        Int((effectiveFiveHourFraction(now: now) * 100.0).rounded())
    }

    public func effectiveWeeklyPercent(now: Date = Date()) -> Int {
        Int((effectiveWeeklyFraction(now: now) * 100.0).rounded())
    }

    public func formattedResetCountdown(for resetTime: Date?, now: Date = Date()) -> String {
        guard let resetTime else { return "Ready" }
        let diff = resetTime.timeIntervalSince(now)
        if diff <= 0 {
            return "Ready (Refilled)"
        }
        let totalMinutes = Int(diff / 60.0)
        let days = totalMinutes / (60 * 24)
        let hours = (totalMinutes % (60 * 24)) / 60
        let mins = totalMinutes % 60
        if days > 0 {
            return "Resets in \(days)d \(hours)h"
        } else if hours > 0 {
            return "Resets in \(hours)h \(mins)m"
        } else {
            return "Resets in \(max(mins, 1))m"
        }
    }

    public func computedStatus(now: Date = Date()) -> AccountProfileStatus {
        if needsRelogin {
            return .needsRelogin
        }
        if isActive {
            return .active
        }
        let fhPct = effectiveFiveHourPercent(now: now)
        let wkPct = effectiveWeeklyPercent(now: now)
        let fhExpired = fiveHourResetTime.map { $0 <= now } ?? true
        let wkExpired = weeklyResetTime.map { $0 <= now } ?? true
        if fhPct == 0 || (!fhExpired && fhPct < 10) || wkPct == 0 || (!wkExpired && wkPct < 10) {
            return .cooldown
        }
        return .ready
    }

    public var displayInitials: String {
        let source = name.isEmpty ? label : name
        let cleaned = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = cleaned.first else { return "A" }
        return String(first).uppercased()
    }

    /// Usability tier for ranking accounts by how worthwhile they are to use right now:
    /// 0 = healthy usable (`5h >= 10%` and `weekly >= 10%`)
    /// 1 = low-headroom usable (`1%..9%` on either limit)
    /// 2 = depleted cooldown (`0%` on 5h or weekly)
    /// 3 = needs re-login
    public func usabilityTier(now: Date = Date()) -> Int {
        if needsRelogin { return 3 }
        let fhPct = effectiveFiveHourPercent(now: now)
        let wkPct = effectiveWeeklyPercent(now: now)
        if fhPct == 0 || wkPct == 0 { return 2 }
        if fhPct < 10 || wkPct < 10 { return 1 }
        return 0
    }

    /// Deterministic "use right now" score combining bottleneck headroom `min(5h, weekly)`
    /// with reset-window urgency (prioritizing healthy accounts whose weekly or 5h quota
    /// will reset soonest so unused capacity is not wasted).
    public func worthwhilenessScore(now: Date = Date()) -> Double {
        let tier = usabilityTier(now: now)
        if tier == 3 { return -1_000_000.0 }

        let fhFrac = effectiveFiveHourFraction(now: now)
        let wkFrac = effectiveWeeklyFraction(now: now)
        let usable = min(fhFrac, wkFrac)

        if tier == 2 {
            // Among depleted cooldown accounts, rank by soonest blocking reset time
            var soonestBlockingSecs = Double.greatestFiniteMagnitude
            if effectiveFiveHourPercent(now: now) == 0,
               let fhReset = fiveHourResetTime, fhReset > now {
                soonestBlockingSecs = min(soonestBlockingSecs, fhReset.timeIntervalSince(now))
            }
            if effectiveWeeklyPercent(now: now) == 0,
               let wkReset = weeklyResetTime, wkReset > now {
                soonestBlockingSecs = min(soonestBlockingSecs, wkReset.timeIntervalSince(now))
            }
            if soonestBlockingSecs < Double.greatestFiniteMagnitude {
                return -100.0 - (soonestBlockingSecs / 86_400.0)
            }
            return -50_000.0 + fhFrac + wkFrac
        }

        // Healthy or low-headroom usable accounts
        let baseCapacity = (usable * 45.0) + (fhFrac * 15.0)

        var weeklyUrgencyBonus = 0.0
        if usable >= 0.15, let wkReset = weeklyResetTime, wkReset > now {
            let hoursLeft = wkReset.timeIntervalSince(now) / 3600.0
            let expiringFactor = max(0.0, 1.0 - (hoursLeft / 168.0))
            weeklyUrgencyBonus = expiringFactor * 28.0
            if hoursLeft <= 24.0 && usable >= 0.20 {
                weeklyUrgencyBonus += 10.0
            }
        }

        var fiveHourUrgencyBonus = 0.0
        if fhFrac >= 0.25, wkFrac >= 0.20, let fhReset = fiveHourResetTime, fhReset > now {
            let minsLeft = fhReset.timeIntervalSince(now) / 60.0
            let expiringFactor = max(0.0, 1.0 - (minsLeft / 300.0))
            fiveHourUrgencyBonus = expiringFactor * 20.0
        }

        let tierOffset = tier == 0 ? 100.0 : 0.0
        return tierOffset + baseCapacity + weeklyUrgencyBonus + fiveHourUrgencyBonus
    }

    public static func ranksHigherForCurrentUse(
        _ lhs: AntigravityAccountProfile,
        _ rhs: AntigravityAccountProfile,
        now: Date = Date()
    ) -> Bool {
        let lhsTier = lhs.usabilityTier(now: now)
        let rhsTier = rhs.usabilityTier(now: now)
        if lhsTier != rhsTier {
            return lhsTier < rhsTier
        }
        let lhsScore = lhs.worthwhilenessScore(now: now)
        let rhsScore = rhs.worthwhilenessScore(now: now)
        if abs(lhsScore - rhsScore) > 0.001 {
            return lhsScore > rhsScore
        }
        let lhsUsable = min(lhs.effectiveFiveHourFraction(now: now), lhs.effectiveWeeklyFraction(now: now))
        let rhsUsable = min(rhs.effectiveFiveHourFraction(now: now), rhs.effectiveWeeklyFraction(now: now))
        if abs(lhsUsable - rhsUsable) > 0.001 {
            return lhsUsable > rhsUsable
        }
        if lhs.isActive != rhs.isActive {
            return lhs.isActive && !rhs.isActive
        }
        return lhs.label.localizedCaseInsensitiveCompare(rhs.label) == .orderedAscending
    }
}

public enum AccountSwitchOutcome: Equatable {
    case switched(profile: AntigravityAccountProfile, reloadedViaCDP: Bool)
    case requiresRestart(profile: AntigravityAccountProfile, reason: String)
    case alreadyActive(profile: AntigravityAccountProfile)
    case failed(message: String)
}

public enum PendingAntigravityRestartAction: Equatable, Sendable {
    case switchToProfile(id: String, label: String, email: String)
    case addNewAccount
}

public enum AntigravityAccountError: LocalizedError, Equatable {
    case keychainDenied(OSStatus)
    case noActiveSession
    case profileNotFound
    case missingVaultSession
    case sessionEmailMismatch(expected: String, actual: String)
    case cannotDeleteActive
    case writeFailed(String)
    case switchInProgress

    public var errorDescription: String? {
        switch self {
        case .keychainDenied(let status):
            return "macOS Keychain access was denied (status \(status)). Click \"Always Allow\" on the Keychain prompt, or click Snapshot after an app update to refresh this account's vault entry."
        case .noActiveSession:
            return "No active Antigravity Google session found in Keychain. Sign in inside Antigravity first."
        case .profileNotFound:
            return "The selected account profile was not found in the vault."
        case .missingVaultSession:
            return "Saved session for this account is missing or corrupted. Please re-login with this account."
        case .sessionEmailMismatch(let expected, let actual):
            return "Saved session mismatch: expected \(expected), but the credential belongs to \(actual). Use Add Account to sign into \(expected) again and refresh its vault session."
        case .cannotDeleteActive:
            return "Cannot delete the currently active account. Switch to another account first."
        case .writeFailed(let detail):
            return "Failed to update Antigravity credentials: \(detail)"
        case .switchInProgress:
            return "An account switch is already in progress. Please wait a moment."
        }
    }
}

public struct AccountUsageBreakdownItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let label: String
    public let iconName: String?
    public let iconColor: String?
    public let email: String
    public let plan: String
    public let isActive: Bool
    public let isRecommended: Bool
    public let status: AccountProfileStatus
    public let fiveHourFraction: Double
    public let fiveHourPercent: Int
    public let weeklyFraction: Double
    public let weeklyPercent: Int
    public let fiveHourResetCountdown: String
    public let fiveHourShortReset: String?

    public init(
        id: String,
        label: String,
        iconName: String? = nil,
        iconColor: String? = nil,
        email: String,
        plan: String,
        isActive: Bool,
        isRecommended: Bool = false,
        status: AccountProfileStatus,
        fiveHourFraction: Double,
        fiveHourPercent: Int,
        weeklyFraction: Double,
        weeklyPercent: Int,
        fiveHourResetCountdown: String,
        fiveHourShortReset: String?
    ) {
        self.id = id
        self.label = label
        self.iconName = iconName
        self.iconColor = iconColor
        self.email = email
        self.plan = plan
        self.isActive = isActive
        self.isRecommended = isRecommended
        self.status = status
        self.fiveHourFraction = fiveHourFraction
        self.fiveHourPercent = fiveHourPercent
        self.weeklyFraction = weeklyFraction
        self.weeklyPercent = weeklyPercent
        self.fiveHourResetCountdown = fiveHourResetCountdown
        self.fiveHourShortReset = fiveHourShortReset
    }
}

public struct AggregatedAccountsUsage: Equatable, Sendable {
    public let totalAccounts: Int
    public let activeCount: Int
    public let readyCount: Int
    public let cooldownCount: Int
    public let needsReloginCount: Int
    public let usableAccountsCount: Int
    public let fiveHourRemainingSum: Double
    public let weeklyRemainingSum: Double
    public let fiveHourAverageFraction: Double
    public let weeklyAverageFraction: Double
    public let fiveHourAveragePercent: Int
    public let weeklyAveragePercent: Int
    public let fiveHourTotalPercent: Int
    public let weeklyTotalPercent: Int
    public let maxTotalPercent: Int
    public let nextFiveHourResetTime: Date?
    public let nextWeeklyResetTime: Date?
    public let accounts: [AccountUsageBreakdownItem]

    public init(
        totalAccounts: Int,
        activeCount: Int,
        readyCount: Int,
        cooldownCount: Int,
        needsReloginCount: Int,
        usableAccountsCount: Int,
        fiveHourRemainingSum: Double,
        weeklyRemainingSum: Double,
        fiveHourAverageFraction: Double,
        weeklyAverageFraction: Double,
        fiveHourAveragePercent: Int,
        weeklyAveragePercent: Int,
        fiveHourTotalPercent: Int,
        weeklyTotalPercent: Int,
        maxTotalPercent: Int,
        nextFiveHourResetTime: Date?,
        nextWeeklyResetTime: Date?,
        accounts: [AccountUsageBreakdownItem]
    ) {
        self.totalAccounts = totalAccounts
        self.activeCount = activeCount
        self.readyCount = readyCount
        self.cooldownCount = cooldownCount
        self.needsReloginCount = needsReloginCount
        self.usableAccountsCount = usableAccountsCount
        self.fiveHourRemainingSum = fiveHourRemainingSum
        self.weeklyRemainingSum = weeklyRemainingSum
        self.fiveHourAverageFraction = fiveHourAverageFraction
        self.weeklyAverageFraction = weeklyAverageFraction
        self.fiveHourAveragePercent = fiveHourAveragePercent
        self.weeklyAveragePercent = weeklyAveragePercent
        self.fiveHourTotalPercent = fiveHourTotalPercent
        self.weeklyTotalPercent = weeklyTotalPercent
        self.maxTotalPercent = maxTotalPercent
        self.nextFiveHourResetTime = nextFiveHourResetTime
        self.nextWeeklyResetTime = nextWeeklyResetTime
        self.accounts = accounts
    }

    public static func compute(
        from profiles: [AntigravityAccountProfile],
        now: Date = Date()
    ) -> AggregatedAccountsUsage? {
        guard !profiles.isEmpty else { return nil }

        let totalAccounts = profiles.count
        var activeCount = 0
        var readyCount = 0
        var cooldownCount = 0
        var needsReloginCount = 0
        var usableAccountsCount = 0
        var fiveHourRemainingSum = 0.0
        var weeklyRemainingSum = 0.0
        var nextFiveHourResetTime: Date? = nil
        var nextWeeklyResetTime: Date? = nil
        var breakdownItems: [AccountUsageBreakdownItem] = []
        breakdownItems.reserveCapacity(totalAccounts)

        let sortedProfiles = profiles.sorted {
            AntigravityAccountProfile.ranksHigherForCurrentUse($0, $1, now: now)
        }
        let bestUsableId = sortedProfiles.first(where: { $0.usabilityTier(now: now) == 0 })?.id

        for profile in sortedProfiles {
            let status = profile.computedStatus(now: now)
            let fhFrac = profile.effectiveFiveHourFraction(now: now)
            let wkFrac = profile.effectiveWeeklyFraction(now: now)
            let fhPct = profile.effectiveFiveHourPercent(now: now)
            let wkPct = profile.effectiveWeeklyPercent(now: now)

            switch status {
            case .active: activeCount += 1
            case .ready: readyCount += 1
            case .cooldown: cooldownCount += 1
            case .needsRelogin: needsReloginCount += 1
            }

            if !profile.needsRelogin && fhPct > 0 && wkPct > 0 {
                usableAccountsCount += 1
            }

            if !profile.needsRelogin {
                fiveHourRemainingSum += fhFrac
                weeklyRemainingSum += wkFrac

                if fhFrac < 1.0, let fhReset = profile.fiveHourResetTime, fhReset > now {
                    if let currentNext = nextFiveHourResetTime {
                        if fhReset < currentNext { nextFiveHourResetTime = fhReset }
                    } else {
                        nextFiveHourResetTime = fhReset
                    }
                }

                if wkFrac < 1.0, let wkReset = profile.weeklyResetTime, wkReset > now {
                    if let currentNext = nextWeeklyResetTime {
                        if wkReset < currentNext { nextWeeklyResetTime = wkReset }
                    } else {
                        nextWeeklyResetTime = wkReset
                    }
                }
            }

            let shortReset = fhFrac < 1.0
                ? formatCompactDuration(until: profile.fiveHourResetTime, relativeTo: now)
                : nil

            breakdownItems.append(
                AccountUsageBreakdownItem(
                    id: profile.id,
                    label: profile.label,
                    iconName: profile.iconName,
                    iconColor: profile.iconColor,
                    email: profile.email,
                    plan: profile.plan,
                    isActive: profile.isActive,
                    isRecommended: (profile.id == bestUsableId),
                    status: status,
                    fiveHourFraction: fhFrac,
                    fiveHourPercent: fhPct,
                    weeklyFraction: wkFrac,
                    weeklyPercent: wkPct,
                    fiveHourResetCountdown: profile.formattedResetCountdown(for: profile.fiveHourResetTime, now: now),
                    fiveHourShortReset: shortReset
                )
            )
        }

        let denom = Double(totalAccounts)
        let fhAvgFrac = min(max(fiveHourRemainingSum / denom, 0.0), 1.0)
        let wkAvgFrac = min(max(weeklyRemainingSum / denom, 0.0), 1.0)

        return AggregatedAccountsUsage(
            totalAccounts: totalAccounts,
            activeCount: activeCount,
            readyCount: readyCount,
            cooldownCount: cooldownCount,
            needsReloginCount: needsReloginCount,
            usableAccountsCount: usableAccountsCount,
            fiveHourRemainingSum: fiveHourRemainingSum,
            weeklyRemainingSum: weeklyRemainingSum,
            fiveHourAverageFraction: fhAvgFrac,
            weeklyAverageFraction: wkAvgFrac,
            fiveHourAveragePercent: Int((fhAvgFrac * 100.0).rounded()),
            weeklyAveragePercent: Int((wkAvgFrac * 100.0).rounded()),
            fiveHourTotalPercent: Int((fiveHourRemainingSum * 100.0).rounded()),
            weeklyTotalPercent: Int((weeklyRemainingSum * 100.0).rounded()),
            maxTotalPercent: totalAccounts * 100,
            nextFiveHourResetTime: nextFiveHourResetTime,
            nextWeeklyResetTime: nextWeeklyResetTime,
            accounts: breakdownItems
        )
    }

    public static func formatAccountUnits(_ value: Double) -> String {
        let rounded = (value * 10.0).rounded() / 10.0
        let intVal = Int(rounded)
        if abs(rounded - Double(intVal)) < 0.05 {
            return "\(intVal)"
        }
        return String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), rounded)
    }

    public var formattedFiveHourPool: String {
        "\(Self.formatAccountUnits(fiveHourRemainingSum))/\(totalAccounts)"
    }

    public var formattedWeeklyPool: String {
        "\(Self.formatAccountUnits(weeklyRemainingSum))/\(totalAccounts)"
    }

    public static func formatCompactDuration(until resetTime: Date?, relativeTo now: Date = Date()) -> String? {
        guard let resetTime else { return nil }
        let totalSeconds = Int(resetTime.timeIntervalSince(now))
        guard totalSeconds > 0 else { return nil }
        let totalMinutes = totalSeconds / 60
        let days = totalMinutes / (60 * 24)
        let hours = (totalMinutes % (60 * 24)) / 60
        let mins = totalMinutes % 60
        if days > 0 {
            return hours > 0 ? "\(days)d \(hours)h" : "\(days)d"
        } else if hours > 0 {
            return mins > 0 ? "\(hours)h \(mins)m" : "\(hours)h"
        } else {
            return "\(max(mins, 1))m"
        }
    }

    public func formattedNextFiveHourReset(relativeTo now: Date = Date()) -> String? {
        Self.formatCompactDuration(until: nextFiveHourResetTime, relativeTo: now)
    }

    public func formattedNextWeeklyReset(relativeTo now: Date = Date()) -> String? {
        Self.formatCompactDuration(until: nextWeeklyResetTime, relativeTo: now)
    }
}
