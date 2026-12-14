import Foundation
import Security
import CryptoKit

private func sha256Fingerprint(_ raw: String) -> String {
    let digest = SHA256.hash(data: Data(raw.utf8))
    return digest.prefix(12).map { String(format: "%02x", $0) }.joined()
}

public enum QuotaProviderID: String, CaseIterable, Codable, Identifiable, Hashable {
    case antigravity = "antigravity"
    case claudeCode = "claude-code"
    case codex = "codex"
    case cursor = "cursor"
    case githubCopilot = "github-copilot"
    case openRouter = "openrouter"
    case gemini = "gemini"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .antigravity: return "Antigravity"
        case .claudeCode: return "Claude Code"
        case .codex: return "Codex CLI"
        case .cursor: return "Cursor"
        case .githubCopilot: return "GitHub Copilot"
        case .openRouter: return "OpenRouter"
        case .gemini: return "Gemini"
        }
    }

    public var shortTabName: String {
        switch self {
        case .antigravity: return "Antigravity"
        case .claudeCode: return "Claude"
        case .codex: return "Codex"
        case .cursor: return "Cursor"
        case .githubCopilot: return "Copilot"
        case .openRouter: return "OpenRouter"
        case .gemini: return "Gemini"
        }
    }

    public var shortBadge: String {
        switch self {
        case .antigravity: return "AGY"
        case .claudeCode: return "CC"
        case .codex: return "CDX"
        case .cursor: return "CUR"
        case .githubCopilot: return "COP"
        case .openRouter: return "OR"
        case .gemini: return "GEM"
        }
    }

    public var supportsManualKey: Bool {
        switch self {
        case .cursor, .githubCopilot, .openRouter, .gemini:
            return true
        case .antigravity, .claudeCode, .codex:
            return false
        }
    }

    public var keyPlaceholder: String {
        switch self {
        case .cursor: return "Cursor session/access token (optional)"
        case .githubCopilot: return "gho_... token (optional if gh logged in)"
        case .openRouter: return "sk-or-v1-... OpenRouter API key"
        case .gemini: return "AIza... GEMINI_API_KEY (optional if CLI OAuth)"
        default: return ""
        }
    }

    public var defaultPollInterval: TimeInterval {
        switch self {
        case .antigravity: return 20
        case .claudeCode, .codex: return 90
        case .cursor, .githubCopilot, .openRouter, .gemini: return 120
        }
    }
}

public enum ProviderConnectionState: String, Codable, Equatable {
    case connected
    case authRequired
    case rateLimited
    case disconnected
}

public struct ProviderStatusInfo: Codable, Equatable {
    public let providerId: QuotaProviderID
    public let state: ProviderConnectionState
    public let message: String?

    public init(providerId: QuotaProviderID, state: ProviderConnectionState, message: String? = nil) {
        self.providerId = providerId
        self.state = state
        self.message = message
    }
}

public struct ExternalProviderFetchResult {
    public let groups: [QuotaGroup]
    public let status: ProviderStatusInfo
    public let retryAfterSeconds: TimeInterval

    public init(groups: [QuotaGroup], status: ProviderStatusInfo, retryAfterSeconds: TimeInterval = 0) {
        self.groups = groups
        self.status = status
        self.retryAfterSeconds = retryAfterSeconds
    }
}

// MARK: - Claude Code Quota Fetcher

public struct ClaudeOAuthCredential: Equatable {
    public let accessToken: String
    public let expiresAt: Date?

    public init(accessToken: String, expiresAt: Date?) {
        self.accessToken = accessToken
        self.expiresAt = expiresAt
    }

    /// Treats a token as expired one minute early so we never send one that dies in flight.
    public func isFresh(at now: Date) -> Bool {
        guard let expiresAt else { return true }
        return expiresAt.timeIntervalSince(now) > 60
    }
}

public struct ProviderCredentialDiscovery: Equatable {
    public let token: String?
    public let denied: Bool
    public let expired: Bool
    /// The secure store did not answer yet (e.g. right after login); retry soon.
    public let pending: Bool

    public init(token: String?, denied: Bool, expired: Bool = false, pending: Bool = false) {
        self.token = token
        self.denied = denied
        self.pending = pending
        self.expired = expired
    }
}

public final class ClaudeCodeQuotaFetcher {
    public static let keychainService = "Claude Code-credentials"

    private let keychainCache = SecureTokenCache<ClaudeOAuthCredential>()
    /// (service, interactive) -> result. Defaults to the prompt-free `/usr/bin/security` reader.
    private let keychainReader: (String, Bool) -> KeychainLookupResult
    private let now: () -> Date

    public init(
        keychainReader: ((String, Bool) -> KeychainLookupResult)? = nil,
        now: @escaping () -> Date = Date.init
    ) {
        self.keychainReader = keychainReader ?? { service, interactive in
            SilentKeychainReader.read(service: service, interactive: interactive)
        }
        self.now = now
    }

    public func clearKeychainDenial() {
        keychainCache.clearDenial()
    }

    public func invalidateCachedKeychainToken() {
        keychainCache.invalidate()
    }

    public func fetchLiveQuota(userInitiated: Bool = false) async -> ExternalProviderFetchResult {
        if userInitiated {
            keychainCache.clearDenial()
        }
        let discovery = discoverAccessTokenDetailed(allowKeychainRead: true, userInitiated: userInitiated)
        if discovery.token == nil && discovery.pending {
            return ExternalProviderFetchResult(
                groups: [],
                status: ProviderStatusInfo(
                    providerId: .claudeCode,
                    state: .disconnected,
                    message: "Waiting for Keychain…"
                ),
                retryAfterSeconds: 30
            )
        }
        if discovery.token == nil && discovery.denied {
            return ExternalProviderFetchResult(
                groups: [],
                status: ProviderStatusInfo(
                    providerId: .claudeCode,
                    state: .authRequired,
                    message: "Keychain access denied — click Refresh to retry"
                ),
                retryAfterSeconds: 1800
            )
        }
        guard let token = discovery.token else {
            return ExternalProviderFetchResult(
                groups: [],
                status: ProviderStatusInfo(
                    providerId: .claudeCode,
                    state: .authRequired,
                    message: "Not signed in — run \"claude /login\""
                )
            )
        }
        if discovery.expired {
            // Claude Code renews the token itself; calling the API with it would only 401.
            return ExternalProviderFetchResult(
                groups: [],
                status: ProviderStatusInfo(
                    providerId: .claudeCode,
                    state: .authRequired,
                    message: "Claude token expired — open Claude Code to renew it"
                ),
                retryAfterSeconds: 120
            )
        }

        guard let url = URL(string: "https://api.anthropic.com/api/oauth/usage") else {
            return ExternalProviderFetchResult(
                groups: [],
                status: ProviderStatusInfo(providerId: .claudeCode, state: .disconnected, message: "Invalid endpoint")
            )
        }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 6)
        request.httpMethod = "GET"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        request.setValue("claude-code/2.0.0", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return ExternalProviderFetchResult(
                    groups: [],
                    status: ProviderStatusInfo(providerId: .claudeCode, state: .disconnected, message: "No HTTP response")
                )
            }
            if http.statusCode == 401 || http.statusCode == 403 {
                invalidateCachedKeychainToken()
                return ExternalProviderFetchResult(
                    groups: [],
                    status: ProviderStatusInfo(
                        providerId: .claudeCode,
                        state: .authRequired,
                        message: "Session expired — run \"claude /login\""
                    ),
                    retryAfterSeconds: 120
                )
            }
            if http.statusCode == 429 {
                let retry = Double(http.value(forHTTPHeaderField: "Retry-After") ?? "300") ?? 300
                return ExternalProviderFetchResult(
                    groups: [],
                    status: ProviderStatusInfo(
                        providerId: .claudeCode,
                        state: .rateLimited,
                        message: "Rate limited — backing off automatically"
                    ),
                    retryAfterSeconds: max(retry, 180)
                )
            }
            guard (200..<300).contains(http.statusCode),
                  let groups = Self.parseUsageJSON(data) else {
                return ExternalProviderFetchResult(
                    groups: [],
                    status: ProviderStatusInfo(
                        providerId: .claudeCode,
                        state: .disconnected,
                        message: "Claude Code usage unavailable"
                    )
                )
            }
            return ExternalProviderFetchResult(
                groups: groups,
                status: ProviderStatusInfo(providerId: .claudeCode, state: .connected)
            )
        } catch {
            return ExternalProviderFetchResult(
                groups: [],
                status: ProviderStatusInfo(
                    providerId: .claudeCode,
                    state: .disconnected,
                    message: "Claude Code endpoint unreachable"
                )
            )
        }
    }

    /// Never touches the Keychain: uses the credential file or the value already cached in memory.
    public func credentialFingerprint() -> String? {
        guard let token = discoverAccessTokenDetailed(allowKeychainRead: false).token else { return nil }
        return sha256Fingerprint("claude:\(token)")
    }

    public func discoverAccessToken() -> String? {
        discoverAccessTokenDetailed(allowKeychainRead: true).token
    }

    public static func credentialFileURLs(
        homeDirectory: URL,
        env: [String: String]
    ) -> [URL] {
        var dirs: [URL] = []
        if let configDir = env["CLAUDE_CONFIG_DIR"]?.trimmingCharacters(in: .whitespacesAndNewlines), !configDir.isEmpty {
            dirs.append(URL(fileURLWithPath: (configDir as NSString).expandingTildeInPath, isDirectory: true))
        }
        dirs.append(homeDirectory.appendingPathComponent(".claude", isDirectory: true))
        return dirs.flatMap { dir in
            [dir.appendingPathComponent(".credentials.json"), dir.appendingPathComponent("credentials.json")]
        }
    }

    /// - Parameter allowKeychainRead: `false` for hot paths (fingerprints) — only files + memory cache.
    /// - Parameter userInitiated: lets a previously denied read be retried with a longer timeout.
    public func discoverAccessTokenDetailed(
        allowKeychainRead: Bool,
        userInitiated: Bool = false,
        env: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> ProviderCredentialDiscovery {
        let currentDate = now()

        // 1. Plain credential files (Linux-style installs, CLAUDE_CONFIG_DIR): zero Keychain access
        for path in Self.credentialFileURLs(homeDirectory: homeDirectory, env: env) {
            if let raw = try? String(contentsOf: path, encoding: .utf8),
               let credential = Self.parseCredential(from: raw) {
                return ProviderCredentialDiscovery(
                    token: credential.accessToken,
                    denied: false,
                    expired: !credential.isFresh(at: currentDate)
                )
            }
        }

        // 2. Hot path: memory cache only
        guard allowKeychainRead else {
            let cached = keychainCache.peek()
            return ProviderCredentialDiscovery(
                token: cached?.accessToken,
                denied: cached == nil && keychainCache.isDenied,
                expired: cached.map { !$0.isFresh(at: currentDate) } ?? false
            )
        }

        // 3. Silent, rate-limited Keychain read via /usr/bin/security
        let reader = keychainReader
        let resolved = keychainCache.resolve(
            interactive: userInitiated,
            now: currentDate,
            isFresh: { credential, date in credential.isFresh(at: date) }
        ) { interactive -> SecureTokenCache<ClaudeOAuthCredential>.ReadOutcome in
            switch reader(Self.keychainService, interactive) {
            case .found(let raw):
                guard let credential = Self.parseCredential(from: raw) else { return .invalid }
                return .found(credential)
            case .denied:
                return .denied
            case .notFound:
                return .notFound
            case .unavailable:
                return .unavailable
            }
        }
        return ProviderCredentialDiscovery(
            token: resolved.value?.accessToken,
            denied: resolved.denied,
            expired: resolved.value.map { !$0.isFresh(at: currentDate) } ?? false,
            pending: resolved.pending
        )
    }

    public static func parseCredential(from raw: String) -> ClaudeOAuthCredential? {
        guard let token = parseAccessToken(from: raw) else { return nil }
        var expiresAt: Date?
        if let data = raw.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let oauth = (json["claudeAiOauth"] as? [String: Any])
                ?? (json["oauth"] as? [String: Any])
                ?? json
            if let number = (oauth["expiresAt"] as? NSNumber)?.doubleValue, number > 0 {
                // Claude Code stores epoch milliseconds; tolerate seconds.
                expiresAt = Date(timeIntervalSince1970: number < 1e12 ? number : number / 1000)
            }
        }
        return ClaudeOAuthCredential(accessToken: token, expiresAt: expiresAt)
    }

    public static func parseAccessToken(from raw: String) -> String? {
        guard let data = raw.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let oauth = (json["claudeAiOauth"] as? [String: Any])
            ?? (json["oauth"] as? [String: Any])
            ?? json
        let token = (oauth["accessToken"] as? String)
            ?? (oauth["access_token"] as? String)
            ?? (json["accessToken"] as? String)
        guard let cleaned = token?.trimmingCharacters(in: .whitespacesAndNewlines), !cleaned.isEmpty else {
            return nil
        }
        return cleaned
    }

    public static func parseUsageJSON(_ data: Data) -> [QuotaGroup]? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        func makeBucket(id: String, window: String, dict: [String: Any]?) -> QuotaBucket? {
            guard let dict, let util = dict["utilization"] as? Double else { return nil }
            let used = util / 100.0
            let remaining = min(max(1.0 - used, 0.0), 1.0)
            let resetISO = (dict["resets_at"] as? String) ?? (dict["resetsAt"] as? String)
            let resetDate = resetISO.flatMap(parseISODate)
            return QuotaBucket(
                id: id,
                displayName: window == "5h" ? "5h limit" : "Weekly limit",
                window: window,
                remainingFraction: remaining,
                resetTime: resetDate
            )
        }

        var groups: [QuotaGroup] = []
        var primaryBuckets: [QuotaBucket] = []
        if let b5 = makeBucket(id: "claude-code-5h", window: "5h", dict: json["five_hour"] as? [String: Any]) {
            primaryBuckets.append(b5)
        }
        if let b7 = makeBucket(id: "claude-code-weekly", window: "weekly", dict: json["seven_day"] as? [String: Any]) {
            primaryBuckets.append(b7)
        }
        if !primaryBuckets.isEmpty {
            groups.append(
                QuotaGroup(
                    id: "claude-code::primary",
                    providerId: QuotaProviderID.claudeCode.rawValue,
                    displayName: "Claude Code",
                    buckets: primaryBuckets
                )
            )
        }

        if let sonnet = makeBucket(id: "claude-code-sonnet-wk", window: "weekly", dict: json["seven_day_sonnet"] as? [String: Any]) {
            groups.append(
                QuotaGroup(
                    id: "claude-code::sonnet",
                    providerId: QuotaProviderID.claudeCode.rawValue,
                    displayName: "Claude Sonnet",
                    buckets: [sonnet]
                )
            )
        }

        if let opus = makeBucket(id: "claude-code-opus-wk", window: "weekly", dict: json["seven_day_opus"] as? [String: Any]) {
            groups.append(
                QuotaGroup(
                    id: "claude-code::opus",
                    providerId: QuotaProviderID.claudeCode.rawValue,
                    displayName: "Claude Opus",
                    buckets: [opus]
                )
            )
        }

        return groups.isEmpty ? nil : groups
    }

    private static func parseISODate(_ iso: String) -> Date? {
        let withFrac = ISO8601DateFormatter()
        withFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = withFrac.date(from: iso) { return d }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: iso)
    }
}

// MARK: - OpenAI Codex CLI Quota Fetcher

public final class CodexQuotaFetcher {
    public init() {}

    public func fetchLiveQuota() async -> ExternalProviderFetchResult {
        guard let creds = discoverCredentials() else {
            return ExternalProviderFetchResult(
                groups: [],
                status: ProviderStatusInfo(
                    providerId: .codex,
                    state: .authRequired,
                    message: "Not signed in — run \"codex login\""
                )
            )
        }

        guard let url = URL(string: "https://chatgpt.com/backend-api/wham/usage") else {
            return ExternalProviderFetchResult(
                groups: [],
                status: ProviderStatusInfo(providerId: .codex, state: .disconnected, message: "Invalid endpoint")
            )
        }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 6)
        request.httpMethod = "GET"
        request.setValue("Bearer \(creds.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("codex-cli/1.0", forHTTPHeaderField: "User-Agent")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        if let accountId = creds.accountId, !accountId.isEmpty {
            request.setValue(accountId, forHTTPHeaderField: "ChatGPT-Account-Id")
        }

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return ExternalProviderFetchResult(
                    groups: [],
                    status: ProviderStatusInfo(providerId: .codex, state: .disconnected, message: "No HTTP response")
                )
            }
            if http.statusCode == 401 || http.statusCode == 403 {
                return ExternalProviderFetchResult(
                    groups: [],
                    status: ProviderStatusInfo(
                        providerId: .codex,
                        state: .authRequired,
                        message: "Session expired — run \"codex login\""
                    ),
                    retryAfterSeconds: 120
                )
            }
            if http.statusCode == 429 {
                let retry = Double(http.value(forHTTPHeaderField: "Retry-After") ?? "300") ?? 300
                return ExternalProviderFetchResult(
                    groups: [],
                    status: ProviderStatusInfo(
                        providerId: .codex,
                        state: .rateLimited,
                        message: "Rate limited — backing off automatically"
                    ),
                    retryAfterSeconds: max(retry, 180)
                )
            }
            guard (200..<300).contains(http.statusCode),
                  let groups = Self.parseUsageJSON(data) else {
                return ExternalProviderFetchResult(
                    groups: [],
                    status: ProviderStatusInfo(
                        providerId: .codex,
                        state: .disconnected,
                        message: "Codex usage unavailable"
                    )
                )
            }
            return ExternalProviderFetchResult(
                groups: groups,
                status: ProviderStatusInfo(providerId: .codex, state: .connected)
            )
        } catch {
            return ExternalProviderFetchResult(
                groups: [],
                status: ProviderStatusInfo(
                    providerId: .codex,
                    state: .disconnected,
                    message: "Codex endpoint unreachable"
                )
            )
        }
    }

    public func credentialFingerprint() -> String? {
        guard let creds = discoverCredentials() else { return nil }
        return sha256Fingerprint("codex:\(creds.accountId ?? ""):\(creds.accessToken)")
    }

    public func discoverCredentials() -> (accessToken: String, accountId: String?)? {
        let codexHome: URL
        if let envHome = ProcessInfo.processInfo.environment["CODEX_HOME"], !envHome.isEmpty {
            codexHome = URL(fileURLWithPath: envHome)
        } else {
            codexHome = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
        }
        let authURL = codexHome.appendingPathComponent("auth.json")
        guard let raw = try? String(contentsOf: authURL, encoding: .utf8) else {
            return nil
        }
        return Self.parseCredentials(from: raw)
    }

    public static func parseCredentials(from raw: String) -> (accessToken: String, accountId: String?)? {
        guard let data = raw.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let tokens = (json["tokens"] as? [String: Any]) ?? json
        let token = (tokens["access_token"] as? String)
            ?? (tokens["accessToken"] as? String)
            ?? (json["OPENAI_ACCESS_TOKEN"] as? String)
        guard let cleaned = token?.trimmingCharacters(in: .whitespacesAndNewlines), !cleaned.isEmpty else {
            return nil
        }
        let accountId = (tokens["account_id"] as? String)
            ?? (tokens["accountId"] as? String)
            ?? (json["account_id"] as? String)
        return (cleaned, accountId)
    }

    public static func parseUsageJSON(_ data: Data, now: Date = Date()) -> [QuotaGroup]? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let rateLimit = (json["rate_limit"] as? [String: Any])
            ?? (json["rateLimit"] as? [String: Any])
            ?? json

        func makeBucket(id: String, fallbackWindow: String, dict: [String: Any]?) -> QuotaBucket? {
            guard let dict else { return nil }
            let used: Double? = (dict["used_percent"] as? Double)
                ?? (dict["usedPercent"] as? Double)
                ?? (dict["utilization"] as? Double)
            guard let usedVal = used else { return nil }

            let winSeconds = (dict["limit_window_seconds"] as? Double) ?? (dict["window_seconds"] as? Double)
            let window: String
            if let sec = winSeconds {
                if sec <= 21_600 { window = "5h" }
                else if sec <= 90_000 { window = "daily" }
                else { window = "weekly" }
            } else {
                window = fallbackWindow
            }

            let usedFrac = usedVal / 100.0
            let remaining = min(max(1.0 - usedFrac, 0.0), 1.0)

            var resetDate: Date? = nil
            if let resetEpoch = dict["reset_at"] as? Double {
                let seconds = resetEpoch > 1e12 ? resetEpoch / 1000.0 : resetEpoch
                resetDate = Date(timeIntervalSince1970: seconds)
            } else if let resetAfter = dict["reset_after_seconds"] as? Double {
                resetDate = now.addingTimeInterval(resetAfter)
            }

            return QuotaBucket(
                id: id,
                displayName: window == "5h" ? "5h limit" : "Weekly limit",
                window: window,
                remainingFraction: remaining,
                resetTime: resetDate
            )
        }

        var buckets: [QuotaBucket] = []
        if let p = makeBucket(
            id: "codex-5h",
            fallbackWindow: "5h",
            dict: (rateLimit["primary_window"] as? [String: Any]) ?? (rateLimit["primaryWindow"] as? [String: Any])
        ) {
            buckets.append(p)
        }
        if let s = makeBucket(
            id: "codex-weekly",
            fallbackWindow: "weekly",
            dict: (rateLimit["secondary_window"] as? [String: Any]) ?? (rateLimit["secondaryWindow"] as? [String: Any])
        ) {
            buckets.append(s)
        }

        guard !buckets.isEmpty else { return nil }
        let planType = (json["plan_type"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = (planType != nil && !(planType!.isEmpty)) ? "Codex CLI (\(planType!))" : "Codex CLI"

        return [
            QuotaGroup(
                id: "codex::primary",
                providerId: QuotaProviderID.codex.rawValue,
                displayName: title,
                buckets: buckets
            )
        ]
    }
}
