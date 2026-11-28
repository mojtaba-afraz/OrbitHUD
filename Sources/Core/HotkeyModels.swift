import Foundation

public enum GlobalHotkeyAction: String, CaseIterable, Codable, Identifiable, Hashable {
    case toggleVisibility = "toggle_visibility"
    case toggleCompactLayout = "toggle_compact_layout"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .toggleVisibility: return "Show / Hide HUD"
        case .toggleCompactLayout: return "Toggle Compact Pill"
        }
    }

    public var userDefaultsKey: String {
        switch self {
        case .toggleVisibility: return "hotkeyToggleHUD_v1"
        case .toggleCompactLayout: return "hotkeyToggleCompact_v1"
        }
    }
}

public enum HotkeyKeyName: String, Equatable, Hashable, Codable {
    case o
    case p
}

public struct HotkeyModifierFlags: OptionSet, Equatable, Hashable, Codable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }

    public static let command = HotkeyModifierFlags(rawValue: 1 << 0)
    public static let shift   = HotkeyModifierFlags(rawValue: 1 << 1)
    public static let option  = HotkeyModifierFlags(rawValue: 1 << 2)
    public static let control = HotkeyModifierFlags(rawValue: 1 << 3)
}

public enum GlobalHotkeyPreset: String, CaseIterable, Codable, Identifiable, Hashable {
    case off = "off"
    // Toggle Visibility presets
    case optionShiftO = "alt+shift+o"
    case controlOptionO = "ctrl+alt+o"
    case commandShiftO = "cmd+shift+o"
    // Toggle Compact Pill presets
    case optionShiftP = "alt+shift+p"
    case controlOptionP = "ctrl+alt+p"
    case commandShiftP = "cmd+shift+p"

    public var id: String { rawValue }

    public var displayLabel: String {
        switch self {
        case .off: return "Off"
        case .optionShiftO: return "⌥⇧O"
        case .controlOptionO: return "⌃⌥O"
        case .commandShiftO: return "⌘⇧O"
        case .optionShiftP: return "⌥⇧P"
        case .controlOptionP: return "⌃⌥P"
        case .commandShiftP: return "⌘⇧P"
        }
    }

    public var keyName: HotkeyKeyName? {
        switch self {
        case .off:
            return nil
        case .optionShiftO, .controlOptionO, .commandShiftO:
            return .o
        case .optionShiftP, .controlOptionP, .commandShiftP:
            return .p
        }
    }

    public var modifiers: HotkeyModifierFlags {
        switch self {
        case .off:
            return []
        case .optionShiftO, .optionShiftP:
            return [.option, .shift]
        case .controlOptionO, .controlOptionP:
            return [.control, .option]
        case .commandShiftO, .commandShiftP:
            return [.command, .shift]
        }
    }

    public static func presets(for action: GlobalHotkeyAction) -> [GlobalHotkeyPreset] {
        switch action {
        case .toggleVisibility:
            return [.optionShiftO, .controlOptionO, .commandShiftO, .off]
        case .toggleCompactLayout:
            return [.optionShiftP, .controlOptionP, .commandShiftP, .off]
        }
    }

    public static func defaultPreset(for action: GlobalHotkeyAction) -> GlobalHotkeyPreset {
        switch action {
        case .toggleVisibility: return .optionShiftO
        case .toggleCompactLayout: return .optionShiftP
        }
    }

    public static func sanitized(_ raw: String?, for action: GlobalHotkeyAction) -> GlobalHotkeyPreset {
        guard let raw, let parsed = GlobalHotkeyPreset(rawValue: raw),
              presets(for: action).contains(parsed) else {
            return defaultPreset(for: action)
        }
        return parsed
    }
}

public enum GlobalHotkeyStatus: String, Equatable {
    case disabled
    case registered
    case conflict
}
