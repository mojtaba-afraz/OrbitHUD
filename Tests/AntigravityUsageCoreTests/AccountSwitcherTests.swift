import XCTest
#if canImport(AntigravityUsageCore)
@testable import AntigravityUsageCore
#endif

private final class InMemoryMasterKeyStore: VaultMasterKeyStoring {
    var keyData: Data?
    var denied: Bool = false

    func readMasterKey() -> CredentialReadResult {
        if denied { return .denied(errSecAuthFailed) }
        guard let keyData else { return .notFound }
        return .found(keyData)
    }

    func writeMasterKey(_ keyData: Data) -> Bool {
        if denied { return false }
        self.keyData = keyData
        return true
    }
}

private final class InMemoryMockCredentialStore: AntigravityCredentialStoring {
    var activeSession: Data?
    var activeDenied: Bool = false
    var vaultDeniedIds: Set<String> = []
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

    func clearActiveAntigravitySession() -> Bool {
        activeSession = nil
        return true
    }

    func readVaultSession(profileId: String) -> Data? {
        if vaultDeniedIds.contains(profileId) { return nil }
        return vaultSessions[profileId]
    }

    func readVaultSessionResult(profileId: String) -> CredentialReadResult {
        if vaultDeniedIds.contains(profileId) { return .denied(errSecAuthFailed) }
        guard let data = vaultSessions[profileId], !data.isEmpty else { return .notFound }
        return .found(data)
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

        // Real Antigravity payload: `planStatus.planInfo` reports Pro even for free accounts,
        // while `userTier` carries the real subscription tier.
        let freeWithProPlanInfoJSON = Data("""
        {
          "userStatus": {
            "email": "free@example.com",
            "planStatus": {
              "planInfo": {
                "teamsTier": "TEAMS_TIER_PRO",
                "planName": "Pro"
              }
            },
            "userTier": {
              "id": "free-tier",
              "name": "Google AI"
            }
          }
        }
        """.utf8)
        let freeUser = LanguageServerQuotaFetcher.parseGetUserStatusJSON(freeWithProPlanInfoJSON)
        XCTAssertEqual(freeUser?.email, "free@example.com")
        XCTAssertEqual(freeUser?.plan, "Free")

        let ultraJSON = Data("""
        {
          "userStatus": {
            "email": "ultra@example.com",
            "planStatus": {
              "planInfo": {
                "teamsTier": "TEAMS_TIER_PRO",
                "planName": "Pro"
              }
            },
            "userTier": {
              "id": "g1-ultra-tier",
              "name": "Google AI Ultra"
            }
          }
        }
        """.utf8)
        XCTAssertEqual(LanguageServerQuotaFetcher.parseGetUserStatusJSON(ultraJSON)?.plan, "Ultra")

        let g1ProJSON = Data("""
        {
          "userStatus": {
            "email": "pro@example.com",
            "userTier": {
              "id": "g1-pro-tier",
              "name": "Google AI Pro"
            }
          }
        }
        """.utf8)
        XCTAssertEqual(LanguageServerQuotaFetcher.parseGetUserStatusJSON(g1ProJSON)?.plan, "Pro")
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

        // Worthwhileness sort: refilled (100% 5h, 60% wk) outranks partial active (40% 5h, 80% wk),
        // followed by low-headroom (5%), with needsRelogin last.
        XCTAssertEqual(agg.accounts.map(\.id), ["refilled", "active", "cooldown", "relogin"])
        XCTAssertEqual(agg.accounts.first(where: \.isRecommended)?.id, "refilled")

        XCTAssertEqual(AggregatedAccountsUsage.formatAccountUnits(2.0), "2")
        XCTAssertEqual(AggregatedAccountsUsage.formatAccountUnits(2.25), "2.3")
    }

    func testVaultKeychainDenialDoesNotMarkNeedsReloginAndSupportsNestedOrOpaquePayloads() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = InMemoryMockCredentialStore()
        let vault = AntigravityAccountVault(
            credentialStore: store,
            indexFileURL: dir.appendingPathComponent("accounts.json")
        )

        // Nested JSON payload should parse both email and token
        let nestedCred = Data(#"{"oauth":{"access_token":"nested_tok_1"},"account":{"email":"nested@example.com"}}"#.utf8)
        let parsedNested = AntigravitySessionPayload.parse(nestedCred)
        XCTAssertEqual(parsedNested?.email, "nested@example.com")
        XCTAssertEqual(parsedNested?.hasToken, true)

        // Opaque non-JSON payload should be accepted as a valid session
        let opaqueCred = Data("eyJhbGciOiJSUzI1NiIsInR5cCI6IkpXVCJ9.opaque_session".utf8)
        let parsedOpaque = AntigravitySessionPayload.parse(opaqueCred)
        XCTAssertEqual(parsedOpaque?.hasToken, true)

        // Empty JSON or empty token should still be rejected
        XCTAssertEqual(AntigravitySessionPayload.parse(Data("{}".utf8))?.hasToken, false)
        XCTAssertEqual(AntigravitySessionPayload.parse(Data(#"{"token":""}"#.utf8))?.hasToken, false)
        XCTAssertNil(AntigravitySessionPayload.parse(Data()))

        store.activeSession = nestedCred
        let p1 = try vault.snapshotCurrentAccount(
            userStatus: AntigravityUserStatus(email: "nested@example.com", plan: "Pro")
        )
        store.activeSession = opaqueCred
        let p2 = try vault.snapshotCurrentAccount(
            userStatus: AntigravityUserStatus(email: "opaque@example.com", plan: "Pro")
        )
        XCTAssertTrue(p2.isActive)

        // Simulate macOS Keychain ACL denial (e.g. after ad-hoc rebuild) when reading p1
        store.vaultDeniedIds.insert(p1.id)
        XCTAssertThrowsError(try vault.performAtomicCredentialSwitch(to: p1.id)) { err in
            XCTAssertEqual(err as? AntigravityAccountError, .keychainDenied(errSecAuthFailed))
        }
        // Crucially, p1 must NOT be marked needsRelogin on Keychain denial
        let afterDenial = vault.listProfiles().first { $0.id == p1.id }
        XCTAssertEqual(afterDenial?.needsRelogin, false)

        // Once Keychain access is granted again, switching succeeds cleanly
        store.vaultDeniedIds.remove(p1.id)
        let switched = try vault.performAtomicCredentialSwitch(to: p1.id)
        XCTAssertFalse(switched.alreadyActive)
        XCTAssertEqual(switched.profile.email, "nested@example.com")
        XCTAssertEqual(store.activeSession, nestedCred)

        // Syncing an existing inactive profile (p2) must mark p2 active and p1 inactive
        let syncBack = vault.syncActiveSessionDetailed(
            userStatus: AntigravityUserStatus(email: "opaque@example.com", plan: "Pro"),
            quotaGroups: [],
            syncCredentialFromOS: false
        )
        XCTAssertEqual(syncBack.profiles.filter(\.isActive).map(\.id), [p2.id])

        // Local clear removes active session without touching vault backups
        XCTAssertTrue(vault.clearActiveLocalSession())
        XCTAssertNil(store.activeSession)
        XCTAssertEqual(store.vaultSessions[p1.id], nestedCred)
        XCTAssertEqual(store.vaultSessions[p2.id], opaqueCred)

        // Re-applying vaulted session after Antigravity quits restores p1 cleanly
        let reapplied = try vault.reapplyVaultSessionToActive(profileId: p1.id)
        XCTAssertEqual(reapplied.id, p1.id)
        XCTAssertTrue(reapplied.isActive)
        XCTAssertEqual(store.activeSession, nestedCred)
        XCTAssertEqual(store.appStorageEmail, "nested@example.com")
    }

    func testGoKeyringBase64PayloadAgyAppStorageAndEncryptedVaultStore() throws {
        // 1. go-keyring-base64 parsing (real Antigravity Keychain format)
        let validInner = Data(#"{"token":"ya29.test_token","auth_method":"oauth","writer_id":"123"}"#.utf8)
        let validGoKeyring = Data(("go-keyring-base64:" + validInner.base64EncodedString()).utf8)
        let parsedValid = AntigravitySessionPayload.parse(validGoKeyring)
        XCTAssertEqual(parsedValid?.hasToken, true)
        XCTAssertNil(parsedValid?.email)

        let emptyInner = Data(#"{"token":"","auth_method":"oauth"}"#.utf8)
        let emptyGoKeyring = Data(("go-keyring-base64:" + emptyInner.base64EncodedString()).utf8)
        XCTAssertEqual(AntigravitySessionPayload.parse(emptyGoKeyring)?.hasToken, false)
        XCTAssertNil(AntigravitySessionPayload.parse(Data("go-keyring-base64:!!!not_base64!!!".utf8)))

        // 2. security CLI hex output decoder & interactive stdin command builder
        let hexEncoded = validGoKeyring.map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(
            MacOSAntigravityCredentialStore.decodeSecurityPasswordOutput(Data((hexEncoded + "\n").utf8)),
            validGoKeyring
        )
        XCTAssertEqual(
            MacOSAntigravityCredentialStore.decodeSecurityPasswordOutput(validGoKeyring + Data("\n".utf8)),
            validGoKeyring
        )
        let interactiveCmd = MacOSAntigravityCredentialStore.buildSecurityInteractiveAddCommand(
            service: "gemini",
            account: "antigravity",
            data: validGoKeyring
        )
        XCTAssertTrue(interactiveCmd.hasPrefix("add-generic-password -U -s \"gemini\" -a \"antigravity\" -X \(hexEncoded)"))

        // 3. app_storage.json supports agy.onboarding.lastLoginUsername & legacy jetski key
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let appStorageURL = dir.appendingPathComponent("app_storage.json")
        try Data(#"{"agy.onboarding.lastLoginUsername":"first@example.com","other":"keep"}"#.utf8)
            .write(to: appStorageURL)
        XCTAssertEqual(MacOSAntigravityCredentialStore.readEmailFromAppStorage(at: appStorageURL), "first@example.com")
        XCTAssertTrue(MacOSAntigravityCredentialStore.writeEmailToAppStorage("second@example.com", at: appStorageURL))
        XCTAssertEqual(MacOSAntigravityCredentialStore.readEmailFromAppStorage(at: appStorageURL), "second@example.com")

        // 4. EncryptedVaultFileStore AES-GCM round-trip + denial safety (never clobbers existing vault)
        let keyStore = InMemoryMasterKeyStore()
        let vaultFileURL = dir.appendingPathComponent("antigravity_vault.enc")
        let encryptedStore = EncryptedVaultFileStore(fileURL: vaultFileURL, masterKeyStore: keyStore)

        XCTAssertTrue(encryptedStore.writeSession(validGoKeyring, profileId: "acc_1"))
        XCTAssertNotNil(keyStore.keyData)
        XCTAssertEqual(encryptedStore.readSessionResult(profileId: "acc_1"), .found(validGoKeyring))

        // Verify disk file is encrypted (plaintext bytes must not appear on disk)
        let rawDisk = try Data(contentsOf: vaultFileURL)
        XCTAssertNil(rawDisk.range(of: Data("ya29.test_token".utf8)))

        // Fresh EncryptedVaultFileStore instance with master key denied must fail safely without overwriting
        let coldStore = EncryptedVaultFileStore(fileURL: vaultFileURL, masterKeyStore: keyStore)
        keyStore.denied = true
        XCTAssertEqual(coldStore.readSessionResult(profileId: "acc_1"), .denied(errSecAuthFailed))
        XCTAssertFalse(coldStore.writeSession(Data("other".utf8), profileId: "acc_2"))

        // Once master key access is restored, acc_1 is still intact and acc_2 can be added
        keyStore.denied = false
        XCTAssertEqual(coldStore.readSessionResult(profileId: "acc_1"), .found(validGoKeyring))
        XCTAssertTrue(coldStore.writeSession(Data("tok_2".utf8), profileId: "acc_2"))
        XCTAssertEqual(coldStore.readSessionResult(profileId: "acc_2"), .found(Data("tok_2".utf8)))
        coldStore.deleteSession(profileId: "acc_1")
        XCTAssertEqual(coldStore.readSessionResult(profileId: "acc_1"), .notFound)
        XCTAssertEqual(coldStore.readSessionResult(profileId: "acc_2"), .found(Data("tok_2".utf8)))
    }

    func testAccountAppearancePersistenceAndWorthwhilenessSorting() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = InMemoryMockCredentialStore()
        let indexURL = dir.appendingPathComponent("accounts.json")
        let vault = AntigravityAccountVault(credentialStore: store, indexFileURL: indexURL)

        store.activeSession = Data(#"{"token":"tok_1"}"#.utf8)
        let p1 = try vault.snapshotCurrentAccount(
            userStatus: AntigravityUserStatus(email: "work@example.com", plan: "Pro")
        )

        // Custom icon, color, and label persist and survive subsequent quota syncs
        let updated = vault.updateProfileAppearance(
            id: p1.id,
            label: "Primary Work",
            iconName: AccountIconPreset.briefcase.rawValue,
            iconColor: AccountColorPreset.cyan.rawValue
        )
        XCTAssertEqual(updated?.label, "Primary Work")
        XCTAssertEqual(updated?.iconName, AccountIconPreset.briefcase.rawValue)
        XCTAssertEqual(updated?.iconColor, AccountColorPreset.cyan.rawValue)

        let synced = vault.syncActiveSessionDetailed(
            userStatus: AntigravityUserStatus(email: "work@example.com", plan: "Pro"),
            quotaGroups: [],
            syncCredentialFromOS: false
        )
        XCTAssertEqual(synced.profiles.first?.label, "Primary Work")
        XCTAssertEqual(synced.profiles.first?.iconName, AccountIconPreset.briefcase.rawValue)
        XCTAssertEqual(synced.profiles.first?.iconColor, AccountColorPreset.cyan.rawValue)

        // Legacy JSON without iconName/iconColor decodes cleanly
        let legacyJSON = Data("""
        [{"id":"legacy_1","providerId":"antigravity","label":"Legacy","email":"legacy@example.com","name":"","plan":"Free","profilePictureUrl":"","isActive":false,"fiveHourFraction":1.0,"weeklyFraction":1.0,"needsRelogin":false,"addedAt":"2026-12-08T10:00:00Z"}]
        """.utf8)
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let decodedLegacy = try dec.decode([AntigravityAccountProfile].self, from: legacyJSON)
        XCTAssertNil(decodedLegacy.first?.iconName)
        XCTAssertNil(decodedLegacy.first?.iconColor)

        // Worthwhileness sort scenarios
        let now = Date()
        let untouched = AntigravityAccountProfile(
            id: "untouched",
            label: "Untouched",
            email: "u@example.com",
            isActive: false,
            fiveHourFraction: 1.0,
            weeklyFraction: 1.0
        )
        let expiringWeekly = AntigravityAccountProfile(
            id: "expiring",
            label: "Expiring Soon",
            email: "e@example.com",
            isActive: false,
            fiveHourFraction: 1.0,
            fiveHourResetTime: now.addingTimeInterval(4 * 3600),
            weeklyFraction: 0.65,
            weeklyResetTime: now.addingTimeInterval(14 * 3600)
        )
        let bottlenecked = AntigravityAccountProfile(
            id: "bottleneck",
            label: "Bottleneck",
            email: "b@example.com",
            isActive: false,
            fiveHourFraction: 1.0,
            fiveHourResetTime: now.addingTimeInterval(4 * 3600),
            weeklyFraction: 0.12,
            weeklyResetTime: now.addingTimeInterval(5 * 86400)
        )
        let depletedActiveSoon = AntigravityAccountProfile(
            id: "depleted_soon",
            label: "Depleted Soon",
            email: "ds@example.com",
            isActive: true,
            fiveHourFraction: 0.0,
            fiveHourResetTime: now.addingTimeInterval(45 * 60),
            weeklyFraction: 0.80,
            weeklyResetTime: now.addingTimeInterval(4 * 86400)
        )
        let depletedLater = AntigravityAccountProfile(
            id: "depleted_later",
            label: "Depleted Later",
            email: "dl@example.com",
            isActive: false,
            fiveHourFraction: 0.0,
            fiveHourResetTime: now.addingTimeInterval(3 * 3600),
            weeklyFraction: 0.90,
            weeklyResetTime: now.addingTimeInterval(4 * 86400)
        )
        let relogin = AntigravityAccountProfile(
            id: "relogin",
            label: "Relogin",
            email: "r@example.com",
            isActive: false,
            fiveHourFraction: 1.0,
            weeklyFraction: 1.0,
            needsRelogin: true
        )

        let sorted = AntigravityAccountVault.sortProfilesByWorthwhileness(
            [relogin, depletedLater, bottlenecked, depletedActiveSoon, untouched, expiringWeekly],
            now: now
        )
        XCTAssertEqual(
            sorted.map(\.id),
            ["expiring", "untouched", "bottleneck", "depleted_soon", "depleted_later", "relogin"]
        )
    }

    func testVaultEmailMismatchGuardsAndLiveSwitchVerification() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = InMemoryMockCredentialStore()
        let vault = AntigravityAccountVault(
            credentialStore: store,
            indexFileURL: dir.appendingPathComponent("accounts.json")
        )

        let credA = Data(#"{"token":{"access_token":"tok_a","refresh_token":"ref_a"},"id_token_email":"alice@example.com"}"#.utf8)
        let credB = Data(#"{"token":{"access_token":"tok_b","refresh_token":"ref_b"},"id_token_email":"bob@example.com"}"#.utf8)

        // 1. snapshotCurrentAccount must REJECT when live userStatus email != Keychain id_token_email
        store.activeSession = credA
        XCTAssertThrowsError(
            try vault.snapshotCurrentAccount(
                userStatus: AntigravityUserStatus(email: "bob@example.com", plan: "Pro")
            )
        ) { err in
            XCTAssertEqual(
                err as? AntigravityAccountError,
                .sessionEmailMismatch(expected: "bob@example.com", actual: "alice@example.com")
            )
        }
        XCTAssertTrue(vault.listProfiles().isEmpty)

        // 2. Valid snapshots succeed
        let pA = try vault.snapshotCurrentAccount(
            label: "Alice",
            userStatus: AntigravityUserStatus(email: "alice@example.com", plan: "Pro")
        )
        store.activeSession = credB
        let pB = try vault.snapshotCurrentAccount(
            label: "Bob",
            userStatus: AntigravityUserStatus(email: "bob@example.com", plan: "Free")
        )
        XCTAssertTrue(pB.isActive)

        // 3. Polluted vault slot (pA holds credB) must be caught on BOTH performAtomicCredentialSwitch and reapplyVaultSessionToActive
        store.vaultSessions[pA.id] = credB
        XCTAssertThrowsError(try vault.performAtomicCredentialSwitch(to: pA.id)) { err in
            XCTAssertEqual(
                err as? AntigravityAccountError,
                .sessionEmailMismatch(expected: "alice@example.com", actual: "bob@example.com")
            )
        }
        XCTAssertEqual(vault.listProfiles().first(where: { $0.id == pA.id })?.needsRelogin, true)
        // Active OS credential must remain untouched
        XCTAssertEqual(store.activeSession, credB)

        XCTAssertThrowsError(try vault.reapplyVaultSessionToActive(profileId: pA.id)) { err in
            XCTAssertEqual(
                err as? AntigravityAccountError,
                .sessionEmailMismatch(expected: "alice@example.com", actual: "bob@example.com")
            )
        }

        // 4. Reconciling active profile by verified live email and marking single profile needsRelogin
        vault.markProfileNeedsRelogin(id: pB.id)
        XCTAssertEqual(vault.listProfiles().first(where: { $0.id == pB.id })?.needsRelogin, true)
        XCTAssertEqual(vault.listProfiles().first(where: { $0.id == pB.id })?.isActive, false)
        let reconciled = vault.setActiveProfileByEmail("alice@example.com")
        XCTAssertEqual(reconciled.first(where: { $0.id == pA.id })?.isActive, true)
        XCTAssertEqual(reconciled.first(where: { $0.id == pB.id })?.isActive, false)

        // 5. Keychain read-back verification helper & 4096-byte security -i safety
        XCTAssertNoThrow(try MacOSAntigravityCredentialStore.verifySessionBytesMatch(expected: credA, readResult: .found(credA)).get())
        if case .failure(.writeFailed) = MacOSAntigravityCredentialStore.verifySessionBytesMatch(expected: credA, readResult: .found(credB)) {
            // expected
        } else {
            XCTFail("Expected writeFailed when read-back bytes differ")
        }
        if case .failure(.writeFailed) = MacOSAntigravityCredentialStore.verifySessionBytesMatch(expected: credA, readResult: .notFound) {
            // expected
        } else {
            XCTFail("Expected writeFailed when read-back returns notFound")
        }

        // Standard ~850B go-keyring payload uses -X hex
        let normalCmd = MacOSAntigravityCredentialStore.buildSafeSecurityInteractiveAddCommand(
            service: "gemini",
            account: "antigravity",
            data: Data(("go-keyring-base64:" + String(repeating: "A", count: 800)).utf8)
        )
        XCTAssertTrue(normalCmd?.contains(" -X ") == true)
        XCTAssertLessThanOrEqual(normalCmd?.utf8.count ?? Int.max, MacOSAntigravityCredentialStore.securityInteractiveMaxLineBytes)

        // Medium ~2500B ASCII payload exceeds hex limit (5000 > 3800) -> safely falls back to -w (< 3800)
        let mediumCmd = MacOSAntigravityCredentialStore.buildSafeSecurityInteractiveAddCommand(
            service: "gemini",
            account: "antigravity",
            data: Data(("go-keyring-base64:" + String(repeating: "B", count: 2500)).utf8)
        )
        XCTAssertTrue(mediumCmd?.contains(" -w ") == true)
        XCTAssertLessThanOrEqual(mediumCmd?.utf8.count ?? Int.max, MacOSAntigravityCredentialStore.securityInteractiveMaxLineBytes)

        // Oversized >4000B payload returns nil so caller falls back to Security.framework instead of truncating
        let hugeCmd = MacOSAntigravityCredentialStore.buildSafeSecurityInteractiveAddCommand(
            service: "gemini",
            account: "antigravity",
            data: Data(String(repeating: "C", count: 4500).utf8)
        )
        XCTAssertNil(hugeCmd)

        // 6. clearEmailFromAppStorage removes both primary and legacy keys while preserving other data
        let appStorageURL = dir.appendingPathComponent("app_storage.json")
        try Data(#"{"agy.onboarding.lastLoginUsername":"alice@example.com","jetski.onboarding.lastLoginUsername":"alice@example.com","keepMe":true}"#.utf8)
            .write(to: appStorageURL)
        XCTAssertTrue(MacOSAntigravityCredentialStore.clearEmailFromAppStorage(at: appStorageURL))
        XCTAssertNil(MacOSAntigravityCredentialStore.readEmailFromAppStorage(at: appStorageURL))
        let remainingObj = try JSONSerialization.jsonObject(with: Data(contentsOf: appStorageURL)) as? [String: Any]
        XCTAssertEqual(remainingObj?["keepMe"] as? Bool, true)

        // 7. Language server PID parser matches Antigravity LS processes and excludes OrbitHUD/unrelated LS
        let psSample = """
          739 /Applications/OrbitHUD.app/Contents/MacOS/OrbitHUD /Applications/OrbitHUD.app/Contents/MacOS/OrbitHUD
        39133 /Applications/Antigravity.app/Contents/MacOS/Antigravity /Applications/Antigravity.app/Contents/MacOS/Antigravity
        39897 /Applications/Antigravity.app/Contents/Resources/bin/language_server /Applications/Antigravity.app/Contents/Resources/bin/language_server --standalone --override_ide_name antigravity --subclient_type hub
        41002 /Applications/Antigravity IDE.app/Contents/Resources/bin/language_server /Applications/Antigravity IDE.app/Contents/Resources/bin/language_server --subclient_type ide
        55100 /usr/local/bin/language_server /usr/local/bin/language_server --override_ide_name vscode
        """
        XCTAssertEqual(
            AntigravityAppLifecycle.parseAntigravityLanguageServerPIDs(fromPsOutput: psSample, selfPid: 739),
            [39897, 41002]
        )

        // 8. Strict live switch verification never produces false-positive .verified
        let dummyGroups = [QuotaGroup(id: "Gemini", providerId: "antigravity", displayName: "Gemini", buckets: [])]
        let bobStatus = AntigravityUserStatus(email: "bob@example.com", plan: "Pro")
        let aliceStatus = AntigravityUserStatus(email: "alice@example.com", plan: "Pro")

        XCTAssertEqual(
            UsageViewModel.classifyLiveSwitchVerification(
                expectedEmail: "bob@example.com",
                quotaResult: .disconnected(message: "offline"),
                userStatus: bobStatus
            ),
            .disconnected
        )
        XCTAssertEqual(
            UsageViewModel.classifyLiveSwitchVerification(
                expectedEmail: "bob@example.com",
                quotaResult: .connected(dummyGroups),
                userStatus: nil
            ),
            .disconnected
        )
        XCTAssertEqual(
            UsageViewModel.classifyLiveSwitchVerification(
                expectedEmail: "bob@example.com",
                quotaResult: .authRequired(message: "signed out"),
                userStatus: nil
            ),
            .authRequired
        )
        XCTAssertEqual(
            UsageViewModel.classifyLiveSwitchVerification(
                expectedEmail: "bob@example.com",
                quotaResult: .connected(dummyGroups),
                userStatus: aliceStatus
            ),
            .differentAccount(aliceStatus)
        )
        XCTAssertEqual(
            UsageViewModel.classifyLiveSwitchVerification(
                expectedEmail: "bob@example.com",
                quotaResult: .connected(dummyGroups),
                userStatus: bobStatus
            ),
            .verified(bobStatus, dummyGroups)
        )

        // 9. Unified session payload adaptation (`antigravity-unified` Keychain slot)
        let legacyInner = Data(#"{"auth_method":"consumer","id_token_email":"alice@example.com","token":{"access_token":"tok_a","refresh_token":"ref_a"},"writer_id":"w1"}"#.utf8)
        let legacyGoKeyring = Data(("go-keyring-base64:" + legacyInner.base64EncodedString()).utf8)
        XCTAssertFalse(MacOSAntigravityCredentialStore.payloadHasUnifiedFlag(legacyGoKeyring))

        let adaptedUnified = MacOSAntigravityCredentialStore.adaptPayloadForUnifiedSession(legacyGoKeyring)
        XCTAssertTrue(MacOSAntigravityCredentialStore.payloadHasUnifiedFlag(adaptedUnified))
        let parsedAdapted = AntigravitySessionPayload.parse(adaptedUnified)
        XCTAssertEqual(parsedAdapted?.email, "alice@example.com")
        XCTAssertEqual(parsedAdapted?.hasToken, true)
        // Idempotent when already unified
        XCTAssertEqual(MacOSAntigravityCredentialStore.adaptPayloadForUnifiedSession(adaptedUnified), adaptedUnified)
        XCTAssertEqual(MacOSAntigravityCredentialStore.unifiedActiveAccount, "antigravity-unified")
        XCTAssertEqual(MacOSAntigravityCredentialStore.legacyActiveAccount, "antigravity")
    }
}
