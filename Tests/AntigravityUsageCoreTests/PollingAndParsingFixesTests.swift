import XCTest
@testable import AntigravityUsageCore

@MainActor
final class PollingAndParsingFixesTests: XCTestCase {
    func testFastRecoveryIntervalBacksOffAndCaps() {
        let intervals = (0..<7).map {
            UsageViewModel.fastRecoveryInterval(streak: $0, userInterval: 60, holdFastest: false, signedOut: false)
        }
        XCTAssertEqual(intervals, [3, 6, 12, 24, 30, 30, 30])
    }

    func testFastRecoveryIntervalSignedOutCapsAtTenSeconds() {
        XCTAssertEqual(UsageViewModel.fastRecoveryInterval(streak: 0, userInterval: 60, holdFastest: false, signedOut: true), 3)
        XCTAssertEqual(UsageViewModel.fastRecoveryInterval(streak: 1, userInterval: 60, holdFastest: false, signedOut: true), 6)
        XCTAssertEqual(UsageViewModel.fastRecoveryInterval(streak: 5, userInterval: 60, holdFastest: false, signedOut: true), 10)
    }

    func testFastRecoveryIntervalNeverSlowerThanUserInterval() {
        XCTAssertEqual(UsageViewModel.fastRecoveryInterval(streak: 6, userInterval: 15, holdFastest: false, signedOut: false), 15)
    }

    func testFastRecoveryIntervalHoldsFastestDuringAddAccount() {
        XCTAssertEqual(UsageViewModel.fastRecoveryInterval(streak: 6, userInterval: 60, holdFastest: true, signedOut: true), 3)
    }

    func testClassifyQuotaResponseIgnoresAuthWordsInsideValidPayload() {
        let body = Data(#"{"response":{"groups":[{"displayName":"Gemini","description":"Paused while logged out","buckets":[{"bucketId":"g-5h","displayName":"5h","window":"5h","remainingFraction":0.5}]}]}}"#.utf8)
        guard case .connected(let groups)? = LanguageServerQuotaFetcher.classifyQuotaResponse(statusCode: 200, data: body) else {
            return XCTFail("A valid quota payload must classify as connected")
        }
        XCTAssertEqual(groups.first?.buckets.first?.remainingPercentage, 50)
    }

    func testTranscriptStepWithoutCreatedAtUsesFallbackDate() {
        let fallback = Date(timeIntervalSince1970: 1_700_000_000)
        let steps = TranscriptUsageAggregator.parseTranscriptJSONL(
            #"{"model":"gemini-2.5-pro","input_tokens":10,"output_tokens":5}"#,
            fallbackDate: fallback
        )
        XCTAssertEqual(steps.count, 1)
        XCTAssertEqual(steps.first?.createdAt, fallback)
    }
}
