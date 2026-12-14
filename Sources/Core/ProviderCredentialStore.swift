import Foundation
import Security

public enum KeychainLookupResult: Equatable {
    case found(String)
    case notFound
    case denied(OSStatus)
    /// The store could not answer right now (read timed out, keychain not ready yet at login).
    /// Unlike `denied` this is never sticky: the next background poll simply tries again.
    case unavailable
}

/// Secure macOS Keychain-backed store for optional user-entered provider API keys / session tokens.
/// Never writes secrets in plaintext to UserDefaults or disk.
public enum ProviderCredentialStore {
    private static let serviceName = "OrbitHUD-Provider-Keys"

    // Our own items are ACL'd to this (ad-hoc signed) binary, so after every update each read
    // can prompt. Read each key at most once per launch; a denial is remembered until
    // `clearDeniedKeys()` (user-initiated refresh) so background polling never re-prompts.
    private static let cacheLock = NSLock()
    private static var cachedKeys: [QuotaProviderID: String] = [:]
    private static var resolvedProviders: Set<QuotaProviderID> = []
    private static var deniedProviders: Set<QuotaProviderID> = []

    public static func loadKey(for provider: QuotaProviderID) -> String? {
        cacheLock.lock()
        if resolvedProviders.contains(provider) {
            let cached = cachedKeys[provider]
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()

        let result = readGenericKeychainPasswordDetailed(service: serviceName, account: provider.rawValue)

        cacheLock.lock()
        defer { cacheLock.unlock() }
        resolvedProviders.insert(provider)
        switch result {
        case .found(let value):
            cachedKeys[provider] = value
            deniedProviders.remove(provider)
            return value
        case .notFound:
            cachedKeys.removeValue(forKey: provider)
            deniedProviders.remove(provider)
            return nil
        case .denied:
            cachedKeys.removeValue(forKey: provider)
            deniedProviders.insert(provider)
            return nil
        case .unavailable:
            resolvedProviders.remove(provider)
            return cachedKeys[provider]
        }
    }

    /// Lets the next `loadKey` retry providers whose read was denied.
    public static func clearDeniedKeys() {
        cacheLock.lock()
        resolvedProviders.subtract(deniedProviders)
        deniedProviders.removeAll()
        cacheLock.unlock()
    }

    private static func updateCache(_ value: String?, for provider: QuotaProviderID) {
        cacheLock.lock()
        resolvedProviders.insert(provider)
        deniedProviders.remove(provider)
        if let value {
            cachedKeys[provider] = value
        } else {
            cachedKeys.removeValue(forKey: provider)
        }
        cacheLock.unlock()
    }

    @discardableResult
    public static func saveKey(_ rawValue: String, for provider: QuotaProviderID) -> Bool {
        let cleaned = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty {
            deleteKey(for: provider)
            return true
        }
        deleteKey(for: provider)
        guard let data = cleaned.data(using: .utf8) else { return false }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: provider.rawValue,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]
        let saved = SecItemAdd(query as CFDictionary, nil) == errSecSuccess
        updateCache(saved ? cleaned : nil, for: provider)
        return saved
    }

    public static func deleteKey(for provider: QuotaProviderID) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: provider.rawValue
        ]
        SecItemDelete(query as CFDictionary)
        updateCache(nil, for: provider)
    }

    public static func hasKey(for provider: QuotaProviderID) -> Bool {
        guard let key = loadKey(for: provider) else { return false }
        return !key.isEmpty
    }

    public static func readGenericKeychainPassword(service: String, account: String? = nil) -> String? {
        if case .found(let value) = readGenericKeychainPasswordDetailed(service: service, account: account) {
            return value
        }
        return nil
    }

    public static func readGenericKeychainPasswordDetailed(service: String, account: String? = nil) -> KeychainLookupResult {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        if let account {
            query[kSecAttrAccount as String] = account
        }
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return .notFound
        }
        if status != errSecSuccess {
            return .denied(status)
        }
        guard let data = result as? Data,
              let str = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !str.isEmpty else {
            return .notFound
        }
        return .found(str)
    }
}
