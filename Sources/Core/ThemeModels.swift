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

/// Width presets for the floating / desktop HUD.
public enum HUDWidthPreset: String, CaseIterable, Codable, Identifiable, Equatable, Sendable {
    case narrow = "narrow"
    case regular = "regular"
    case wide = "wide"

    public var id: String { rawValue }

    public static let defaultPreset: HUDWidthPreset = .regular

    public var title: String {
        switch self {
        case .narrow: return "Narrow"
        case .regular: return "Regular"
        case .wide: return "Wide"
        }
    }

    public var points: Double {
        switch self {
        case .narrow: return 320
        case .regular: return 360
        case .wide: return 420
        }
    }

    public static func sanitized(_ raw: String?) -> HUDWidthPreset {
        guard let raw, let parsed = HUDWidthPreset(rawValue: raw) else { return defaultPreset }
        return parsed
    }
}

/// Row density for HUD lists.
public enum HUDDensity: String, CaseIterable, Codable, Identifiable, Equatable, Sendable {
    case comfortable = "comfortable"
    case compact = "compact"

    public var id: String { rawValue }

    public static let defaultDensity: HUDDensity = .comfortable

    public var title: String {
        switch self {
        case .comfortable: return "Comfortable"
        case .compact: return "Compact"
        }
    }

    public static func sanitized(_ raw: String?) -> HUDDensity {
        guard let raw, let parsed = HUDDensity(rawValue: raw) else { return defaultDensity }
        return parsed
    }
}
