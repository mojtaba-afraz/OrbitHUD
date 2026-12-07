import Foundation
import Security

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
        guard !data.isEmpty,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        let emailCandidates: [String?] = [
            obj["id_token_email"] as? String,
            obj["email"] as? String,
            (obj["user"] as? [String: Any])?["email"] as? String
        ]
        let resolvedEmail = emailCandidates
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }

        let tokenCandidates: [String?] = [
            obj["token"] as? String,
            obj["access_token"] as? String,
            obj["accessToken"] as? String,
            obj["refresh_token"] as? String,
            obj["refreshToken"] as? String
        ]
        let hasToken = tokenCandidates
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .contains { !$0.isEmpty }

        return AntigravitySessionPayload(rawJSON: data, email: resolvedEmail, hasToken: hasToken)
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
    func readVaultSession(profileId: String) -> Data?
    func writeVaultSession(_ data: Data, profileId: String) -> Bool
    func deleteVaultSession(profileId: String)
    func readAppStorageEmail() -> String?
    func writeAppStorageEmail(_ email: String) -> Bool
    func clearKeychainDenial()
}

/// macOS Keychain & `app_storage.json` bridge for Antigravity account switching.
/// Active Antigravity session uses `service="gemini"`, `account="antigravity"`.
/// Vaulted backup sessions are stored encrypted in macOS Keychain under `"OrbitHUD-Antigravity-Vault"`.
public final class MacOSAntigravityCredentialStore: AntigravityCredentialStoring {
    private static let activeService = "gemini"
    private static let activeAccount = "antigravity"
    private static let vaultService = "OrbitHUD-Antigravity-Vault"
    private static let appStorageEmailKey = "jetski.onboarding.lastLoginUsername"

    private let appStorageURL: URL
    private let lock = NSLock()
    private var keychainDenied = false

    public static var defaultAppStorageURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return appSupport
            .appendingPathComponent("Antigravity", isDirectory: true)
            .appendingPathComponent("app_storage.json")
    }

    public init(appStorageURL: URL = MacOSAntigravityCredentialStore.defaultAppStorageURL) {
        self.appStorageURL = appStorageURL
    }

    public func clearKeychainDenial() {
        lock.lock()
        keychainDenied = false
        lock.unlock()
    }

    public func readActiveAntigravitySession() -> CredentialReadResult {
        lock.lock()
        let denied = keychainDenied
        lock.unlock()
        if denied {
            return .denied(errSecAuthFailed)
        }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.activeService,
            kSecAttrAccount as String: Self.activeAccount,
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

    public func writeActiveAntigravitySession(_ data: Data) -> Result<Void, AntigravityAccountError> {
        let matchQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.activeService,
            kSecAttrAccount as String: Self.activeAccount
        ]
        let attributesToUpdate: [String: Any] = [
            kSecValueData as String: data
        ]

        // Prefer SecItemUpdate to preserve Antigravity's existing Keychain ACL
        let updateStatus = SecItemUpdate(matchQuery as CFDictionary, attributesToUpdate as CFDictionary)
        if updateStatus == errSecSuccess {
            return .success(())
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
                kSecAttrAccount as String: Self.activeAccount,
                kSecValueData as String: data,
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
            ]
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            if addStatus == errSecSuccess {
                return .success(())
            }
            return .failure(.writeFailed("SecItemAdd returned \(addStatus)"))
        }

        return .failure(.writeFailed("SecItemUpdate returned \(updateStatus)"))
    }

    public func readVaultSession(profileId: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.vaultService,
            kSecAttrAccount as String: profileId,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data, !data.isEmpty else {
            return nil
        }
        return data
    }

    @discardableResult
    public func writeVaultSession(_ data: Data, profileId: String) -> Bool {
        let matchQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.vaultService,
            kSecAttrAccount as String: profileId
        ]
        let updateStatus = SecItemUpdate(matchQuery as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if updateStatus == errSecSuccess {
            return true
        }
        if updateStatus == errSecItemNotFound {
            let addQuery: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: Self.vaultService,
                kSecAttrAccount as String: profileId,
                kSecValueData as String: data,
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
            ]
            return SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess
        }
        return false
    }

    public func deleteVaultSession(profileId: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.vaultService,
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

    public static func readEmailFromAppStorage(at url: URL) -> String? {
        guard let data = try? Data(contentsOf: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let email = obj[appStorageEmailKey] as? String else {
            return nil
        }
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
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
        obj[appStorageEmailKey] = trimmed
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
}
