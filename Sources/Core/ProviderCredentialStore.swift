import Foundation
import Security

public enum KeychainLookupResult: Equatable {
    case found(String)
    case notFound
    case denied(OSStatus)
}

/// Secure macOS Keychain-backed store for optional user-entered provider API keys / session tokens.
/// Never writes secrets in plaintext to UserDefaults or disk.
public enum ProviderCredentialStore {
    private static let serviceName = "OrbitHUD-Provider-Keys"

    public static func loadKey(for provider: QuotaProviderID) -> String? {
        readGenericKeychainPassword(service: serviceName, account: provider.rawValue)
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
        return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
    }

    public static func deleteKey(for provider: QuotaProviderID) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: provider.rawValue
        ]
        SecItemDelete(query as CFDictionary)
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
