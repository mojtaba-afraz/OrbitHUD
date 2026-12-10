import XCTest
@testable import AntigravityUsageCore

final class MenuBarAndOrderingTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func groups() -> [QuotaGroup] {
        [
            QuotaGroup(id: "Gemini Models", providerId: "antigravity", displayName: "Gemini Models", buckets: [
                QuotaBucket(id: "g5", displayName: "5h", window: "5h", remainingFraction: 0.68),
                QuotaBucket(id: "gw", displayName: "Weekly", window: "weekly", remainingFraction: 0.82)
            ]),
            QuotaGroup(id: "Claude Models", providerId: "antigravity", displayName: "Claude & GPT", buckets: [
                QuotaBucket(id: "c5", displayName: "5h", window: "5h", remainingFraction: 0.0, resetTime: now.addingTimeInterval(52 * 60)),
                QuotaBucket(id: "cw", displayName: "Weekly", window: "weekly", remainingFraction: 0.41)
            ]),
            QuotaGroup(id: "claude-code::primary", providerId: "claude-code", displayName: "Claude Code", buckets: [
                QuotaBucket(id: "cc5", displayName: "5h", window: "5h", remainingFraction: 0.12),
                QuotaBucket(id: "ccw", displayName: "Weekly", window: "weekly", remainingFraction: 0.78)
            ])
        ]
    }

    // MARK: Exhausted buckets are never the automatic pick

    func testLowestUsableSkipsExhaustedBuckets() {
        let pick = PrimaryQuotaResolver.lowestUsable(in: groups().filter { $0.providerId == "antigravity" })
        XCTAssertEqual(pick?.bucket.id, "cw")
        XCTAssertEqual(pick?.isExhausted, false)
    }

    func testLowestUsableReportsSoonestResetWhenEverythingIsUsedUp() {
        let allOut = [QuotaGroup(id: "x", providerId: "claude-code", displayName: "Claude Code", buckets: [
            QuotaBucket(id: "a", displayName: "5h", window: "5h", remainingFraction: 0, resetTime: now.addingTimeInterval(3600)),
            QuotaBucket(id: "b", displayName: "Weekly", window: "weekly", remainingFraction: 0, resetTime: now.addingTimeInterval(600))
        ])]
        let pick = PrimaryQuotaResolver.lowestUsable(in: allOut)
        XCTAssertEqual(pick?.bucket.id, "b")
        XCTAssertEqual(pick?.isExhausted, true)
    }

    func testAutoLowestOverallSkipsZeroPercent() {
        let resolved = PrimaryQuotaResolver.resolve(groups: groups(), selection: .autoLowest, enabledProviders: [.antigravity, .claudeCode], hiddenGroupIds: [])
        XCTAssertEqual(resolved?.bucketKey, "claude-code::primary::cc5")
        XCTAssertEqual(resolved?.isExhausted, false)
    }

    // MARK: Per-provider menu bar items

    func testPerProviderReturnsOneItemPerProviderInUserOrder() {
        let items = PrimaryQuotaResolver.resolvePerProvider(
            groups: groups(),
            enabledProviders: [.antigravity, .claudeCode],
            providerOrder: [.claudeCode, .antigravity],
            hiddenGroupIds: []
        )
        XCTAssertEqual(items.map(\.providerId), ["claude-code", "antigravity"])
        XCTAssertEqual(items.map(\.percentage), [12, 41])
    }

    func testPerProviderSkipsProvidersWithoutVisibleData() {
        let items = PrimaryQuotaResolver.resolvePerProvider(
            groups: groups(),
            enabledProviders: [.antigravity, .claudeCode, .codex],
            providerOrder: QuotaProviderID.allCases,
            hiddenGroupIds: ["claude-code::primary"]
        )
        XCTAssertEqual(items.map(\.providerId), ["antigravity"])
    }

    func testPerProviderMarksFullyUsedProviderAsExhausted() {
        let out = [QuotaGroup(id: "claude-code::primary", providerId: "claude-code", displayName: "Claude Code", buckets: [
            QuotaBucket(id: "cc5", displayName: "5h", window: "5h", remainingFraction: 0, resetTime: now.addingTimeInterval(900))
        ])]
        let items = PrimaryQuotaResolver.resolvePerProvider(groups: out, enabledProviders: [.claudeCode], providerOrder: [.claudeCode], hiddenGroupIds: [])
        XCTAssertEqual(items.count, 1)
        XCTAssertTrue(items[0].isExhausted)
        XCTAssertEqual(items[0].resetTime, now.addingTimeInterval(900))
    }

    // MARK: Selection storage & migration

    func testSelectionStorageRoundTripsAndDefaultsToPerProvider() {
        XCTAssertEqual(PrimaryQuotaSelection(storageValue: nil), .lowestPerProvider)
        XCTAssertEqual(PrimaryQuotaSelection(storageValue: "per_provider"), .lowestPerProvider)
        XCTAssertEqual(PrimaryQuotaSelection(storageValue: "auto_lowest"), .autoLowest)
        XCTAssertEqual(PrimaryQuotaSelection.lowestPerProvider.storageValue, "per_provider")
    }

    func testMigrationMapsLegacyAutoToPerProviderButKeepsPins() {
        XCTAssertEqual(PrimaryQuotaSelection.migrated(v2: nil, v1: "auto_lowest"), .lowestPerProvider)
        XCTAssertEqual(PrimaryQuotaSelection.migrated(v2: nil, v1: "pinned:a::b"), .lowestPerProvider)
        XCTAssertEqual(PrimaryQuotaSelection.migrated(v2: "auto_lowest", v1: "pinned:a::b"), .autoLowest)
        XCTAssertEqual(PrimaryQuotaSelection.migrated(v2: nil, v1: nil), .lowestPerProvider)
    }

    // MARK: Ordering

    @MainActor
    func testSectionOrderNormalizationKeepsUserOrderAndAddsMissing() {
        let order = UsageViewModel.normalizedSectionOrder(["claude-code", "bogus", "accounts", "claude-code"])
        XCTAssertEqual(Array(order.prefix(2)), ["claude-code", "accounts"])
        XCTAssertFalse(order.contains("bogus"))
        XCTAssertEqual(order.count, 1 + QuotaProviderID.allCases.count)
    }

    @MainActor
    func testReorderOnlyMovesVisibleItemsWithinTheirSlots() {
        let full = ["accounts", "antigravity", "claude-code", "codex", "cursor"]
        // Only antigravity and codex are on screen; user drags codex above antigravity.
        let result = UsageViewModel.reorder(full: full, visibleNewOrder: ["codex", "antigravity"])
        XCTAssertEqual(result, ["accounts", "codex", "claude-code", "antigravity", "cursor"])
    }

    @MainActor
    func testReorderAppendsUnknownGroupIds() {
        let result = UsageViewModel.reorder(full: ["a"], visibleNewOrder: ["b", "a"])
        XCTAssertEqual(result, ["b", "a"])
    }

    @MainActor
    func testGroupsFollowUserOrderAndUnknownGroupsKeepDataOrder() {
        let ordered = UsageViewModel.ordered(groups(), by: ["Claude Models"])
        XCTAssertEqual(ordered.map(\.id), ["Claude Models", "Gemini Models", "claude-code::primary"])
    }

    @MainActor
    func testProviderOrderSetterKeepsAccountsSectionInPlace() {
        let vm = UsageViewModel.makePreview(snapshot: AntigravityUsageSnapshot(timestamp: now, isLanguageServerConnected: true, quotaGroups: [], modelQuotas: [], tokenUsage: TokenUsageSummary(), statusMessage: ""), enabledProviders: [.antigravity, .claudeCode])
        vm.sectionOrder = ["antigravity", "accounts", "claude-code"] + QuotaProviderID.allCases.map(\.rawValue).filter { !["antigravity", "claude-code"].contains($0) }
        vm.providerOrder = [.claudeCode, .antigravity]
        XCTAssertEqual(Array(vm.sectionOrder.prefix(3)), ["claude-code", "accounts", "antigravity"])
    }

    func testPerProviderRespectsWindowPreference() {
        let now = Date()
        let groups = [
            QuotaGroup(id: "gem", providerId: "antigravity", displayName: "Gemini", buckets: [
                QuotaBucket(id: "gw", displayName: "W", window: "weekly", remainingFraction: 0.11, resetTime: now.addingTimeInterval(3 * 86400)),
                QuotaBucket(id: "g5", displayName: "5h", window: "5h", remainingFraction: 0.9999, resetTime: now.addingTimeInterval(3600))
            ]),
            QuotaGroup(id: "3p", providerId: "antigravity", displayName: "Claude and GPT", buckets: [
                QuotaBucket(id: "pw", displayName: "W", window: "weekly", remainingFraction: 0.0, resetTime: now.addingTimeInterval(2 * 86400)),
                QuotaBucket(id: "p5", displayName: "5h", window: "5h", remainingFraction: 1.0, resetTime: nil)
            ]),
            QuotaGroup(id: "or", providerId: "openrouter", displayName: "OpenRouter", buckets: [
                QuotaBucket(id: "c", displayName: "Credits", window: "monthly", remainingFraction: 0.4, resetTime: nil)
            ])
        ]
        func run(_ w: MenuBarWindowPreference) -> [ResolvedPrimaryQuota] {
            PrimaryQuotaResolver.resolvePerProvider(groups: groups, enabledProviders: [.antigravity, .openRouter], providerOrder: [.antigravity, .openRouter], hiddenGroupIds: [], window: w)
        }
        XCTAssertEqual(run(.lowest).map(\.percentage), [11, 40])
        XCTAssertEqual(run(.fiveHour).map(\.percentage), [100, 40]) // OpenRouter has no 5h: falls back to its own buckets
        let weekly = run(.weekly)
        XCTAssertEqual(weekly.first?.percentage, 11) // the used-up weekly is skipped, not shown as 0%
        XCTAssertEqual(MenuBarWindowPreference.sanitized("bogus"), .lowest)
        XCTAssertEqual(MenuBarWindowPreference.sanitized("5h"), .fiveHour)
    }
}
