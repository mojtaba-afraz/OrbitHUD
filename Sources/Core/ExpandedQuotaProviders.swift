import Foundation
import CryptoKit
import SQLite3

private func expandedProviderFingerprint(_ raw: String) -> String {
    let digest = SHA256.hash(data: Data(raw.utf8))
    return digest.prefix(12).map { String(format: "%02x", $0) }.joined()
}

private func parseFlexibleISODate(_ raw: String?) -> Date? {
    guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
        return nil
    }
    let withFrac = ISO8601DateFormatter()
    withFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let d = withFrac.date(from: raw) { return d }
    let plain = ISO8601DateFormatter()
    plain.formatOptions = [.withInternetDateTime]
    if let d = plain.date(from: raw) { return d }
    let dateOnly = DateFormatter()
    dateOnly.locale = Locale(identifier: "en_US_POSIX")
    dateOnly.timeZone = TimeZone(secondsFromGMT: 0)
    dateOnly.dateFormat = "yyyy-MM-dd"
    return dateOnly.date(from: raw)
}

private func parseEpochOrISODate(_ value: Any?) -> Date? {
    if let str = value as? String {
        if let num = Double(str), num > 1_000_000_000 {
            return Date(timeIntervalSince1970: num > 1e12 ? num / 1000.0 : num)
        }
        return parseFlexibleISODate(str)
    }
    if let num = value as? Double, num > 1_000_000_000 {
        return Date(timeIntervalSince1970: num > 1e12 ? num / 1000.0 : num)
    }
    if let num = value as? Int, num > 1_000_000_000 {
        let d = Double(num)
        return Date(timeIntervalSince1970: d > 1e12 ? d / 1000.0 : d)
    }
    return nil
}

private func doubleValue(_ value: Any?) -> Double? {
    if let d = value as? Double { return d }
    if let i = value as? Int { return Double(i) }
    if let n = value as? NSNumber { return n.doubleValue }
    if let s = value as? String { return Double(s) }
    return nil
}

// MARK: - GitHub Copilot Quota Fetcher

public final class GitHubCopilotQuotaFetcher {
    public static let keychainService = "gh:github.com"

    private let keychainCache = SecureTokenCache<String>()
    /// (service, interactive) -> result. Defaults to the prompt-free `/usr/bin/security` reader.
    private let keychainReader: (String, Bool) -> KeychainLookupResult

    public init(keychainReader: ((String, Bool) -> KeychainLookupResult)? = nil) {
        self.keychainReader = keychainReader ?? { service, interactive in
            SilentKeychainReader.read(service: service, interactive: interactive)
        }
    }

    public func clearKeychainDenial() {
        keychainCache.clearDenial()
    }

    public func invalidateCachedKeychainToken() {
        keychainCache.invalidate()
    }

    /// Never touches the Keychain: env, stored key, files, or the value already cached in memory.
    public func credentialFingerprint() -> String? {
        guard let token = discoverAccessTokenDetailed(allowKeychainRead: false).token else { return nil }
        return expandedProviderFingerprint("copilot:\(token)")
    }

    public func discoverAccessToken(
        env: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> String? {
        discoverAccessTokenDetailed(
            allowKeychainRead: true,
            env: env,
            homeDirectory: homeDirectory
        ).token
    }

    public static func discoverTokenFromFiles(
        env: [String: String],
        homeDirectory: URL,
        storedKey: () -> String? = { ProviderCredentialStore.loadKey(for: .githubCopilot) }
    ) -> String? {
        for key in ["COPILOT_GITHUB_TOKEN", "GH_TOKEN", "GITHUB_TOKEN"] {
            if let val = env[key]?.trimmingCharacters(in: .whitespacesAndNewlines), !val.isEmpty {
                return val
            }
        }
        if let stored = storedKey() {
            return stored
        }

        // GitHub CLI hosts.yml (insecure-storage mode / older gh)
        var ghDirs: [URL] = []
        if let dir = env["GH_CONFIG_DIR"], !dir.isEmpty {
            ghDirs.append(URL(fileURLWithPath: (dir as NSString).expandingTildeInPath, isDirectory: true))
        }
        if let xdg = env["XDG_CONFIG_HOME"], !xdg.isEmpty {
            ghDirs.append(URL(fileURLWithPath: xdg, isDirectory: true).appendingPathComponent("gh", isDirectory: true))
        }
        ghDirs.append(homeDirectory.appendingPathComponent(".config/gh", isDirectory: true))
        for dir in ghDirs {
            if let raw = try? String(contentsOf: dir.appendingPathComponent("hosts.yml"), encoding: .utf8),
               let token = parseGhHostsYAML(raw) {
                return token
            }
        }

        // VS Code / Neovim Copilot hosts.json / apps.json
        for filename in ["hosts.json", "apps.json"] {
            let url = homeDirectory.appendingPathComponent(".config/github-copilot/\(filename)")
            if let raw = try? String(contentsOf: url, encoding: .utf8),
               let token = parseCopilotHostsJSON(raw) {
                return token
            }
        }
        return nil
    }

    public func discoverAccessTokenDetailed(
        allowKeychainRead: Bool,
        userInitiated: Bool = false,
        env: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        storedKey: () -> String? = { ProviderCredentialStore.loadKey(for: .githubCopilot) }
    ) -> ProviderCredentialDiscovery {
        if let token = Self.discoverTokenFromFiles(env: env, homeDirectory: homeDirectory, storedKey: storedKey) {
            return ProviderCredentialDiscovery(token: token, denied: false)
        }

        guard allowKeychainRead else {
            let cached = keychainCache.peek()
            return ProviderCredentialDiscovery(token: cached, denied: cached == nil && keychainCache.isDenied)
        }

        // GitHub CLI Keychain item (go-keyring), read silently via /usr/bin/security
        let reader = keychainReader
        let resolved = keychainCache.resolve(interactive: userInitiated) { interactive -> SecureTokenCache<String>.ReadOutcome in
            switch reader(Self.keychainService, interactive) {
            case .found(let raw):
                let token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                return token.isEmpty ? .invalid : .found(token)
            case .denied:
                return .denied
            case .notFound:
                return .notFound
            case .unavailable:
                return .unavailable
            }
        }
        return ProviderCredentialDiscovery(token: resolved.value, denied: resolved.denied, pending: resolved.pending)
    }

    public static func parseGhHostsYAML(_ raw: String) -> String? {
        var inGithubCom = false
        for line in raw.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            if !line.hasPrefix(" ") && !line.hasPrefix("\t") {
                inGithubCom = trimmed.hasPrefix("github.com:")
                continue
            }
            if inGithubCom && trimmed.hasPrefix("oauth_token:") {
                let value = trimmed
                    .dropFirst("oauth_token:".count)
                    .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\"'")))
                if !value.isEmpty { return value }
            }
        }
        return nil
    }

    public static func parseCopilotHostsJSON(_ raw: String) -> String? {
        guard let data = raw.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        for (key, value) in json where key.contains("github.com") {
            if let dict = value as? [String: Any],
               let token = (dict["oauth_token"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !token.isEmpty {
                return token
            }
        }
        return nil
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
                    providerId: .githubCopilot,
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
                    providerId: .githubCopilot,
                    state: .authRequired,
                    message: "Keychain access denied — add token in Settings"
                ),
                retryAfterSeconds: 1800
            )
        }
        guard let token = discovery.token else {
            return ExternalProviderFetchResult(
                groups: [],
                status: ProviderStatusInfo(
                    providerId: .githubCopilot,
                    state: .authRequired,
                    message: "Run \"gh auth login\" or add token in Settings"
                )
            )
        }

        guard let url = URL(string: "https://api.github.com/copilot_internal/user") else {
            return ExternalProviderFetchResult(
                groups: [],
                status: ProviderStatusInfo(providerId: .githubCopilot, state: .disconnected, message: "Invalid endpoint")
            )
        }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 6)
        request.httpMethod = "GET"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("GitHubCopilotChat/0.26.7", forHTTPHeaderField: "User-Agent")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return ExternalProviderFetchResult(
                    groups: [],
                    status: ProviderStatusInfo(providerId: .githubCopilot, state: .disconnected, message: "No HTTP response")
                )
            }
            if http.statusCode == 401 || http.statusCode == 403 {
                invalidateCachedKeychainToken()
                return ExternalProviderFetchResult(
                    groups: [],
                    status: ProviderStatusInfo(
                        providerId: .githubCopilot,
                        state: .authRequired,
                        message: "Copilot token unauthorized — re-run \"gh auth login\""
                    ),
                    retryAfterSeconds: 180
                )
            }
            if http.statusCode == 429 {
                let retry = Double(http.value(forHTTPHeaderField: "Retry-After") ?? "300") ?? 300
                return ExternalProviderFetchResult(
                    groups: [],
                    status: ProviderStatusInfo(providerId: .githubCopilot, state: .rateLimited, message: "Copilot API rate limited"),
                    retryAfterSeconds: max(retry, 180)
                )
            }
            guard (200..<300).contains(http.statusCode),
                  let groups = Self.parseUsageJSON(data) else {
                return ExternalProviderFetchResult(
                    groups: [],
                    status: ProviderStatusInfo(providerId: .githubCopilot, state: .disconnected, message: "Copilot quota unavailable")
                )
            }
            return ExternalProviderFetchResult(
                groups: groups,
                status: ProviderStatusInfo(providerId: .githubCopilot, state: .connected)
            )
        } catch {
            return ExternalProviderFetchResult(
                groups: [],
                status: ProviderStatusInfo(providerId: .githubCopilot, state: .disconnected, message: "GitHub Copilot endpoint unreachable")
            )
        }
    }

    public static func parseUsageJSON(_ data: Data) -> [QuotaGroup]? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        let resetDate = parseEpochOrISODate(json["quota_reset_date_utc"] ?? json["quota_reset_date"] ?? json["limited_user_reset_date"])
        let planRaw = (json["copilot_plan"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let planLabel = (planRaw != nil && !planRaw!.isEmpty) ? "GitHub Copilot (\(planRaw!.capitalized))" : "GitHub Copilot"
        var buckets: [QuotaBucket] = []

        if let snapshots = json["quota_snapshots"] as? [String: Any] {
            let mappings: [(key: String, id: String, name: String)] = [
                ("premium_interactions", "copilot-premium", "Premium requests"),
                ("chat", "copilot-chat", "Chat quota"),
                ("completions", "copilot-completions", "Completions")
            ]
            for item in mappings {
                guard let snap = snapshots[item.key] as? [String: Any] else { continue }
                if (snap["unlimited"] as? Bool) == true {
                    if item.key == "premium_interactions" {
                        buckets.append(QuotaBucket(id: item.id, displayName: item.name, window: "monthly", remainingFraction: 1.0, resetTime: resetDate))
                    }
                    continue
                }
                let frac: Double? = {
                    if let pctRem = doubleValue(snap["percent_remaining"]) {
                        return pctRem / 100.0
                    }
                    if let rem = doubleValue(snap["remaining"]), let ent = doubleValue(snap["entitlement"]), ent > 0 {
                        return rem / ent
                    }
                    return nil
                }()
                if let frac {
                    buckets.append(
                        QuotaBucket(
                            id: item.id,
                            displayName: item.name,
                            window: "monthly",
                            remainingFraction: min(max(frac, 0.0), 1.0),
                            resetTime: resetDate
                        )
                    )
                }
            }
        }

        if buckets.isEmpty,
           let monthlyQuotas = json["monthly_quotas"] as? [String: Any],
           let limitedQuotas = json["limited_user_quotas"] as? [String: Any] {
            if let totalChat = doubleValue(monthlyQuotas["chat"]), totalChat > 0,
               let remChat = doubleValue(limitedQuotas["chat"]) {
                buckets.append(QuotaBucket(id: "copilot-chat", displayName: "Chat quota", window: "monthly", remainingFraction: remChat / totalChat, resetTime: resetDate))
            }
            if let totalComp = doubleValue(monthlyQuotas["completions"]), totalComp > 0,
               let remComp = doubleValue(limitedQuotas["completions"]) {
                buckets.append(QuotaBucket(id: "copilot-completions", displayName: "Completions", window: "monthly", remainingFraction: remComp / totalComp, resetTime: resetDate))
            }
        }

        guard !buckets.isEmpty else { return nil }
        return [
            QuotaGroup(
                id: "github-copilot::primary",
                providerId: QuotaProviderID.githubCopilot.rawValue,
                displayName: planLabel,
                buckets: Array(buckets.prefix(2))
            )
        ]
    }
}

// MARK: - Cursor Quota Fetcher

public enum CursorCredentialDiscovery: Equatable {
    case token(String)
    case encryptedInLocalDB
    case missing
}

public final class CursorQuotaFetcher {
    public init() {}

    public func credentialFingerprint() -> String? {
        switch discoverCredential() {
        case .token(let tok):
            return expandedProviderFingerprint("cursor:\(tok)")
        case .encryptedInLocalDB:
            return "cursor:encrypted"
        case .missing:
            return nil
        }
    }

    public func discoverCredential(
        env: [String: String] = ProcessInfo.processInfo.environment,
        stateDBURL: URL? = nil
    ) -> CursorCredentialDiscovery {
        for key in ["CURSOR_ACCESS_TOKEN", "CURSOR_SESSION_TOKEN"] {
            if let val = env[key]?.trimmingCharacters(in: .whitespacesAndNewlines), !val.isEmpty {
                return .token(val)
            }
        }
        if let stored = ProviderCredentialStore.loadKey(for: .cursor) {
            return .token(stored)
        }

        let dbURL = stateDBURL ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Cursor/User/globalStorage/state.vscdb")

        guard FileManager.default.fileExists(atPath: dbURL.path) else {
            return .missing
        }
        return Self.readTokenFromSQLite(at: dbURL)
    }

    public static func readTokenFromSQLite(at dbURL: URL) -> CursorCredentialDiscovery {
        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(dbURL.path, &db, flags, nil) == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            return .missing
        }
        defer { sqlite3_close(db) }

        var stmt: OpaquePointer?
        let query = "SELECT value FROM ItemTable WHERE key = 'cursorAuth/accessToken' LIMIT 1"
        guard sqlite3_prepare_v2(db, query, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return .missing
        }
        defer { sqlite3_finalize(stmt) }

        guard sqlite3_step(stmt) == SQLITE_ROW, let cStr = sqlite3_column_text(stmt, 0) else {
            return .missing
        }
        let raw = String(cString: cStr).trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.isEmpty { return .missing }
        if raw.hasPrefix("cursor-safe-storage:") {
            return .encryptedInLocalDB
        }
        return .token(raw)
    }

    public func fetchLiveQuota() async -> ExternalProviderFetchResult {
        switch discoverCredential() {
        case .encryptedInLocalDB:
            return ExternalProviderFetchResult(
                groups: [],
                status: ProviderStatusInfo(
                    providerId: .cursor,
                    state: .authRequired,
                    message: "Cursor token encrypted — add token in Settings"
                )
            )
        case .missing:
            return ExternalProviderFetchResult(
                groups: [],
                status: ProviderStatusInfo(
                    providerId: .cursor,
                    state: .authRequired,
                    message: "Sign in to Cursor or add token in Settings"
                )
            )
        case .token(let token):
            return await fetchWithToken(token)
        }
    }

    private func fetchWithToken(_ token: String) async -> ExternalProviderFetchResult {
        guard let url = URL(string: "https://api2.cursor.sh/aiserver.v1.DashboardService/GetCurrentPeriodUsage") else {
            return ExternalProviderFetchResult(
                groups: [],
                status: ProviderStatusInfo(providerId: .cursor, state: .disconnected, message: "Invalid endpoint")
            )
        }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 6)
        request.httpMethod = "POST"
        request.httpBody = Data("{}".utf8)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("1", forHTTPHeaderField: "Connect-Protocol-Version")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return ExternalProviderFetchResult(
                    groups: [],
                    status: ProviderStatusInfo(providerId: .cursor, state: .disconnected, message: "No HTTP response")
                )
            }
            if http.statusCode == 401 || http.statusCode == 403 {
                return ExternalProviderFetchResult(
                    groups: [],
                    status: ProviderStatusInfo(
                        providerId: .cursor,
                        state: .authRequired,
                        message: "Cursor session expired — update token in Settings"
                    ),
                    retryAfterSeconds: 180
                )
            }
            if http.statusCode == 429 {
                return ExternalProviderFetchResult(
                    groups: [],
                    status: ProviderStatusInfo(providerId: .cursor, state: .rateLimited, message: "Cursor API rate limited"),
                    retryAfterSeconds: 240
                )
            }
            if (200..<300).contains(http.statusCode), let groups = Self.parseUsageJSON(data) {
                return ExternalProviderFetchResult(
                    groups: groups,
                    status: ProviderStatusInfo(providerId: .cursor, state: .connected)
                )
            }
            return ExternalProviderFetchResult(
                groups: [],
                status: ProviderStatusInfo(providerId: .cursor, state: .disconnected, message: "Cursor usage unavailable")
            )
        } catch {
            return ExternalProviderFetchResult(
                groups: [],
                status: ProviderStatusInfo(providerId: .cursor, state: .disconnected, message: "Cursor endpoint unreachable")
            )
        }
    }

    public static func parseUsageJSON(_ data: Data) -> [QuotaGroup]? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        let resetDate = parseEpochOrISODate(json["billingCycleEnd"] ?? json["billing_cycle_end"])
        var buckets: [QuotaBucket] = []

        // Modern ConnectRPC GetCurrentPeriodUsage payload
        if let planUsage = (json["planUsage"] as? [String: Any]) ?? (json["individualUsage"] as? [String: Any]) {
            let limit = doubleValue(planUsage["limit"]) ?? doubleValue(planUsage["totalSpendLimit"]) ?? doubleValue(planUsage["includedLimit"])
            let used = doubleValue(planUsage["totalSpend"]) ?? doubleValue(planUsage["includedSpend"]) ?? doubleValue(planUsage["used"])
            let rem = doubleValue(planUsage["remaining"])
            if let limit, limit > 0 {
                let frac: Double = {
                    if let rem { return rem / limit }
                    if let used { return 1.0 - (used / limit) }
                    return 1.0
                }()
                buckets.append(
                    QuotaBucket(
                        id: "cursor-plan",
                        displayName: "Monthly Plan",
                        window: "monthly",
                        remainingFraction: min(max(frac, 0.0), 1.0),
                        resetTime: resetDate
                    )
                )
            } else if let pctUsed = doubleValue(planUsage["totalPercentUsed"]) ?? doubleValue(planUsage["apiPercentUsed"]) {
                buckets.append(
                    QuotaBucket(
                        id: "cursor-plan",
                        displayName: "Monthly Plan",
                        window: "monthly",
                        remainingFraction: min(max(1.0 - pctUsed / 100.0, 0.0), 1.0),
                        resetTime: resetDate
                    )
                )
            }
        }

        // Legacy /api/usage format (gpt-4 fast requests)
        if buckets.isEmpty, let gpt4 = json["gpt-4"] as? [String: Any],
           let maxReq = doubleValue(gpt4["maxRequestUsage"]), maxReq > 0,
           let numReq = doubleValue(gpt4["numRequests"]) {
            let frac = min(max(1.0 - (numReq / maxReq), 0.0), 1.0)
            buckets.append(
                QuotaBucket(
                    id: "cursor-fast-requests",
                    displayName: "Fast Requests",
                    window: "monthly",
                    remainingFraction: frac,
                    resetTime: resetDate
                )
            )
        }

        guard !buckets.isEmpty else { return nil }
        return [
            QuotaGroup(
                id: "cursor::primary",
                providerId: QuotaProviderID.cursor.rawValue,
                displayName: "Cursor",
                buckets: buckets
            )
        ]
    }
}

// MARK: - OpenRouter Quota Fetcher

public final class OpenRouterQuotaFetcher {
    public init() {}

    public func credentialFingerprint() -> String? {
        guard let key = discoverApiKey() else { return nil }
        return expandedProviderFingerprint("openrouter:\(key)")
    }

    public func discoverApiKey(env: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        if let envKey = env["OPENROUTER_API_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines), !envKey.isEmpty {
            return envKey
        }
        return ProviderCredentialStore.loadKey(for: .openRouter)
    }

    public func fetchLiveQuota() async -> ExternalProviderFetchResult {
        guard let apiKey = discoverApiKey() else {
            return ExternalProviderFetchResult(
                groups: [],
                status: ProviderStatusInfo(
                    providerId: .openRouter,
                    state: .authRequired,
                    message: "Set OPENROUTER_API_KEY or add key in Settings"
                )
            )
        }

        guard let keyURL = URL(string: "https://openrouter.ai/api/v1/key") else {
            return ExternalProviderFetchResult(
                groups: [],
                status: ProviderStatusInfo(providerId: .openRouter, state: .disconnected, message: "Invalid endpoint")
            )
        }

        var req = URLRequest(url: keyURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 6)
        req.httpMethod = "GET"
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("no-cache", forHTTPHeaderField: "Cache-Control")

        do {
            let (keyData, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse else {
                return ExternalProviderFetchResult(
                    groups: [],
                    status: ProviderStatusInfo(providerId: .openRouter, state: .disconnected, message: "No HTTP response")
                )
            }
            if http.statusCode == 401 || http.statusCode == 403 {
                return ExternalProviderFetchResult(
                    groups: [],
                    status: ProviderStatusInfo(providerId: .openRouter, state: .authRequired, message: "Invalid OpenRouter API key"),
                    retryAfterSeconds: 180
                )
            }
            if http.statusCode == 429 {
                return ExternalProviderFetchResult(
                    groups: [],
                    status: ProviderStatusInfo(providerId: .openRouter, state: .rateLimited, message: "OpenRouter API rate limited"),
                    retryAfterSeconds: 240
                )
            }
            guard (200..<300).contains(http.statusCode) else {
                return ExternalProviderFetchResult(
                    groups: [],
                    status: ProviderStatusInfo(providerId: .openRouter, state: .disconnected, message: "OpenRouter unavailable")
                )
            }

            // Optional credits lookup when key has no explicit credit limit
            var creditsData: Data? = nil
            if let creditsURL = URL(string: "https://openrouter.ai/api/v1/credits") {
                var cReq = URLRequest(url: creditsURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 4)
                cReq.httpMethod = "GET"
                cReq.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
                if let (cData, cResp) = try? await URLSession.shared.data(for: cReq),
                   let cHttp = cResp as? HTTPURLResponse,
                   (200..<300).contains(cHttp.statusCode) {
                    creditsData = cData
                }
            }

            guard let groups = Self.parseKeyAndCreditsJSON(keyData: keyData, creditsData: creditsData) else {
                return ExternalProviderFetchResult(
                    groups: [],
                    status: ProviderStatusInfo(providerId: .openRouter, state: .disconnected, message: "Failed to parse OpenRouter usage")
                )
            }

            return ExternalProviderFetchResult(
                groups: groups,
                status: ProviderStatusInfo(providerId: .openRouter, state: .connected)
            )
        } catch {
            return ExternalProviderFetchResult(
                groups: [],
                status: ProviderStatusInfo(providerId: .openRouter, state: .disconnected, message: "OpenRouter endpoint unreachable")
            )
        }
    }

    public static func parseKeyAndCreditsJSON(keyData: Data, creditsData: Data? = nil) -> [QuotaGroup]? {
        guard let root = try? JSONSerialization.jsonObject(with: keyData) as? [String: Any] else {
            return nil
        }
        let data = (root["data"] as? [String: Any]) ?? root
        let posix = Locale(identifier: "en_US_POSIX")
        let keyLimit = doubleValue(data["limit"])
        let keyRemaining = doubleValue(data["limit_remaining"])
        let keyUsage = doubleValue(data["usage"]) ?? 0.0
        let dailyUsage = doubleValue(data["usage_daily"])

        var remainingFraction: Double = 1.0
        var windowDesc = "Credits"

        if let limit = keyLimit, limit > 0 {
            let rem = keyRemaining ?? max(limit - keyUsage, 0)
            remainingFraction = min(max(rem / limit, 0.0), 1.0)
            windowDesc = String(format: "$%.2f / $%.2f left", locale: posix, rem, limit)
        } else if let creditsData,
                  let cRoot = try? JSONSerialization.jsonObject(with: creditsData) as? [String: Any] {
            let cData = (cRoot["data"] as? [String: Any]) ?? cRoot
            if let totalCredits = doubleValue(cData["total_credits"]), totalCredits > 0,
               let totalUsage = doubleValue(cData["total_usage"]) {
                let rem = max(totalCredits - totalUsage, 0)
                remainingFraction = min(max(rem / totalCredits, 0.0), 1.0)
                windowDesc = String(format: "$%.2f / $%.2f credits", locale: posix, rem, totalCredits)
            }
        } else {
            let spend = dailyUsage ?? keyUsage
            windowDesc = String(format: "No cap · $%.2f spent", locale: posix, spend)
        }

        let label = (data["label"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = (label != nil && !label!.isEmpty && label!.count <= 18) ? "OpenRouter (\(label!))" : "OpenRouter"

        return [
            QuotaGroup(
                id: "openrouter::primary",
                providerId: QuotaProviderID.openRouter.rawValue,
                displayName: title,
                buckets: [
                    QuotaBucket(
                        id: "openrouter-credits",
                        displayName: windowDesc,
                        window: windowDesc,
                        remainingFraction: remainingFraction,
                        resetTime: nil
                    )
                ]
            )
        ]
    }
}

// MARK: - Gemini CLI / Gemini API Quota Fetcher

public enum GeminiCredentialDiscovery: Equatable {
    case oauthToken(String)
    case apiKey(String)
    case missing
}

public final class GeminiQuotaFetcher {
    public init() {}

    public func credentialFingerprint() -> String? {
        switch discoverCredential() {
        case .oauthToken(let tok):
            return expandedProviderFingerprint("gemini-oauth:\(tok)")
        case .apiKey(let key):
            return expandedProviderFingerprint("gemini-key:\(key)")
        case .missing:
            return nil
        }
    }

    public func discoverCredential(
        env: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> GeminiCredentialDiscovery {
        // 1. Gemini CLI OAuth credentials (~/.gemini/oauth_creds.json) -> supports live retrieveUserQuota
        let oauthURL = homeDirectory.appendingPathComponent(".gemini/oauth_creds.json")
        if let raw = try? String(contentsOf: oauthURL, encoding: .utf8),
           let token = Self.parseOAuthAccessToken(from: raw) {
            return .oauthToken(token)
        }

        // 2. GEMINI_API_KEY / GOOGLE_API_KEY env var or Keychain
        for keyName in ["GEMINI_API_KEY", "GOOGLE_API_KEY"] {
            if let key = env[keyName]?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty {
                return .apiKey(key)
            }
        }
        if let stored = ProviderCredentialStore.loadKey(for: .gemini) {
            return .apiKey(stored)
        }
        return .missing
    }

    public static func parseOAuthAccessToken(from raw: String) -> String? {
        guard let data = raw.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let token = (json["access_token"] as? String) ?? (json["accessToken"] as? String)
        guard let cleaned = token?.trimmingCharacters(in: .whitespacesAndNewlines), !cleaned.isEmpty else {
            return nil
        }
        return cleaned
    }

    public func fetchLiveQuota() async -> ExternalProviderFetchResult {
        switch discoverCredential() {
        case .missing:
            return ExternalProviderFetchResult(
                groups: [],
                status: ProviderStatusInfo(
                    providerId: .gemini,
                    state: .authRequired,
                    message: "Run Gemini CLI login or set GEMINI_API_KEY"
                )
            )
        case .oauthToken(let token):
            return await fetchOAuthQuota(token: token)
        case .apiKey(let apiKey):
            return await verifyApiKey(apiKey: apiKey)
        }
    }

    private func fetchOAuthQuota(token: String) async -> ExternalProviderFetchResult {
        guard let url = URL(string: "https://cloudcode-pa.googleapis.com/v1internal:retrieveUserQuota") else {
            return ExternalProviderFetchResult(
                groups: [],
                status: ProviderStatusInfo(providerId: .gemini, state: .disconnected, message: "Invalid endpoint")
            )
        }

        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 6)
        req.httpMethod = "POST"
        req.httpBody = Data("{}".utf8)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("no-cache", forHTTPHeaderField: "Cache-Control")

        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse else {
                return ExternalProviderFetchResult(
                    groups: [],
                    status: ProviderStatusInfo(providerId: .gemini, state: .disconnected, message: "No HTTP response")
                )
            }
            if http.statusCode == 401 || http.statusCode == 403 {
                return ExternalProviderFetchResult(
                    groups: [],
                    status: ProviderStatusInfo(
                        providerId: .gemini,
                        state: .authRequired,
                        message: "Gemini CLI OAuth unauthorized — re-authenticate or set GEMINI_API_KEY"
                    ),
                    retryAfterSeconds: 180
                )
            }
            if http.statusCode == 429 {
                return ExternalProviderFetchResult(
                    groups: [],
                    status: ProviderStatusInfo(providerId: .gemini, state: .rateLimited, message: "Gemini quota API rate limited"),
                    retryAfterSeconds: 240
                )
            }
            guard (200..<300).contains(http.statusCode),
                  let groups = Self.parseOAuthQuotaJSON(data) else {
                return ExternalProviderFetchResult(
                    groups: [],
                    status: ProviderStatusInfo(providerId: .gemini, state: .disconnected, message: "Gemini CLI quota unavailable")
                )
            }
            return ExternalProviderFetchResult(
                groups: groups,
                status: ProviderStatusInfo(providerId: .gemini, state: .connected)
            )
        } catch {
            return ExternalProviderFetchResult(
                groups: [],
                status: ProviderStatusInfo(providerId: .gemini, state: .disconnected, message: "Gemini endpoint unreachable")
            )
        }
    }

    private func verifyApiKey(apiKey: String) async -> ExternalProviderFetchResult {
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models?pageSize=1") else {
            return ExternalProviderFetchResult(
                groups: [],
                status: ProviderStatusInfo(providerId: .gemini, state: .disconnected, message: "Invalid endpoint")
            )
        }

        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 6)
        req.httpMethod = "GET"
        req.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        req.setValue("application/json", forHTTPHeaderField: "Accept")

        do {
            let (_, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse else {
                return ExternalProviderFetchResult(
                    groups: [],
                    status: ProviderStatusInfo(providerId: .gemini, state: .disconnected, message: "No HTTP response")
                )
            }
            if http.statusCode == 400 || http.statusCode == 401 || http.statusCode == 403 {
                return ExternalProviderFetchResult(
                    groups: [],
                    status: ProviderStatusInfo(providerId: .gemini, state: .authRequired, message: "Invalid GEMINI_API_KEY"),
                    retryAfterSeconds: 180
                )
            }
            if http.statusCode == 429 {
                return ExternalProviderFetchResult(
                    groups: [],
                    status: ProviderStatusInfo(providerId: .gemini, state: .rateLimited, message: "Gemini API rate limited"),
                    retryAfterSeconds: 180
                )
            }
            guard (200..<300).contains(http.statusCode) else {
                return ExternalProviderFetchResult(
                    groups: [],
                    status: ProviderStatusInfo(providerId: .gemini, state: .disconnected, message: "Gemini API unavailable")
                )
            }
            // Google AI Studio API keys do not expose a remaining-% quota endpoint; show verified active status honestly.
            let group = QuotaGroup(
                id: "gemini::api-key",
                providerId: QuotaProviderID.gemini.rawValue,
                displayName: "Gemini API",
                buckets: [
                    QuotaBucket(
                        id: "gemini-api-health",
                        displayName: "API Key active",
                        window: "API Key active",
                        remainingFraction: 1.0,
                        resetTime: nil
                    )
                ]
            )
            return ExternalProviderFetchResult(
                groups: [group],
                status: ProviderStatusInfo(providerId: .gemini, state: .connected)
            )
        } catch {
            return ExternalProviderFetchResult(
                groups: [],
                status: ProviderStatusInfo(providerId: .gemini, state: .disconnected, message: "Gemini API unreachable")
            )
        }
    }

    public static func parseOAuthQuotaJSON(_ data: Data) -> [QuotaGroup]? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawBuckets = json["buckets"] as? [[String: Any]], !rawBuckets.isEmpty else {
            return nil
        }

        // Collapse per-model buckets cleanly by model family (Pro vs Flash) taking lowest remainingFraction per family
        var proMin: (frac: Double, reset: Date?)? = nil
        var flashMin: (frac: Double, reset: Date?)? = nil
        var otherMin: (name: String, frac: Double, reset: Date?)? = nil

        for entry in rawBuckets {
            let modelId = ((entry["modelId"] as? String) ?? (entry["model_id"] as? String) ?? "").lowercased()
            guard let frac = doubleValue(entry["remainingFraction"] ?? entry["remaining_fraction"]) else {
                continue
            }
            let clamped = min(max(frac, 0.0), 1.0)
            let reset = parseEpochOrISODate(entry["resetTime"] ?? entry["reset_time"])

            if modelId.contains("flash") {
                if flashMin == nil || clamped < flashMin!.frac {
                    flashMin = (clamped, reset)
                }
            } else if modelId.contains("pro") || modelId.contains("gemini") {
                if proMin == nil || clamped < proMin!.frac {
                    proMin = (clamped, reset)
                }
            } else if otherMin == nil || clamped < otherMin!.frac {
                otherMin = (modelId.isEmpty ? "Gemini CLI" : modelId, clamped, reset)
            }
        }

        var buckets: [QuotaBucket] = []
        if let proMin {
            buckets.append(QuotaBucket(id: "gemini-cli-pro", displayName: "Gemini Pro", window: "daily", remainingFraction: proMin.frac, resetTime: proMin.reset))
        }
        if let flashMin {
            buckets.append(QuotaBucket(id: "gemini-cli-flash", displayName: "Gemini Flash", window: "daily", remainingFraction: flashMin.frac, resetTime: flashMin.reset))
        }
        if buckets.isEmpty, let otherMin {
            buckets.append(QuotaBucket(id: "gemini-cli-other", displayName: otherMin.name, window: "daily", remainingFraction: otherMin.frac, resetTime: otherMin.reset))
        }

        guard !buckets.isEmpty else { return nil }
        return [
            QuotaGroup(
                id: "gemini::cli",
                providerId: QuotaProviderID.gemini.rawValue,
                displayName: "Gemini CLI",
                buckets: buckets
            )
        ]
    }
}
