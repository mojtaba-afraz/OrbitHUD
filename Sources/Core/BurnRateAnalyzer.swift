import Foundation

public struct QuotaHistorySample: Codable, Equatable {
    public let timestamp: Date
    public let remainingFraction: Double
    public let resetTime: Date?

    public init(timestamp: Date, remainingFraction: Double, resetTime: Date? = nil) {
        self.timestamp = timestamp
        self.remainingFraction = min(max(remainingFraction, 0.0), 1.0)
        self.resetTime = resetTime
    }
}

public struct BucketBurnRateInsight: Identifiable, Equatable {
    public let id: String
    public let groupId: String
    public let bucketId: String
    public let groupName: String
    public let providerId: String
    public let window: String
    public let windowLabel: String
    public let remainingPercentage: Int
    public let remainingFraction: Double
    public let burnRatePercentPerHour: Double
    public let estimatedDepletionSeconds: TimeInterval?
    public let resetTime: Date?
    public let willDepleteBeforeReset: Bool
    public let isEstimatedFromWindowAverage: Bool

    public init(
        id: String,
        groupId: String,
        bucketId: String,
        groupName: String,
        providerId: String,
        window: String,
        windowLabel: String,
        remainingPercentage: Int,
        remainingFraction: Double,
        burnRatePercentPerHour: Double,
        estimatedDepletionSeconds: TimeInterval?,
        resetTime: Date?,
        willDepleteBeforeReset: Bool,
        isEstimatedFromWindowAverage: Bool
    ) {
        self.id = id
        self.groupId = groupId
        self.bucketId = bucketId
        self.groupName = groupName
        self.providerId = providerId
        self.window = window
        self.windowLabel = windowLabel
        self.remainingPercentage = remainingPercentage
        self.remainingFraction = remainingFraction
        self.burnRatePercentPerHour = burnRatePercentPerHour
        self.estimatedDepletionSeconds = estimatedDepletionSeconds
        self.resetTime = resetTime
        self.willDepleteBeforeReset = willDepleteBeforeReset
        self.isEstimatedFromWindowAverage = isEstimatedFromWindowAverage
    }

    public var formattedBurnRate: String {
        if burnRatePercentPerHour < 0.1 {
            return "Idle"
        }
        let posix = Locale(identifier: "en_US_POSIX")
        if burnRatePercentPerHour >= 10 {
            return String(format: "%.0f%%/hr", locale: posix, burnRatePercentPerHour)
        }
        return String(format: "%.1f%%/hr", locale: posix, burnRatePercentPerHour)
    }

    public func formattedRunway(relativeTo now: Date = Date()) -> String {
        if remainingPercentage <= 0 {
            return "Depleted"
        }
        guard burnRatePercentPerHour >= 0.1, let ttd = estimatedDepletionSeconds else {
            return "Idle"
        }
        if !willDepleteBeforeReset && resetTime != nil {
            return "Safe until reset"
        }
        return "~\(Self.formatCompactDuration(ttd)) left"
    }

    public static func formatCompactDuration(_ seconds: TimeInterval) -> String {
        let total = max(Int(seconds.rounded()), 60)
        let days = total / 86_400
        let hours = (total % 86_400) / 3_600
        let minutes = (total % 3_600) / 60
        if days > 0 {
            return hours > 0 ? "\(days)d \(hours)h" : "\(days)d"
        } else if hours > 0 {
            return minutes > 0 ? "\(hours)h \(minutes)m" : "\(hours)h"
        } else {
            return "\(max(minutes, 1))m"
        }
    }
}

/// Rolling quota history store & deterministic burn-rate / time-to-depletion calculator.
public final class QuotaBurnRateTracker {
    private var samplesByBucket: [String: [QuotaHistorySample]] = [:]
    private let historyFileURL: URL?
    private let maxAgeSeconds: TimeInterval = 24 * 3600
    private let maxSamplesPerBucket: Int = 400

    public init(historyFileURL: URL? = QuotaBurnRateTracker.defaultHistoryURL, loadExisting: Bool = true) {
        self.historyFileURL = historyFileURL
        if loadExisting {
            load()
        }
    }

    public static var defaultHistoryURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        let dir = appSupport.appendingPathComponent("AntigravityUsageWidget", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("quota_history.json")
    }

    public static func nominalWindowDurationSeconds(for window: String) -> TimeInterval? {
        switch window.lowercased() {
        case "5h", "5hr", "five_hour": return 5 * 3600
        case "daily", "1d": return 24 * 3600
        case "weekly", "7d": return 7 * 24 * 3600
        case "monthly", "30d": return 30 * 24 * 3600
        default: return nil
        }
    }

    @discardableResult
    public func clearSamples(forGroupIds groupIds: Set<String>, persist: Bool = true) -> Bool {
        guard !groupIds.isEmpty else { return false }
        var didMutate = false
        for key in Array(samplesByBucket.keys) {
            if let sep = key.range(of: "::") {
                let groupId = String(key[..<sep.lowerBound])
                if groupIds.contains(groupId) {
                    samplesByBucket.removeValue(forKey: key)
                    didMutate = true
                }
            }
        }
        if didMutate && persist {
            save()
        }
        return didMutate
    }

    @discardableResult
    public func record(groups: [QuotaGroup], now: Date = Date(), persist: Bool = true) -> Bool {
        let cutoff = now.addingTimeInterval(-maxAgeSeconds)
        var didMutate = false

        for group in groups {
            for bucket in group.buckets {
                let key = PrimaryQuotaResolver.bucketKey(groupId: group.id, bucketId: bucket.id)
                var list = (samplesByBucket[key] ?? []).filter { $0.timestamp >= cutoff }

                if let last = list.last {
                    // Detect quota reset cycle jump
                    let jumpedUp = (bucket.remainingFraction - last.remainingFraction) > 0.05
                    let resetShifted: Bool = {
                        guard let oldReset = last.resetTime, let newReset = bucket.resetTime else {
                            return false
                        }
                        return newReset.timeIntervalSince(oldReset) > 600
                    }()

                    if jumpedUp || resetShifted {
                        list = [QuotaHistorySample(timestamp: now, remainingFraction: bucket.remainingFraction, resetTime: bucket.resetTime)]
                        samplesByBucket[key] = list
                        didMutate = true
                        continue
                    }

                    let elapsed = now.timeIntervalSince(last.timestamp)
                    let fracChanged = abs(bucket.remainingFraction - last.remainingFraction) >= 0.0005
                    if !fracChanged && elapsed < 60 {
                        samplesByBucket[key] = list
                        continue
                    }
                }

                list.append(
                    QuotaHistorySample(
                        timestamp: now,
                        remainingFraction: bucket.remainingFraction,
                        resetTime: bucket.resetTime
                    )
                )
                if list.count > maxSamplesPerBucket {
                    list = Array(list.suffix(maxSamplesPerBucket))
                }
                samplesByBucket[key] = list
                didMutate = true
            }
        }

        if didMutate && persist {
            save()
        }
        return didMutate
    }

    public func computeInsights(for groups: [QuotaGroup], now: Date = Date()) -> [BucketBurnRateInsight] {
        var insights: [BucketBurnRateInsight] = []

        for group in groups {
            for bucket in group.buckets {
                let key = PrimaryQuotaResolver.bucketKey(groupId: group.id, bucketId: bucket.id)
                let samples = samplesByBucket[key] ?? []
                let (rate, isWindowAvg) = computeBurnRatePercentPerHour(
                    bucket: bucket,
                    samples: samples,
                    now: now
                )

                let ttd: TimeInterval? = {
                    guard rate >= 0.1 else { return nil }
                    if bucket.remainingFraction <= 0 { return 0 }
                    let hoursRemaining = (bucket.remainingFraction * 100.0) / rate
                    return min(hoursRemaining * 3600.0, 365 * 86_400)
                }()

                let willDepleteBeforeReset: Bool = {
                    guard let ttd else { return false }
                    if bucket.remainingFraction <= 0 { return true }
                    if let reset = bucket.resetTime {
                        let untilReset = reset.timeIntervalSince(now)
                        if untilReset > 0 {
                            return ttd < (untilReset - 60)
                        }
                    }
                    return ttd < 5 * 3600
                }()

                insights.append(
                    BucketBurnRateInsight(
                        id: key,
                        groupId: group.id,
                        bucketId: bucket.id,
                        groupName: group.displayName,
                        providerId: group.providerId,
                        window: bucket.window,
                        windowLabel: bucket.windowLabel,
                        remainingPercentage: bucket.remainingPercentage,
                        remainingFraction: bucket.remainingFraction,
                        burnRatePercentPerHour: rate,
                        estimatedDepletionSeconds: ttd,
                        resetTime: bucket.resetTime,
                        willDepleteBeforeReset: willDepleteBeforeReset,
                        isEstimatedFromWindowAverage: isWindowAvg
                    )
                )
            }
        }

        return insights.sorted { a, b in
            if a.willDepleteBeforeReset != b.willDepleteBeforeReset {
                return a.willDepleteBeforeReset && !b.willDepleteBeforeReset
            }
            if abs(a.burnRatePercentPerHour - b.burnRatePercentPerHour) > 0.25 {
                return a.burnRatePercentPerHour > b.burnRatePercentPerHour
            }
            return a.remainingFraction < b.remainingFraction
        }
    }

    private func computeBurnRatePercentPerHour(
        bucket: QuotaBucket,
        samples: [QuotaHistorySample],
        now: Date
    ) -> (rate: Double, isWindowAvg: Bool) {
        let rollingCutoff = now.addingTimeInterval(-2 * 3600)
        let recent = samples.filter { $0.timestamp >= rollingCutoff && $0.timestamp <= now }

        if let anchor = recent.first {
            let elapsed = now.timeIntervalSince(anchor.timestamp)
            let drop = anchor.remainingFraction - bucket.remainingFraction
            if elapsed >= 300 || (elapsed >= 120 && drop >= 0.005) {
                let rate = max(0, (drop * 100.0) / (elapsed / 3600.0))
                return (rate, false)
            }
        }

        // Fallback: cycle-average burn rate when fresh launch has < 5m of local history
        if bucket.remainingFraction < 0.99,
           let resetTime = bucket.resetTime,
           let nominal = Self.nominalWindowDurationSeconds(for: bucket.window) {
            let timeUntilReset = resetTime.timeIntervalSince(now)
            if timeUntilReset > 0 && timeUntilReset < nominal {
                let elapsedInCycle = nominal - timeUntilReset
                if elapsedInCycle >= 600 {
                    let usedPercent = (1.0 - bucket.remainingFraction) * 100.0
                    let rate = usedPercent / (elapsedInCycle / 3600.0)
                    return (max(0, rate), true)
                }
            }
        }

        return (0, false)
    }

    public func encodeHistoryData() -> Data? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try? encoder.encode(samplesByBucket)
    }

    public func writeHistoryData(_ data: Data) {
        guard let url = historyFileURL else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    public func save() {
        if let data = encodeHistoryData() {
            writeHistoryData(data)
        }
    }

    public func load() {
        guard let url = historyFileURL, let data = try? Data(contentsOf: url) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode([String: [QuotaHistorySample]].self, from: data) {
            samplesByBucket = decoded
        }
    }
}
