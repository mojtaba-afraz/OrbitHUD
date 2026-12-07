import Foundation

/// Ephemeral 1-shot Chrome DevTools Protocol (CDP) reloader for Antigravity Desktop.
/// Connects ONLY during an account switch or logout, sends `Page.reload`, and disconnects immediately.
public enum AntigravityCDPReloader {
    public static var defaultDevToolsPortURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return appSupport
            .appendingPathComponent("Antigravity", isDirectory: true)
            .appendingPathComponent("DevToolsActivePort")
    }

    public static func readDevToolsPort(from url: URL = defaultDevToolsPortURL) -> Int? {
        guard let content = try? String(contentsOf: url, encoding: .utf8) else {
            return nil
        }
        let firstLine = content
            .components(separatedBy: .newlines)
            .first?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let firstLine, let port = Int(firstLine), port > 1024 else {
            return nil
        }
        return port
    }

    public static func reloadActiveAntigravityWindow(
        devToolsPortURL: URL = defaultDevToolsPortURL
    ) async -> Bool {
        guard let port = readDevToolsPort(from: devToolsPortURL),
              let listURL = URL(string: "http://127.0.0.1:\(port)/json/list") else {
            return false
        }

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 1.5
        config.timeoutIntervalForResource = 2.0
        config.connectionProxyDictionary = [:]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        guard let (data, response) = try? await session.data(from: listURL),
              let httpResp = response as? HTTPURLResponse,
              (200...299).contains(httpResp.statusCode),
              let targets = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return false
        }

        let mainTarget = targets.first { target in
            let type = target["type"] as? String
            let urlStr = target["url"] as? String ?? ""
            let title = target["title"] as? String ?? ""
            return type == "page" && (urlStr.contains("127.0.0.1") || title.contains("Antigravity"))
        } ?? targets.first { ($0["type"] as? String) == "page" }

        guard let wsUrlString = mainTarget?["webSocketDebuggerUrl"] as? String,
              let wsURL = URL(string: wsUrlString) else {
            return false
        }

        let task = session.webSocketTask(with: wsURL)
        task.resume()
        defer { task.cancel(with: .goingAway, reason: nil) }

        let reloadPayload = #"{"id":1,"method":"Page.reload","params":{"ignoreCache":true}}"#
        do {
            try await task.send(.string(reloadPayload))
            // Wait briefly for acknowledgement or immediate navigation socket close
            try? await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask {
                    _ = try await task.receive()
                }
                group.addTask {
                    try await Task.sleep(nanoseconds: 900_000_000)
                }
                _ = try await group.next()
                group.cancelAll()
            }
            return true
        } catch {
            return false
        }
    }
}
