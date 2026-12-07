import XCTest
#if canImport(AntigravityUsageCore)
@testable import AntigravityUsageCore
#endif

private final class InMemoryMockCredentialStore: AntigravityCredentialStoring {
    var activeSession: Data?
    var activeDenied: Bool = false
    var vaultSessions: [String: Data] = [:]
    var appStorageEmail: String?

    func readActiveAntigravitySession() -> CredentialReadResult {
        if activeDenied { return .denied(errSecAuthFailed) }
        guard let activeSession else { return .notFound }
        return .found(activeSession)
    }

    func writeActiveAntigravitySession(_ data: Data) -> Result<Void, AntigravityAccountError> {
        if activeDenied { return .failure(.keychainDenied(errSecAuthFailed)) }
        activeSession = data
        return .success(())
    }

    func readVaultSession(profileId: String) -> Data? {
        vaultSessions[profileId]
    }

    func writeVaultSession(_ data: Data, profileId: String) -> Bool {
        vaultSessions[profileId] = data
        return true
    }

    func deleteVaultSession(profileId: String) {
        vaultSessions.removeValue(forKey: profileId)
    }

    func readAppStorageEmail() -> String? {
        appStorageEmail
    }

    func writeAppStorageEmail(_ email: String) -> Bool {
        appStorageEmail = email
        return true
    }

    func clearKeychainDenial() {
        activeDenied = false
    }
}

final class AccountSwitcherTests: XCTestCase {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("orbithud-acct-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testParseGetUserStatusJSON() {
        let proJSON = Data("""
        {
          "userStatus": {
            "email": "alice@example.com",
            "name": "Alice",
            "profilePictureUrl": "https://example.com/a.png",
            "planStatus": {
              "planInfo": {
                "teamsTier": "TEAMS_TIER_PRO"
              }
            }
          }
        }
        """.utf8)
        let pro = LanguageServerQuotaFetcher.parseGetUserStatusJSON(proJSON)
        XCTAssertEqual(pro?.email, "alice@example.com")
        XCTAssertEqual(pro?.name, "Alice")
        XCTAssertEqual(pro?.plan, "Pro")
        XCTAssertEqual(pro?.profilePictureUrl, "https://example.com/a.png")

        let explicitJSON = Data("""
        {
          "response": {
            "userStatus": {
              "email": "bob@example.com",
              "planStatus": {
                "planInfo": {
                  "planName": "Enterprise Plus",
                  "teamsTier": "TEAMS_TIER_FREE"
                }
              }
            }
          }
        }
        """.utf8)
        let bob = LanguageServerQuotaFetcher.parseGetUserStatusJSON(explicitJSON)
        XCTAssertEqual(bob?.email, "bob@example.com")
        XCTAssertEqual(bob?.plan, "Enterprise Plus")
    }

    func testVaultSnapshotAtomicSwitchAndCrossCheck() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = InMemoryMockCredentialStore()
        let vault = AntigravityAccountVault(
            credentialStore: store,
            indexFileURL: dir.appendingPathComponent("accounts.json")
        )

        let credA1 = Data(#"{"token":"tok_a_1","id_token_email":"alice@example.com"}"#.utf8)
        store.activeSession = credA1
        let p1 = try vault.snapshotCurrentAccount(
            label: "Work",
            userStatus: AntigravityUserStatus(email: "alice@example.com", name: "Alice", plan: "Pro")
        )
        XCTAssertTrue(p1.isActive)
        XCTAssertEqual(store.vaultSessions[p1.id], credA1)

        // Add second account
        let credB1 = Data(#"{"token":"tok_b_1","id_token_email":"bob@example.com"}"#.utf8)
        store.activeSession = credB1
        let p2 = try vault.snapshotCurrentAccount(
            label: "Personal",
            userStatus: AntigravityUserStatus(email: "bob@example.com", name: "Bob", plan: "Free")
        )
        XCTAssertTrue(p2.isActive)

        // Fast-path on already active
        let fast = try vault.performAtomicCredentialSwitch(to: p2.id)
        XCTAssertTrue(fast.alreadyActive)

        // Switch back to p1 while live OS credential matches p2 -> should back up refreshed credB2
        let credB2 = Data(#"{"token":"tok_b_refreshed","id_token_email":"bob@example.com"}"#.utf8)
        store.activeSession = credB2
        let switchedTo1 = try vault.performAtomicCredentialSwitch(to: p1.id)
        XCTAssertFalse(switchedTo1.alreadyActive)
        XCTAssertEqual(store.activeSession, credA1)
        XCTAssertEqual(store.appStorageEmail, "alice@example.com")
        XCTAssertEqual(store.vaultSessions[p2.id], credB2)

        // Cross-account pollution guard: if live OS credential belongs to someone else, do NOT overwrite p1's backup
        let rogueCred = Data(#"{"token":"tok_rogue","id_token_email":"rogue@example.com"}"#.utf8)
        store.activeSession = rogueCred
        _ = try vault.performAtomicCredentialSwitch(to: p2.id)
        XCTAssertEqual(store.vaultSessions[p1.id], credA1)
        XCTAssertEqual(store.activeSession, credB2)
    }

    func testVaultDeleteGuardsAndResetProjection() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = InMemoryMockCredentialStore()
        let vault = AntigravityAccountVault(
            credentialStore: store,
            indexFileURL: dir.appendingPathComponent("accounts.json")
        )

        store.activeSession = Data(#"{"token":"t1","id_token_email":"one@example.com"}"#.utf8)
        let p1 = try vault.snapshotCurrentAccount()
        store.activeSession = Data(#"{"token":"t2","id_token_email":"two@example.com"}"#.utf8)
        let p2 = try vault.snapshotCurrentAccount()

        // Cannot delete active p2
        XCTAssertThrowsError(try vault.removeProfile(id: p2.id)) { err in
            XCTAssertEqual(err as? AntigravityAccountError, .cannotDeleteActive)
        }

        // Can delete inactive p1 and removes from vault store
        try vault.removeProfile(id: p1.id)
        XCTAssertNil(store.vaultSessions[p1.id])
        XCTAssertEqual(vault.listProfiles().count, 1)

        // Reset projection & standby candidate selection
        let now = Date()
        let expiredReset = now.addingTimeInterval(-60)
        let futureReset = now.addingTimeInterval(3600)

        let activeLow = AntigravityAccountProfile(
            id: "a",
            label: "Active",
            email: "a@example.com",
            isActive: true,
            fiveHourFraction: 0.03,
            fiveHourResetTime: futureReset,
            weeklyFraction: 0.80,
            weeklyResetTime: futureReset
        )
        let expiredRefilled = AntigravityAccountProfile(
            id: "b",
            label: "Refilled",
            email: "b@example.com",
            isActive: false,
            fiveHourFraction: 0.0,
            fiveHourResetTime: expiredReset,
            weeklyFraction: 0.50,
            weeklyResetTime: futureReset
        )
        let weeklyTooLow = AntigravityAccountProfile(
            id: "c",
            label: "LowWk",
            email: "c@example.com",
            isActive: false,
            fiveHourFraction: 0.95,
            fiveHourResetTime: futureReset,
            weeklyFraction: 0.05,
            weeklyResetTime: futureReset
        )

        XCTAssertEqual(expiredRefilled.effectiveFiveHourPercent(now: now), 100)
        XCTAssertEqual(expiredRefilled.computedStatus(now: now), .ready)

        let best = AntigravityAccountVault.selectBestStandbyCandidate(
            from: [activeLow, weeklyTooLow, expiredRefilled],
            now: now
        )
        XCTAssertEqual(best?.id, "b")
    }

    func testQuotaAlertAndBurnRateResetForAntigravityGroupIds() {
        let evaluator = QuotaAlertEvaluator()
        let config = QuotaAlertConfig(enabled: true, lowThresholdPercent: 20, notifyOnReset: true)
        let t0 = Date()

        let agyLow = QuotaGroup(
            id: "Gemini Models",
            providerId: "antigravity",
            displayName: "Gemini Models",
            buckets: [QuotaBucket(id: "gemini-5h", displayName: "5h", window: "5h", remainingFraction: 0.05)]
        )
        let claudeLow = QuotaGroup(
            id: "claude-code::primary",
            providerId: "claude-code",
            displayName: "Claude Code",
            buckets: [QuotaBucket(id: "five_hour", displayName: "5h", window: "5h", remainingFraction: 0.05)]
        )

        // Seed baseline
        _ = evaluator.evaluate(groups: [agyLow, claudeLow], config: config, now: t0)

        // Simulate account switch: reset only Antigravity group IDs
        evaluator.reset(groupIds: ["Gemini Models"])

        let agyFull = QuotaGroup(
            id: "Gemini Models",
            providerId: "antigravity",
            displayName: "Gemini Models",
            buckets: [QuotaBucket(id: "gemini-5h", displayName: "5h", window: "5h", remainingFraction: 1.0)]
        )
        let claudeFull = QuotaGroup(
            id: "claude-code::primary",
            providerId: "claude-code",
            displayName: "Claude Code",
            buckets: [QuotaBucket(id: "five_hour", displayName: "5h", window: "5h", remainingFraction: 1.0)]
        )

        let events = evaluator.evaluate(groups: [agyFull, claudeFull], config: config, now: t0.addingTimeInterval(5))
        // Antigravity should NOT emit a false reset alert; Claude should still emit its genuine reset alert
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?.groupId, "claude-code::primary")
        XCTAssertEqual(events.first?.kind, .quotaReset)

        // BurnRateTracker selective clear
        let tracker = QuotaBurnRateTracker(historyFileURL: nil, loadExisting: false)
        tracker.record(groups: [agyLow, claudeLow], now: t0, persist: false)
        XCTAssertTrue(tracker.clearSamples(forGroupIds: ["Gemini Models"], persist: false))
        let insights = tracker.computeInsights(for: [agyFull, claudeFull], now: t0.addingTimeInterval(60))
        XCTAssertEqual(insights.count, 2)
    }

    func testSyncActiveSessionLoginRaceAndStaleEmailGuard() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = InMemoryMockCredentialStore()
        let vault = AntigravityAccountVault(
            credentialStore: store,
            indexFileURL: dir.appendingPathComponent("accounts.json")
        )

        let cred1 = Data(#"{"token":"tok_1","id_token_email":"one@example.com"}"#.utf8)
        store.activeSession = cred1
        let p1 = try vault.snapshotCurrentAccount(
            userStatus: AntigravityUserStatus(email: "one@example.com", plan: "Pro")
        )
        XCTAssertEqual(vault.listProfiles().count, 1)

        // Race 1: GetUserStatus returns Account 2 while Keychain still holds Account 1 (stale)
        let status2 = AntigravityUserStatus(email: "two@example.com", name: "Two", plan: "Free")
        let staleRes = vault.syncActiveSessionDetailed(
            userStatus: status2,
            quotaGroups: [],
            syncCredentialFromOS: true
        )
        XCTAssertFalse(staleRes.savedEmailInVault)
        XCTAssertEqual(staleRes.credentialOutcome, .staleEmail)
        XCTAssertEqual(staleRes.profiles.count, 1)
        XCTAssertEqual(store.vaultSessions[p1.id], cred1)

        // Race 2: Keychain temporarily empty during re-auth
        store.activeSession = nil
        let notFoundRes = vault.syncActiveSessionDetailed(
            userStatus: status2,
            quotaGroups: [],
            syncCredentialFromOS: true
        )
        XCTAssertFalse(notFoundRes.savedEmailInVault)
        XCTAssertEqual(notFoundRes.credentialOutcome, .notFound)

        // Finally Keychain has Account 2's token -> savedEmailInVault == true and Account 2 is added
        let cred2 = Data(#"{"token":"tok_2","id_token_email":"two@example.com"}"#.utf8)
        store.activeSession = cred2
        let savedRes = vault.syncActiveSessionDetailed(
            userStatus: status2,
            quotaGroups: [],
            syncCredentialFromOS: true
        )
        XCTAssertTrue(savedRes.savedEmailInVault)
        XCTAssertEqual(savedRes.credentialOutcome, .saved)
        XCTAssertEqual(savedRes.profiles.count, 2)
        XCTAssertEqual(savedRes.profiles.first(where: { $0.isActive })?.email, "two@example.com")
    }

    func testAggregatedAccountsUsageComputationAndFormatting() {
        let now = Date()
        XCTAssertNil(AggregatedAccountsUsage.compute(from: [], now: now))

        let expiredReset = now.addingTimeInterval(-120)
        let soonerReset = now.addingTimeInterval(2 * 3600 + 15 * 60)
        let laterReset = now.addingTimeInterval(4 * 3600)
        let weeklyReset = now.addingTimeInterval(3 * 86400 + 5 * 3600)

        let pActive = AntigravityAccountProfile(
            id: "active",
            label: "Work",
            email: "work@example.com",
            plan: "Pro",
            isActive: true,
            fiveHourFraction: 0.40,
            fiveHourResetTime: laterReset,
            weeklyFraction: 0.80,
            weeklyResetTime: weeklyReset
        )
        let pRefilled = AntigravityAccountProfile(
            id: "refilled",
            label: "Personal",
            email: "personal@example.com",
            isActive: false,
            fiveHourFraction: 0.0,
            fiveHourResetTime: expiredReset,
            weeklyFraction: 0.60,
            weeklyResetTime: weeklyReset
        )
        let pCooldown = AntigravityAccountProfile(
            id: "cooldown",
            label: "Backup",
            email: "backup@example.com",
            isActive: false,
            fiveHourFraction: 0.05,
            fiveHourResetTime: soonerReset,
            weeklyFraction: 0.50,
            weeklyResetTime: weeklyReset
        )
        let pRelogin = AntigravityAccountProfile(
            id: "relogin",
            label: "Expired",
            email: "expired@example.com",
            isActive: false,
            fiveHourFraction: 0.90,
            fiveHourResetTime: laterReset,
            weeklyFraction: 0.90,
            weeklyResetTime: weeklyReset,
            needsRelogin: true
        )

        let agg = AggregatedAccountsUsage.compute(
            from: [pCooldown, pRelogin, pRefilled, pActive],
            now: now
        )
        XCTAssertNotNil(agg)
        guard let agg else { return }

        XCTAssertEqual(agg.totalAccounts, 4)
        XCTAssertEqual(agg.activeCount, 1)
        XCTAssertEqual(agg.readyCount, 1)
        XCTAssertEqual(agg.cooldownCount, 1)
        XCTAssertEqual(agg.needsReloginCount, 1)
        XCTAssertEqual(agg.usableAccountsCount, 3)

        // 5h sum = 0.40 + 1.0 (refilled) + 0.05 + 0.0 (needsRelogin) = 1.45
        XCTAssertEqual(agg.fiveHourRemainingSum, 1.45, accuracy: 0.0001)
        XCTAssertEqual(agg.fiveHourAverageFraction, 0.3625, accuracy: 0.0001)
        XCTAssertEqual(agg.fiveHourAveragePercent, 36)
        XCTAssertEqual(agg.fiveHourTotalPercent, 145)
        XCTAssertEqual(agg.maxTotalPercent, 400)
        XCTAssertEqual(agg.formattedFiveHourPool, "1.5/4")

        // Weekly sum = 0.80 + 0.60 + 0.50 + 0.0 (needsRelogin) = 1.90
        XCTAssertEqual(agg.weeklyRemainingSum, 1.90, accuracy: 0.0001)
        XCTAssertEqual(agg.weeklyAveragePercent, 48)
        XCTAssertEqual(agg.formattedWeeklyPool, "1.9/4")

        XCTAssertEqual(agg.nextFiveHourResetTime, soonerReset)
        XCTAssertEqual(agg.formattedNextFiveHourReset(relativeTo: now), "2h 15m")
        XCTAssertEqual(agg.formattedNextWeeklyReset(relativeTo: now), "3d 5h")

        // Deterministic sort: active first, then non-relogin by higher 5h%, then needsRelogin last
        XCTAssertEqual(agg.accounts.map(\.id), ["active", "refilled", "cooldown", "relogin"])

        XCTAssertEqual(AggregatedAccountsUsage.formatAccountUnits(2.0), "2")
        XCTAssertEqual(AggregatedAccountsUsage.formatAccountUnits(2.25), "2.3")
    }
}
