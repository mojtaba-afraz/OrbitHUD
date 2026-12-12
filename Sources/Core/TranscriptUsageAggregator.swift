import Foundation

public struct ParsedTranscriptStep: Equatable {
    public let createdAt: Date
    public let model: String
    public let inputTokens: Int
    public let outputTokens: Int
    public let cacheReadTokens: Int

    public init(createdAt: Date, model: String, inputTokens: Int, outputTokens: Int, cacheReadTokens: Int) {
        self.createdAt = createdAt
        self.model = model
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.cacheReadTokens = cacheReadTokens
    }
}

public final class TranscriptUsageAggregator {
    private struct CachedTranscriptFile {
        let modificationDate: Date
        let fileSize: UInt64
        let steps: [ParsedTranscriptStep]
    }

    private let lock = NSLock()
    private var fileCache: [String: CachedTranscriptFile] = [:]
    private var lastSignatureKey: String?
    private var lastSummary: TokenUsageSummary?
    private let brainDirectoryURL: URL

    public init(brainDirectoryURL: URL? = nil) {
        if let brainDirectoryURL {
            self.brainDirectoryURL = brainDirectoryURL
        } else {
            let home = FileManager.default.homeDirectoryForCurrentUser
            self.brainDirectoryURL = home
                .appendingPathComponent(".gemini")
                .appendingPathComponent("antigravity")
                .appendingPathComponent("brain")
        }
    }

    /// Parses the content of a single `transcript.jsonl` file and extracts token steps.
    /// - Parameter fallbackDate: timestamp for steps without a parseable `created_at`. Pass the
    ///   file's modification date so re-parsing never moves old steps into "today".
    public static func parseTranscriptJSONL(_ content: String, fallbackDate: Date = Date()) -> [ParsedTranscriptStep] {
        var steps: [ParsedTranscriptStep] = []
        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let fallbackFormatter = ISO8601DateFormatter()

        for line in content.split(whereSeparator: \.isNewline) {
            // Fast pre-check before JSON deserialization
            guard line.contains("\"input_tokens\"") || line.contains("\"output_tokens\"") else {
                continue
            }
            guard let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }

            let inputTokens = (obj["input_tokens"] as? Int) ?? 0
            let outputTokens = (obj["output_tokens"] as? Int) ?? 0
            let cacheReadTokens = (obj["cache_read_tokens"] as? Int) ?? 0
            guard inputTokens > 0 || outputTokens > 0 || cacheReadTokens > 0 else {
                continue
            }

            let rawModel = (obj["model"] as? String) ?? "unknown"
            var date = fallbackDate
            if let createdStr = obj["created_at"] as? String {
                date = isoFormatter.date(from: createdStr)
                    ?? fallbackFormatter.date(from: createdStr)
                    ?? fallbackDate
            }

            steps.append(
                ParsedTranscriptStep(
                    createdAt: date,
                    model: rawModel,
                    inputTokens: inputTokens,
                    outputTokens: outputTokens,
                    cacheReadTokens: cacheReadTokens
                )
            )
        }
        return steps
    }

    /// Aggregates parsed steps into today's summary, 7-day daily buckets, and per-model breakdown.
    public static func aggregate(
        steps: [ParsedTranscriptStep],
        scannedConversationsCount: Int,
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> TokenUsageSummary {
        let dayFormatter = DateFormatter()
        dayFormatter.calendar = calendar
        dayFormatter.dateFormat = "yyyy-MM-dd"

        let todayKey = dayFormatter.string(from: referenceDate)
        let startOfToday = calendar.startOfDay(for: referenceDate)

        // Pre-populate last 7 days buckets
        var bucketsByKey: [String: DailyTokenBucket] = [:]
        var orderedKeys: [String] = []
        for offset in stride(from: 6, through: 0, by: -1) {
            if let dayDate = calendar.date(byAdding: .day, value: -offset, to: startOfToday) {
                let key = dayFormatter.string(from: dayDate)
                orderedKeys.append(key)
                bucketsByKey[key] = DailyTokenBucket(id: key, date: dayDate)
            }
        }

        var todayInput = 0
        var todayOutput = 0
        var todayCache = 0
        var todaySteps = 0
        var sevenDayTotal = 0

        var modelsByKey: [String: ModelTokenBreakdown] = [:]
        var latestStep: ParsedTranscriptStep?

        for step in steps {
            if latestStep == nil || step.createdAt > latestStep!.createdAt {
                latestStep = step
            }

            let stepKey = dayFormatter.string(from: step.createdAt)
            if stepKey == todayKey {
                todayInput += step.inputTokens
                todayOutput += step.outputTokens
                todayCache += step.cacheReadTokens
                todaySteps += 1
            }

            if var bucket = bucketsByKey[stepKey] {
                bucket.inputTokens += step.inputTokens
                bucket.outputTokens += step.outputTokens
                bucket.cacheReadTokens += step.cacheReadTokens
                bucket.stepCount += 1
                bucketsByKey[stepKey] = bucket
                sevenDayTotal += (step.inputTokens + step.outputTokens + step.cacheReadTokens)

                let readableModel = TokenFormatter.humanReadableModelName(step.model)
                var modelEntry = modelsByKey[readableModel] ?? ModelTokenBreakdown(id: readableModel, modelName: readableModel)
                modelEntry.inputTokens += step.inputTokens
                modelEntry.outputTokens += step.outputTokens
                modelEntry.cacheReadTokens += step.cacheReadTokens
                modelEntry.stepCount += 1
                modelsByKey[readableModel] = modelEntry
            }
        }

        let dailyBuckets = orderedKeys.compactMap { bucketsByKey[$0] }
        let sortedModels = modelsByKey.values.sorted { $0.totalTokens > $1.totalTokens }
        let activeModel = latestStep.map { TokenFormatter.humanReadableModelName($0.model) }

        return TokenUsageSummary(
            todayInputTokens: todayInput,
            todayOutputTokens: todayOutput,
            todayCacheReadTokens: todayCache,
            todayStepCount: todaySteps,
            sevenDayTotalTokens: sevenDayTotal,
            activeModelName: activeModel,
            dailyBuckets: dailyBuckets,
            modelBreakdowns: sortedModels,
            scannedConversationsCount: scannedConversationsCount
        )
    }

    public func collectUsageSummary(referenceDate: Date = Date()) -> TokenUsageSummary {
        let fm = FileManager.default
        var transcriptFiles: [URL] = []

        if let convDirs = try? fm.contentsOfDirectory(
            at: brainDirectoryURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            for dir in convDirs {
                let transcriptURL = dir
                    .appendingPathComponent(".system_generated")
                    .appendingPathComponent("logs")
                    .appendingPathComponent("transcript.jsonl")
                if fm.fileExists(atPath: transcriptURL.path) {
                    transcriptFiles.append(transcriptURL)
                }
            }
        }

        var fileMetaList: [(url: URL, path: String, modDate: Date, fileSize: UInt64)] = []
        fileMetaList.reserveCapacity(transcriptFiles.count)
        var signatureParts: [String] = []
        signatureParts.reserveCapacity(transcriptFiles.count)

        for fileURL in transcriptFiles {
            let path = fileURL.path
            let attrs = try? fm.attributesOfItem(atPath: path)
            let modDate = (attrs?[.modificationDate] as? Date) ?? .distantPast
            let fileSize = (attrs?[.size] as? UInt64) ?? 0
            fileMetaList.append((fileURL, path, modDate, fileSize))
            signatureParts.append("\(path)|\(modDate.timeIntervalSinceReferenceDate)|\(fileSize)")
        }
        signatureParts.sort()

        let dayFormatter = DateFormatter()
        dayFormatter.calendar = .current
        dayFormatter.dateFormat = "yyyy-MM-dd"
        let todayKey = dayFormatter.string(from: referenceDate)
        let signatureKey = todayKey + "\n" + signatureParts.joined(separator: "\n")

        lock.lock()
        if signatureKey == lastSignatureKey, let cachedSummary = lastSummary {
            lock.unlock()
            return cachedSummary
        }
        let activePaths = Set(fileMetaList.map(\.path))
        fileCache = fileCache.filter { activePaths.contains($0.key) }
        let cacheSnapshot = fileCache
        lock.unlock()

        var allSteps: [ParsedTranscriptStep] = []
        var updatedEntries: [String: CachedTranscriptFile] = [:]
        for item in fileMetaList {
            if let cached = cacheSnapshot[item.path],
               cached.modificationDate == item.modDate,
               cached.fileSize == item.fileSize {
                allSteps.append(contentsOf: cached.steps)
                continue
            }

            if let content = try? String(contentsOf: item.url, encoding: .utf8) {
                let parsed = Self.parseTranscriptJSONL(content, fallbackDate: item.modDate)
                updatedEntries[item.path] = CachedTranscriptFile(
                    modificationDate: item.modDate,
                    fileSize: item.fileSize,
                    steps: parsed
                )
                allSteps.append(contentsOf: parsed)
            }
        }

        let summary = Self.aggregate(
            steps: allSteps,
            scannedConversationsCount: transcriptFiles.count,
            referenceDate: referenceDate
        )

        lock.lock()
        for (path, entry) in updatedEntries {
            fileCache[path] = entry
        }
        lastSignatureKey = signatureKey
        lastSummary = summary
        lock.unlock()

        return summary
    }
}
