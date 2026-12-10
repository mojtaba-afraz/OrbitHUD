import SwiftUI
import AppKit
#if canImport(AntigravityUsageCore)
import AntigravityUsageCore
#endif

private enum PopoverTab: String, CaseIterable, Identifiable {
    case usage = "Usage"
    case analytics = "Analytics"
    case accounts = "Accounts"

    var id: String { rawValue }

    var iconName: String {
        switch self {
        case .usage: return "gauge.with.dots.needle.33percent"
        case .analytics: return "chart.bar.xaxis"
        case .accounts: return "person.2"
        }
    }
}

/// Menu bar popover: same header, hero and rows as the HUD, with a measured, bounded scroll area.
/// Display mode, width, theme and Quit live in the header's "⋯" menu.
struct MenuBarControlView: View {
    @ObservedObject var viewModel: UsageViewModel
    @State private var activeTab: PopoverTab = .usage
    @State private var contentHeight: CGFloat = 0

    private static let maxScrollHeight: CGFloat = 420

    private var palette: ThemePalette { ThemePalette.forTheme(viewModel.resolvedTheme) }
    private var metrics: DS.Metrics { DS.Metrics.forDensity(viewModel.density) }

    private var tabs: [PopoverTab] {
        viewModel.accountSwitcherEnabled ? PopoverTab.allCases : [.usage, .analytics]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.sectionSpacing) {
            if viewModel.isArrangingLayout {
                HUDArrangeBar(viewModel: viewModel, palette: palette)
            } else {
                HUDHeaderView(viewModel: viewModel, palette: palette, windowRole: nil)
            }

            if !viewModel.isArrangingLayout {
            DSSegmentedControl(
                items: tabs.map { DSSegmentItem(id: $0.rawValue, title: $0.rawValue, systemImage: $0.iconName) },
                selection: activeTab.rawValue,
                palette: palette
            ) { id in
                if let tab = PopoverTab(rawValue: id) { activeTab = tab }
            }
            }

            if viewModel.isUpdateBannerVisible {
                UpdateBannerView(viewModel: viewModel)
            }

            if viewModel.isHudHiddenByHotkey {
                DSBanner(
                    title: "HUD is hidden",
                    message: "Hidden with the global shortcut",
                    tint: palette.accentCyan,
                    palette: palette,
                    leading: {
                        Image(systemName: "eye.slash")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(palette.accentCyan)
                    },
                    actions: {
                        Button("Show") { viewModel.toggleHUDVisibilityByHotkey() }
                            .dsButton(.secondary, palette: palette)
                    }
                )
            }

            if viewModel.suggestedSwitchTarget != nil
                || (activeTab != .accounts && viewModel.pendingRestartAction != nil) {
                SmartSwitchBannerView(viewModel: viewModel, palette: palette)
            }

            if activeTab == .usage && viewModel.enabledProviders.count > 1 && !viewModel.isArrangingLayout {
                ProviderFilterBarView(viewModel: viewModel, maxInlineProviders: 5)
            }

            ScrollView(.vertical, showsIndicators: contentHeight > Self.maxScrollHeight) {
                tabContent
                    .background(
                        GeometryReader { geo in
                            Color.clear
                                .onAppear { contentHeight = geo.size.height }
                                .onChange(of: geo.size.height) { contentHeight = $0 }
                        }
                    )
            }
            .frame(height: min(max(contentHeight, 1), Self.maxScrollHeight))
            .dsScrollFade(contentHeight > Self.maxScrollHeight + 1)

            if !viewModel.isArrangingLayout {
                footer
            }
        }
        .padding(metrics.contentPadding)
        .frame(width: 372)
        .fixedSize(horizontal: false, vertical: true)
        .animation(DS.Motion.standard, value: activeTab)
        .animation(DS.Motion.standard, value: viewModel.isArrangingLayout)
        .onChange(of: viewModel.isArrangingLayout) { arranging in
            if arranging { activeTab = .usage }
        }
        .environment(\.dsMetrics, metrics)
        .environment(\.colorScheme, palette.colorScheme)
        .onAppear {
            if !tabs.contains(activeTab) { activeTab = .usage }
            Task { await viewModel.refreshIfStale(maxAge: 5.0) }
        }
    }

    @ViewBuilder
    private var tabContent: some View {
        switch activeTab {
        case .usage:
            QuotaContentListView(viewModel: viewModel)
        case .analytics:
            AnalyticsDrawerView(viewModel: viewModel, cardNamespace: "menubar")
        case .accounts:
            AccountSwitcherPanelView(viewModel: viewModel, palette: palette)
        }
    }

    private var footer: some View {
        HStack(spacing: DS.Space.s) {
            Button {
                activeTab = .analytics
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "sum")
                    Text("Today \(TokenFormatter.format(viewModel.snapshot.tokenUsage.todayTotalTokens)) tokens")
                        .monospacedDigit()
                }
            }
            .dsButton(.ghost, palette: palette)
            .help("Open analytics")

            Spacer()

            Text(viewModel.displayMode.title)
                .font(DS.Font.caption)
                .foregroundColor(palette.mutedText)

            Button {
                viewModel.openSettings(tab: .general)
            } label: {
                Image(systemName: "gearshape")
            }
            .dsButton(.icon, palette: palette)
            .keyboardShortcut(",", modifiers: .command)
            .help("Settings (⌘,)")
        }
    }
}
