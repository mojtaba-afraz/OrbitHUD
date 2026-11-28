import Foundation
import Carbon.HIToolbox
#if canImport(AntigravityUsageCore)
import AntigravityUsageCore
#endif

/// Native macOS global shortcut manager using Carbon's RegisterEventHotKey.
/// Works system-wide across all apps WITHOUT requiring Accessibility or Input Monitoring permissions.
@MainActor
final class GlobalHotkeyManager {
    private static let hotkeySignature: OSType = 0x4F524254 // 'ORBT'

    private var eventHandlerRef: EventHandlerRef?
    private var hotKeyRefs: [GlobalHotkeyAction: EventHotKeyRef] = [:]
    private let onTrigger: @MainActor (GlobalHotkeyAction) -> Void

    init(onTrigger: @escaping @MainActor (GlobalHotkeyAction) -> Void) {
        self.onTrigger = onTrigger
        installEventHandler()
    }

    deinit {
        for (_, ref) in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
        }
    }

    private func installEventHandler() {
        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let userData = Unmanaged.passUnretained(self).toOpaque()

        let callback: EventHandlerUPP = { _, eventRef, userData in
            guard let eventRef, let userData else { return OSStatus(eventNotHandledErr) }
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                eventRef,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            guard status == noErr, hotKeyID.signature == GlobalHotkeyManager.hotkeySignature else {
                return OSStatus(eventNotHandledErr)
            }

            let manager = Unmanaged<GlobalHotkeyManager>.fromOpaque(userData).takeUnretainedValue()
            let idVal = hotKeyID.id
            Task { @MainActor in
                manager.handleHotKeyID(idVal)
            }
            return noErr
        }

        InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventSpec,
            userData,
            &eventHandlerRef
        )
    }

    private func handleHotKeyID(_ id: UInt32) {
        switch id {
        case 1:
            onTrigger(.toggleVisibility)
        case 2:
            onTrigger(.toggleCompactLayout)
        default:
            break
        }
    }

    private func hotKeyNumericID(for action: GlobalHotkeyAction) -> UInt32 {
        switch action {
        case .toggleVisibility: return 1
        case .toggleCompactLayout: return 2
        }
    }

    private func carbonKeyCode(for key: HotkeyKeyName) -> UInt32 {
        switch key {
        case .o: return UInt32(kVK_ANSI_O)
        case .p: return UInt32(kVK_ANSI_P)
        }
    }

    private func carbonModifiers(for flags: HotkeyModifierFlags) -> UInt32 {
        var mask: UInt32 = 0
        if flags.contains(.command) { mask |= UInt32(cmdKey) }
        if flags.contains(.shift)   { mask |= UInt32(shiftKey) }
        if flags.contains(.option)  { mask |= UInt32(optionKey) }
        if flags.contains(.control) { mask |= UInt32(controlKey) }
        return mask
    }

    func unregisterAll() {
        for (_, ref) in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
    }

    @discardableResult
    func apply(bindings: [GlobalHotkeyAction: GlobalHotkeyPreset]) -> [GlobalHotkeyAction: GlobalHotkeyStatus] {
        unregisterAll()
        var statuses: [GlobalHotkeyAction: GlobalHotkeyStatus] = [:]

        for action in GlobalHotkeyAction.allCases {
            let preset = bindings[action] ?? .off
            guard let keyName = preset.keyName else {
                statuses[action] = .disabled
                continue
            }

            let keyCode = carbonKeyCode(for: keyName)
            let modifiers = carbonModifiers(for: preset.modifiers)
            let hotKeyID = EventHotKeyID(
                signature: Self.hotkeySignature,
                id: hotKeyNumericID(for: action)
            )
            var ref: EventHotKeyRef?
            let err = RegisterEventHotKey(
                keyCode,
                modifiers,
                hotKeyID,
                GetApplicationEventTarget(),
                0,
                &ref
            )
            if err == noErr, let ref {
                hotKeyRefs[action] = ref
                statuses[action] = .registered
            } else {
                statuses[action] = .conflict
            }
        }

        return statuses
    }
}
