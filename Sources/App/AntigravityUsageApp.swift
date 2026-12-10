import SwiftUI
import AppKit
#if canImport(AntigravityUsageCore)
import AntigravityUsageCore
#endif

/// Renders the project's official OrbitHUD SVG logo (`assets/logo.svg`: dual orbital rings + 4-point sparkle core)
/// for the macOS Menu Bar and widget headers.
enum OrbitHUDOfficialLogo {
    /// Menu bar glyph SVG (matches `assets/logo.svg` dual orbital rings + center 4-point sparkle core).
    static let menuBarGlyphSVG = """
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="64 64 384 384" width="16" height="16">
      <circle cx="256" cy="256" r="144" fill="none" stroke="black" stroke-opacity="0.28" stroke-width="32" />
      <circle
        cx="256"
        cy="256"
        r="144"
        fill="none"
        stroke="black"
        stroke-width="32"
        stroke-linecap="round"
        stroke-dasharray="700 905"
        transform="rotate(-90 256 256)"
      />
      <circle
        cx="256"
        cy="256"
        r="96"
        fill="none"
        stroke="black"
        stroke-width="26"
        stroke-linecap="round"
        stroke-dasharray="420 603"
        transform="rotate(-45 256 256)"
      />
      <path
        d="M256 190 C262 232, 280 250, 322 256 C280 262, 262 280, 256 322 C250 280, 232 262, 190 256 C232 250, 250 232, 256 190 Z"
        fill="black"
      />
    </svg>
    """

    static let menuBarImage: NSImage = {
        if let data = menuBarGlyphSVG.data(using: .utf8),
           let svgImg = NSImage(data: data) {
            svgImg.size = NSSize(width: 16, height: 16)
            svgImg.isTemplate = true
            return svgImg
        }
        if let url = Bundle.main.url(forResource: "logo", withExtension: "svg"),
           let svgImg = NSImage(contentsOf: url) {
            svgImg.size = NSSize(width: 16, height: 16)
            return svgImg
        }
        return NSImage(systemSymbolName: "circle.dashed", accessibilityDescription: "OrbitHUD") ?? NSImage()
    }()
}

/// Dedicated observed view for the MenuBarExtra label using OrbitHUD's own SVG logo.
/// Menu bar label. With "Lowest per provider" it shows one item per provider, e.g. `◎ ⋀ 68%  ✳ 12%`;
/// a provider whose limits are all used up shows its reset countdown (`✳ ↻52m`) instead of a useless 0%.
///
/// `MenuBarExtra` only renders plain labels faithfully, so the whole strip is drawn into one template
/// `NSImage` — it adapts to light/dark menu bars and highlight like any system item.
struct MenuBarLiveLabelView: View {
    @ObservedObject var viewModel: UsageViewModel

    var body: some View {
        // No TimelineView here: inside a MenuBarExtra label it drives an endless update loop.
        // The view model republishes on every poll, which keeps the countdown current.
        let items = viewModel.menuBarQuotas
        let now = Date()
        Image(nsImage: Self.renderStrip(items: items, now: now))
            .help(helpText(items: items, now: now))
    }

    private func helpText(items: [ResolvedPrimaryQuota], now: Date) -> String {
        guard !items.isEmpty else { return "OrbitHUD" }
        let lines = items.map { item -> String in
            if item.isExhausted {
                return "\(item.fullLabel): used up" + (Self.countdown(until: item.resetTime, now: now).map { " · back in \($0)" } ?? "")
            }
            return "\(item.fullLabel): \(item.percentage)%"
        }
        return (["OrbitHUD"] + lines).joined(separator: "\n")
    }

    static func countdown(until date: Date?, now: Date) -> String? {
        guard let date else { return nil }
        let seconds = Int(date.timeIntervalSince(now))
        guard seconds > 0 else { return "soon" }
        let days = seconds / 86400, hours = (seconds % 86400) / 3600, minutes = (seconds % 3600) / 60
        if days > 0 { return "\(days)d" }
        if hours > 0 { return minutes > 0 && hours < 10 ? "\(hours)h\(minutes)m" : "\(hours)h" }
        return "\(max(minutes, 1))m"
    }

    /// MenuBarExtra re-evaluates the label whenever its image is set; handing it a fresh
    /// NSImage every time causes an endless update loop. Reuse the image until its content changes.
    @MainActor private static var cachedStrip: (key: String, image: NSImage)?

    @MainActor
    static func renderStrip(items: [ResolvedPrimaryQuota], now: Date) -> NSImage {
        let key = items.map { item in
            item.isExhausted
                ? "\(item.providerId)|x|\(countdown(until: item.resetTime, now: now) ?? "-")"
                : "\(item.providerId)|\(item.percentage)"
        }.joined(separator: ",") + "@\(NSScreen.main?.backingScaleFactor ?? 2)"
        if let cached = cachedStrip, cached.key == key { return cached.image }
        let image = makeStrip(items: items, now: now)
        cachedStrip = (key, image)
        return image
    }

    @MainActor
    private static func makeStrip(items: [ResolvedPrimaryQuota], now: Date) -> NSImage {
        let showProviderGlyphs = Set(items.map(\.providerId)).count > 1
        let strip = HStack(spacing: 7) {
            Image(nsImage: OrbitHUDOfficialLogo.menuBarImage)
                .renderingMode(.template)
            if items.isEmpty {
                Text("--%")
            } else {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(spacing: 3) {
                        if showProviderGlyphs {
                            ProviderLogoView(providerId: item.providerId, size: 11, color: .black)
                        }
                        if item.isExhausted {
                            Text("↻" + (countdown(until: item.resetTime, now: now) ?? "–"))
                        } else {
                            Text("\(item.percentage)%")
                        }
                    }
                }
            }
        }
        .font(.system(size: 12, weight: .semibold).monospacedDigit())
        .foregroundColor(.black)
        .padding(.vertical, 1)
        .environment(\.colorScheme, .light)

        let renderer = ImageRenderer(content: strip)
        renderer.scale = NSScreen.main?.backingScaleFactor ?? 2
        let image = renderer.nsImage ?? OrbitHUDOfficialLogo.menuBarImage
        image.isTemplate = true
        return image
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let viewModel = UsageViewModel()
    let notificationManager = QuotaNotificationManager()
    var windowManager: WidgetWindowManager?
    var settingsWindowManager: SettingsWindowManager?
    var hotkeyManager: GlobalHotkeyManager?
    private var appearanceObserver: NSKeyValueObservation?

    private func syncSystemAppearance() {
        let best = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua])
        viewModel.isSystemDarkAppearance = (best != .aqua)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        syncSystemAppearance()
        appearanceObserver = NSApp.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.syncSystemAppearance()
            }
        }
        if let logoURL = Bundle.main.url(forResource: "logo", withExtension: "png"),
           let appIcon = NSImage(contentsOf: logoURL) {
            NSApp.applicationIconImage = appIcon
        }
        viewModel.onRequestAppTerminate = {
            NSApplication.shared.terminate(nil)
        }
        viewModel.onQuotaAlertsEnabled = { [weak self] in
            self?.notificationManager.requestAuthorizationIfNeeded()
        }
        viewModel.onQuotaAlertsTriggered = { [weak self] events in
            self?.notificationManager.deliver(events)
        }
        if viewModel.quotaAlertsEnabled {
            notificationManager.requestAuthorizationIfNeeded()
        }
        windowManager = WidgetWindowManager(viewModel: viewModel)
        let settingsMgr = SettingsWindowManager(viewModel: viewModel)
        settingsWindowManager = settingsMgr
        viewModel.onOpenSettings = { [weak self] tab in
            self?.settingsWindowManager?.open(tab: tab)
        }
        viewModel.onThemeChanged = { [weak self] in
            self?.settingsWindowManager?.syncAppearance()
        }

        let hkManager = GlobalHotkeyManager { [weak self] action in
            guard let self else { return }
            switch action {
            case .toggleVisibility:
                self.viewModel.toggleHUDVisibilityByHotkey()
            case .toggleCompactLayout:
                self.viewModel.toggleCompactLayoutByHotkey()
            }
        }
        hotkeyManager = hkManager
        viewModel.onHotkeysConfigChanged = { [weak self] in
            guard let self, let manager = self.hotkeyManager else { return }
            self.viewModel.hotkeyStatuses = manager.apply(bindings: self.viewModel.currentHotkeyBindings)
        }
        viewModel.hotkeyStatuses = hkManager.apply(bindings: viewModel.currentHotkeyBindings)
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotkeyManager?.unregisterAll()
    }
}

@main
struct AntigravityUsageApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        MenuBarExtra {
            MenuBarControlView(viewModel: appDelegate.viewModel)
        } label: {
            MenuBarLiveLabelView(viewModel: appDelegate.viewModel)
        }
        .menuBarExtraStyle(.window)
    }
}
