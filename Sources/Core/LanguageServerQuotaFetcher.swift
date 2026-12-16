import Foundation

public struct LanguageServerConnection: Codable, Equatable, Hashable {
    public let port: Int
    public let csrfToken: String

    public init(port: Int, csrfToken: String) {
        self.port = port
        self.csrfToken = csrfToken
    }
}

public enum AntigravityQuotaFetchResult: Equatable {
    case connected([QuotaGroup])
    case authRequired(message: String)
    case disconnected(message: String)
}

public final class LanguageServerQuotaFetcher: NSObject, URLSessionDelegate {
    private let connectionLock = NSLock()
    private var lastWorkingScheme: String = "https"
    private var lastWorkingConnection: LanguageServerConnection?
    private var lastProcessScanAt: Date?

    /// Minimum gap between `ps` scans when a fast candidate already answered (signed out).
    /// The scan spawns processes and parses every process environment, so it is the costliest step.
    public static let processScanMinInterval: TimeInterval = 30

    private lazy var localSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 1.2
        config.timeoutIntervalForResource = 1.8
        config.connectionProxyDictionary = [:]
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    public override init() {
        super.init()
    }

    public func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           challenge.protectionSpace.host == "127.0.0.1" || challenge.protectionSpace.host == "localhost",
           let trust = challenge.protectionSpace.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }

    public static var cachedConnectionURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        let dir = appSupport.appendingPathComponent("AntigravityUsageWidget", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("ls_connection.json")
    }

    public static func saveCachedConnection(_ conn: LanguageServerConnection) {
        if let data = try? JSONEncoder().encode(conn) {
            try? data.write(to: cachedConnectionURL, options: .atomic)
        }
    }

    public static func loadCachedConnection() -> LanguageServerConnection? {
        guard let data = try? Data(contentsOf: cachedConnectionURL) else { return nil }
        return try? JSONDecoder().decode(LanguageServerConnection.self, from: data)
    }

    public static func clearCachedConnection() {
        try? FileManager.default.removeItem(at: cachedConnectionURL)
    }

    private static let compiledPortRegexes: [NSRegularExpression] = [
        #"ANTIGRAVITY_LS_ADDRESS=(?:https?://)?(?:localhost|127\.0\.0\.1):(\d+)"#,
        #"--hub-port=(\d+)"#,
        #"--hub-port\s+(\d+)"#,
        #"--https_server_port=(\d+)"#,
        #"--https_server_port\s+(\d+)"#
    ].compactMap { try? NSRegularExpression(pattern: $0) }

    private static let compiledTokenRegexes: [NSRegularExpression] = [
        #"ANTIGRAVITY_SERVER_CSRF_TOKEN=([A-Za-z0-9_\-]+)"#,
        #"ANTIGRAVITY_CSRF_TOKEN=([A-Za-z0-9_\-]+)"#,
        #"--csrf_token=([A-Za-z0-9_\-]+)"#,
        #"--csrf_token\s+([A-Za-z0-9_\-]+)"#
    ].compactMap { try? NSRegularExpression(pattern: $0) }

    /// Parses output of `ps auxeww` (which includes CLI flags and environment variables for user processes)
    /// to extract active Antigravity language server / hub `(port, csrfToken)` pairs.
    public static func parseConnectionsFromPsOutput(_ psOutput: String) -> [LanguageServerConnection] {
        var ports: [Int] = []
        var tokens: [String] = []
        var paired: [LanguageServerConnection] = []

        for line in psOutput.components(separatedBy: .newlines) {
            guard line.contains("ANTIGRAVITY") || line.contains("agy") || line.contains("language_server") || line.contains("csrf_token") || line.contains("hub-port") else {
                continue
            }

            let nsRange = NSRange(line.startIndex..<line.endIndex, in: line)
            var linePorts: [Int] = []
            var lineTokens: [String] = []

            for regex in Self.compiledPortRegexes {
                for match in regex.matches(in: line, range: nsRange) {
                    if match.numberOfRanges > 1,
                       let r = Range(match.range(at: 1), in: line),
                       let port = Int(line[r]), port > 1024 {
                        if !linePorts.contains(port) { linePorts.append(port) }
                        if !ports.contains(port) { ports.append(port) }
                    }
                }
            }

            for regex in Self.compiledTokenRegexes {
                for match in regex.matches(in: line, range: nsRange) {
                    if match.numberOfRanges > 1,
                       let r = Range(match.range(at: 1), in: line) {
                        let tok = String(line[r])
                        if !tok.isEmpty && tok != "REDACTED" {
                            if !lineTokens.contains(tok) { lineTokens.append(tok) }
                            if !tokens.contains(tok) { tokens.append(tok) }
                        }
                    }
                }
            }

            for p in linePorts {
                for t in lineTokens {
                    let conn = LanguageServerConnection(port: p, csrfToken: t)
                    if !paired.contains(conn) {
                        paired.append(conn)
                    }
                }
            }
        }

        // Also combine any discovered ports and tokens across parent/child lines
        for p in ports {
            for t in tokens {
                let conn = LanguageServerConnection(port: p, csrfToken: t)
                if !paired.contains(conn) {
                    paired.append(conn)
                }
            }
        }

        return paired
    }

    /// Parses the JSON response from `/exa.language_server_pb.LanguageServerService/RetrieveUserQuotaSummary`.
    public static func parseRetrieveUserQuotaSummaryJSON(_ data: Data) -> [QuotaGroup]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        let responseObj = (root["response"] as? [String: Any]) ?? root
        guard let rawGroups = responseObj["groups"] as? [[String: Any]], !rawGroups.isEmpty else {
            return nil
        }

        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let fallbackIsoFormatter = ISO8601DateFormatter()

        var parsedGroups: [QuotaGroup] = []

        for (gIdx, rawGroup) in rawGroups.enumerated() {
            let groupName = (rawGroup["displayName"] as? String)
                ?? (rawGroup["display_name"] as? String)
                ?? "Group \(gIdx + 1)"
            let groupDesc = (rawGroup["description"] as? String)
            let rawBuckets = (rawGroup["buckets"] as? [[String: Any]]) ?? []

            var parsedBuckets: [QuotaBucket] = []
            for (bIdx, rawBucket) in rawBuckets.enumerated() {
                let bucketId = (rawBucket["bucketId"] as? String)
                    ?? (rawBucket["bucket_id"] as? String)
                    ?? "\(groupName)-\(bIdx)"
                let bucketName = (rawBucket["displayName"] as? String)
                    ?? (rawBucket["display_name"] as? String)
                    ?? bucketId
                let bucketDesc = rawBucket["description"] as? String
                let window = (rawBucket["window"] as? String) ?? ""

                let remaining: Double
                if let rem = rawBucket["remainingFraction"] as? Double {
                    remaining = rem
                } else if let remNum = rawBucket["remainingFraction"] as? NSNumber {
                    remaining = remNum.doubleValue
                } else if let rem = rawBucket["remaining_fraction"] as? Double {
                    remaining = rem
                } else if let remNum = rawBucket["remaining_fraction"] as? NSNumber {
                    remaining = remNum.doubleValue
                } else {
                    let isDisabled = (rawBucket["disabled"] as? Bool) ?? false
                    remaining = isDisabled ? 0.0 : 1.0
                }

                var resetDate: Date?
                if let resetStr = (rawBucket["resetTime"] as? String) ?? (rawBucket["reset_time"] as? String) {
                    resetDate = isoFormatter.date(from: resetStr) ?? fallbackIsoFormatter.date(from: resetStr)
                }

                parsedBuckets.append(
                    QuotaBucket(
                        id: bucketId,
                        displayName: bucketName,
                        description: bucketDesc,
                        window: window,
                        remainingFraction: remaining,
                        resetTime: resetDate
                    )
                )
            }

            if !parsedBuckets.isEmpty {
                parsedGroups.append(
                    QuotaGroup(
                        id: groupName,
                        displayName: groupName,
                        description: groupDesc,
                        buckets: parsedBuckets
                    )
                )
            }
        }

        return parsedGroups.isEmpty ? nil : parsedGroups
    }

    /// Classifies an HTTP response from `/exa.language_server_pb.LanguageServerService/RetrieveUserQuotaSummary`.
    public static func classifyQuotaResponse(statusCode: Int, data: Data) -> AntigravityQuotaFetchResult? {
        if statusCode == 401 || statusCode == 403 {
            return .authRequired(message: "Not signed in to Antigravity")
        }

        // A parseable quota payload wins: auth keywords may legitimately appear inside
        // group/bucket descriptions of a successful response.
        if (200...299).contains(statusCode),
           let groups = parseRetrieveUserQuotaSummaryJSON(data), !groups.isEmpty {
            return .connected(groups)
        }

        if let rawText = String(data: data, encoding: .utf8) {
            let lower = rawText.lowercased()
            if lower.contains("unauthenticated")
                || lower.contains("not signed in")
                || lower.contains("not logged in")
                || lower.contains("logged out")
                || lower.contains("no active user")
                || lower.contains("login required") {
                return .authRequired(message: "Not signed in to Antigravity")
            }
        }

        guard (200...299).contains(statusCode) else {
            return nil
        }

        // Valid JSON response with an explicit empty `groups: []` array indicates no active authenticated quota
        if let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let responseObj = (root["response"] as? [String: Any]) ?? root
            if let rawGroups = responseObj["groups"] as? [[String: Any]], rawGroups.isEmpty {
                return .authRequired(message: "Not signed in to Antigravity")
            }
            if root.isEmpty || responseObj.isEmpty {
                return .authRequired(message: "Not signed in to Antigravity")
            }
        }

        return nil
    }

    public func fetchLiveQuotaGroups() async -> [QuotaGroup]? {
        if case .connected(let groups) = await fetchLiveQuotaResult() {
            return groups
        }
        return nil
    }

    /// - Parameter forceProcessScan: bypass the `ps` scan throttle (user-initiated refresh).
    public func fetchLiveQuotaResult(forceProcessScan: Bool = false) async -> AntigravityQuotaFetchResult {
        var candidates: [LanguageServerConnection] = []

        // 1. Check current environment variables if launched from Antigravity
        let env = ProcessInfo.processInfo.environment
        if let addr = env["ANTIGRAVITY_LS_ADDRESS"],
           let portStr = addr.split(separator: ":").last,
           let port = Int(portStr),
           let token = env["ANTIGRAVITY_CSRF_TOKEN"] ?? env["ANTIGRAVITY_SERVER_CSRF_TOKEN"] {
            candidates.append(LanguageServerConnection(port: port, csrfToken: token))
        }

        // 2. Check Antigravity daemon discovery files (~/.gemini/antigravity/daemon/*.json), newest first
        for daemonConn in Self.discoverConnectionsFromDaemonFiles() {
            if !candidates.contains(daemonConn) {
                candidates.append(daemonConn)
            }
        }

        // 3. Check cached connection from disk
        if let cached = Self.loadCachedConnection(), !candidates.contains(cached) {
            candidates.append(cached)
        }

        // 4. Try fast candidates first before spawning `ps`
        var sawAuthRequired: AntigravityQuotaFetchResult? = nil
        var tried: Set<LanguageServerConnection> = []

        for candidate in candidates {
            tried.insert(candidate)
            for scheme in ["https", "http"] {
                if let result = await queryQuotaSummaryResult(scheme: scheme, connection: candidate) {
                    switch result {
                    case .connected:
                        Self.saveCachedConnection(candidate)
                        setLastWorkingConnection(candidate, scheme: scheme)
                        return result
                    case .authRequired:
                        sawAuthRequired = result
                    case .disconnected:
                        break
                    }
                }
            }
        }

        // 5. Fallback to `ps auxeww` discovery if fast candidates did not yield live quota.
        // When a fast candidate already reported "signed out", the live server is known, so
        // rescanning every poll only burns CPU: throttle it.
        let processCandidates: [LanguageServerConnection]
        if sawAuthRequired != nil && !forceProcessScan && !shouldRunProcessScan(now: Date()) {
            processCandidates = []
        } else {
            markProcessScan(now: Date())
            processCandidates = discoverConnectionsFromPs()
        }
        for discovered in processCandidates where !tried.contains(discovered) {
            tried.insert(discovered)
            for scheme in ["https", "http"] {
                if let result = await queryQuotaSummaryResult(scheme: scheme, connection: discovered) {
                    switch result {
                    case .connected:
                        Self.saveCachedConnection(discovered)
                        setLastWorkingConnection(discovered, scheme: scheme)
                        return result
                    case .authRequired:
                        sawAuthRequired = result
                    case .disconnected:
                        break
                    }
                }
            }
        }

        // Clear stale cached connection when no live quota was returned
        Self.clearCachedConnection()
        clearLastWorkingConnection()

        if let authResult = sawAuthRequired {
            return authResult
        }
        return .disconnected(message: "Waiting for Antigravity live quota...")
    }

    private func setLastWorkingConnection(_ conn: LanguageServerConnection, scheme: String) {
        connectionLock.lock()
        lastWorkingConnection = conn
        lastWorkingScheme = scheme
        connectionLock.unlock()
    }

    private func shouldRunProcessScan(now: Date) -> Bool {
        connectionLock.lock()
        defer { connectionLock.unlock() }
        guard let last = lastProcessScanAt else { return true }
        return now.timeIntervalSince(last) >= Self.processScanMinInterval
    }

    private func markProcessScan(now: Date) {
        connectionLock.lock()
        lastProcessScanAt = now
        connectionLock.unlock()
    }

    private func clearLastWorkingConnection() {
        connectionLock.lock()
        lastWorkingConnection = nil
        connectionLock.unlock()
    }

    /// Clears disk and in-memory connection caches and resets the process-scan throttle
    /// so post-switch / post-restart verification immediately discovers the fresh Language Server.
    public func resetCachedConnection() {
        Self.clearCachedConnection()
        connectionLock.lock()
        lastWorkingConnection = nil
        lastProcessScanAt = nil
        connectionLock.unlock()
    }

    private func currentConnectionCandidates() -> [(scheme: String, connection: LanguageServerConnection)] {
        var list: [(String, LanguageServerConnection)] = []
        connectionLock.lock()
        if let last = lastWorkingConnection {
            list.append((lastWorkingScheme, last))
            list.append((lastWorkingScheme == "https" ? "http" : "https", last))
        }
        connectionLock.unlock()

        for conn in Self.discoverConnectionsFromDaemonFiles() {
            if !list.contains(where: { $0.1 == conn }) {
                list.append(("https", conn))
                list.append(("http", conn))
            }
        }
        if let cached = Self.loadCachedConnection(), !list.contains(where: { $0.1 == cached }) {
            list.append(("https", cached))
            list.append(("http", cached))
        }
        return list
    }

    /// Parses `/exa.language_server_pb.LanguageServerService/GetUserStatus` JSON response.
    public static func parseGetUserStatusJSON(_ data: Data) -> AntigravityUserStatus? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let u = (root["userStatus"] as? [String: Any])
            ?? ((root["response"] as? [String: Any])?["userStatus"] as? [String: Any])
            ?? root

        guard let rawEmail = u["email"] as? String else {
            return nil
        }
        let email = rawEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !email.isEmpty else {
            return nil
        }

        let name = (u["name"] as? String) ?? ""
        let avatar = (u["profilePictureUrl"] as? String) ?? (u["profile_picture_url"] as? String) ?? ""

        let userTier = u["userTier"] as? [String: Any]
        let userTierId = ((userTier?["id"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let userTierName = ((userTier?["name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let userTierNameLower = userTierName.lowercased()

        let resolvedFromUserTier: String? = {
            guard !userTierId.isEmpty || !userTierName.isEmpty else { return nil }
            if userTierId.contains("ultra") || userTierNameLower.contains("ultra") {
                return "Ultra"
            }
            if userTierId.contains("pro") || userTierNameLower.contains("pro") {
                return "Pro"
            }
            if userTierId.contains("plus") || userTierNameLower.contains("plus") {
                return "Plus"
            }
            if userTierId.contains("enterprise") || userTierNameLower.contains("enterprise") {
                return "Enterprise"
            }
            if userTierId.contains("team") || userTierNameLower.contains("team") {
                return "Teams"
            }
            if userTierId.contains("free")
                || userTierId.contains("standard")
                || userTierId.contains("basic")
                || userTierNameLower.contains("free")
                || userTierNameLower.contains("standard")
                || userTierNameLower == "google ai"
                || userTierNameLower == "individual" {
                return "Free"
            }
            return userTierName.isEmpty ? nil : userTierName
        }()

        let planStatus = u["planStatus"] as? [String: Any]
        let planInfo = planStatus?["planInfo"] as? [String: Any]
        let explicitPlan = (planInfo?["planName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let tier = ((planInfo?["teamsTier"] as? String) ?? "").uppercased()

        let resolvedPlan: String = {
            // Google Antigravity populates `userTier` with the actual Google AI subscription
            // (e.g. `free-tier`, `g1-pro-tier`, `g1-ultra-tier`), while `planStatus.planInfo`
            // often reports `TEAMS_TIER_PRO` / `Pro` even on free individual accounts.
            if let resolvedFromUserTier {
                return resolvedFromUserTier
            }
            if !explicitPlan.isEmpty {
                return explicitPlan
            }
            if tier.contains("ULTRA") {
                return "Ultra"
            }
            if tier.contains("PRO") || tier.contains("PLUS") {
                return "Pro"
            }
            if tier.contains("TEAMS") {
                return "Teams"
            }
            if tier.contains("ENTERPRISE") {
                return "Enterprise"
            }
            return "Free"
        }()

        return AntigravityUserStatus(
            email: email,
            name: name,
            plan: resolvedPlan,
            profilePictureUrl: avatar
        )
    }

    public func fetchUserStatus() async -> AntigravityUserStatus? {
        for (scheme, conn) in currentConnectionCandidates() {
            guard let url = URL(string: "\(scheme)://127.0.0.1:\(conn.port)/exa.language_server_pb.LanguageServerService/GetUserStatus") else {
                continue
            }
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.timeoutInterval = 1.5
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue(conn.csrfToken, forHTTPHeaderField: "x-codeium-csrf-token")
            request.httpBody = Data("{}".utf8)

            if let (data, response) = try? await localSession.data(for: request),
               let httpResp = response as? HTTPURLResponse,
               (200...299).contains(httpResp.statusCode),
               let parsed = Self.parseGetUserStatusJSON(data) {
                setLastWorkingConnection(conn, scheme: scheme)
                return parsed
            }
        }
        return nil
    }

    @discardableResult
    public func requestRestart() async -> Bool {
        for (scheme, conn) in currentConnectionCandidates() {
            guard let url = URL(string: "\(scheme)://127.0.0.1:\(conn.port)/exa.language_server_pb.LanguageServerService/Restart") else {
                continue
            }
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.timeoutInterval = 2.5
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue(conn.csrfToken, forHTTPHeaderField: "x-codeium-csrf-token")
            request.httpBody = Data("{}".utf8)

            do {
                let (_, response) = try await localSession.data(for: request)
                if let httpResp = response as? HTTPURLResponse, (200...299).contains(httpResp.statusCode) {
                    return true
                }
            } catch {
                // Restart often drops the local socket mid-response; treat non-connection-refused as delivered
                let nsErr = error as NSError
                if nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorNetworkConnectionLost {
                    return true
                }
            }
        }
        return false
    }

    @discardableResult
    public func requestAuthLogout() async -> Bool {
        for (scheme, conn) in currentConnectionCandidates() {
            guard let url = URL(string: "\(scheme)://127.0.0.1:\(conn.port)/exa.language_server_pb.LanguageServerService/AuthLogout") else {
                continue
            }
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.timeoutInterval = 3.0
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue(conn.csrfToken, forHTTPHeaderField: "x-codeium-csrf-token")
            request.httpBody = Data("{}".utf8)

            if let (_, response) = try? await localSession.data(for: request),
               let httpResp = response as? HTTPURLResponse,
               (200...299).contains(httpResp.statusCode) {
                return true
            }
        }
        return false
    }

    public static func discoverConnectionsFromDaemonFiles() -> [LanguageServerConnection] {
        var results: [LanguageServerConnection] = []
        let home = FileManager.default.homeDirectoryForCurrentUser
        let dirs = [
            home.appendingPathComponent(".gemini/antigravity/daemon"),
            home.appendingPathComponent(".gemini/antigravity-ide/daemon"),
            home.appendingPathComponent(".gemini/antigravity-cli/daemon")
        ]
        for dir in dirs {
            guard let files = try? FileManager.default.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.contentModificationDateKey]
            ) else {
                continue
            }
            let sortedFiles = files
                .filter { $0.pathExtension == "json" }
                .sorted { lhs, rhs in
                    let lDate = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    let rDate = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    return lDate > rDate
                }
            for file in sortedFiles {
                guard let data = try? Data(contentsOf: file),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let token = (obj["csrfToken"] as? String) ?? (obj["csrf_token"] as? String),
                      !token.isEmpty, token != "REDACTED" else {
                    continue
                }
                for key in ["httpsPort", "httpPort", "port", "hubPort", "lspPort"] {
                    if let port = obj[key] as? Int, port > 1024 {
                        let conn = LanguageServerConnection(port: port, csrfToken: token)
                        if !results.contains(conn) {
                            results.append(conn)
                        }
                    }
                }
            }
        }
        return results
    }

    private func discoverConnectionsFromPs() -> [LanguageServerConnection] {
        var all: [LanguageServerConnection] = []
        // BSD `ps` rejects `efww` ("illegal option -- f"); `auxeww` already includes environments.
        for args in [["auxeww"]] {
            if let out = Self.runCommand("/bin/ps", arguments: args) {
                for conn in Self.parseConnectionsFromPsOutput(out) {
                    if !all.contains(conn) {
                        all.append(conn)
                    }
                }
            }
        }
        return all
    }

    private func queryQuotaSummaryResult(scheme: String, connection: LanguageServerConnection, forceRefresh: Bool = true) async -> AntigravityQuotaFetchResult? {
        guard let url = URL(string: "\(scheme)://127.0.0.1:\(connection.port)/exa.language_server_pb.LanguageServerService/RetrieveUserQuotaSummary") else {
            return nil
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(connection.csrfToken, forHTTPHeaderField: "x-codeium-csrf-token")
        request.httpBody = Data((forceRefresh ? "{\"forceRefresh\":true}" : "{}").utf8)

        do {
            let (data, response) = try await localSession.data(for: request)
            guard let httpResp = response as? HTTPURLResponse else {
                return nil
            }
            if let classified = Self.classifyQuotaResponse(statusCode: httpResp.statusCode, data: data) {
                return classified
            }
            if forceRefresh && !(200...299).contains(httpResp.statusCode) {
                return await queryQuotaSummaryResult(scheme: scheme, connection: connection, forceRefresh: false)
            }
            return nil
        } catch {
            return nil
        }
    }

    private static func runCommand(_ launchPath: String, arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: launchPath)
        process.arguments = arguments
        let outPipe = Pipe()
        process.standardOutput = outPipe
        // Never leave stderr in an unread pipe: a full pipe buffer would block the child forever.
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            let data = outPipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(data: data, encoding: .utf8)
        } catch {
            return nil
        }
    }
}
