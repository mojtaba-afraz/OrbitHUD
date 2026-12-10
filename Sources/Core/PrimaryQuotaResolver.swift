import Foundation

/// Selection strategy for the Menu Bar / System Tray quota indicator.
public enum PrimaryQuotaSelection: Equatable, Hashable, Codable {
    /// One item per enabled provider: that provider's lowest *usable* bucket.
    case lowestPerProvider
    /// A single item: the lowest usable bucket across all providers.
    case autoLowest
    case pinned(bucketKey: String)

    public static let lowestPerProviderStorageValue = "per_provider"
    public static let autoLowestStorageValue = "auto_lowest"
    public static let pinnedPrefix = "pinned:"
    public static let defaultSelection: PrimaryQuotaSelection = .lowestPerProvider

    public var storageValue: String {
        switch self {
        case .lowestPerProvider:
            return Self.lowestPerProviderStorageValue
        case .autoLowest:
            return Self.autoLowestStorageValue
        case .pinned(let key):
            return "\(Self.pinnedPrefix)\(key)"
        }
    }

    public init(storageValue: String?) {
        guard let raw = storageValue?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            self = Self.defaultSelection
            return
        }
        if raw == Self.lowestPerProviderStorageValue {
            self = .lowestPerProvider
            return
        }
        if raw == Self.autoLowestStorageValue {
            self = .autoLowest
            return
        }
        if raw.hasPrefix(Self.pinnedPrefix) {
            let key = String(raw.dropFirst(Self.pinnedPrefix.count))
            if !key.isEmpty {
                self = .pinned(bucketKey: key)
                return
            }
        }
        self = Self.defaultSelection
    }

    /// Reads the stored selection, migrating the v1 value: `auto_lowest` used to be the only automatic
    /// option, so it becomes the new per-provider default. Pinned choices are kept.
    public var isPinnedSelection: Bool {
        if case .pinned = self { return true }
        return false
    }

    public static func migrated(v2: String?, v1: String?) -> PrimaryQuotaSelection {
        if let v2, !v2.isEmpty { return PrimaryQuotaSelection(storageValue: v2) }
        // v1 only knew single-number modes (auto lowest or one pin). The per-provider strip
        // supersedes both, so every v1 value starts on it; a pin can be re-chosen in Settings.
        _ = v1
        return .lowestPerProvider
    }
}

/// Which quota window the automatic menu bar modes look at.
public enum MenuBarWindowPreference: String, CaseIterable, Identifiable, Sendable {
    case lowest
    case fiveHour = "5h"
    case weekly

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .lowest: return "Lowest"
        case .fiveHour: return "5h"
        case .weekly: return "Weekly"
        }
    }

    /// Unknown stored values fall back to the default instead of failing.
    public static func sanitized(_ raw: String?) -> MenuBarWindowPreference {
        raw.flatMap(MenuBarWindowPreference.init(rawValue:)) ?? .lowest
    }

    public func matches(_ window: String) -> Bool {
        switch self {
        case .lowest: return true
        case .fiveHour: return PrimaryQuotaResolver.windowPriorityRank(window) == 0
        case .weekly: return PrimaryQuotaResolver.windowPriorityRank(window) == 2
        }
    }
}

public struct PrimaryQuotaOption: Identifiable, Equatable, Hashable {
    public let id: String // storageValue ("pinned:<groupId>::<bucketId>")
    public let bucketKey: String
    public let label: String
    public let shortTitle: String
    public let providerId: String

    public init(id: String, bucketKey: String, label: String, shortTitle: String, providerId: String) {
        self.id = id
        self.bucketKey = bucketKey
        self.label = label
        self.shortTitle = shortTitle
        self.providerId = providerId
    }
}

public struct ResolvedPrimaryQuota: Equatable {
    public let percentage: Int
    public let remainingFraction: Double
    public let shortTitle: String
    public let fullLabel: String
    public let providerId: String
    public let bucketKey: String
    public let isPinned: Bool
    public let isFallback: Bool
    /// Every candidate bucket is at 0% — show the reset countdown instead of a useless "0%".
    public let isExhausted: Bool
    public let resetTime: Date?

    public init(
        percentage: Int,
        remainingFraction: Double,
        shortTitle: String,
        fullLabel: String,
        providerId: String,
        bucketKey: String,
        isPinned: Bool,
        isFallback: Bool,
        isExhausted: Bool = false,
        resetTime: Date? = nil
    ) {
        self.isExhausted = isExhausted
        self.resetTime = resetTime
        self.percentage = percentage
        self.remainingFraction = remainingFraction
        self.shortTitle = shortTitle
        self.fullLabel = fullLabel
        self.providerId = providerId
        self.bucketKey = bucketKey
        self.isPinned = isPinned
        self.isFallback = isFallback
    }
}

/// Deterministic resolver for the primary quota metric displayed in the macOS Menu Bar.
public enum PrimaryQuotaResolver {
    public static func bucketKey(groupId: String, bucketId: String) -> String {
        "\(groupId)::\(bucketId)"
    }

    public static func shortWindowTag(for window: String) -> String {
        let lower = window.lowercased()
        switch lower {
        case "5h", "5hr", "five_hour": return "5h"
        case "daily", "1d": return "1d"
        case "weekly", "7d": return "Wk"
        case "monthly", "30d": return "Mo"
        default: return window.isEmpty ? "" : window
        }
    }

    public static func windowPriorityRank(_ window: String) -> Int {
        switch window.lowercased() {
        case "5h", "5hr", "five_hour": return 0
        case "daily", "1d": return 1
        case "weekly", "7d": return 2
        case "monthly", "30d": return 3
        default: return 4
        }
    }

    public static func availableOptions(
        groups: [QuotaGroup],
        enabledProviders: Set<QuotaProviderID>
    ) -> [PrimaryQuotaOption] {
        let multiProvider = enabledProviders.count > 1
        var options: [PrimaryQuotaOption] = []

        for group in groups {
            guard let pid = QuotaProviderID(rawValue: group.providerId),
                  enabledProviders.contains(pid) else {
                continue
            }
            let prefix = multiProvider ? "[\(pid.shortBadge)] " : ""
            let sortedBuckets = group.buckets.sorted {
                windowPriorityRank($0.window) < windowPriorityRank($1.window)
            }
            for bucket in sortedBuckets {
                let key = bucketKey(groupId: group.id, bucketId: bucket.id)
                let tag = shortWindowTag(for: bucket.window)
                let windowSuffix = tag.isEmpty ? bucket.windowLabel : tag
                let label = "\(prefix)\(group.displayName) — \(windowSuffix)"
                let shortTitle = tag.isEmpty ? group.displayName : "\(group.displayName) \(tag)"
                options.append(
                    PrimaryQuotaOption(
                        id: PrimaryQuotaSelection.pinned(bucketKey: key).storageValue,
                        bucketKey: key,
                        label: label,
                        shortTitle: shortTitle,
                        providerId: group.providerId
                    )
                )
            }
        }
        return options
    }

    /// A bucket at 0% carries no actionable information ("it's used up"), so automatic picks skip it.
    public static let exhaustedThreshold = 0.005

    /// Keeps only the buckets of the chosen window. A provider without any bucket of that
    /// window (e.g. credit-based ones) keeps all of its buckets so it never disappears.
    public static func restrict(_ groups: [QuotaGroup], to window: MenuBarWindowPreference) -> [QuotaGroup] {
        guard window != .lowest else { return groups }
        let filtered = groups.compactMap { group -> QuotaGroup? in
            let buckets = group.buckets.filter { window.matches($0.window) }
            guard !buckets.isEmpty else { return nil }
            return QuotaGroup(id: group.id, providerId: group.providerId, displayName: group.displayName, description: group.description, buckets: buckets)
        }
        return filtered.isEmpty ? groups : filtered
    }

    public static func isUsable(_ bucket: QuotaBucket) -> Bool {
        bucket.remainingFraction > exhaustedThreshold
    }

    /// Lowest *usable* bucket among `groups` (ties prefer shorter windows). If every bucket is used up,
    /// returns the one that resets first, flagged as exhausted.
    public static func lowestUsable(in groups: [QuotaGroup]) -> (group: QuotaGroup, bucket: QuotaBucket, isExhausted: Bool)? {
        var best: (group: QuotaGroup, bucket: QuotaBucket)?
        var soonestExhausted: (group: QuotaGroup, bucket: QuotaBucket)?

        for group in groups {
            for bucket in group.buckets {
                if isUsable(bucket) {
                    guard let current = best else {
                        best = (group, bucket)
                        continue
                    }
                    let diff = bucket.remainingFraction - current.bucket.remainingFraction
                    if diff < -0.0001
                        || (abs(diff) <= 0.0001 && windowPriorityRank(bucket.window) < windowPriorityRank(current.bucket.window)) {
                        best = (group, bucket)
                    }
                } else {
                    guard let current = soonestExhausted else {
                        soonestExhausted = (group, bucket)
                        continue
                    }
                    let a = bucket.resetTime ?? .distantFuture
                    let b = current.bucket.resetTime ?? .distantFuture
                    if a < b { soonestExhausted = (group, bucket) }
                }
            }
        }

        if let best { return (best.group, best.bucket, false) }
        if let soonestExhausted { return (soonestExhausted.group, soonestExhausted.bucket, true) }
        return nil
    }

    static func build(
        group: QuotaGroup,
        bucket: QuotaBucket,
        isPinned: Bool,
        isFallback: Bool,
        isExhausted: Bool
    ) -> ResolvedPrimaryQuota {
        let tag = shortWindowTag(for: bucket.window)
        let shortTitle = tag.isEmpty ? group.displayName : "\(group.displayName) \(tag)"
        let fullLabel = "\(group.displayName) (\(bucket.windowLabel))"
        return ResolvedPrimaryQuota(
            percentage: bucket.remainingPercentage,
            remainingFraction: bucket.remainingFraction,
            shortTitle: shortTitle,
            fullLabel: fullLabel,
            providerId: group.providerId,
            bucketKey: bucketKey(groupId: group.id, bucketId: bucket.id),
            isPinned: isPinned,
            isFallback: isFallback,
            isExhausted: isExhausted,
            resetTime: bucket.resetTime
        )
    }

    private static func candidateGroups(
        groups: [QuotaGroup],
        enabledProviders: Set<QuotaProviderID>,
        hiddenGroupIds: Set<String>
    ) -> (visible: [QuotaGroup], enabled: [QuotaGroup]) {
        let enabledGroups = groups.filter { group in
            guard let pid = QuotaProviderID(rawValue: group.providerId) else { return false }
            return enabledProviders.contains(pid)
        }
        return (enabledGroups.filter { !hiddenGroupIds.contains($0.id) }, enabledGroups)
    }

    public static func resolve(
        groups: [QuotaGroup],
        selection: PrimaryQuotaSelection,
        enabledProviders: Set<QuotaProviderID>,
        hiddenGroupIds: Set<String>
    ) -> ResolvedPrimaryQuota? {
        let pools = candidateGroups(groups: groups, enabledProviders: enabledProviders, hiddenGroupIds: hiddenGroupIds)

        if case .pinned(let targetKey) = selection {
            // Check visible groups first, then enabled groups (in case user pinned a model they hid from Bento)
            for pool in [pools.visible, pools.enabled] {
                for group in pool {
                    if let bucket = group.buckets.first(where: { bucketKey(groupId: group.id, bucketId: $0.id) == targetKey }) {
                        return build(group: group, bucket: bucket, isPinned: true, isFallback: false, isExhausted: !isUsable(bucket))
                    }
                }
            }
        }

        // Auto Lowest (or fallback if pinned bucket is currently absent)
        let candidatePool = pools.visible.isEmpty ? pools.enabled : pools.visible
        guard let winner = lowestUsable(in: candidatePool) else { return nil }
        let wasPinnedMissing: Bool = {
            if case .pinned = selection { return true }
            return false
        }()
        return build(group: winner.group, bucket: winner.bucket, isPinned: false, isFallback: wasPinnedMissing, isExhausted: winner.isExhausted)
    }

    /// One item per enabled provider (in `providerOrder`) that has quota data.
    public static func resolvePerProvider(
        groups: [QuotaGroup],
        enabledProviders: Set<QuotaProviderID>,
        providerOrder: [QuotaProviderID],
        hiddenGroupIds: Set<String>,
        window: MenuBarWindowPreference = .lowest
    ) -> [ResolvedPrimaryQuota] {
        let pools = candidateGroups(groups: groups, enabledProviders: enabledProviders, hiddenGroupIds: hiddenGroupIds)
        let order = providerOrder.filter { enabledProviders.contains($0) }
            + enabledProviders.filter { !providerOrder.contains($0) }.sorted { $0.rawValue < $1.rawValue }

        return order.compactMap { pid in
            // A provider whose groups are all hidden is deliberately left out of the menu bar.
            let pool = restrict(pools.visible.filter { $0.providerId == pid.rawValue }, to: window)
            guard let winner = lowestUsable(in: pool) else { return nil }
            return build(group: winner.group, bucket: winner.bucket, isPinned: false, isFallback: false, isExhausted: winner.isExhausted)
        }
    }
}
