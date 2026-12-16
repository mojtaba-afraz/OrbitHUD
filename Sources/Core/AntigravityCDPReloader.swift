import Foundation
#if canImport(AppKit)
import AppKit
#endif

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

public enum AntigravityRestartResult: Equatable, Sendable {
    case restarted
    case userCancelledOrTimedOut
    case appNotFound
    case failed(String)
}

/// Graceful macOS app lifecycle helper for Antigravity Desktop & Antigravity IDE.
/// Uses standard `NSRunningApplication.terminate()` (same as Cmd+Q — never `kill -9`),
/// waits for both GUI apps and Antigravity `language_server` hub processes to exit,
/// runs the credential mutation strictly while stopped so no shutdown flush can clobber Keychain,
/// and relaunches all previously running Antigravity app bundles.
public enum AntigravityAppLifecycle {
    /// Parses `ps -axo pid=,comm=,args=` output and returns PIDs of Antigravity-owned
    /// `language_server` processes (strictly excluding OrbitHUD and the current process).
    public static func parseAntigravityLanguageServerPIDs(
        fromPsOutput output: String,
        selfPid: Int32 = ProcessInfo.processInfo.processIdentifier
    ) -> [Int32] {
        var pids: [Int32] = []
        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            let parts = line.split(maxSplits: 1, whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count == 2,
                  let pid = Int32(parts[0]),
                  pid > 1,
                  pid != selfPid else {
                continue
            }
            let rest = String(parts[1])
            let lower = rest.lowercased()
            if lower.contains("orbithud") || lower.contains("antigravityusagewidget") || lower.contains("antigravity-usage") {
                continue
            }
            guard lower.contains("language_server") else { continue }
            let isAntigravityOwned =
                lower.contains("/antigravity.app/")
                || lower.contains("/antigravity ide.app/")
                || lower.contains("--override_ide_name antigravity")
                || lower.contains("--override_ide_name=antigravity")
                || lower.contains("antigravity/bin/language_server")
                || lower.contains("--app_data_dir antigravity")
                || lower.contains("--app_data_dir=antigravity")
            if isAntigravityOwned && !pids.contains(pid) {
                pids.append(pid)
            }
        }
        return pids
    }

    public static func listRunningAntigravityLanguageServerPIDs() -> [Int32] {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/ps")
        proc.arguments = ["-axo", "pid=,comm=,args="]
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            let data = outPipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            guard let text = String(data: data, encoding: .utf8) else { return [] }
            return parseAntigravityLanguageServerPIDs(fromPsOutput: text)
        } catch {
            return []
        }
    }

    private static func waitForLanguageServersToExit(gracefulWaitSeconds: Double = 2.5, sigtermWaitSeconds: Double = 2.5) async {
        // 1. Give Antigravity's own shutdown hook time to tear down child/hub language_server cleanly
        let naturalDeadline = Date().addingTimeInterval(gracefulWaitSeconds)
        while Date() < naturalDeadline {
            if listRunningAntigravityLanguageServerPIDs().isEmpty {
                return
            }
            try? await Task.sleep(nanoseconds: 180_000_000)
        }

        // 2. Any remaining Antigravity language_server (e.g. --standalone hub) after ALL GUI apps
        //    have exited gets a graceful SIGTERM (never SIGKILL) so it stops holding the old session in RAM.
        let lingering = listRunningAntigravityLanguageServerPIDs()
        guard !lingering.isEmpty else { return }
        for pid in lingering {
            _ = kill(pid, SIGTERM)
        }
        let termDeadline = Date().addingTimeInterval(sigtermWaitSeconds)
        while Date() < termDeadline {
            if listRunningAntigravityLanguageServerPIDs().isEmpty {
                return
            }
            try? await Task.sleep(nanoseconds: 180_000_000)
        }
    }

    public static func restartAntigravityApp(
        timeoutSeconds: Double = 8.0,
        betweenQuitAndRelaunch: @escaping @Sendable () throws -> Void
    ) async -> AntigravityRestartResult {
        #if canImport(AppKit)
        let myPid = ProcessInfo.processInfo.processIdentifier
        let myBundleId = (Bundle.main.bundleIdentifier ?? "com.orbithud.antigravity").lowercased()

        let runningTargets = NSWorkspace.shared.runningApplications.filter { app in
            guard app.processIdentifier != myPid else { return false }
            let bid = (app.bundleIdentifier ?? "").lowercased()
            if bid == myBundleId || bid.contains("orbithud") { return false }
            let name = (app.localizedName ?? "").lowercased()
            let bundleFile = (app.bundleURL?.lastPathComponent ?? "").lowercased()
            return name == "antigravity"
                || name == "antigravity ide"
                || bundleFile == "antigravity.app"
                || bundleFile == "antigravity ide.app"
                || (bid.contains("antigravity") && !bid.contains("usage") && !bid.contains("widget"))
        }

        // Preserve all unique running Antigravity bundles (e.g. Antigravity.app + Antigravity IDE.app)
        var bundlesToRelaunch: [URL] = []
        for url in runningTargets.compactMap(\.bundleURL) {
            if !bundlesToRelaunch.contains(url) {
                bundlesToRelaunch.append(url)
            }
        }
        if bundlesToRelaunch.isEmpty {
            let candidates = [
                URL(fileURLWithPath: "/Applications/Antigravity.app"),
                FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/Antigravity.app")
            ]
            if let found = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }) {
                bundlesToRelaunch.append(found)
            }
        }

        // 1. Gracefully ask all running Antigravity GUI instances to quit (same as Cmd+Q)
        if !runningTargets.isEmpty {
            await MainActor.run {
                for app in runningTargets {
                    _ = app.terminate()
                }
            }

            let deadline = Date().addingTimeInterval(timeoutSeconds)
            while Date() < deadline {
                let allExited = runningTargets.allSatisfy(\.isTerminated)
                if allExited { break }
                try? await Task.sleep(nanoseconds: 150_000_000)
            }

            if !runningTargets.allSatisfy(\.isTerminated) {
                return .userCancelledOrTimedOut
            }
        }

        // 2. Ensure all Antigravity language_server / hub processes have exited too
        await waitForLanguageServersToExit()
        try? await Task.sleep(nanoseconds: 250_000_000)

        // 3. Apply Keychain / app_storage mutation strictly while Antigravity & LS are stopped
        do {
            try betweenQuitAndRelaunch()
        } catch {
            return .failed(error.localizedDescription)
        }

        // 4. Relaunch all previously running Antigravity app bundles
        guard !bundlesToRelaunch.isEmpty else {
            return .appNotFound
        }

        try? await Task.sleep(nanoseconds: 250_000_000)
        var relaunchedAny = false
        var lastError: String? = nil
        for (idx, appURL) in bundlesToRelaunch.enumerated() {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = (idx == 0)
            do {
                _ = try await NSWorkspace.shared.openApplication(at: appURL, configuration: config)
                relaunchedAny = true
            } catch {
                lastError = error.localizedDescription
            }
        }
        if relaunchedAny {
            return .restarted
        }
        return .failed(lastError ?? "Could not relaunch Antigravity.")
        #else
        return .failed("App restart is only supported on macOS.")
        #endif
    }
}
