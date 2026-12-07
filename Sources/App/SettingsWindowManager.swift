import AppKit
import SwiftUI
#if canImport(AntigravityUsageCore)
import AntigravityUsageCore
#endif

@MainActor
final class SettingsWindowState: ObservableObject {
    @Published var selectedTab: SettingsTab = .general
}

/// Manages the dedicated, non-popover macOS Settings window for OrbitHUD.
/// Lazily creates its NSHostingView when opened and detaches it on close so
/// closed Settings consumes zero CPU or SwiftUI diffing overhead.
@MainActor
final class SettingsWindowManager: NSObject, NSWindowDelegate {
    private weak var viewModel: UsageViewModel?
    private var window: NSWindow?
    private let windowState = SettingsWindowState()

    init(viewModel: UsageViewModel) {
        self.viewModel = viewModel
        super.init()
    }

    func open(tab: SettingsTab = .general) {
        guard let viewModel else { return }
        windowState.selectedTab = tab
        viewModel.refreshLaunchAtLoginStatus()

        let palette = ThemePalette.forTheme(viewModel.resolvedTheme)
        let targetWindow: NSWindow
        let isNewWindow: Bool
        if let existing = window {
            targetWindow = existing
            isNewWindow = false
        } else {
            let created = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 620, height: 520),
                styleMask: [.titled, .closable, .miniaturizable],
                backing: .buffered,
                defer: false
            )
            created.title = "OrbitHUD Settings"
            created.isReleasedWhenClosed = false
            created.delegate = self
            created.titlebarAppearsTransparent = false
            window = created
            targetWindow = created
            isNewWindow = true
        }

        targetWindow.appearance = NSAppearance(named: palette.nsAppearanceName)
        if targetWindow.contentViewController == nil {
            let rootView = SettingsView(viewModel: viewModel, windowState: windowState)
            let controller = NSHostingController(rootView: rootView)
            targetWindow.contentViewController = controller
            targetWindow.setContentSize(NSSize(width: 620, height: 520))
            if isNewWindow {
                targetWindow.center()
            }
        }

        NSApp.activate(ignoringOtherApps: true)
        targetWindow.makeKeyAndOrderFront(nil)
    }

    func syncAppearance() {
        guard let viewModel, let window else { return }
        let palette = ThemePalette.forTheme(viewModel.resolvedTheme)
        window.appearance = NSAppearance(named: palette.nsAppearanceName)
    }

    func windowWillClose(_ notification: Notification) {
        window?.contentViewController = nil
    }
}
