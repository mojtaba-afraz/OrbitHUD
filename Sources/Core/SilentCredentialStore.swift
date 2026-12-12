import Foundation
import Security

/// Prompt-free reads of Keychain items owned by other CLIs.
///
/// Claude Code (`Claude Code-credentials`) and the GitHub CLI via go-keyring (`gh:github.com`)
/// create their items through `/usr/bin/security`, so that Apple-signed binary is already on the
/// item's ACL. Reading through it is silent, and unlike "Always Allow" granted to this ad-hoc
/// signed app it survives app updates and the CLI rewriting the item on every token refresh.
/// `SecItemCopyMatching` from our own process would prompt on every one of those events.
public enum SilentKeychainReader {
    public static let backgroundTimeout: TimeInterval = 5
    /// A user-initiated read may surface a one-time dialog; give the user time to answer it.
    public static let interactiveTimeout: TimeInterval = 60
    static let goKeyringPrefix = "go-keyring-base64:"
    private static let securityItemNotFoundExitCode: Int32 = 44

    public static func read(service: String, interactive: Bool) -> KeychainLookupResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        process.arguments = ["find-generic-password", "-s", service, "-w"]
        let stdout = Pipe()
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return .denied(errSecNotAvailable)
        }

        let timeout = interactive ? interactiveTimeout : backgroundTimeout
        let killer = DispatchWorkItem {
            if process.isRunning { process.terminate() }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: killer)
        let data = stdout.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        killer.cancel()

        if process.terminationReason == .uncaughtSignal {
            return .denied(errSecInteractionNotAllowed)
        }
        switch process.terminationStatus {
        case 0:
            guard let raw = String(data: data, encoding: .utf8),
                  let value = decodeOutput(raw) else {
                return .notFound
            }
            return .found(value)
        case securityItemNotFoundExitCode:
            return .notFound
        default:
            return .denied(OSStatus(process.terminationStatus))
        }
    }

    /// `security -w` prints hex when the secret is not plain ASCII; go-keyring wraps values in base64.
    public static func decodeOutput(_ raw: String) -> String? {
        var value = raw.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0")))
        guard !value.isEmpty else { return nil }

        if value.count >= 16, value.count % 2 == 0,
           value.allSatisfy({ $0.isHexDigit }),
           let bytes = hexBytes(value),
           let decoded = String(data: Data(bytes), encoding: .utf8)?
               .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0"))),
           decoded.hasPrefix("{") || decoded.hasPrefix(goKeyringPrefix) {
            value = decoded
        }

        if value.hasPrefix(goKeyringPrefix) {
            let b64 = String(value.dropFirst(goKeyringPrefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let data = Data(base64Encoded: b64),
                  let decoded = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) else {
                return nil
            }
            value = decoded
        }
        return value.isEmpty ? nil : value
    }

    private static func hexBytes(_ hex: String) -> [UInt8]? {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(hex.count / 2)
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<next], radix: 16) else { return nil }
            bytes.append(byte)
            index = next
        }
        return bytes
    }
}

/// Memoizes one secret read from a secure store so a refresh loop can never become a read loop.
/// - A fresh cached value is reused and silently re-read at most every `recheckInterval`
///   (picks up account switches / token renewals done by the owning CLI).
/// - Misses and parse failures are retried at most every `minRetryInterval`.
/// - A denial is sticky until a user-initiated read or `clearDenial()`.
public final class SecureTokenCache<Value> {
    public enum ReadOutcome {
        case found(Value)
        case notFound
        case invalid
        case denied
    }

    private let stateLock = NSLock()
    /// Serializes reads so concurrent refreshes don't spawn duplicate lookups.
    private let readLock = NSLock()
    private var value: Value?
    private var readAt: Date?
    private var lastAttemptAt: Date?
    private var denied = false

    public let recheckInterval: TimeInterval
    public let minRetryInterval: TimeInterval

    public init(recheckInterval: TimeInterval = 600, minRetryInterval: TimeInterval = 60) {
        self.recheckInterval = recheckInterval
        self.minRetryInterval = minRetryInterval
    }

    public func peek() -> Value? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return value
    }

    public var isDenied: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return denied
    }

    public func reset() {
        stateLock.lock()
        value = nil
        readAt = nil
        lastAttemptAt = nil
        denied = false
        stateLock.unlock()
    }

    public func clearDenial() {
        stateLock.lock()
        denied = false
        lastAttemptAt = nil
        stateLock.unlock()
    }

    /// Forces the next `resolve` to re-read (e.g. after a 401), still bounded by `minRetryInterval`.
    public func invalidate() {
        stateLock.lock()
        readAt = nil
        stateLock.unlock()
    }

    public func resolve(
        interactive: Bool,
        now: Date = Date(),
        isFresh: (Value, Date) -> Bool = { _, _ in true },
        read: (Bool) -> ReadOutcome
    ) -> (value: Value?, denied: Bool) {
        readLock.lock()
        defer { readLock.unlock() }

        stateLock.lock()
        let cached = value
        let cachedUsable = cached.map { isFresh($0, now) } ?? false
        let fallback: (value: Value?, denied: Bool) = (cachedUsable ? cached : nil, !cachedUsable && denied)

        if cachedUsable, let readAt, now.timeIntervalSince(readAt) < recheckInterval {
            stateLock.unlock()
            return (cached, false)
        }
        if denied && !interactive {
            stateLock.unlock()
            return fallback
        }
        if !interactive, let lastAttemptAt, now.timeIntervalSince(lastAttemptAt) < minRetryInterval {
            stateLock.unlock()
            return fallback
        }
        lastAttemptAt = now
        stateLock.unlock()

        let outcome = read(interactive)

        stateLock.lock()
        defer { stateLock.unlock() }
        switch outcome {
        case .found(let newValue):
            value = newValue
            readAt = now
            denied = false
            return (newValue, false)
        case .denied:
            denied = true
            return (cachedUsable ? cached : nil, !cachedUsable)
        case .notFound, .invalid:
            value = nil
            readAt = nil
            return (nil, false)
        }
    }
}
