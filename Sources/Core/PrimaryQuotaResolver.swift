import Foundation

/// Selection strategy for the Menu Bar / System Tray primary quota indicator.
public enum PrimaryQuotaSelection: Equatable, Hashable, Codable {
    case autoLowest
    case pinned(bucketKey: String)

    public static let autoLowestStorageValue = "auto_lowest"
    public static let pinnedPrefix = "pinned:"

    public var storageValue: String {
        switch self {
        case .autoLowest:
            return Self.autoLowestStorageValue
        case .pinned(let key):
            return "\(Self.pinnedPrefix)\(key)"
        }
    }

    public init(storageValue: String?) {
        guard let raw = storageValue?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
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
        self = .autoLowest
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

    public init(
        percentage: Int,
        remainingFraction: Double,
        shortTitle: String,
        fullLabel: String,
        providerId: String,
        bucketKey: String,
        isPinned: Bool,
        isFallback: Bool
    ) {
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

    public static func resolve(
        groups: [QuotaGroup],
        selection: PrimaryQuotaSelection,
        enabledProviders: Set<QuotaProviderID>,
        hiddenGroupIds: Set<String>
    ) -> ResolvedPrimaryQuota? {
        let enabledGroups = groups.filter { group in
            guard let pid = QuotaProviderID(rawValue: group.providerId) else { return false }
            return enabledProviders.contains(pid)
        }
        let visibleGroups = enabledGroups.filter { !hiddenGroupIds.contains($0.id) }

        func buildResolved(
            group: QuotaGroup,
            bucket: QuotaBucket,
            isPinned: Bool,
            isFallback: Bool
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
                isFallback: isFallback
            )
        }

        if case .pinned(let targetKey) = selection {
            // Check visible groups first, then enabled groups (in case user pinned a model they hid from Bento)
            for pool in [visibleGroups, enabledGroups] {
                for group in pool {
                    if let bucket = group.buckets.first(where: { bucketKey(groupId: group.id, bucketId: $0.id) == targetKey }) {
                        return buildResolved(group: group, bucket: bucket, isPinned: true, isFallback: false)
                    }
                }
            }
        }

        // Auto Lowest (or fallback if pinned bucket is currently absent)
        let candidatePool = visibleGroups.isEmpty ? enabledGroups : visibleGroups
        var best: (group: QuotaGroup, bucket: QuotaBucket, index: Int)? = nil
        var idx = 0

        for group in candidatePool {
            for bucket in group.buckets {
                defer { idx += 1 }
                guard let current = best else {
                    best = (group, bucket, idx)
                    continue
                }
                let diff = bucket.remainingFraction - current.bucket.remainingFraction
                if diff < -0.0001 {
                    best = (group, bucket, idx)
                } else if abs(diff) <= 0.0001 {
                    let newRank = windowPriorityRank(bucket.window)
                    let curRank = windowPriorityRank(current.bucket.window)
                    if newRank < curRank {
                        best = (group, bucket, idx)
                    }
                }
            }
        }

        guard let winner = best else { return nil }
        let wasPinnedMissing: Bool = {
            if case .pinned = selection { return true }
            return false
        }()
        return buildResolved(
            group: winner.group,
            bucket: winner.bucket,
            isPinned: false,
            isFallback: wasPinnedMissing
        )
    }
}
