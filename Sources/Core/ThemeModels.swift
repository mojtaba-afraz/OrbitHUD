import Foundation

public enum ResolvedHUDTheme: String, CaseIterable, Codable, Equatable, Sendable {
    case obsidian = "obsidian"
    case frost = "frost"
    case midnight = "midnight"

    public var isLight: Bool {
        self == .frost
    }
}

public enum HUDTheme: String, CaseIterable, Codable, Identifiable, Equatable, Sendable {
    case obsidian = "obsidian"
    case frost = "frost"
    case midnight = "midnight"
    case auto = "auto"

    public var id: String { rawValue }

    public static let defaultTheme: HUDTheme = .obsidian

    public var title: String {
        switch self {
        case .obsidian: return "Obsidian"
        case .frost: return "Frost"
        case .midnight: return "Midnight"
        case .auto: return "Auto (System)"
        }
    }

    public static func sanitized(_ raw: String?) -> HUDTheme {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              let parsed = HUDTheme(rawValue: raw) else {
            return defaultTheme
        }
        return parsed
    }

    public func resolved(isSystemDark: Bool) -> ResolvedHUDTheme {
        switch self {
        case .obsidian: return .obsidian
        case .frost: return .frost
        case .midnight: return .midnight
        case .auto: return isSystemDark ? .obsidian : .frost
        }
    }
}
