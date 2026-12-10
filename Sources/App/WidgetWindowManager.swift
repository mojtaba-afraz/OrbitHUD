import AppKit
import SwiftUI
#if canImport(AntigravityUsageCore)
import AntigravityUsageCore
#endif

/// Custom NSPanel that intercepts mouse drag events at the window level so the user can drag the widget
/// from anywhere on its surface, while still allowing normal clicks on buttons.
final class WidgetPanel: NSPanel {
    var isDraggingEnabled: Bool = true
    private var dragStartMouseLocation: NSPoint?
    private var dragStartWindowOrigin: NSPoint?
    private var isCurrentlyDragging: Bool = false

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        guard isDraggingEnabled else {
            super.sendEvent(event)
            return
        }

        switch event.type {
        case .leftMouseDown:
            dragStartMouseLocation = NSEvent.mouseLocation
            dragStartWindowOrigin = frame.origin
            isCurrentlyDragging = false
            super.sendEvent(event)

        case .leftMouseDragged:
            guard let startMouse = dragStartMouseLocation,
                  let startOrigin = dragStartWindowOrigin else {
                super.sendEvent(event)
                return
            }
            let currentMouse = NSEvent.mouseLocation
            let dx = currentMouse.x - startMouse.x
            let dy = currentMouse.y - startMouse.y

            if isCurrentlyDragging || hypot(dx, dy) > 3.0 {
                isCurrentlyDragging = true
                setFrameOrigin(NSPoint(x: startOrigin.x + dx, y: startOrigin.y + dy))
            } else {
                super.sendEvent(event)
            }

        case .leftMouseUp:
            let wasDragging = isCurrentlyDragging
            dragStartMouseLocation = nil
            dragStartWindowOrigin = nil
            isCurrentlyDragging = false

            if wasDragging {
                saveFrame(usingName: frameAutosaveName)
            }
            super.sendEvent(event)

        default:
            super.sendEvent(event)
        }
    }
}

final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }
}

@MainActor
final class WidgetWindowManager {
    private var desktopPanel: WidgetPanel?
    private var floatingPanel: WidgetPanel?
    private let viewModel: UsageViewModel

    init(viewModel: UsageViewModel) {
        self.viewModel = viewModel
        viewModel.onWindowConfigChanged = { [weak self] in
            self?.applyConfiguration()
        }
        viewModel.onOpacityChanged = { [weak self] opacity in
            self?.applyOpacity(opacity)
        }
        applyConfiguration()
    }

    private func ensureDesktopPanel() -> WidgetPanel {
        if let desktopPanel {
            return desktopPanel
        }
        let panel = createPanel(
            role: .desktopPinned,
            autosaveName: "AntigravityIOSDesktopWidgetFrame",
            defaultOriginOffset: CGPoint(x: 28, y: 120)
        )
        desktopPanel = panel
        return panel
    }

    private func ensureFloatingPanel() -> WidgetPanel {
        if let floatingPanel {
            return floatingPanel
        }
        let panel = createPanel(
            role: .floatingHUD,
            autosaveName: "AntigravityIOSFloatingWidgetFrame",
            defaultOriginOffset: CGPoint(x: 28, y: 40)
        )
        floatingPanel = panel
        return panel
    }

    private func teardownPanel(_ panel: inout WidgetPanel?) {
        guard let existing = panel else { return }
        existing.orderOut(nil)
        existing.contentView = nil
        existing.close()
        panel = nil
    }

    private func createPanel(
        role: WidgetDisplayMode,
        autosaveName: String,
        defaultOriginOffset: CGPoint
    ) -> WidgetPanel {
        let initialSize = CGSize(width: UsageWidgetLayout.width(for: viewModel), height: 120)
        let screenRect = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let origin = CGPoint(
            x: screenRect.maxX - initialSize.width - defaultOriginOffset.x,
            y: screenRect.maxY - initialSize.height - defaultOriginOffset.y
        )

        let panel = WidgetPanel(
            contentRect: NSRect(origin: origin, size: initialSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.setFrameAutosaveName(autosaveName)

        let maxHeight = Self.maxContentHeight(for: panel)
        let rootView = UsageWidgetView(
            viewModel: viewModel,
            windowRole: role,
            maxHeight: maxHeight,
            onSizeChange: { [weak panel] size in
                // Defer out of the SwiftUI update pass to avoid AppKit layout recursion.
                DispatchQueue.main.async {
                    guard let panel else { return }
                    Self.resizePanel(panel, to: size)
                }
            }
        )
        let hostingView = FirstMouseHostingView(rootView: rootView)
        hostingView.sizingOptions = []
        hostingView.autoresizingMask = [.width, .height]
        panel.contentView = hostingView

        return panel
    }

    /// Never taller than ~75% of the screen the panel lives on; content scrolls beyond that.
    private static func maxContentHeight(for panel: NSWindow) -> CGFloat {
        let screen = panel.screen ?? NSScreen.main
        let visible = screen?.visibleFrame.height ?? 900
        return max(min(visible * 0.75, 760), 280)
    }

    func applyOpacity(_ opacity: Double) {
        desktopPanel?.alphaValue = opacity
        floatingPanel?.alphaValue = opacity
    }

    func applyConfiguration() {
        let allowVisibleHUD = !viewModel.isHudHiddenByHotkey
        let palette = ThemePalette.forTheme(viewModel.resolvedTheme)
        let windowAppearance = NSAppearance(named: palette.nsAppearanceName)

        let modeNeedsDesktop = (viewModel.displayMode == .desktopPinned || viewModel.displayMode == .both)
        let modeNeedsFloating = (viewModel.displayMode == .floatingHUD || viewModel.displayMode == .both)

        // 1. Desktop Pinned Widget Window (lazily created, torn down when mode doesn't use it)
        if modeNeedsDesktop {
            let panel = ensureDesktopPanel()
            let belowNormalLevel = Int(CGWindowLevelForKey(.normalWindow)) - 1
            panel.level = NSWindow.Level(rawValue: belowNormalLevel)
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
            panel.alphaValue = viewModel.windowOpacity
            panel.appearance = windowAppearance
            panel.isDraggingEnabled = !viewModel.isDesktopPositionLocked && !viewModel.isArrangingLayout

            if allowVisibleHUD {
                panel.orderFrontRegardless()
            } else {
                panel.orderOut(nil)
            }
        } else {
            teardownPanel(&desktopPanel)
        }

        // 2. Floating Always-on-Top Widget Window (lazily created, torn down when mode doesn't use it)
        if modeNeedsFloating {
            let panel = ensureFloatingPanel()
            panel.level = .floating
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.alphaValue = viewModel.windowOpacity
            panel.appearance = windowAppearance
            // Window dragging would swallow row drags while arranging items.
            panel.isDraggingEnabled = !viewModel.isArrangingLayout

            if allowVisibleHUD {
                panel.orderFrontRegardless()
            } else {
                panel.orderOut(nil)
            }
        } else {
            teardownPanel(&floatingPanel)
        }
    }

    /// Resizes to the measured SwiftUI size, keeping the top-right corner anchored and the
    /// panel fully on its screen.
    private static func resizePanel(_ panel: NSPanel, to rawSize: CGSize) {
        let newSize = CGSize(width: ceil(rawSize.width), height: ceil(rawSize.height))
        guard newSize.width > 1, newSize.height > 1 else { return }
        var frame = panel.frame
        guard abs(frame.width - newSize.width) > 0.5 || abs(frame.height - newSize.height) > 0.5 else {
            return
        }
        let maxX = frame.maxX
        let maxY = frame.maxY
        frame.size = newSize
        frame.origin.x = maxX - newSize.width
        frame.origin.y = maxY - newSize.height

        if let visible = (panel.screen ?? NSScreen.main)?.visibleFrame {
            frame.origin.x = min(max(frame.origin.x, visible.minX), visible.maxX - frame.width)
            frame.origin.y = min(max(frame.origin.y, visible.minY), visible.maxY - frame.height)
        }
        // Instant resize: SwiftUI already animates the content, an AppKit frame animation on top
        // of that is what made the widget visibly "jump".
        panel.setFrame(frame, display: true, animate: false)
    }
}
