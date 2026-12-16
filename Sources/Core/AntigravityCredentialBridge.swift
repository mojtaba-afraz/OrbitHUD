import Foundation
import Security
import CryptoKit

public struct AntigravitySessionPayload: Equatable, Sendable {
    public let rawJSON: Data
    public let email: String?
    public let hasToken: Bool

    public init(rawJSON: Data, email: String?, hasToken: Bool) {
        self.rawJSON = rawJSON
        self.email = email
        self.hasToken = hasToken
    }

    public static func parse(_ data: Data) -> AntigravitySessionPayload? {
        guard !data.isEmpty else {
            return nil
        }

        if let str = String(data: data, encoding: .utf8) {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                return nil
            }

            // Antigravity (zalando/go-keyring) encodes JSON payloads as "go-keyring-base64:<base64>"
            let goKeyringPrefix = "go-keyring-base64:"
            if trimmed.hasPrefix(goKeyringPrefix) {
                let b64Part = String(trimmed.dropFirst(goKeyringPrefix.count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !b64Part.isEmpty,
                      let decoded = Data(base64Encoded: b64Part),
                      !decoded.isEmpty else {
                    return nil
                }
                if let decodedPayload = parseJSONObject(decoded, originalData: data) {
                    return decodedPayload
                }
                if let innerStr = String(data: decoded, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !innerStr.isEmpty {
                    return AntigravitySessionPayload(rawJSON: data, email: nil, hasToken: true)
                }
                return AntigravitySessionPayload(rawJSON: data, email: nil, hasToken: true)
            }

            if trimmed.hasPrefix("{") {
                return parseJSONObject(data, originalData: data)
            }

            if trimmed.hasPrefix("[") {
                return nil
            }

            // Non-JSON opaque session token / JWT / base64 credential stored in Keychain
            return AntigravitySessionPayload(rawJSON: data, email: nil, hasToken: true)
        }

        // Non-UTF8 binary/protobuf session payload stored in Keychain
        return AntigravitySessionPayload(rawJSON: data, email: nil, hasToken: true)
    }

    private static func parseJSONObject(_ jsonData: Data, originalData: Data) -> AntigravitySessionPayload? {
        guard let obj = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
            return nil
        }
        let resolvedEmail = findFirstString(
            in: obj,
            matchingKeys: ["id_token_email", "email", "user_email", "userEmail", "account_email", "accountEmail"]
        )
        let hasToken = findFirstString(
            in: obj,
            matchingKeys: [
                "token", "access_token", "accessToken",
                "refresh_token", "refreshToken",
                "id_token", "idToken",
                "oauth_token", "oauthToken",
                "session_token", "sessionToken",
                "api_key", "apiKey",
                "credential", "secret"
            ]
        ) != nil
        return AntigravitySessionPayload(rawJSON: originalData, email: resolvedEmail, hasToken: hasToken)
    }

    private static func findFirstString(
        in dict: [String: Any],
        matchingKeys keys: [String],
        depth: Int = 0
    ) -> String? {
        guard depth <= 4 else { return nil }
        for key in keys {
            if let str = dict[key] as? String {
                let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    return trimmed
                }
            }
        }
        for value in dict.values {
            if let nested = value as? [String: Any],
               let found = findFirstString(in: nested, matchingKeys: keys, depth: depth + 1) {
                return found
            }
        }
        return nil
    }
}

public enum CredentialReadResult: Equatable {
    case found(Data)
    case notFound
    case denied(OSStatus)
}

public protocol AntigravityCredentialStoring: AnyObject {
    func readActiveAntigravitySession() -> CredentialReadResult
    func writeActiveAntigravitySession(_ data: Data) -> Result<Void, AntigravityAccountError>
    func clearActiveAntigravitySession() -> Bool
    func readVaultSession(profileId: String) -> Data?
    func readVaultSessionResult(profileId: String) -> CredentialReadResult
    func writeVaultSession(_ data: Data, profileId: String) -> Bool
    func deleteVaultSession(profileId: String)
    func readAppStorageEmail() -> String?
    func writeAppStorageEmail(_ email: String) -> Bool
    func clearAppStorageEmail() -> Bool
    func clearKeychainDenial()
}

public extension AntigravityCredentialStoring {
    func clearActiveAntigravitySession() -> Bool {
        false
    }

    func clearAppStorageEmail() -> Bool {
        false
    }

    func readVaultSessionResult(profileId: String) -> CredentialReadResult {
        if let data = readVaultSession(profileId: profileId), !data.isEmpty {
            return .found(data)
        }
        return .notFound
    }
}

/// Abstract Keychain store for the single 256-bit master key protecting the encrypted vault file.
public protocol VaultMasterKeyStoring: AnyObject {
    func readMasterKey() -> CredentialReadResult
    func writeMasterKey(_ keyData: Data) -> Bool
}

public final class KeychainVaultMasterKeyStore: VaultMasterKeyStoring {
    private static let masterKeyService = "OrbitHUD-Vault-MasterKey"
    private static let masterKeyAccount = "default"

    public init() {}

    public func readMasterKey() -> CredentialReadResult {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.masterKeyService,
            kSecAttrAccount as String: Self.masterKeyAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return .notFound
        }
        if status != errSecSuccess {
            return .denied(status)
        }
        guard let data = result as? Data, data.count == 32 else {
            return .notFound
        }
        return .found(data)
    }

    public func writeMasterKey(_ keyData: Data) -> Bool {
        let deleteQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.masterKeyService,
            kSecAttrAccount as String: Self.masterKeyAccount
        ]
        SecItemDelete(deleteQuery as CFDictionary)

        let addQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.masterKeyService,
            kSecAttrAccount as String: Self.masterKeyAccount,
            kSecValueData as String: keyData,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]
        return SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess
    }
}

/// AES-256-GCM encrypted vault file store backed by a single Keychain master key.
/// Eliminates per-account Keychain ACL churn on ad-hoc builds and limits rebuild prompts
/// to at most one master key across all saved accounts.
public final class EncryptedVaultFileStore {
    private let fileURL: URL
    private let masterKeyStore: VaultMasterKeyStoring
    private var cachedMasterKeyData: Data?

    public static var defaultVaultFileURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        let dir = appSupport.appendingPathComponent("AntigravityUsageWidget", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("antigravity_vault.enc")
    }

    public init(
        fileURL: URL = EncryptedVaultFileStore.defaultVaultFileURL,
        masterKeyStore: VaultMasterKeyStoring = KeychainVaultMasterKeyStore()
    ) {
        self.fileURL = fileURL
        self.masterKeyStore = masterKeyStore
    }

    public func readSessionResult(profileId: String) -> CredentialReadResult {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return .notFound
        }
        switch loadSessionsMap() {
        case .loaded(let map):
            guard let b64 = map[profileId],
                  let data = Data(base64Encoded: b64),
                  !data.isEmpty else {
                return .notFound
            }
            return .found(data)
        case .notFound:
            return .notFound
        case .denied(let status):
            return .denied(status)
        case .corrupted:
            return .notFound
        }
    }

    public func writeSession(_ data: Data, profileId: String) -> Bool {
        var map: [String: String]
        let symmetricKey: SymmetricKey

        if FileManager.default.fileExists(atPath: fileURL.path) {
            switch loadSessionsMap() {
            case .loaded(let existing):
                map = existing
                guard let key = tryGetCachedOrReadKey() else { return false }
                symmetricKey = key
            case .notFound:
                map = [:]
                guard let key = resolveOrCreateMasterKeyForEmptyVault() else { return false }
                symmetricKey = key
            case .denied, .corrupted:
                // Never overwrite an existing encrypted vault if master key access was denied or unreadable
                return false
            }
        } else {
            map = [:]
            guard let key = resolveOrCreateMasterKeyForEmptyVault() else { return false }
            symmetricKey = key
        }

        map[profileId] = data.base64EncodedString()
        return saveSessionsMap(map, key: symmetricKey)
    }

    public func deleteSession(profileId: String) {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return
        }
        guard case .loaded(var map) = loadSessionsMap(),
              let key = tryGetCachedOrReadKey() else {
            return
        }
        guard map.removeValue(forKey: profileId) != nil else {
            return
        }
        _ = saveSessionsMap(map, key: key)
    }

    private enum MapLoadResult {
        case loaded([String: String])
        case notFound
        case denied(OSStatus)
        case corrupted
    }

    private func loadSessionsMap() -> MapLoadResult {
        guard let sealedBytes = try? Data(contentsOf: fileURL), !sealedBytes.isEmpty else {
            return .notFound
        }

        let keyData: Data
        if let cachedMasterKeyData {
            keyData = cachedMasterKeyData
        } else {
            switch masterKeyStore.readMasterKey() {
            case .found(let data):
                cachedMasterKeyData = data
                keyData = data
            case .denied(let status):
                return .denied(status)
            case .notFound:
                return .corrupted
            }
        }

        do {
            let box = try AES.GCM.SealedBox(combined: sealedBytes)
            let plaintext = try AES.GCM.open(box, using: SymmetricKey(data: keyData))
            guard let map = try JSONSerialization.jsonObject(with: plaintext) as? [String: String] else {
                return .corrupted
            }
            return .loaded(map)
        } catch {
            return .corrupted
        }
    }

    private func tryGetCachedOrReadKey() -> SymmetricKey? {
        if let cachedMasterKeyData {
            return SymmetricKey(data: cachedMasterKeyData)
        }
        if case .found(let data) = masterKeyStore.readMasterKey() {
            cachedMasterKeyData = data
            return SymmetricKey(data: data)
        }
        return nil
    }

    private func resolveOrCreateMasterKeyForEmptyVault() -> SymmetricKey? {
        if let cachedMasterKeyData {
            return SymmetricKey(data: cachedMasterKeyData)
        }
        switch masterKeyStore.readMasterKey() {
        case .found(let data):
            cachedMasterKeyData = data
            return SymmetricKey(data: data)
        case .denied:
            return nil
        case .notFound:
            var randomBytes = [UInt8](repeating: 0, count: 32)
            let rngStatus = SecRandomCopyBytes(kSecRandomDefault, randomBytes.count, &randomBytes)
            let newKeyData: Data
            if rngStatus == errSecSuccess {
                newKeyData = Data(randomBytes)
            } else {
                newKeyData = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
            }
            guard masterKeyStore.writeMasterKey(newKeyData) else {
                return nil
            }
            cachedMasterKeyData = newKeyData
            return SymmetricKey(data: newKeyData)
        }
    }

    private func saveSessionsMap(_ map: [String: String], key: SymmetricKey) -> Bool {
        do {
            let dir = fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let json = try JSONSerialization.data(withJSONObject: map, options: [.sortedKeys])
            let sealed = try AES.GCM.seal(json, using: key)
            guard let combined = sealed.combined else { return false }
            try combined.write(to: fileURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
            return true
        } catch {
            return false
        }
    }
}

/// macOS Keychain & `app_storage.json` bridge for Antigravity account switching.
/// Active Antigravity sessions (`service="gemini"`, `account="antigravity-unified"` on modern
/// Antigravity with legacy `account="antigravity"` fallback) are read and written primarily via
/// Apple's `/usr/bin/security` CLI (the same `apple-tool:` Keychain partition used by Antigravity's
/// `go-keyring`), avoiding macOS Keychain password prompts across account logins and ad-hoc rebuilds.
/// Vaulted backup sessions live in an AES-256-GCM vault protected by a single Keychain master key,
/// with transparent lazy migration from legacy per-profile Keychain items.
public final class MacOSAntigravityCredentialStore: AntigravityCredentialStoring {
    public static let activeService = "gemini"
    public static let unifiedActiveAccount = "antigravity-unified"
    public static let legacyActiveAccount = "antigravity"
    private static let legacyVaultService = "OrbitHUD-Antigravity-Vault"
    private static let primaryAppStorageEmailKey = "agy.onboarding.lastLoginUsername"
    private static let legacyAppStorageEmailKey = "jetski.onboarding.lastLoginUsername"
    private static let securityToolPath = "/usr/bin/security"

    private let appStorageURL: URL
    private let unifiedSessionSentinelURL: URL
    private let encryptedVault: EncryptedVaultFileStore
    private let lock = NSLock()
    private var keychainDenied = false

    public static var defaultAppStorageURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return appSupport
            .appendingPathComponent("Antigravity", isDirectory: true)
            .appendingPathComponent("app_storage.json")
    }

    public static var defaultUnifiedSessionSentinelURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini", isDirectory: true)
            .appendingPathComponent("antigravity-unified-session")
    }

    public init(
        appStorageURL: URL = MacOSAntigravityCredentialStore.defaultAppStorageURL,
        unifiedSessionSentinelURL: URL = MacOSAntigravityCredentialStore.defaultUnifiedSessionSentinelURL,
        encryptedVault: EncryptedVaultFileStore = EncryptedVaultFileStore()
    ) {
        self.appStorageURL = appStorageURL
        self.unifiedSessionSentinelURL = unifiedSessionSentinelURL
        self.encryptedVault = encryptedVault
    }

    public func clearKeychainDenial() {
        lock.lock()
        keychainDenied = false
        lock.unlock()
    }

    public static func payloadHasUnifiedFlag(_ data: Data) -> Bool {
        guard let str = String(data: data, encoding: .utf8) else { return false }
        let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
        let goKeyringPrefix = "go-keyring-base64:"
        let jsonData: Data
        if trimmed.hasPrefix(goKeyringPrefix) {
            let b64 = String(trimmed.dropFirst(goKeyringPrefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let decoded = Data(base64Encoded: b64) else { return false }
            jsonData = decoded
        } else if trimmed.hasPrefix("{") {
            jsonData = data
        } else {
            return false
        }
        guard let obj = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
            return false
        }
        return (obj["unified"] as? Bool) == true
    }

    /// Ensures a session payload carries `"unified": true` when written to Antigravity's
    /// modern `antigravity-unified` Keychain slot, preserving all OAuth fields and encoding.
    public static func adaptPayloadForUnifiedSession(_ data: Data) -> Data {
        guard let str = String(data: data, encoding: .utf8) else { return data }
        let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
        let goKeyringPrefix = "go-keyring-base64:"
        if trimmed.hasPrefix(goKeyringPrefix) {
            let b64 = String(trimmed.dropFirst(goKeyringPrefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let decoded = Data(base64Encoded: b64),
                  var obj = try? JSONSerialization.jsonObject(with: decoded) as? [String: Any] else {
                return data
            }
            if (obj["unified"] as? Bool) == true {
                return data
            }
            obj["unified"] = true
            guard let outJSON = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]) else {
                return data
            }
            return Data((goKeyringPrefix + outJSON.base64EncodedString()).utf8)
        }
        if trimmed.hasPrefix("{"),
           var obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if (obj["unified"] as? Bool) == true {
                return data
            }
            obj["unified"] = true
            if let outJSON = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]) {
                return outJSON
            }
        }
        return data
    }

    public func readActiveAntigravitySession() -> CredentialReadResult {
        lock.lock()
        let denied = keychainDenied
        lock.unlock()
        if denied {
            return .denied(errSecAuthFailed)
        }

        // Modern Antigravity (unified session) reads/writes `account="antigravity-unified"`.
        // Prefer it first and transparently fall back to legacy `account="antigravity"`.
        let unifiedRes = readActiveKeychainItem(account: Self.unifiedActiveAccount)
        switch unifiedRes {
        case .found:
            return unifiedRes
        case .denied:
            return unifiedRes
        case .notFound:
            break
        }

        return readActiveKeychainItem(account: Self.legacyActiveAccount)
    }

    private func readActiveKeychainItem(account: String) -> CredentialReadResult {
        // 1. Prefer `/usr/bin/security` so we share Antigravity's `apple-tool:` ACL with zero prompts.
        if FileManager.default.isExecutableFile(atPath: Self.securityToolPath) {
            let cliRes = Self.runSecurityCLI(
                arguments: ["find-generic-password", "-s", Self.activeService, "-a", account, "-w"]
            )
            switch cliRes.exitCode {
            case 0:
                if let decoded = Self.decodeSecurityPasswordOutput(cliRes.stdout), !decoded.isEmpty {
                    return .found(decoded)
                }
                return .notFound
            case 44:
                return .notFound
            case 36, 51, 128:
                let status = Self.osStatusForSecurityCLIExit(cliRes.exitCode)
                lock.lock()
                keychainDenied = true
                lock.unlock()
                return .denied(status)
            default:
                break
            }
        }

        // 2. Fallback to Security.framework ONLY if `/usr/bin/security` is unavailable or hit an unexpected error.
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.activeService,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return .notFound
        }
        if status != errSecSuccess {
            if status == errSecAuthFailed || status == errSecUserCanceled || status == errSecInteractionNotAllowed {
                lock.lock()
                keychainDenied = true
                lock.unlock()
            }
            return .denied(status)
        }

        guard let data = result as? Data, !data.isEmpty else {
            return .notFound
        }
        return .found(data)
    }

    private func activeKeychainItemExists(account: String) -> Bool {
        if FileManager.default.isExecutableFile(atPath: Self.securityToolPath) {
            let cliRes = Self.runSecurityCLI(
                arguments: ["find-generic-password", "-s", Self.activeService, "-a", account]
            )
            return cliRes.exitCode == 0
        }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.activeService,
            kSecAttrAccount as String: account,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    private func shouldWriteUnifiedSlot(for data: Data) -> Bool {
        if FileManager.default.fileExists(atPath: unifiedSessionSentinelURL.path) {
            return true
        }
        if Self.payloadHasUnifiedFlag(data) {
            return true
        }
        return activeKeychainItemExists(account: Self.unifiedActiveAccount)
    }

    public static let securityInteractiveMaxLineBytes = 3800

    public static func verifySessionBytesMatch(
        expected: Data,
        readResult: CredentialReadResult
    ) -> Result<Void, AntigravityAccountError> {
        switch readResult {
        case .found(let actual):
            if actual == expected {
                return .success(())
            }
            return .failure(.writeFailed("Keychain write verification failed: stored bytes (\(actual.count)B) did not match expected session (\(expected.count)B)."))
        case .notFound:
            return .failure(.writeFailed("Keychain write verification failed: item could not be read back after writing."))
        case .denied(let status):
            return .failure(.keychainDenied(status))
        }
    }

    public func writeActiveAntigravitySession(_ data: Data) -> Result<Void, AntigravityAccountError> {
        guard !data.isEmpty else {
            return .failure(.writeFailed("Refusing to write empty session payload."))
        }
        clearKeychainDenial()

        if shouldWriteUnifiedSlot(for: data) {
            let unifiedData = Self.adaptPayloadForUnifiedSession(data)
            let unifiedResult = writeActiveKeychainItem(unifiedData, account: Self.unifiedActiveAccount)
            if case .failure = unifiedResult {
                return unifiedResult
            }
            // Keep legacy slot synchronized as well so Antigravity IDE / older tools never disagree
            _ = writeActiveKeychainItem(data, account: Self.legacyActiveAccount)
            return .success(())
        }

        return writeActiveKeychainItem(data, account: Self.legacyActiveAccount)
    }

    private func writeActiveKeychainItem(_ data: Data, account: String) -> Result<Void, AntigravityAccountError> {
        // 1. Prefer `/usr/bin/security -i` so the secret never appears in `argv` (`ps`)
        //    and the item preserves/receives the `apple-tool:` ACL expected by Antigravity.
        if FileManager.default.isExecutableFile(atPath: Self.securityToolPath),
           let cmd = Self.buildSafeSecurityInteractiveAddCommand(
               service: Self.activeService,
               account: account,
               data: data
           ) {
            var cliRes = Self.runSecurityCLI(arguments: ["-i"], stdinText: cmd)
            if cliRes.exitCode == 128 {
                lock.lock()
                keychainDenied = true
                lock.unlock()
                return .failure(.keychainDenied(errSecUserCanceled))
            }

            // If an existing item had an incompatible ACL (e.g. from an earlier SecItemAdd),
            // delete it and recreate via `/usr/bin/security -i` so Antigravity's go-keyring can read it.
            if cliRes.exitCode != 0 {
                _ = deleteActiveKeychainItemOnly(account: account)
                cliRes = Self.runSecurityCLI(arguments: ["-i"], stdinText: cmd)
                if cliRes.exitCode == 128 {
                    lock.lock()
                    keychainDenied = true
                    lock.unlock()
                    return .failure(.keychainDenied(errSecUserCanceled))
                }
            }

            if cliRes.exitCode == 0 {
                let verifyRes = Self.verifySessionBytesMatch(
                    expected: data,
                    readResult: readActiveKeychainItem(account: account)
                )
                if case .success = verifyRes {
                    return .success(())
                }
                // One clean delete + recreate retry if a stale/duplicate entry shadowed the update
                _ = deleteActiveKeychainItemOnly(account: account)
                let retryRes = Self.runSecurityCLI(arguments: ["-i"], stdinText: cmd)
                if retryRes.exitCode == 0 {
                    return Self.verifySessionBytesMatch(
                        expected: data,
                        readResult: readActiveKeychainItem(account: account)
                    )
                }
                return verifyRes
            }
        }

        // 2. Fallback to Security.framework ONLY when `/usr/bin/security` is unavailable
        //    or the payload exceeds the interactive line buffer.
        let matchQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.activeService,
            kSecAttrAccount as String: account
        ]
        let attributesToUpdate: [String: Any] = [
            kSecValueData as String: data
        ]

        let updateStatus = SecItemUpdate(matchQuery as CFDictionary, attributesToUpdate as CFDictionary)
        if updateStatus == errSecSuccess {
            return Self.verifySessionBytesMatch(
                expected: data,
                readResult: readActiveKeychainItem(account: account)
            )
        }
        if updateStatus == errSecAuthFailed || updateStatus == errSecUserCanceled || updateStatus == errSecInteractionNotAllowed {
            lock.lock()
            keychainDenied = true
            lock.unlock()
            return .failure(.keychainDenied(updateStatus))
        }

        if updateStatus == errSecItemNotFound {
            let addQuery: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: Self.activeService,
                kSecAttrAccount as String: account,
                kSecValueData as String: data,
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
            ]
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            if addStatus == errSecSuccess {
                return Self.verifySessionBytesMatch(
                    expected: data,
                    readResult: readActiveKeychainItem(account: account)
                )
            }
            return .failure(.writeFailed("SecItemAdd returned \(addStatus)"))
        }

        return .failure(.writeFailed("SecItemUpdate returned \(updateStatus)"))
    }

    @discardableResult
    private func deleteActiveKeychainItemOnly(account: String) -> Bool {
        var deletedViaCLI = false
        if FileManager.default.isExecutableFile(atPath: Self.securityToolPath) {
            let cliRes = Self.runSecurityCLI(
                arguments: ["delete-generic-password", "-s", Self.activeService, "-a", account]
            )
            deletedViaCLI = (cliRes.exitCode == 0 || cliRes.exitCode == 44)
        }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.activeService,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        return deletedViaCLI || status == errSecSuccess || status == errSecItemNotFound
    }

    @discardableResult
    public func clearActiveAntigravitySession() -> Bool {
        // Deletes ONLY the local macOS Keychain items (`antigravity-unified` and legacy `antigravity`)
        // and app_storage lastLoginUsername without calling server-side AuthLogout,
        // keeping previously backed-up OAuth refresh tokens valid on Google's servers.
        let clearedUnified = deleteActiveKeychainItemOnly(account: Self.unifiedActiveAccount)
        let clearedLegacy = deleteActiveKeychainItemOnly(account: Self.legacyActiveAccount)
        _ = clearAppStorageEmail()
        return clearedUnified && clearedLegacy
    }

    public func readVaultSession(profileId: String) -> Data? {
        if case .found(let data) = readVaultSessionResult(profileId: profileId) {
            return data
        }
        return nil
    }

    public func readVaultSessionResult(profileId: String) -> CredentialReadResult {
        switch encryptedVault.readSessionResult(profileId: profileId) {
        case .found(let data):
            return .found(data)
        case .denied(let status):
            return .denied(status)
        case .notFound:
            break
        }

        // Lazy migration fallback for profiles stored in legacy per-account Keychain items
        let legacyRes = readLegacyVaultSessionResult(profileId: profileId)
        if case .found(let data) = legacyRes {
            if encryptedVault.writeSession(data, profileId: profileId) {
                deleteLegacyVaultSession(profileId: profileId)
            }
        }
        return legacyRes
    }

    @discardableResult
    public func writeVaultSession(_ data: Data, profileId: String) -> Bool {
        if encryptedVault.writeSession(data, profileId: profileId) {
            deleteLegacyVaultSession(profileId: profileId)
            return true
        }
        return false
    }

    public func deleteVaultSession(profileId: String) {
        encryptedVault.deleteSession(profileId: profileId)
        deleteLegacyVaultSession(profileId: profileId)
    }

    private func readLegacyVaultSessionResult(profileId: String) -> CredentialReadResult {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.legacyVaultService,
            kSecAttrAccount as String: profileId,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return .notFound
        }
        if status != errSecSuccess {
            return .denied(status)
        }
        guard let data = result as? Data, !data.isEmpty else {
            return .notFound
        }
        return .found(data)
    }

    private func deleteLegacyVaultSession(profileId: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.legacyVaultService,
            kSecAttrAccount as String: profileId
        ]
        SecItemDelete(query as CFDictionary)
    }

    public func readAppStorageEmail() -> String? {
        Self.readEmailFromAppStorage(at: appStorageURL)
    }

    @discardableResult
    public func writeAppStorageEmail(_ email: String) -> Bool {
        Self.writeEmailToAppStorage(email, at: appStorageURL)
    }

    @discardableResult
    public func clearAppStorageEmail() -> Bool {
        Self.clearEmailFromAppStorage(at: appStorageURL)
    }

    public static func readEmailFromAppStorage(at url: URL) -> String? {
        guard let data = try? Data(contentsOf: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        for key in [primaryAppStorageEmailKey, legacyAppStorageEmailKey] {
            if let email = obj[key] as? String {
                let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    return trimmed
                }
            }
        }
        return nil
    }

    @discardableResult
    public static func writeEmailToAppStorage(_ email: String, at url: URL) -> Bool {
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, FileManager.default.fileExists(atPath: url.path) else {
            return false
        }
        guard let data = try? Data(contentsOf: url),
              var obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return false
        }
        obj[primaryAppStorageEmailKey] = trimmed
        if obj[legacyAppStorageEmailKey] != nil {
            obj[legacyAppStorageEmailKey] = trimmed
        }
        guard let outData = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]) else {
            return false
        }
        do {
            try outData.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    @discardableResult
    public static func clearEmailFromAppStorage(at url: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return true
        }
        guard let data = try? Data(contentsOf: url),
              var obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return false
        }
        let hadPrimary = obj.removeValue(forKey: primaryAppStorageEmailKey) != nil
        let hadLegacy = obj.removeValue(forKey: legacyAppStorageEmailKey) != nil
        guard hadPrimary || hadLegacy else {
            return true
        }
        guard let outData = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]) else {
            return false
        }
        do {
            try outData.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    // MARK: - `/usr/bin/security` CLI Helpers

    public static func buildSecurityInteractiveAddCommand(
        service: String,
        account: String,
        data: Data
    ) -> String {
        let hex = data.map { String(format: "%02x", $0) }.joined()
        return "add-generic-password -U -s \(quoteSecurityArg(service)) -a \(quoteSecurityArg(account)) -X \(hex)\n"
    }

    /// Builds an interactive `/usr/bin/security -i` command that strictly stays below macOS's
    /// 4096-byte stdin line buffer (`fgets`) so payloads are never silently truncated.
    public static func buildSafeSecurityInteractiveAddCommand(
        service: String,
        account: String,
        data: Data,
        maxLineBytes: Int = securityInteractiveMaxLineBytes
    ) -> String? {
        let hexCmd = buildSecurityInteractiveAddCommand(service: service, account: account, data: data)
        if hexCmd.utf8.count <= maxLineBytes {
            return hexCmd
        }
        // Fallback to `-w` (half the size of `-X`) for single-line printable ASCII payloads like `go-keyring-base64:...`
        if let ascii = String(data: data, encoding: .utf8),
           ascii.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value <= 0x7E }) {
            let wordCmd = "add-generic-password -U -s \(quoteSecurityArg(service)) -a \(quoteSecurityArg(account)) -w \(quoteSecurityArg(ascii))\n"
            if wordCmd.utf8.count <= maxLineBytes {
                return wordCmd
            }
        }
        return nil
    }

    private static func quoteSecurityArg(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }

    public static func decodeSecurityPasswordOutput(_ rawStdout: Data) -> Data? {
        var trimmed = rawStdout
        while let last = trimmed.last, last == 0x0A || last == 0x0D {
            trimmed.removeLast()
        }
        guard !trimmed.isEmpty else { return nil }

        // `/usr/bin/security -w` emits lowercase hex when the stored item contains newlines or non-ASCII bytes.
        if let str = String(data: trimmed, encoding: .utf8),
           str.count >= 4,
           str.count % 2 == 0,
           str.unicodeScalars.allSatisfy({
               ($0.value >= 48 && $0.value <= 57)
                   || ($0.value >= 65 && $0.value <= 70)
                   || ($0.value >= 97 && $0.value <= 102)
           }),
           let hexDecoded = decodeHexString(str) {
            if let decodedStr = String(data: hexDecoded, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
               decodedStr.hasPrefix("{") || decodedStr.hasPrefix("go-keyring-base64:") {
                return hexDecoded
            }
        }

        return trimmed
    }

    private static func decodeHexString(_ hex: String) -> Data? {
        var out = Data()
        out.reserveCapacity(hex.count / 2)
        var idx = hex.startIndex
        while idx < hex.endIndex {
            let nextIdx = hex.index(idx, offsetBy: 2)
            guard let byte = UInt8(hex[idx..<nextIdx], radix: 16) else { return nil }
            out.append(byte)
            idx = nextIdx
        }
        return out
    }

    private static func osStatusForSecurityCLIExit(_ exitCode: Int32) -> OSStatus {
        switch exitCode {
        case 128: return errSecUserCanceled
        case 36: return errSecInteractionNotAllowed
        case 51: return errSecAuthFailed
        default: return errSecAuthFailed
        }
    }

    private static func runSecurityCLI(
        arguments: [String],
        stdinText: String? = nil,
        timeoutSeconds: Double = 30.0
    ) -> (exitCode: Int32, stdout: Data, stderr: Data) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: securityToolPath)
        proc.arguments = arguments

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        proc.standardOutput = stdoutPipe
        proc.standardError = stderrPipe

        if let stdinText {
            let stdinPipe = Pipe()
            proc.standardInput = stdinPipe
            if let inputData = stdinText.data(using: .utf8) {
                stdinPipe.fileHandleForWriting.write(inputData)
            }
            try? stdinPipe.fileHandleForWriting.close()
        } else {
            proc.standardInput = FileHandle.nullDevice
        }

        let doneSem = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in
            doneSem.signal()
        }

        do {
            try proc.run()
        } catch {
            return (-1, Data(), Data())
        }

        let ioGroup = DispatchGroup()
        var outData = Data()
        var errData = Data()

        ioGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            outData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
            ioGroup.leave()
        }
        ioGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            ioGroup.leave()
        }

        let waitRes = doneSem.wait(timeout: .now() + timeoutSeconds)
        if waitRes == .timedOut {
            proc.terminate()
            _ = doneSem.wait(timeout: .now() + 0.5)
            _ = ioGroup.wait(timeout: .now() + 0.5)
            return (128, Data(), Data())
        }

        _ = ioGroup.wait(timeout: .now() + 1.0)
        return (proc.terminationStatus, outData, errData)
    }
}
