import Foundation

public enum AccountSyncCredentialOutcome: Equatable, Sendable {
    case skipped
    case saved
    case notFound
    case staleEmail
    case denied(OSStatus)
    case writeFailed
}

public struct AccountSyncResult: Equatable {
    public let profiles: [AntigravityAccountProfile]
    public let savedEmailInVault: Bool
    public let credentialOutcome: AccountSyncCredentialOutcome

    public init(
        profiles: [AntigravityAccountProfile],
        savedEmailInVault: Bool,
        credentialOutcome: AccountSyncCredentialOutcome
    ) {
        self.profiles = profiles
        self.savedEmailInVault = savedEmailInVault
        self.credentialOutcome = credentialOutcome
    }
}

/// Encrypted-vault coordinator for Antigravity accounts.
/// Metadata (email, label, plan, quota snapshots) is stored in `antigravity_accounts.json`;
/// sensitive OAuth tokens are stored exclusively in `AntigravityCredentialStoring` (macOS Keychain).
public final class AntigravityAccountVault {
    private let credentialStore: AntigravityCredentialStoring
    private let indexFileURL: URL
    private let lock = NSLock()
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public static var defaultIndexURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        let dir = appSupport.appendingPathComponent("AntigravityUsageWidget", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("antigravity_accounts.json")
    }

    public init(
        credentialStore: AntigravityCredentialStoring = MacOSAntigravityCredentialStore(),
        indexFileURL: URL = AntigravityAccountVault.defaultIndexURL
    ) {
        self.credentialStore = credentialStore
        self.indexFileURL = indexFileURL

        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        self.encoder = enc

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        self.decoder = dec
    }

    public func listProfiles() -> [AntigravityAccountProfile] {
        lock.lock()
        defer { lock.unlock() }
        return loadIndexLocked()
    }

    /// Snapshots the currently active Antigravity OS credential into the encrypted vault.
    @discardableResult
    public func snapshotCurrentAccount(
        label: String? = nil,
        userStatus: AntigravityUserStatus? = nil,
        quotaGroups: [QuotaGroup] = [],
        now: Date = Date()
    ) throws -> AntigravityAccountProfile {
        lock.lock()
        defer { lock.unlock() }

        let credData: Data
        switch credentialStore.readActiveAntigravitySession() {
        case .found(let data):
            credData = data
        case .notFound:
            throw AntigravityAccountError.noActiveSession
        case .denied(let status):
            throw AntigravityAccountError.keychainDenied(status)
        }

        guard let payload = AntigravitySessionPayload.parse(credData),
              payload.hasToken else {
            throw AntigravityAccountError.noActiveSession
        }

        let payloadEmail = payload.email?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let liveStatusEmail = userStatus?.email.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !payloadEmail.isEmpty,
           !liveStatusEmail.isEmpty,
           payloadEmail.caseInsensitiveCompare(liveStatusEmail) != .orderedSame {
            // Never save an OS credential belonging to one account under a different live account's profile
            throw AntigravityAccountError.sessionEmailMismatch(expected: liveStatusEmail, actual: payloadEmail)
        }

        let resolvedEmail = [
            payloadEmail.isEmpty ? nil : payloadEmail,
            liveStatusEmail.isEmpty ? nil : liveStatusEmail,
            credentialStore.readAppStorageEmail()
        ]
        .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
        .first { !$0.isEmpty }

        guard let email = resolvedEmail else {
            throw AntigravityAccountError.noActiveSession
        }

        var index = loadIndexLocked()
        let quota = Self.extractDualQuota(from: quotaGroups)

        let existingIdx = index.firstIndex { $0.email.caseInsensitiveCompare(email) == .orderedSame }
        let profileId: String
        var profile: AntigravityAccountProfile

        if let idx = existingIdx {
            profile = index[idx]
            profileId = profile.id
            if let label, !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                profile.label = label.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        } else {
            profileId = Self.makeProfileId(now: now)
            let cleanLabel = label?.trimmingCharacters(in: .whitespacesAndNewlines)
            profile = AntigravityAccountProfile(
                id: profileId,
                label: (cleanLabel?.isEmpty == false ? cleanLabel! : email),
                email: email,
                name: userStatus?.name ?? "",
                plan: userStatus?.plan ?? "Free",
                profilePictureUrl: userStatus?.profilePictureUrl ?? "",
                isActive: true,
                addedAt: now
            )
        }

        if let userStatus {
            if !userStatus.name.isEmpty { profile.name = userStatus.name }
            if !userStatus.plan.isEmpty { profile.plan = userStatus.plan }
            if !userStatus.profilePictureUrl.isEmpty { profile.profilePictureUrl = userStatus.profilePictureUrl }
        }
        if let fh = quota.fiveHourFraction { profile.fiveHourFraction = fh }
        if let fhReset = quota.fiveHourResetTime { profile.fiveHourResetTime = fhReset }
        if let wk = quota.weeklyFraction { profile.weeklyFraction = wk }
        if let wkReset = quota.weeklyResetTime { profile.weeklyResetTime = wkReset }
        if !quotaGroups.isEmpty {
            profile.lastQuotaCheck = now
        }
        profile.isActive = true
        profile.needsRelogin = false

        guard credentialStore.writeVaultSession(credData, profileId: profileId) else {
            throw AntigravityAccountError.writeFailed("Could not save session to Keychain vault.")
        }

        for i in index.indices {
            index[i].isActive = (index[i].id == profileId)
        }
        if let idx = existingIdx {
            index[idx] = profile
        } else {
            index.append(profile)
        }

        saveIndexLocked(index)
        return profile
    }

    /// Updates active profile metadata and quota snapshot in the vault.
    /// Set `syncCredentialFromOS = true` only when a new email is detected or on explicit user sync
    /// to avoid unnecessary OS Keychain reads during background polling.
    @discardableResult
    public func syncActiveSession(
        userStatus: AntigravityUserStatus?,
        quotaGroups: [QuotaGroup],
        syncCredentialFromOS: Bool = false,
        now: Date = Date()
    ) -> [AntigravityAccountProfile] {
        syncActiveSessionDetailed(
            userStatus: userStatus,
            quotaGroups: quotaGroups,
            syncCredentialFromOS: syncCredentialFromOS,
            now: now
        ).profiles
    }

    /// Updates active profile metadata and quota snapshot in the vault, returning detailed
    /// credential outcome and whether the active email is actually vaulted.
    @discardableResult
    public func syncActiveSessionDetailed(
        userStatus: AntigravityUserStatus?,
        quotaGroups: [QuotaGroup],
        syncCredentialFromOS: Bool = false,
        now: Date = Date()
    ) -> AccountSyncResult {
        lock.lock()
        defer { lock.unlock() }

        var index = loadIndexLocked()
        var email = userStatus?.email.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var liveCredData: Data? = nil
        var credentialOutcome: AccountSyncCredentialOutcome = .skipped

        if syncCredentialFromOS || email.isEmpty {
            switch credentialStore.readActiveAntigravitySession() {
            case .found(let data):
                let payload = AntigravitySessionPayload.parse(data)
                let credEmail = payload?.email ?? credentialStore.readAppStorageEmail()
                if !email.isEmpty,
                   let credEmail,
                   credEmail.caseInsensitiveCompare(email) != .orderedSame {
                    // OS credential holds a different account's token (e.g. switched in Keychain before Antigravity restarted); do not pollute
                    credentialOutcome = .staleEmail
                } else {
                    liveCredData = data
                    if email.isEmpty, let credEmail {
                        email = credEmail
                    }
                }
            case .notFound:
                credentialOutcome = .notFound
            case .denied(let status):
                credentialOutcome = .denied(status)
            }
        }

        if email.isEmpty {
            email = credentialStore.readAppStorageEmail() ?? ""
        }
        guard !email.isEmpty else {
            return AccountSyncResult(
                profiles: index,
                savedEmailInVault: false,
                credentialOutcome: credentialOutcome
            )
        }

        let quota = Self.extractDualQuota(from: quotaGroups)
        let existingIdx = index.firstIndex { $0.email.caseInsensitiveCompare(email) == .orderedSame }
        var savedEmailInVault = (existingIdx != nil)

        if let idx = existingIdx {
            var updated = index[idx]
            if let userStatus {
                if !userStatus.name.isEmpty { updated.name = userStatus.name }
                if !userStatus.plan.isEmpty { updated.plan = userStatus.plan }
                if !userStatus.profilePictureUrl.isEmpty { updated.profilePictureUrl = userStatus.profilePictureUrl }
            }
            if let fh = quota.fiveHourFraction { updated.fiveHourFraction = fh }
            if let fhReset = quota.fiveHourResetTime { updated.fiveHourResetTime = fhReset }
            if let wk = quota.weeklyFraction { updated.weeklyFraction = wk }
            if let wkReset = quota.weeklyResetTime { updated.weeklyResetTime = wkReset }
            if !quotaGroups.isEmpty {
                updated.lastQuotaCheck = now
            }
            updated.isActive = true
            updated.needsRelogin = false

            for i in index.indices {
                index[i].isActive = (i == idx)
            }
            index[idx] = updated

            if let liveCredData, syncCredentialFromOS {
                if credentialStore.writeVaultSession(liveCredData, profileId: updated.id) {
                    credentialOutcome = .saved
                } else {
                    credentialOutcome = .writeFailed
                }
            }
        } else if let liveCredData {
            let newId = Self.makeProfileId(now: now)
            let created = AntigravityAccountProfile(
                id: newId,
                label: email,
                email: email,
                name: userStatus?.name ?? "",
                plan: userStatus?.plan ?? "Free",
                profilePictureUrl: userStatus?.profilePictureUrl ?? "",
                isActive: true,
                fiveHourFraction: quota.fiveHourFraction ?? 1.0,
                fiveHourResetTime: quota.fiveHourResetTime,
                weeklyFraction: quota.weeklyFraction ?? 1.0,
                weeklyResetTime: quota.weeklyResetTime,
                needsRelogin: false,
                lastQuotaCheck: quotaGroups.isEmpty ? nil : now,
                addedAt: now
            )
            if credentialStore.writeVaultSession(liveCredData, profileId: newId) {
                for i in index.indices {
                    index[i].isActive = false
                }
                index.append(created)
                savedEmailInVault = true
                credentialOutcome = .saved
            } else {
                credentialOutcome = .writeFailed
            }
        }

        saveIndexLocked(index)
        return AccountSyncResult(
            profiles: index,
            savedEmailInVault: savedEmailInVault,
            credentialOutcome: credentialOutcome
        )
    }

    public func markActiveNeedsRelogin() {
        lock.lock()
        defer { lock.unlock() }
        var index = loadIndexLocked()
        var changed = false
        for i in index.indices where index[i].isActive {
            if !index[i].needsRelogin {
                index[i].needsRelogin = true
                changed = true
            }
        }
        if changed {
            saveIndexLocked(index)
        }
    }

    public func markProfileNeedsRelogin(id: String) {
        lock.lock()
        defer { lock.unlock() }
        var index = loadIndexLocked()
        guard let idx = index.firstIndex(where: { $0.id == id }) else { return }
        if !index[idx].needsRelogin || index[idx].isActive {
            index[idx].needsRelogin = true
            index[idx].isActive = false
            saveIndexLocked(index)
        }
    }

    /// Reconciles `isActive` flags in metadata index to match the verified live Antigravity email.
    @discardableResult
    public func setActiveProfileByEmail(_ email: String) -> [AntigravityAccountProfile] {
        lock.lock()
        defer { lock.unlock() }
        let cleaned = email.trimmingCharacters(in: .whitespacesAndNewlines)
        var index = loadIndexLocked()
        guard !cleaned.isEmpty,
              let matchIdx = index.firstIndex(where: { $0.email.caseInsensitiveCompare(cleaned) == .orderedSame }) else {
            return index
        }
        var changed = false
        for i in index.indices {
            let shouldBeActive = (i == matchIdx)
            if index[i].isActive != shouldBeActive {
                index[i].isActive = shouldBeActive
                changed = true
            }
        }
        if changed {
            saveIndexLocked(index)
        }
        return index
    }

    @discardableResult
    public func renameProfile(id: String, newLabel: String) -> AntigravityAccountProfile? {
        lock.lock()
        defer { lock.unlock() }
        let cleaned = newLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        var index = loadIndexLocked()
        guard let idx = index.firstIndex(where: { $0.id == id }) else {
            return nil
        }
        index[idx].label = cleaned
        saveIndexLocked(index)
        return index[idx]
    }

    @discardableResult
    public func updateProfileAppearance(
        id: String,
        label: String?,
        iconName: String?,
        iconColor: String?
    ) -> AntigravityAccountProfile? {
        lock.lock()
        defer { lock.unlock() }
        var index = loadIndexLocked()
        guard let idx = index.firstIndex(where: { $0.id == id }) else {
            return nil
        }
        if let label {
            let cleaned = label.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty {
                index[idx].label = cleaned
            }
        }
        let cleanedIcon = iconName?.trimmingCharacters(in: .whitespacesAndNewlines)
        index[idx].iconName = (cleanedIcon?.isEmpty == false) ? cleanedIcon : nil
        let cleanedColor = iconColor?.trimmingCharacters(in: .whitespacesAndNewlines)
        index[idx].iconColor = (cleanedColor?.isEmpty == false) ? cleanedColor : nil
        saveIndexLocked(index)
        return index[idx]
    }

    public func removeProfile(id: String) throws {
        lock.lock()
        defer { lock.unlock() }
        var index = loadIndexLocked()
        guard let target = index.first(where: { $0.id == id }) else {
            throw AntigravityAccountError.profileNotFound
        }
        if target.isActive {
            throw AntigravityAccountError.cannotDeleteActive
        }
        index.removeAll { $0.id == id }
        saveIndexLocked(index)
        credentialStore.deleteVaultSession(profileId: id)
    }

    /// Performs atomic OS credential & `app_storage.json` switch to `targetId`.
    /// 1. Fast-path if already active.
    /// 2. Backs up outgoing active credential ONLY if its `id_token_email` matches outgoing profile email.
    /// 3. Validates target vault session has a token.
    /// 4. Writes target credential to OS Keychain and `app_storage.json`.
    /// 5. Updates `isActive` flags in metadata index.
    public func performAtomicCredentialSwitch(
        to targetId: String
    ) throws -> (profile: AntigravityAccountProfile, alreadyActive: Bool) {
        lock.lock()
        defer { lock.unlock() }

        var index = loadIndexLocked()
        guard let targetIdx = index.firstIndex(where: { $0.id == targetId }) else {
            throw AntigravityAccountError.profileNotFound
        }
        let targetProfile = index[targetIdx]

        if let activeProfile = index.first(where: { $0.isActive }), activeProfile.id == targetId {
            return (targetProfile, true)
        }

        // 1. Safe outgoing backup with strict email cross-check (never overwrite targetId)
        if case .found(let liveData) = credentialStore.readActiveAntigravitySession(),
           let payload = AntigravitySessionPayload.parse(liveData),
           payload.hasToken {
            let liveEmail = payload.email ?? credentialStore.readAppStorageEmail()
            if let liveEmail, !liveEmail.isEmpty,
               let owner = index.first(where: { $0.email.caseInsensitiveCompare(liveEmail) == .orderedSame }),
               owner.id != targetId {
                _ = credentialStore.writeVaultSession(liveData, profileId: owner.id)
            }
        }

        // 2. Load & validate target session (including strict id_token_email integrity check)
        let targetData: Data
        switch credentialStore.readVaultSessionResult(profileId: targetId) {
        case .found(let data):
            targetData = data
        case .denied(let status):
            // Do NOT mark needsRelogin when Keychain access was denied (e.g. after app rebuild/update)
            throw AntigravityAccountError.keychainDenied(status)
        case .notFound:
            index[targetIdx].needsRelogin = true
            saveIndexLocked(index)
            throw AntigravityAccountError.missingVaultSession
        }

        guard let targetPayload = AntigravitySessionPayload.parse(targetData),
              targetPayload.hasToken else {
            index[targetIdx].needsRelogin = true
            saveIndexLocked(index)
            throw AntigravityAccountError.missingVaultSession
        }

        if let payloadEmail = targetPayload.email?.trimmingCharacters(in: .whitespacesAndNewlines),
           !payloadEmail.isEmpty,
           payloadEmail.caseInsensitiveCompare(targetProfile.email) != .orderedSame {
            index[targetIdx].needsRelogin = true
            saveIndexLocked(index)
            throw AntigravityAccountError.sessionEmailMismatch(
                expected: targetProfile.email,
                actual: payloadEmail
            )
        }

        // 3. Write target session to OS Keychain
        if case .failure(let err) = credentialStore.writeActiveAntigravitySession(targetData) {
            throw err
        }

        // 4. Update app_storage.json email (if file exists)
        _ = credentialStore.writeAppStorageEmail(targetProfile.email)

        // 5. Flip active flags & clear any stale needsRelogin flag on the target
        for i in index.indices {
            index[i].isActive = (i == targetIdx)
        }
        index[targetIdx].needsRelogin = false
        saveIndexLocked(index)

        return (index[targetIdx], false)
    }

    /// Re-writes a vaulted profile's session directly into the active OS Keychain & `app_storage.json`
    /// without backing up the outgoing session. Intended to be called immediately after Antigravity
    /// exits cleanly (before relaunch) so any shutdown flush from the previous process cannot clobber the switch.
    @discardableResult
    public func reapplyVaultSessionToActive(profileId targetId: String) throws -> AntigravityAccountProfile {
        lock.lock()
        defer { lock.unlock() }

        var index = loadIndexLocked()
        guard let targetIdx = index.firstIndex(where: { $0.id == targetId }) else {
            throw AntigravityAccountError.profileNotFound
        }
        let targetProfile = index[targetIdx]

        let targetData: Data
        switch credentialStore.readVaultSessionResult(profileId: targetId) {
        case .found(let data):
            targetData = data
        case .denied(let status):
            throw AntigravityAccountError.keychainDenied(status)
        case .notFound:
            index[targetIdx].needsRelogin = true
            saveIndexLocked(index)
            throw AntigravityAccountError.missingVaultSession
        }

        guard let targetPayload = AntigravitySessionPayload.parse(targetData),
              targetPayload.hasToken else {
            index[targetIdx].needsRelogin = true
            saveIndexLocked(index)
            throw AntigravityAccountError.missingVaultSession
        }

        if let payloadEmail = targetPayload.email?.trimmingCharacters(in: .whitespacesAndNewlines),
           !payloadEmail.isEmpty,
           payloadEmail.caseInsensitiveCompare(targetProfile.email) != .orderedSame {
            index[targetIdx].needsRelogin = true
            saveIndexLocked(index)
            throw AntigravityAccountError.sessionEmailMismatch(
                expected: targetProfile.email,
                actual: payloadEmail
            )
        }

        if case .failure(let err) = credentialStore.writeActiveAntigravitySession(targetData) {
            throw err
        }

        _ = credentialStore.writeAppStorageEmail(targetProfile.email)

        for i in index.indices {
            index[i].isActive = (i == targetIdx)
        }
        index[targetIdx].needsRelogin = false
        saveIndexLocked(index)

        return index[targetIdx]
    }

    /// Clears ONLY the local active Keychain session (no server-side AuthLogout)
    /// so the user can sign into another account without revoking the backed-up account's refresh token.
    @discardableResult
    public func clearActiveLocalSession() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return credentialStore.clearActiveAntigravitySession()
    }

    public static func sortProfilesByWorthwhileness(
        _ profiles: [AntigravityAccountProfile],
        now: Date = Date()
    ) -> [AntigravityAccountProfile] {
        profiles.sorted {
            AntigravityAccountProfile.ranksHigherForCurrentUse($0, $1, now: now)
        }
    }

    public static func selectBestStandbyCandidate(
        from profiles: [AntigravityAccountProfile],
        now: Date = Date(),
        minFiveHourPercent: Int = 15,
        minWeeklyPercent: Int = 10
    ) -> AntigravityAccountProfile? {
        profiles
            .filter { profile in
                !profile.isActive
                    && !profile.needsRelogin
                    && profile.computedStatus(now: now) == .ready
                    && profile.effectiveFiveHourPercent(now: now) > minFiveHourPercent
                    && profile.effectiveWeeklyPercent(now: now) > minWeeklyPercent
            }
            .sorted { lhs, rhs in
                AntigravityAccountProfile.ranksHigherForCurrentUse(lhs, rhs, now: now)
            }
            .first
    }

    public static func extractDualQuota(
        from groups: [QuotaGroup]
    ) -> (fiveHourFraction: Double?, fiveHourResetTime: Date?, weeklyFraction: Double?, weeklyResetTime: Date?) {
        let agyGroups = groups.filter { $0.providerId == QuotaProviderID.antigravity.rawValue || $0.providerId.isEmpty }
        let primaryGroup = agyGroups.first(where: {
            let lower = $0.displayName.lowercased()
            return lower.contains("gemini") && !lower.contains("argon")
        }) ?? agyGroups.first

        guard let group = primaryGroup else {
            return (nil, nil, nil, nil)
        }

        let fiveHourBucket = group.buckets.first {
            let w = $0.window.lowercased()
            return w == "5h" || w == "5hr" || w == "five_hour" || $0.id.lowercased().contains("5h")
        }
        let weeklyBucket = group.buckets.first {
            let w = $0.window.lowercased()
            return w == "weekly" || $0.id.lowercased().contains("weekly")
        }

        return (
            fiveHourBucket?.remainingFraction,
            fiveHourBucket?.resetTime,
            weeklyBucket?.remainingFraction,
            weeklyBucket?.resetTime
        )
    }

    private static func makeProfileId(now: Date) -> String {
        let ms = Int64((now.timeIntervalSince1970 * 1000.0).rounded())
        let suffix = UUID().uuidString.prefix(4).lowercased()
        return "acc_\(ms)_\(suffix)"
    }

    private func loadIndexLocked() -> [AntigravityAccountProfile] {
        guard let data = try? Data(contentsOf: indexFileURL),
              let decoded = try? decoder.decode([AntigravityAccountProfile].self, from: data) else {
            return []
        }
        return decoded
    }

    private func saveIndexLocked(_ profiles: [AntigravityAccountProfile]) {
        let dir = indexFileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data = try? encoder.encode(profiles) {
            try? data.write(to: indexFileURL, options: .atomic)
        }
    }
}
