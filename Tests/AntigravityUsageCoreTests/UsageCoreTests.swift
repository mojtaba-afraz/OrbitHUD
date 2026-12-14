import XCTest
#if canImport(AntigravityUsageCore)
@testable import AntigravityUsageCore
#endif

final class UsageCoreTests: XCTestCase {
    // MARK: - LanguageServerQuotaFetcher

    func testParseRetrieveUserQuotaSummaryJSON() {
        let jsonString = """
        {"response":{"groups":[{"displayName":"Gemini Models","buckets":[{"bucketId":"gemini-weekly","displayName":"Weekly Limit Remaining","window":"weekly","remainingFraction":0.7424301,"resetTime":"2026-11-29T12:45:02Z"},{"bucketId":"gemini-5h","displayName":"Five Hour Limit Remaining","window":"5h","remainingFraction":0.44642693,"resetTime":"2026-11-23T14:10:34Z"}]},{"displayName":"Claude and GPT models","buckets":[{"bucketId":"3p-weekly","displayName":"Weekly Limit Remaining","window":"weekly","remainingFraction":1,"resetTime":"2026-11-30T10:59:39Z"},{"bucketId":"3p-5h","displayName":"Five Hour Limit Remaining","window":"5h","remainingFraction":1,"resetTime":"2026-11-23T15:59:39Z"}]},{"displayName":"Gemini 4 Argon","buckets":[{"bucketId":"gemini-argon-wtu-weekly","displayName":"Gemini 4 Argon Weekly Limit","window":"weekly","remainingFraction":0.9263821,"resetTime":"2026-11-30T09:58:45Z"}]}]}}
        """
        let data = jsonString.data(using: .utf8)!
        let groups = LanguageServerQuotaFetcher.parseRetrieveUserQuotaSummaryJSON(data)
        XCTAssertNotNil(groups)
        XCTAssertEqual(groups?.count, 3)
        XCTAssertEqual(groups?[0].displayName, "Gemini Models")
        XCTAssertEqual(groups?[0].buckets[0].remainingPercentage, 74)
        XCTAssertEqual(groups?[0].buckets[1].remainingPercentage, 45)
        XCTAssertEqual(groups?[1].displayName, "Claude and GPT models")
        XCTAssertEqual(groups?[1].buckets[0].remainingPercentage, 100)
        XCTAssertEqual(groups?[2].displayName, "Gemini 4 Argon")
        XCTAssertEqual(groups?[2].buckets[0].remainingPercentage, 93)
    }

    func testClassifyQuotaResponseAuthRequired() {
        let emptyGroups = Data(#"{"response":{"groups":[]}}"#.utf8)
        XCTAssertEqual(
            LanguageServerQuotaFetcher.classifyQuotaResponse(statusCode: 200, data: emptyGroups),
            .authRequired(message: "Not signed in to Antigravity")
        )

        let unauthBody = Data(#"{"code":"UNAUTHENTICATED","message":"User is not signed in"}"#.utf8)
        XCTAssertEqual(
            LanguageServerQuotaFetcher.classifyQuotaResponse(statusCode: 200, data: unauthBody),
            .authRequired(message: "Not signed in to Antigravity")
        )

        let http401 = Data("{}".utf8)
        XCTAssertEqual(
            LanguageServerQuotaFetcher.classifyQuotaResponse(statusCode: 401, data: http401),
            .authRequired(message: "Not signed in to Antigravity")
        )

        let serverErr = Data(#"{"error":"internal"}"#.utf8)
        XCTAssertNil(
            LanguageServerQuotaFetcher.classifyQuotaResponse(statusCode: 500, data: serverErr)
        )
    }

    // MARK: - TokenFormatter

    func testTokenFormatterFormat() {
        XCTAssertEqual(TokenFormatter.format(0), "0")
        XCTAssertEqual(TokenFormatter.format(42), "42")
        XCTAssertEqual(TokenFormatter.format(999), "999")
        XCTAssertEqual(TokenFormatter.format(1_000), "1.0K")
        XCTAssertEqual(TokenFormatter.format(1_500), "1.5K")
        XCTAssertEqual(TokenFormatter.format(50_000), "50.0K")
        XCTAssertEqual(TokenFormatter.format(125_400), "125.4K")
        XCTAssertEqual(TokenFormatter.format(999_949), "999.9K")
        XCTAssertEqual(TokenFormatter.format(1_000_000), "1.0M")
        XCTAssertEqual(TokenFormatter.format(2_500_000), "2.5M")
    }

    func testTokenFormatterHumanReadableModelName() {
        XCTAssertEqual(TokenFormatter.humanReadableModelName("gemini-4-argon"), "Gemini 4 Argon")
        XCTAssertEqual(TokenFormatter.humanReadableModelName("gemini-2.5-pro"), "Gemini Pro")
        XCTAssertEqual(TokenFormatter.humanReadableModelName("gemini-2.5-flash-lite"), "Gemini Flash Lite")
        XCTAssertEqual(TokenFormatter.humanReadableModelName("gemini-2.5-flash"), "Gemini Flash")
        XCTAssertEqual(TokenFormatter.humanReadableModelName("claude-3-7-sonnet"), "Claude Sonnet")
        XCTAssertEqual(TokenFormatter.humanReadableModelName("claude-4-opus"), "Claude Opus")
        XCTAssertEqual(TokenFormatter.humanReadableModelName("custom_model-v1"), "Custom Model V1")
    }

    // MARK: - ClaudeCodeQuotaFetcher

    func testClaudeCodeParseAccessTokenVariants() {
        let nestedOauth = #"{"claudeAiOauth":{"accessToken":"  sk-ant-oat01-abc  "}}"#
        XCTAssertEqual(ClaudeCodeQuotaFetcher.parseAccessToken(from: nestedOauth), "sk-ant-oat01-abc")

        let genericOauth = #"{"oauth":{"access_token":"sk-ant-oat01-xyz"}}"#
        XCTAssertEqual(ClaudeCodeQuotaFetcher.parseAccessToken(from: genericOauth), "sk-ant-oat01-xyz")

        let topLevel = #"{"accessToken":"sk-ant-top-123"}"#
        XCTAssertEqual(ClaudeCodeQuotaFetcher.parseAccessToken(from: topLevel), "sk-ant-top-123")

        XCTAssertNil(ClaudeCodeQuotaFetcher.parseAccessToken(from: #"{"claudeAiOauth":{"accessToken":"   "}}"#))
        XCTAssertNil(ClaudeCodeQuotaFetcher.parseAccessToken(from: "not-json"))
    }

    func testClaudeCodeParseUsageJSON() {
        let jsonString = """
        {
          "five_hour": { "utilization": 33.0, "resets_at": "2026-11-23T14:00:00.500Z" },
          "seven_day": { "utilization": 1.0, "resets_at": "2026-11-29T11:00:00Z" },
          "seven_day_sonnet": { "utilization": 10.0, "resetsAt": "2026-11-29T11:00:00Z" },
          "seven_day_opus": { "utilization": 50.0, "resets_at": "2026-11-29T11:00:00Z" }
        }
        """
        let groups = ClaudeCodeQuotaFetcher.parseUsageJSON(Data(jsonString.utf8))
        XCTAssertNotNil(groups)
        XCTAssertEqual(groups?.count, 3)

        let primary = groups?[0]
        XCTAssertEqual(primary?.id, "claude-code::primary")
        XCTAssertEqual(primary?.providerId, "claude-code")
        XCTAssertEqual(primary?.buckets.count, 2)
        XCTAssertEqual(primary?.buckets[0].window, "5h")
        XCTAssertEqual(primary?.buckets[0].remainingPercentage, 67)
        XCTAssertNotNil(primary?.buckets[0].resetTime)
        XCTAssertEqual(primary?.buckets[1].window, "weekly")
        XCTAssertEqual(primary?.buckets[1].remainingPercentage, 99)
        XCTAssertNotNil(primary?.buckets[1].resetTime)

        XCTAssertEqual(groups?[1].id, "claude-code::sonnet")
        XCTAssertEqual(groups?[1].buckets[0].remainingPercentage, 90)
        XCTAssertEqual(groups?[2].id, "claude-code::opus")
        XCTAssertEqual(groups?[2].buckets[0].remainingPercentage, 50)

        XCTAssertNil(ClaudeCodeQuotaFetcher.parseUsageJSON(Data("{}".utf8)))
        XCTAssertNil(ClaudeCodeQuotaFetcher.parseUsageJSON(Data("invalid".utf8)))
    }

    // MARK: - CodexQuotaFetcher

    func testCodexParseCredentialsVariants() {
        let nested = #"{"tokens":{"access_token":"codex-tok-1","account_id":"acct_123"}}"#
        let parsed1 = CodexQuotaFetcher.parseCredentials(from: nested)
        XCTAssertEqual(parsed1?.accessToken, "codex-tok-1")
        XCTAssertEqual(parsed1?.accountId, "acct_123")

        let camel = #"{"tokens":{"accessToken":"codex-tok-2","accountId":"acct_456"}}"#
        let parsed2 = CodexQuotaFetcher.parseCredentials(from: camel)
        XCTAssertEqual(parsed2?.accessToken, "codex-tok-2")
        XCTAssertEqual(parsed2?.accountId, "acct_456")

        let envStyle = #"{"OPENAI_ACCESS_TOKEN":"  codex-tok-3  "}"#
        let parsed3 = CodexQuotaFetcher.parseCredentials(from: envStyle)
        XCTAssertEqual(parsed3?.accessToken, "codex-tok-3")
        XCTAssertNil(parsed3?.accountId)

        XCTAssertNil(CodexQuotaFetcher.parseCredentials(from: #"{"tokens":{"access_token":""}}"#))
        XCTAssertNil(CodexQuotaFetcher.parseCredentials(from: "bad-json"))
    }

    func testCodexParseUsageJSON() {
        let refNow = Date(timeIntervalSince1970: 1_760_000_000)
        let jsonString = """
        {
          "plan_type": "Plus",
          "rate_limit": {
            "primary_window": {
              "used_percent": 25.0,
              "limit_window_seconds": 18000,
              "reset_after_seconds": 7200
            },
            "secondary_window": {
              "used_percent": 40.0,
              "limit_window_seconds": 604800,
              "reset_at": 1760604800000
            }
          }
        }
        """
        let groups = CodexQuotaFetcher.parseUsageJSON(Data(jsonString.utf8), now: refNow)
        XCTAssertNotNil(groups)
        XCTAssertEqual(groups?.count, 1)
        XCTAssertEqual(groups?[0].id, "codex::primary")
        XCTAssertEqual(groups?[0].providerId, "codex")
        XCTAssertEqual(groups?[0].displayName, "Codex CLI (Plus)")
        XCTAssertEqual(groups?[0].buckets.count, 2)

        XCTAssertEqual(groups?[0].buckets[0].window, "5h")
        XCTAssertEqual(groups?[0].buckets[0].remainingPercentage, 75)
        XCTAssertEqual(groups?[0].buckets[0].resetTime?.timeIntervalSince1970 ?? 0, 1_760_007_200, accuracy: 0.5)

        XCTAssertEqual(groups?[0].buckets[1].window, "weekly")
        XCTAssertEqual(groups?[0].buckets[1].remainingPercentage, 60)
        XCTAssertEqual(groups?[0].buckets[1].resetTime?.timeIntervalSince1970 ?? 0, 1_760_604_800, accuracy: 0.5)

        // Post-reset regression: 5h reset to 0% used (100% left), weekly at 1% used (must be 99% left, not 0%)
        let postResetJson = """
        {
          "plan_type": "Plus",
          "rate_limit": {
            "primary_window": {
              "used_percent": 0,
              "limit_window_seconds": 18000,
              "reset_after_seconds": 18000
            },
            "secondary_window": {
              "used_percent": 1,
              "limit_window_seconds": 604800,
              "reset_after_seconds": 604800
            }
          }
        }
        """
        let postResetGroups = CodexQuotaFetcher.parseUsageJSON(Data(postResetJson.utf8), now: refNow)
        XCTAssertEqual(postResetGroups?[0].buckets[0].remainingPercentage, 100)
        XCTAssertEqual(postResetGroups?[0].buckets[1].remainingPercentage, 99)

        // Daily window & missing plan_type
        let dailyJson = """
        {
          "rateLimit": {
            "primaryWindow": {
              "usedPercent": 20,
              "window_seconds": 86400,
              "reset_at": 1760086400
            }
          }
        }
        """
        let dailyGroups = CodexQuotaFetcher.parseUsageJSON(Data(dailyJson.utf8), now: refNow)
        XCTAssertEqual(dailyGroups?[0].displayName, "Codex CLI")
        XCTAssertEqual(dailyGroups?[0].buckets[0].window, "daily")
        XCTAssertEqual(dailyGroups?[0].buckets[0].remainingPercentage, 80)

        XCTAssertNil(CodexQuotaFetcher.parseUsageJSON(Data("{}".utf8), now: refNow))
        XCTAssertNil(CodexQuotaFetcher.parseUsageJSON(Data("not-json".utf8), now: refNow))
    }

    // MARK: - TranscriptUsageAggregator

    func testParseTranscriptJSONL() {
        let jsonl = """
        {"type":"USER_INPUT","content":"hello"}
        {"created_at":"2026-11-23T10:15:30.250Z","model":"gemini-2.5-pro","input_tokens":1200,"output_tokens":300,"cache_read_tokens":500}
        {"created_at":"2026-11-23T11:00:00Z","input_tokens":0,"output_tokens":0,"cache_read_tokens":0}
        not valid json with "input_tokens"
        {"created_at":"2026-11-23T12:00:00Z","output_tokens":450}
        """

        let steps = TranscriptUsageAggregator.parseTranscriptJSONL(jsonl)
        XCTAssertEqual(steps.count, 2)

        XCTAssertEqual(steps[0].model, "gemini-2.5-pro")
        XCTAssertEqual(steps[0].inputTokens, 1200)
        XCTAssertEqual(steps[0].outputTokens, 300)
        XCTAssertEqual(steps[0].cacheReadTokens, 500)

        XCTAssertEqual(steps[1].model, "unknown")
        XCTAssertEqual(steps[1].inputTokens, 0)
        XCTAssertEqual(steps[1].outputTokens, 450)
        XCTAssertEqual(steps[1].cacheReadTokens, 0)
    }

    func testAggregateTranscriptSteps() {
        var utcCalendar = Calendar(identifier: .gregorian)
        utcCalendar.timeZone = TimeZone(secondsFromGMT: 0)!

        let iso = ISO8601DateFormatter()
        let refDate = iso.date(from: "2026-11-23T15:00:00Z")!
        let todayEarly = iso.date(from: "2026-11-23T09:00:00Z")!
        let todayLate = iso.date(from: "2026-11-23T14:30:00Z")!
        let threeDaysAgo = iso.date(from: "2026-11-20T12:00:00Z")!
        let tenDaysAgo = iso.date(from: "2026-11-13T12:00:00Z")!

        let steps: [ParsedTranscriptStep] = [
            ParsedTranscriptStep(createdAt: todayEarly, model: "gemini-2.5-pro", inputTokens: 1000, outputTokens: 200, cacheReadTokens: 300),
            ParsedTranscriptStep(createdAt: todayLate, model: "claude-3-7-sonnet", inputTokens: 4000, outputTokens: 500, cacheReadTokens: 500),
            ParsedTranscriptStep(createdAt: threeDaysAgo, model: "gemini-2.5-pro", inputTokens: 2000, outputTokens: 1000, cacheReadTokens: 0),
            ParsedTranscriptStep(createdAt: tenDaysAgo, model: "gemini-2.5-flash", inputTokens: 99_999, outputTokens: 0, cacheReadTokens: 0),
        ]

        let summary = TranscriptUsageAggregator.aggregate(
            steps: steps,
            scannedConversationsCount: 2,
            referenceDate: refDate,
            calendar: utcCalendar
        )

        XCTAssertEqual(summary.scannedConversationsCount, 2)
        XCTAssertEqual(summary.todayInputTokens, 5000)
        XCTAssertEqual(summary.todayOutputTokens, 700)
        XCTAssertEqual(summary.todayCacheReadTokens, 800)
        XCTAssertEqual(summary.todayTotalTokens, 6500)
        XCTAssertEqual(summary.todayStepCount, 2)
        // 7-day total excludes tenDaysAgo: 1500 + 5000 + 3000 = 9500
        XCTAssertEqual(summary.sevenDayTotalTokens, 9500)
        XCTAssertEqual(summary.dailyBuckets.count, 7)
        XCTAssertEqual(summary.dailyBuckets.last?.id, "2026-11-23")
        XCTAssertEqual(summary.dailyBuckets.last?.totalTokens, 6500)
        // Latest step is todayLate (claude-3-7-sonnet -> Claude Sonnet)
        XCTAssertEqual(summary.activeModelName, "Claude Sonnet")
        // Sorted descending by totalTokens: Claude Sonnet (5000) > Gemini Pro (4500)
        XCTAssertEqual(summary.modelBreakdowns.count, 2)
        XCTAssertEqual(summary.modelBreakdowns[0].modelName, "Claude Sonnet")
        XCTAssertEqual(summary.modelBreakdowns[0].totalTokens, 5000)
        XCTAssertEqual(summary.modelBreakdowns[1].modelName, "Gemini Pro")
        XCTAssertEqual(summary.modelBreakdowns[1].totalTokens, 4500)
    }

    func testCollectUsageSummaryFromTempBrainDirectory() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("orbithud-transcript-test-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tempRoot) }

        let logsDir = tempRoot
            .appendingPathComponent("conv-1")
            .appendingPathComponent(".system_generated")
            .appendingPathComponent("logs")
        try fm.createDirectory(at: logsDir, withIntermediateDirectories: true)

        let iso = ISO8601DateFormatter()
        let refDate = iso.date(from: "2026-11-23T12:00:00Z")!
        let transcriptURL = logsDir.appendingPathComponent("transcript.jsonl")
        let content = """
        {"created_at":"2026-11-23T10:00:00Z","model":"gemini-4-argon","input_tokens":20000,"output_tokens":5000,"cache_read_tokens":25000}
        """
        try content.write(to: transcriptURL, atomically: true, encoding: .utf8)

        let aggregator = TranscriptUsageAggregator(brainDirectoryURL: tempRoot)
        let first = aggregator.collectUsageSummary(referenceDate: refDate)
        XCTAssertEqual(first.scannedConversationsCount, 1)
        XCTAssertEqual(first.todayTotalTokens, 50_000)
        XCTAssertEqual(TokenFormatter.format(first.todayTotalTokens), "50.0K")
        XCTAssertEqual(first.activeModelName, "Gemini 4 Argon")

        // Second call hits fileCache and returns identical summary
        let second = aggregator.collectUsageSummary(referenceDate: refDate)
        XCTAssertEqual(second, first)
    }

    // MARK: - AutoUpdater

    func testAutoUpdaterSemverComparison() {
        XCTAssertEqual(AutoUpdater.parseSemver("v1.2.5").0, 1)
        XCTAssertEqual(AutoUpdater.parseSemver("v1.2.5").1, 2)
        XCTAssertEqual(AutoUpdater.parseSemver("v1.2.5").2, 5)
        XCTAssertEqual(AutoUpdater.parseSemver("1.3.0-beta.1").1, 3)

        XCTAssertGreaterThan(AutoUpdater.compareSemver("v1.2.6", "1.2.5"), 0)
        XCTAssertGreaterThan(AutoUpdater.compareSemver("1.10.0", "1.2.9"), 0)
        XCTAssertGreaterThan(AutoUpdater.compareSemver("2.0.0", "1.9.9"), 0)
        XCTAssertEqual(AutoUpdater.compareSemver("v1.2.5", "1.2.5"), 0)
        XCTAssertLessThan(AutoUpdater.compareSemver("1.2.4", "1.2.5"), 0)
    }

    func testAutoUpdaterAssetAndChecksumSelection() {
        let dmg = UpdateAssetInfo(name: "OrbitHUD-macOS.dmg", downloadURL: URL(string: "https://example.com/a.dmg")!)
        let zip = UpdateAssetInfo(name: "OrbitHUD-macOS.zip", downloadURL: URL(string: "https://example.com/a.zip")!)
        let exe = UpdateAssetInfo(name: "OrbitHUD-Windows-Setup.exe", downloadURL: URL(string: "https://example.com/a.exe")!)
        let sums = UpdateAssetInfo(name: "SHA256SUMS.txt", downloadURL: URL(string: "https://example.com/SHA256SUMS.txt")!)

        XCTAssertEqual(AutoUpdater.selectMacOSAsset(from: [dmg, exe, zip, sums]), zip)
        XCTAssertEqual(AutoUpdater.selectChecksumAsset(from: [dmg, exe, zip, sums]), sums)
        XCTAssertNil(AutoUpdater.selectMacOSAsset(from: [dmg, exe, sums]))
        XCTAssertNil(AutoUpdater.selectChecksumAsset(from: [dmg, exe, zip]))
    }

    func testAutoUpdaterParseSha256Sums() {
        let validA = String(repeating: "a", count: 64)
        let validB = String(repeating: "B", count: 64)
        let text = """
        # Release checksums
        \(validA)  OrbitHUD-macOS.zip
        \(validB) *./dist/OrbitHUD-Windows-Setup.exe
        not-a-hash  ignored.bin
        """
        let parsed = AutoUpdater.parseSha256Sums(text)
        XCTAssertEqual(parsed["OrbitHUD-macOS.zip"], validA)
        XCTAssertEqual(parsed["OrbitHUD-Windows-Setup.exe"], validB.lowercased())
        XCTAssertNil(parsed["ignored.bin"])
    }

    func testAutoUpdaterVerifyFileSha256() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("orbithud-sha-test-\(UUID().uuidString)")
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        // Known SHA256 of "hello orbit"
        let payload = Data("hello orbit".utf8)
        let validFile = tempDir.appendingPathComponent("valid.zip")
        try payload.write(to: validFile)
        let expected = try AutoUpdater.computeFileSha256(at: validFile)
        XCTAssertEqual(expected.count, 64)

        // Matching hash succeeds and keeps file
        let verified = try AutoUpdater.verifyFileSha256(at: validFile, expectedHash: expected.uppercased())
        XCTAssertEqual(verified, expected)
        XCTAssertTrue(fm.fileExists(atPath: validFile.path))

        // Mismatched hash throws and deletes file
        let badFile = tempDir.appendingPathComponent("tampered.zip")
        try payload.write(to: badFile)
        let wrongHash = String(repeating: "0", count: 64)
        XCTAssertThrowsError(try AutoUpdater.verifyFileSha256(at: badFile, expectedHash: wrongHash)) { err in
            if case AutoUpdaterError.checksumMismatch = err {
                // expected
            } else {
                XCTFail("Expected checksumMismatch, got \(err)")
            }
        }
        XCTAssertFalse(fm.fileExists(atPath: badFile.path))

        // Invalid hash format throws and deletes file
        let invalidFmtFile = tempDir.appendingPathComponent("invalidfmt.zip")
        try payload.write(to: invalidFmtFile)
        XCTAssertThrowsError(try AutoUpdater.verifyFileSha256(at: invalidFmtFile, expectedHash: "xyz")) { err in
            XCTAssertEqual(err as? AutoUpdaterError, .invalidChecksumFormat)
        }
        XCTAssertFalse(fm.fileExists(atPath: invalidFmtFile.path))
    }

    func testAutoUpdaterBuildMacOSInstallScript() {
        let script = AutoUpdater.buildMacOSInstallScript(
            downloadedZipPath: "/tmp/my dir/Orbit's.zip",
            extractDir: "/tmp/extract 1",
            targetAppPath: "/Applications/OrbitHUD.app",
            pid: 4242,
            scriptPath: "/tmp/update.sh"
        )
        XCTAssertTrue(script.hasPrefix("#!/bin/sh\n"))
        XCTAssertTrue(script.contains("while kill -0 4242"))
        XCTAssertTrue(script.contains("ditto -xk '/tmp/my dir/Orbit'\\''s.zip' '/tmp/extract 1'"))
        XCTAssertTrue(script.contains("mv '/Applications/OrbitHUD.app' '/Applications/OrbitHUD.app.backup'"))
        XCTAssertTrue(script.contains("open -n '/Applications/OrbitHUD.app'"))
        XCTAssertTrue(script.contains("xattr -dr com.apple.quarantine"))
        XCTAssertTrue(script.contains("xattr -dr com.apple.provenance"))
        XCTAssertTrue(script.contains("lsregister -f '/Applications/OrbitHUD.app'"))
        XCTAssertTrue(script.contains("if [ \"$RELAUNCHED\" -eq 0 ] && [ -d '/Applications/OrbitHUD.app' ]; then"))
    }

    func testAutoUpdaterResolveTargetAppBundlePath() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("orbithud-bundle-test-\(UUID().uuidString)")
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let writableApp = tempDir.appendingPathComponent("OrbitHUD.app")
        XCTAssertEqual(AutoUpdater.resolveTargetAppBundlePath(bundleURL: writableApp), writableApp.path)

        let dmgApp = URL(fileURLWithPath: "/Volumes/OrbitHUD/OrbitHUD.app")
        XCTAssertEqual(AutoUpdater.resolveTargetAppBundlePath(bundleURL: dmgApp), "/Applications/OrbitHUD.app")

        let translocatedApp = URL(fileURLWithPath: "/private/var/folders/xx/AppTranslocation/ABC/d/OrbitHUD.app")
        XCTAssertEqual(AutoUpdater.resolveTargetAppBundlePath(bundleURL: translocatedApp), "/Applications/OrbitHUD.app")

        let nonApp = tempDir.appendingPathComponent("AntigravityUsageWidget")
        XCTAssertEqual(AutoUpdater.resolveTargetAppBundlePath(bundleURL: nonApp), "/Applications/OrbitHUD.app")
    }

    // MARK: - QuotaAlertEvaluator

    func testQuotaAlertLowCrossingDeduplicationAndReset() {
        let iso = ISO8601DateFormatter()
        let now = iso.date(from: "2026-11-26T12:00:00Z")!
        let reset1 = iso.date(from: "2026-11-26T15:00:00Z")!
        let reset2 = iso.date(from: "2026-11-26T20:00:00Z")!

        func makeGroups(pct: Double, reset: Date) -> [QuotaGroup] {
            [
                QuotaGroup(
                    id: "antigravity::gemini",
                    providerId: "antigravity",
                    displayName: "Gemini Models",
                    buckets: [
                        QuotaBucket(
                            id: "gemini-5h",
                            displayName: "Five Hour Limit",
                            window: "5h",
                            remainingFraction: pct / 100.0,
                            resetTime: reset
                        )
                    ]
                )
            ]
        }

        let evaluator = QuotaAlertEvaluator()
        let config = QuotaAlertConfig(enabled: true, lowThresholdPercent: 20, notifyOnReset: true)

        // Seed at 50% -> no alert
        XCTAssertTrue(evaluator.evaluate(groups: makeGroups(pct: 50, reset: reset1), config: config, now: now).isEmpty)

        // Cross below 20% -> fires once
        let low1 = evaluator.evaluate(groups: makeGroups(pct: 18, reset: reset1), config: config, now: now)
        XCTAssertEqual(low1.count, 1)
        XCTAssertEqual(low1[0].kind, .lowQuota)
        XCTAssertTrue(low1[0].title.contains("Gemini Models"))
        XCTAssertTrue(low1[0].body.contains("18% remaining"))

        // Further drops in same cycle -> suppressed
        XCTAssertTrue(evaluator.evaluate(groups: makeGroups(pct: 12, reset: reset1), config: config, now: now).isEmpty)
        XCTAssertTrue(evaluator.evaluate(groups: makeGroups(pct: 0, reset: reset1), config: config, now: now).isEmpty)

        // Reset to 100% -> fires quotaReset once
        let resetEvents = evaluator.evaluate(groups: makeGroups(pct: 100, reset: reset2), config: config, now: now)
        XCTAssertEqual(resetEvents.count, 1)
        XCTAssertEqual(resetEvents[0].kind, .quotaReset)

        // Staying at 100% -> no duplicate
        XCTAssertTrue(evaluator.evaluate(groups: makeGroups(pct: 100, reset: reset2), config: config, now: now).isEmpty)

        // Dropping below threshold in new cycle -> fires lowQuota again
        let low2 = evaluator.evaluate(groups: makeGroups(pct: 15, reset: reset2), config: config, now: now)
        XCTAssertEqual(low2.count, 1)
        XCTAssertEqual(low2[0].kind, .lowQuota)
    }

    func testQuotaAlertSeedWhileLowAndOptInFlags() {
        func makeGroups(pct: Double) -> [QuotaGroup] {
            [
                QuotaGroup(
                    id: "claude-code::primary",
                    providerId: "claude-code",
                    displayName: "Claude Code",
                    buckets: [
                        QuotaBucket(id: "5h", displayName: "5h", window: "5h", remainingFraction: pct / 100.0)
                    ]
                )
            ]
        }

        // Seed while already low (8%) -> no launch spam, but reset to 100% notifies
        let evaluator = QuotaAlertEvaluator()
        let enabledCfg = QuotaAlertConfig(enabled: true, lowThresholdPercent: 20, notifyOnReset: true)
        XCTAssertTrue(evaluator.evaluate(groups: makeGroups(pct: 8), config: enabledCfg).isEmpty)
        let resetEv = evaluator.evaluate(groups: makeGroups(pct: 100), config: enabledCfg)
        XCTAssertEqual(resetEv.count, 1)
        XCTAssertEqual(resetEv[0].kind, .quotaReset)

        // Disabled alerts produce zero events
        let disabledCfg = QuotaAlertConfig(enabled: false, lowThresholdPercent: 20, notifyOnReset: true)
        XCTAssertTrue(evaluator.evaluate(groups: makeGroups(pct: 10), config: disabledCfg).isEmpty)
        XCTAssertTrue(evaluator.evaluate(groups: makeGroups(pct: 100), config: disabledCfg).isEmpty)

        // notifyOnReset = false suppresses reset alert while keeping low alert
        let noResetCfg = QuotaAlertConfig(enabled: true, lowThresholdPercent: 20, notifyOnReset: false)
        XCTAssertEqual(evaluator.evaluate(groups: makeGroups(pct: 10), config: noResetCfg).count, 1)
        XCTAssertTrue(evaluator.evaluate(groups: makeGroups(pct: 100), config: noResetCfg).isEmpty)
    }

    // MARK: - RefreshIntervalPreset (#2)

    func testRefreshIntervalPresetSanitizationAndExternalPollFloor() {
        XCTAssertEqual(RefreshIntervalPreset.allSeconds, [15, 30, 60, 120, 300])
        XCTAssertEqual(RefreshIntervalPreset.sanitized(15), 15)
        XCTAssertEqual(RefreshIntervalPreset.sanitized(120), 120)
        XCTAssertEqual(RefreshIntervalPreset.sanitized(300), 300)
        XCTAssertEqual(RefreshIntervalPreset.sanitized(0), 30)
        XCTAssertEqual(RefreshIntervalPreset.sanitized(42), 30)

        XCTAssertEqual(RefreshIntervalPreset.seconds15.label, "15s")
        XCTAssertEqual(RefreshIntervalPreset.minutes2.label, "2m")
        XCTAssertEqual(RefreshIntervalPreset.minutes5.label, "5m")

        // External providers keep their 90s floor at fast intervals, and honor slower 2m/5m intervals
        XCTAssertEqual(RefreshIntervalPreset.effectiveExternalPollInterval(baseInterval: 90, userIntervalSeconds: 15), 90)
        XCTAssertEqual(RefreshIntervalPreset.effectiveExternalPollInterval(baseInterval: 90, userIntervalSeconds: 60), 90)
        XCTAssertEqual(RefreshIntervalPreset.effectiveExternalPollInterval(baseInterval: 90, userIntervalSeconds: 120), 120)
        XCTAssertEqual(RefreshIntervalPreset.effectiveExternalPollInterval(baseInterval: 90, userIntervalSeconds: 300), 300)
    }

    // MARK: - PrimaryQuotaResolver (#3)

    func testPrimaryQuotaResolverAutoLowestAndPinned() {
        let groups: [QuotaGroup] = [
            QuotaGroup(
                id: "antigravity::gemini",
                providerId: "antigravity",
                displayName: "Gemini Models",
                buckets: [
                    QuotaBucket(id: "gemini-weekly", displayName: "Weekly", window: "weekly", remainingFraction: 0.70),
                    QuotaBucket(id: "gemini-5h", displayName: "5h", window: "5h", remainingFraction: 0.55)
                ]
            ),
            QuotaGroup(
                id: "claude-code::primary",
                providerId: "claude-code",
                displayName: "Claude Code",
                buckets: [
                    QuotaBucket(id: "cc-weekly", displayName: "Weekly", window: "weekly", remainingFraction: 0.30),
                    QuotaBucket(id: "cc-5h", displayName: "5h", window: "5h", remainingFraction: 0.30)
                ]
            )
        ]

        let allProviders: Set<QuotaProviderID> = [.antigravity, .claudeCode]

        // Auto Lowest picks 30% and breaks ties in favor of 5h over weekly
        let auto = PrimaryQuotaResolver.resolve(
            groups: groups,
            selection: .autoLowest,
            enabledProviders: allProviders,
            hiddenGroupIds: []
        )
        XCTAssertEqual(auto?.percentage, 30)
        XCTAssertEqual(auto?.bucketKey, "claude-code::primary::cc-5h")
        XCTAssertEqual(auto?.isPinned, false)
        XCTAssertEqual(auto?.isFallback, false)

        // Respects hidden groups in Auto Lowest
        let autoHidden = PrimaryQuotaResolver.resolve(
            groups: groups,
            selection: .autoLowest,
            enabledProviders: allProviders,
            hiddenGroupIds: ["claude-code::primary"]
        )
        XCTAssertEqual(autoHidden?.percentage, 55)
        XCTAssertEqual(autoHidden?.bucketKey, "antigravity::gemini::gemini-5h")

        // Pinned bucket resolves exact choice even when higher than another bucket
        let pinnedSel = PrimaryQuotaSelection(storageValue: "pinned:antigravity::gemini::gemini-weekly")
        let pinned = PrimaryQuotaResolver.resolve(
            groups: groups,
            selection: pinnedSel,
            enabledProviders: allProviders,
            hiddenGroupIds: []
        )
        XCTAssertEqual(pinned?.percentage, 70)
        XCTAssertEqual(pinned?.isPinned, true)
        XCTAssertEqual(pinned?.isFallback, false)

        // Missing pinned bucket gracefully falls back to auto lowest without crashing
        let missingPinned = PrimaryQuotaResolver.resolve(
            groups: groups,
            selection: .pinned(bucketKey: "codex::primary::codex-5h"),
            enabledProviders: allProviders,
            hiddenGroupIds: []
        )
        XCTAssertEqual(missingPinned?.percentage, 30)
        XCTAssertEqual(missingPinned?.isPinned, false)
        XCTAssertEqual(missingPinned?.isFallback, true)

        // Available options list includes multi-provider badges
        let options = PrimaryQuotaResolver.availableOptions(groups: groups, enabledProviders: allProviders)
        XCTAssertEqual(options.count, 4)
        XCTAssertTrue(options.contains { $0.label.contains("[AGY]") && $0.label.contains("5h") })
        XCTAssertTrue(options.contains { $0.label.contains("[CC]") && $0.label.contains("5h") })
    }

    // MARK: - GlobalHotkeyPreset (#5)

    func testGlobalHotkeyPresetsAndSanitization() {
        XCTAssertEqual(GlobalHotkeyPreset.defaultPreset(for: .toggleVisibility), .optionShiftO)
        XCTAssertEqual(GlobalHotkeyPreset.defaultPreset(for: .toggleCompactLayout), .optionShiftP)

        XCTAssertEqual(GlobalHotkeyPreset.sanitized("ctrl+alt+o", for: .toggleVisibility), .controlOptionO)
        XCTAssertEqual(GlobalHotkeyPreset.sanitized("off", for: .toggleVisibility), .off)
        // Cross-action preset falls back to action's default
        XCTAssertEqual(GlobalHotkeyPreset.sanitized("alt+shift+p", for: .toggleVisibility), .optionShiftO)
        XCTAssertEqual(GlobalHotkeyPreset.sanitized("invalid", for: .toggleCompactLayout), .optionShiftP)

        XCTAssertNil(GlobalHotkeyPreset.off.keyName)
        XCTAssertEqual(GlobalHotkeyPreset.optionShiftO.keyName, .o)
        XCTAssertEqual(GlobalHotkeyPreset.optionShiftO.modifiers, [.option, .shift])
        XCTAssertEqual(GlobalHotkeyPreset.commandShiftP.keyName, .p)
        XCTAssertEqual(GlobalHotkeyPreset.commandShiftP.modifiers, [.command, .shift])
    }

    // MARK: - QuotaBurnRateTracker (#6)

    func testBurnRateRollingWindowResetAndDepletionPrediction() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("orbithud-burnrate-\(UUID().uuidString)")
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let historyURL = tempDir.appendingPathComponent("quota_history.json")
        let tracker = QuotaBurnRateTracker(historyFileURL: historyURL, loadExisting: false)

        let t0 = Date(timeIntervalSince1970: 1_760_000_000)
        let reset1 = t0.addingTimeInterval(4 * 3600) // resets in 4h from t0

        func makeGroups(frac: Double, reset: Date) -> [QuotaGroup] {
            [
                QuotaGroup(
                    id: "antigravity::gemini",
                    providerId: "antigravity",
                    displayName: "Gemini Models",
                    buckets: [
                        QuotaBucket(id: "gemini-5h", displayName: "5h", window: "5h", remainingFraction: frac, resetTime: reset)
                    ]
                )
            ]
        }

        // Sample 1: 80% at t0
        tracker.record(groups: makeGroups(frac: 0.80, reset: reset1), now: t0)
        // Sample 2: 60% at t0 + 30 min -> burn rate = 40%/hr; remaining 60% -> TTD = 1.5h (before 3.5h reset!)
        let t1 = t0.addingTimeInterval(1800)
        let g1 = makeGroups(frac: 0.60, reset: reset1)
        tracker.record(groups: g1, now: t1)

        let insights1 = tracker.computeInsights(for: g1, now: t1)
        XCTAssertEqual(insights1.count, 1)
        XCTAssertEqual(insights1[0].burnRatePercentPerHour, 40.0, accuracy: 0.2)
        XCTAssertEqual(insights1[0].estimatedDepletionSeconds ?? 0, 5400, accuracy: 15)
        XCTAssertTrue(insights1[0].willDepleteBeforeReset)
        XCTAssertFalse(insights1[0].isEstimatedFromWindowAverage)
        XCTAssertEqual(insights1[0].formattedBurnRate, "40%/hr")
        XCTAssertEqual(insights1[0].formattedRunway(relativeTo: t1), "~1h 30m left")

        // Reset cycle jump (back to 100% with new reset time) clears old samples -> Idle
        let t2 = t0.addingTimeInterval(3600)
        let reset2 = t2.addingTimeInterval(5 * 3600)
        let gReset = makeGroups(frac: 1.0, reset: reset2)
        tracker.record(groups: gReset, now: t2)
        let insightsReset = tracker.computeInsights(for: gReset, now: t2)
        XCTAssertEqual(insightsReset[0].burnRatePercentPerHour, 0.0, accuracy: 0.01)
        XCTAssertEqual(insightsReset[0].formattedBurnRate, "Idle")
        XCTAssertFalse(insightsReset[0].willDepleteBeforeReset)

        // Fresh launch fallback (no prior samples): 2h into 5h window with 70% remaining -> 30% / 2h = 15%/hr -> TTD = 4.67h > 3h reset => Safe
        let freshTracker = QuotaBurnRateTracker(historyFileURL: nil, loadExisting: false)
        let freshNow = Date(timeIntervalSince1970: 1_760_100_000)
        let freshGroups = makeGroups(frac: 0.70, reset: freshNow.addingTimeInterval(3 * 3600))
        let freshInsights = freshTracker.computeInsights(for: freshGroups, now: freshNow)
        XCTAssertEqual(freshInsights[0].burnRatePercentPerHour, 15.0, accuracy: 0.2)
        XCTAssertTrue(freshInsights[0].isEstimatedFromWindowAverage)
        XCTAssertFalse(freshInsights[0].willDepleteBeforeReset)
        XCTAssertEqual(freshInsights[0].formattedRunway(relativeTo: freshNow), "Safe until reset")
    }

    // MARK: - Expanded Opt-in Providers (#7)

    func testGitHubCopilotParsingAndGhHostsYAML() {
        let yaml = """
        github.com:
            user: mojtaba
            oauth_token: gho_sampleToken123456
            git_protocol: https
        """
        XCTAssertEqual(GitHubCopilotQuotaFetcher.parseGhHostsYAML(yaml), "gho_sampleToken123456")

        let hostsJson = #"{"github.com":{"user":"dev","oauth_token":"ghu_vscodeToken789"}}"#
        XCTAssertEqual(GitHubCopilotQuotaFetcher.parseCopilotHostsJSON(hostsJson), "ghu_vscodeToken789")

        let usageJson = """
        {
          "copilot_plan": "pro",
          "quota_reset_date_utc": "2026-12-01T00:00:00Z",
          "quota_snapshots": {
            "premium_interactions": { "entitlement": 300, "remaining": 210, "percent_remaining": 70.0, "unlimited": false },
            "chat": { "entitlement": 500, "remaining": 450, "unlimited": false }
          }
        }
        """
        let groups = GitHubCopilotQuotaFetcher.parseUsageJSON(Data(usageJson.utf8))
        XCTAssertEqual(groups?.count, 1)
        XCTAssertEqual(groups?[0].providerId, "github-copilot")
        XCTAssertEqual(groups?[0].displayName, "GitHub Copilot (Pro)")
        XCTAssertEqual(groups?[0].buckets.count, 2)
        XCTAssertEqual(groups?[0].buckets[0].remainingPercentage, 70)
        XCTAssertEqual(groups?[0].buckets[1].remainingPercentage, 90)
        XCTAssertNotNil(groups?[0].buckets[0].resetTime)
    }

    func testCursorParsingAndSQLiteTokenDiscovery() throws {
        // ConnectRPC modern usage payload
        let modernJson = """
        {
          "billingCycleEnd": "2026-12-15T00:00:00Z",
          "planUsage": { "limit": 2000, "totalSpend": 500 }
        }
        """
        let groups = CursorQuotaFetcher.parseUsageJSON(Data(modernJson.utf8))
        XCTAssertEqual(groups?.count, 1)
        XCTAssertEqual(groups?[0].providerId, "cursor")
        XCTAssertEqual(groups?[0].buckets[0].remainingPercentage, 75)
        XCTAssertNotNil(groups?[0].buckets[0].resetTime)

        // Legacy /api/usage format
        let legacyJson = #"{"gpt-4":{"numRequests":125,"maxRequestUsage":500}}"#
        let legacyGroups = CursorQuotaFetcher.parseUsageJSON(Data(legacyJson.utf8))
        XCTAssertEqual(legacyGroups?[0].buckets[0].remainingPercentage, 75)

        // Env discovery overrides missing DB
        let fetcher = CursorQuotaFetcher()
        XCTAssertEqual(
            fetcher.discoverCredential(env: ["CURSOR_ACCESS_TOKEN": "curs_tok_abc"], stateDBURL: URL(fileURLWithPath: "/nonexistent/state.vscdb")),
            .token("curs_tok_abc")
        )
    }

    func testOpenRouterKeyAndCreditsParsing() {
        // Key with explicit spend limit
        let limitedKey = #"{"data":{"label":"DevKey","limit":20.0,"limit_remaining":15.0,"usage":5.0}}"#
        let groups1 = OpenRouterQuotaFetcher.parseKeyAndCreditsJSON(keyData: Data(limitedKey.utf8))
        XCTAssertEqual(groups1?.count, 1)
        XCTAssertEqual(groups1?[0].displayName, "OpenRouter (DevKey)")
        XCTAssertEqual(groups1?[0].buckets[0].remainingPercentage, 75)
        XCTAssertTrue(groups1?[0].buckets[0].windowLabel.contains("$15.00 / $20.00") ?? false)

        // Unlimited key with /credits payload
        let unlimitedKey = #"{"data":{"limit":null,"usage":4.5}}"#
        let credits = #"{"data":{"total_credits":50.0,"total_usage":10.0}}"#
        let groups2 = OpenRouterQuotaFetcher.parseKeyAndCreditsJSON(
            keyData: Data(unlimitedKey.utf8),
            creditsData: Data(credits.utf8)
        )
        XCTAssertEqual(groups2?[0].buckets[0].remainingPercentage, 80)
        XCTAssertTrue(groups2?[0].buckets[0].windowLabel.contains("$40.00 / $50.00") ?? false)
    }

    func testGeminiCLIQuotaAndCredentialParsing() {
        XCTAssertEqual(
            GeminiQuotaFetcher.parseOAuthAccessToken(from: #"{"access_token":"ya29.test_token"}"#),
            "ya29.test_token"
        )

        let oauthQuota = """
        {
          "buckets": [
            { "modelId": "gemini-2.5-pro", "remainingFraction": 0.62, "resetTime": "2026-11-29T00:00:00Z" },
            { "modelId": "gemini-2.5-flash", "remainingFraction": 0.91, "resetTime": "2026-11-29T00:00:00Z" },
            { "modelId": "gemini-2.5-pro-exp", "remainingFraction": 0.85, "resetTime": "2026-11-29T00:00:00Z" }
          ]
        }
        """
        let groups = GeminiQuotaFetcher.parseOAuthQuotaJSON(Data(oauthQuota.utf8))
        XCTAssertEqual(groups?.count, 1)
        XCTAssertEqual(groups?[0].providerId, "gemini")
        XCTAssertEqual(groups?[0].buckets.count, 2)
        XCTAssertEqual(groups?[0].buckets[0].id, "gemini-cli-pro")
        XCTAssertEqual(groups?[0].buckets[0].remainingPercentage, 62)
        XCTAssertEqual(groups?[0].buckets[1].id, "gemini-cli-flash")
        XCTAssertEqual(groups?[0].buckets[1].remainingPercentage, 91)
    }

    // MARK: - HUDTheme (#8)

    func testHUDThemeSanitizationAndAutoResolution() {
        XCTAssertEqual(HUDTheme.sanitized("obsidian"), .obsidian)
        XCTAssertEqual(HUDTheme.sanitized("FROST"), .frost)
        XCTAssertEqual(HUDTheme.sanitized("midnight"), .midnight)
        XCTAssertEqual(HUDTheme.sanitized("auto"), .auto)
        XCTAssertEqual(HUDTheme.sanitized("unknown"), .obsidian)
        XCTAssertEqual(HUDTheme.sanitized(nil), .obsidian)

        XCTAssertEqual(HUDTheme.obsidian.resolved(isSystemDark: false), .obsidian)
        XCTAssertEqual(HUDTheme.frost.resolved(isSystemDark: true), .frost)
        XCTAssertEqual(HUDTheme.midnight.resolved(isSystemDark: false), .midnight)
        XCTAssertEqual(HUDTheme.auto.resolved(isSystemDark: true), .obsidian)
        XCTAssertEqual(HUDTheme.auto.resolved(isSystemDark: false), .frost)
        XCTAssertTrue(ResolvedHUDTheme.frost.isLight)
        XCTAssertFalse(ResolvedHUDTheme.obsidian.isLight)
    }

    // MARK: - Performance & Settings Architecture Tests

    func testTranscriptAggregatorResultCacheAndConcurrency() throws {
        let fm = FileManager.default
        let tempBrain = fm.temporaryDirectory.appendingPathComponent("orbithud-cache-\(UUID().uuidString)", isDirectory: true)
        let logsDir = tempBrain
            .appendingPathComponent("conv-1")
            .appendingPathComponent(".system_generated")
            .appendingPathComponent("logs")
        try fm.createDirectory(at: logsDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempBrain) }

        let now = Date()
        let iso = ISO8601DateFormatter()
        let ts = iso.string(from: now)
        let fileURL = logsDir.appendingPathComponent("transcript.jsonl")
        let line1 = "{\"created_at\":\"\(ts)\",\"model\":\"gemini-2.5-pro\",\"input_tokens\":1000,\"output_tokens\":250,\"cache_read_tokens\":0}\n"
        try line1.write(to: fileURL, atomically: true, encoding: .utf8)

        let aggregator = TranscriptUsageAggregator(brainDirectoryURL: tempBrain)
        let first = aggregator.collectUsageSummary(referenceDate: now)
        XCTAssertEqual(first.todayTotalTokens, 1250)

        // Second call with unchanged files hits aggregate cache
        let second = aggregator.collectUsageSummary(referenceDate: now)
        XCTAssertEqual(second, first)

        // Append new line -> cache invalidates and reflects updated total
        let line2 = "{\"created_at\":\"\(ts)\",\"model\":\"gemini-2.5-pro\",\"input_tokens\":500,\"output_tokens\":100,\"cache_read_tokens\":0}\n"
        try (line1 + line2).write(to: fileURL, atomically: true, encoding: .utf8)
        let updated = aggregator.collectUsageSummary(referenceDate: now)
        XCTAssertEqual(updated.todayTotalTokens, 1850)

        // Concurrent reads should not crash
        DispatchQueue.concurrentPerform(iterations: 8) { _ in
            let res = aggregator.collectUsageSummary(referenceDate: now)
            XCTAssertEqual(res.todayTotalTokens, 1850)
        }
    }

    @MainActor
    func testWatchedDirectoryScopingAndSettingsTabs() {
        // Antigravity-only must NOT watch .gemini root, .claude, .codex, or Cursor
        let agyOnly = UsageViewModel.watchedDirectoryRelativePaths(for: [.antigravity])
        let agyPaths = agyOnly
        XCTAssertTrue(agyPaths.contains(".gemini/antigravity/daemon"))
        XCTAssertFalse(agyPaths.contains(".gemini"))
        XCTAssertFalse(agyPaths.contains(".claude"))
        XCTAssertFalse(agyPaths.contains(".codex"))

        // Enabling Gemini + Claude adds their directories, each once
        let multi = UsageViewModel.watchedDirectoryRelativePaths(for: [.antigravity, .claudeCode, .gemini])
        XCTAssertTrue(multi.contains(".claude"))
        XCTAssertTrue(multi.contains(".gemini"))
        XCTAssertTrue(multi.contains(".gemini/antigravity/daemon"))
        XCTAssertEqual(multi.count, Set(multi).count)
        XCTAssertEqual(UsageViewModel.watchedDirectoryRelativePaths(for: [.codex]), [".codex"])

        // SettingsTab ordering & metadata
        XCTAssertEqual(SettingsTab.allCases, [.general, .providers, .accounts, .appearance, .alerts])
        XCTAssertEqual(SettingsTab.general.title, "General")
        XCTAssertEqual(SettingsTab.providers.title, "Providers")
        XCTAssertEqual(SettingsTab.accounts.title, "Accounts")
        XCTAssertEqual(SettingsTab.appearance.title, "Appearance")
        XCTAssertEqual(SettingsTab.alerts.title, "Alerts & Shortcuts")
    }

    func testClaudeCodeKeychainCachingAndDenialBackoff() throws {
        let fm = FileManager.default
        let emptyHome = fm.temporaryDirectory.appendingPathComponent("orbithud-empty-home-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: emptyHome, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: emptyHome) }

        var clock = Date(timeIntervalSince1970: 1_800_000_000)
        var keychainReads = 0
        var interactiveReads = 0
        var nextResult: KeychainLookupResult = .found(#"{"claudeAiOauth":{"accessToken":"sk-ant-oat01-cached-token"}}"#)

        let fetcher = ClaudeCodeQuotaFetcher(keychainReader: { service, interactive in
            XCTAssertEqual(service, "Claude Code-credentials")
            keychainReads += 1
            if interactive { interactiveReads += 1 }
            return nextResult
        }, now: { clock })
        let env: [String: String] = [:]

        // 1. Fingerprint path never reads the Keychain
        let fpBefore = fetcher.discoverAccessTokenDetailed(allowKeychainRead: false, env: env, homeDirectory: emptyHome)
        XCTAssertNil(fpBefore.token)
        XCTAssertFalse(fpBefore.denied)
        XCTAssertEqual(keychainReads, 0)

        // 2. First fetch-path discovery reads once (non-interactive) and caches
        let first = fetcher.discoverAccessTokenDetailed(allowKeychainRead: true, env: env, homeDirectory: emptyHome)
        XCTAssertEqual(first.token, "sk-ant-oat01-cached-token")
        XCTAssertEqual(keychainReads, 1)
        XCTAssertEqual(interactiveReads, 0)

        // 3. Many refreshes within the recheck window reuse memory (refresh loop != read loop)
        for _ in 0..<50 {
            clock.addTimeInterval(5)
            XCTAssertEqual(fetcher.discoverAccessTokenDetailed(allowKeychainRead: true, env: env, homeDirectory: emptyHome).token, "sk-ant-oat01-cached-token")
            XCTAssertEqual(fetcher.discoverAccessTokenDetailed(allowKeychainRead: false, env: env, homeDirectory: emptyHome).token, "sk-ant-oat01-cached-token")
        }
        XCTAssertEqual(keychainReads, 1)

        // 4. After the recheck window a silent re-read picks up a renewed token
        clock.addTimeInterval(601)
        nextResult = .found(#"{"claudeAiOauth":{"accessToken":"sk-ant-oat01-renewed"}}"#)
        XCTAssertEqual(fetcher.discoverAccessTokenDetailed(allowKeychainRead: true, env: env, homeDirectory: emptyHome).token, "sk-ant-oat01-renewed")
        XCTAssertEqual(keychainReads, 2)

        // 5. Denial is sticky for background refreshes (no repeated dialogs)
        fetcher.invalidateCachedKeychainToken()
        clock.addTimeInterval(61)
        nextResult = .denied(-25293)
        let denied1 = fetcher.discoverAccessTokenDetailed(allowKeychainRead: true, env: env, homeDirectory: emptyHome)
        XCTAssertEqual(keychainReads, 3)
        clock.addTimeInterval(1700)
        let denied2 = fetcher.discoverAccessTokenDetailed(allowKeychainRead: true, env: env, homeDirectory: emptyHome)
        XCTAssertEqual(keychainReads, 3)
        // Still-valid cached token is served while the store is denied
        XCTAssertEqual(denied1.token, "sk-ant-oat01-renewed")
        XCTAssertEqual(denied2.token, "sk-ant-oat01-renewed")

        // 6. Only a user-initiated refresh retries, with the interactive (long) timeout
        nextResult = .found(#"{"claudeAiOauth":{"accessToken":"sk-ant-oat01-after-retry"}}"#)
        fetcher.clearKeychainDenial()
        let recovered = fetcher.discoverAccessTokenDetailed(allowKeychainRead: true, userInitiated: true, env: env, homeDirectory: emptyHome)
        XCTAssertEqual(recovered.token, "sk-ant-oat01-after-retry")
        XCTAssertEqual(keychainReads, 4)
        XCTAssertEqual(interactiveReads, 1)
    }

    func testClaudeCodeKeychainTimeoutAtLoginIsRetriedWithoutUserAction() throws {
        let emptyHome = FileManager.default.temporaryDirectory.appendingPathComponent("orbithud-empty-\(UUID().uuidString)", isDirectory: true)
        var clock = Date(timeIntervalSince1970: 1_800_000_000)
        var reads = 0
        var next: KeychainLookupResult = .unavailable
        let fetcher = ClaudeCodeQuotaFetcher(keychainReader: { _, interactive in
            XCTAssertFalse(interactive)
            reads += 1
            return next
        }, now: { clock })

        // Right after login the read times out: not a denial, reported as pending
        let atBoot = fetcher.discoverAccessTokenDetailed(allowKeychainRead: true, env: [:], homeDirectory: emptyHome)
        XCTAssertNil(atBoot.token)
        XCTAssertFalse(atBoot.denied)
        XCTAssertTrue(atBoot.pending)
        XCTAssertEqual(reads, 1)

        // Retries are still rate limited
        clock.addTimeInterval(30)
        _ = fetcher.discoverAccessTokenDetailed(allowKeychainRead: true, env: [:], homeDirectory: emptyHome)
        XCTAssertEqual(reads, 1)

        // The next background poll recovers on its own, no toggle or manual refresh needed
        clock.addTimeInterval(31)
        next = .found(#"{"claudeAiOauth":{"accessToken":"sk-ant-oat01-after-boot"}}"#)
        let recovered = fetcher.discoverAccessTokenDetailed(allowKeychainRead: true, env: [:], homeDirectory: emptyHome)
        XCTAssertEqual(recovered.token, "sk-ant-oat01-after-boot")
        XCTAssertFalse(recovered.pending)
        XCTAssertEqual(reads, 2)
    }

    func testClaudeCodeBackgroundDenialIsRetriedAfterCooldown() throws {
        let emptyHome = FileManager.default.temporaryDirectory.appendingPathComponent("orbithud-empty-\(UUID().uuidString)", isDirectory: true)
        var clock = Date(timeIntervalSince1970: 1_800_000_000)
        var reads = 0
        var next: KeychainLookupResult = .denied(-25293)
        let fetcher = ClaudeCodeQuotaFetcher(keychainReader: { _, _ in
            reads += 1
            return next
        }, now: { clock })
        XCTAssertTrue(fetcher.discoverAccessTokenDetailed(allowKeychainRead: true, env: [:], homeDirectory: emptyHome).denied)
        clock.addTimeInterval(1799)
        XCTAssertTrue(fetcher.discoverAccessTokenDetailed(allowKeychainRead: true, env: [:], homeDirectory: emptyHome).denied)
        XCTAssertEqual(reads, 1)
        clock.addTimeInterval(2)
        next = .found(#"{"claudeAiOauth":{"accessToken":"sk-ant-oat01-later"}}"#)
        XCTAssertEqual(fetcher.discoverAccessTokenDetailed(allowKeychainRead: true, env: [:], homeDirectory: emptyHome).token, "sk-ant-oat01-later")
        XCTAssertEqual(reads, 2)
    }

    func testClaudeCodeDenialWithoutCachedTokenReportsDenied() throws {
        let emptyHome = FileManager.default.temporaryDirectory.appendingPathComponent("orbithud-empty-\(UUID().uuidString)", isDirectory: true)
        var reads = 0
        let fetcher = ClaudeCodeQuotaFetcher(keychainReader: { _, _ in
            reads += 1
            return .denied(-128)
        })
        let a = fetcher.discoverAccessTokenDetailed(allowKeychainRead: true, env: [:], homeDirectory: emptyHome)
        let b = fetcher.discoverAccessTokenDetailed(allowKeychainRead: true, env: [:], homeDirectory: emptyHome)
        let fp = fetcher.discoverAccessTokenDetailed(allowKeychainRead: false, env: [:], homeDirectory: emptyHome)
        XCTAssertNil(a.token)
        XCTAssertTrue(a.denied)
        XCTAssertTrue(b.denied)
        XCTAssertTrue(fp.denied)
        XCTAssertEqual(reads, 1)
    }

    func testClaudeCodeExpiredTokenAndParseFailureAreRateLimited() throws {
        let emptyHome = FileManager.default.temporaryDirectory.appendingPathComponent("orbithud-empty-\(UUID().uuidString)", isDirectory: true)
        var clock = Date(timeIntervalSince1970: 1_800_000_000)
        var reads = 0
        let expiredMs = Int((clock.timeIntervalSince1970 - 10) * 1000)
        var nextResult: KeychainLookupResult = .found("not-json")
        let fetcher = ClaudeCodeQuotaFetcher(keychainReader: { _, _ in
            reads += 1
            return nextResult
        }, now: { clock })

        // Unparseable item: not cached as a token, but not re-read on every refresh either
        XCTAssertNil(fetcher.discoverAccessTokenDetailed(allowKeychainRead: true, env: [:], homeDirectory: emptyHome).token)
        XCTAssertNil(fetcher.discoverAccessTokenDetailed(allowKeychainRead: true, env: [:], homeDirectory: emptyHome).token)
        XCTAssertEqual(reads, 1)

        // Expired token is reported as expired (no API call), and re-checked at most once a minute
        clock.addTimeInterval(61)
        nextResult = .found(#"{"claudeAiOauth":{"accessToken":"sk-old","expiresAt":\#(expiredMs)}}"#)
        let expired = fetcher.discoverAccessTokenDetailed(allowKeychainRead: true, env: [:], homeDirectory: emptyHome)
        XCTAssertEqual(expired.token, "sk-old")
        XCTAssertTrue(expired.expired)
        _ = fetcher.discoverAccessTokenDetailed(allowKeychainRead: true, env: [:], homeDirectory: emptyHome)
        XCTAssertEqual(reads, 2)

        // Once Claude Code renews it, the next allowed silent read picks it up
        clock.addTimeInterval(61)
        let futureMs = Int((clock.timeIntervalSince1970 + 3600) * 1000)
        nextResult = .found(#"{"claudeAiOauth":{"accessToken":"sk-new","expiresAt":\#(futureMs)}}"#)
        let renewed = fetcher.discoverAccessTokenDetailed(allowKeychainRead: true, env: [:], homeDirectory: emptyHome)
        XCTAssertEqual(renewed.token, "sk-new")
        XCTAssertFalse(renewed.expired)
        XCTAssertEqual(reads, 3)
    }

    func testClaudeCodeCredentialFileSkipsKeychainAndHonorsConfigDir() throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent("orbithud-home-\(UUID().uuidString)", isDirectory: true)
        let configDir = home.appendingPathComponent("custom-claude", isDirectory: true)
        try fm.createDirectory(at: configDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: home) }
        try #"{"claudeAiOauth":{"accessToken":"sk-file-token"}}"#.write(
            to: configDir.appendingPathComponent(".credentials.json"), atomically: true, encoding: .utf8)

        var reads = 0
        let fetcher = ClaudeCodeQuotaFetcher(keychainReader: { _, _ in reads += 1; return .notFound })
        let env = ["CLAUDE_CONFIG_DIR": configDir.path]
        XCTAssertEqual(fetcher.discoverAccessTokenDetailed(allowKeychainRead: true, env: env, homeDirectory: home).token, "sk-file-token")
        XCTAssertEqual(reads, 0)
    }

    func testCopilotKeychainReadIsSilentCachedAndDecoded() throws {
        let emptyHome = FileManager.default.temporaryDirectory.appendingPathComponent("orbithud-empty-\(UUID().uuidString)", isDirectory: true)
        var reads = 0
        let fetcher = GitHubCopilotQuotaFetcher(keychainReader: { service, _ in
            XCTAssertEqual(service, "gh:github.com")
            reads += 1
            return .found("gho_copilotToken123")
        })
        let noStoredKey: () -> String? = { nil }

        XCTAssertNil(fetcher.discoverAccessTokenDetailed(allowKeychainRead: false, env: [:], homeDirectory: emptyHome, storedKey: noStoredKey).token)
        XCTAssertEqual(reads, 0)
        for _ in 0..<20 {
            XCTAssertEqual(fetcher.discoverAccessTokenDetailed(allowKeychainRead: true, env: [:], homeDirectory: emptyHome, storedKey: noStoredKey).token, "gho_copilotToken123")
        }
        XCTAssertEqual(reads, 1)

        // Env token wins and never touches the Keychain
        XCTAssertEqual(fetcher.discoverAccessTokenDetailed(allowKeychainRead: true, env: ["GH_TOKEN": "env-token"], homeDirectory: emptyHome, storedKey: noStoredKey).token, "env-token")
        XCTAssertEqual(reads, 1)
    }

    func testSilentKeychainReaderDecodesHexAndGoKeyringOutput() {
        let json = #"{"claudeAiOauth":{"accessToken":"sk-x"}}"#
        let hex = json.utf8.map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(SilentKeychainReader.decodeOutput(hex + "\n"), json)
        let goKeyring = "go-keyring-base64:" + Data("gho_abc".utf8).base64EncodedString()
        XCTAssertEqual(SilentKeychainReader.decodeOutput(goKeyring), "gho_abc")
        // A legacy 40-char hex GitHub token must stay literal
        let legacyHexToken = String(repeating: "ab12", count: 10)
        XCTAssertEqual(SilentKeychainReader.decodeOutput(legacyHexToken), legacyHexToken)
        XCTAssertNil(SilentKeychainReader.decodeOutput("  \n"))
    }
}
