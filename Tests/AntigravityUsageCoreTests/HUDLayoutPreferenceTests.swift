import XCTest
@testable import AntigravityUsageCore

final class HUDLayoutPreferenceTests: XCTestCase {
    func testWidthPresetSanitizesUnknownValuesToRegular() {
        XCTAssertEqual(HUDWidthPreset.sanitized(nil), .regular)
        XCTAssertEqual(HUDWidthPreset.sanitized("huge"), .regular)
        XCTAssertEqual(HUDWidthPreset.sanitized("wide"), .wide)
        XCTAssertLessThan(HUDWidthPreset.narrow.points, HUDWidthPreset.regular.points)
        XCTAssertLessThan(HUDWidthPreset.regular.points, HUDWidthPreset.wide.points)
    }

    func testDensitySanitizesUnknownValuesToComfortable() {
        XCTAssertEqual(HUDDensity.sanitized(nil), .comfortable)
        XCTAssertEqual(HUDDensity.sanitized("tiny"), .comfortable)
        XCTAssertEqual(HUDDensity.sanitized("compact"), .compact)
    }

    @MainActor
    func testNormalizedProviderOrderKeepsUserOrderAndAppendsMissingProviders() {
        let order = UsageViewModel.normalizedProviderOrder([.codex, .claudeCode])
        XCTAssertEqual(Array(order.prefix(2)), [.codex, .claudeCode])
        XCTAssertEqual(Set(order), Set(QuotaProviderID.allCases))
        XCTAssertEqual(order.count, QuotaProviderID.allCases.count)
    }

    @MainActor
    func testNormalizedProviderOrderDropsDuplicates() {
        let order = UsageViewModel.normalizedProviderOrder([.cursor, .cursor, .antigravity, .cursor])
        XCTAssertEqual(Array(order.prefix(2)), [.cursor, .antigravity])
        XCTAssertEqual(order.count, QuotaProviderID.allCases.count)
    }

    @MainActor
    func testEmptyOrderFallsBackToDefaultOrder() {
        XCTAssertEqual(UsageViewModel.normalizedProviderOrder([]), QuotaProviderID.allCases)
    }
}
