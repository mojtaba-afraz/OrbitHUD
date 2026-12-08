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
        case .accounts: return "person.2.circle"
        }
    }
}

/// Compact, bounded Menu Bar popover focused on live quota monitoring,
/// burn-rate analytics, and 1-click display mode switching.
/// Full configuration lives in the dedicated `OrbitHUD Settings` window.
struct MenuBarControlView: View {
    @ObservedObject var viewModel: UsageViewModel
    @State private var activeTab: PopoverTab = .usage

    private var palette: ThemePalette {
        ThemePalette.forTheme(viewModel.resolvedTheme)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerBar

            popoverTabSwitcher

            if viewModel.isUpdateBannerVisible {
                UpdateBannerView(viewModel: viewModel)
            }

            if viewModel.isHudHiddenByHotkey {
                hiddenHudBanner
            }

            if viewModel.suggestedSwitchTarget != nil
                || (activeTab != .accounts && viewModel.pendingRestartAction != nil) {
                SmartSwitchBannerView(viewModel: viewModel, palette: palette)
            }

            boundedContentArea

            Divider().overlay(palette.divider)

            quickDisplayModeBar

            footerBar
        }
        .padding(14)
        .frame(width: 372)
        .fixedSize(horizontal: false, vertical: true)
        .environment(\.colorScheme, palette.colorScheme)
        .onAppear {
            Task { await viewModel.refreshIfStale(maxAge: 5.0) }
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 7) {
            OrbitHUDLogoVectorView(size: 16)

            Text("OrbitHUD")
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundColor(palette.primaryText)

            Circle()
                .fill(
                    viewModel.snapshot.isLanguageServerConnected
                        ? palette.semanticHealthy
                        : palette.mutedText
                )
                .frame(width: 6, height: 6)

            if viewModel.accountSwitcherEnabled, let activeAcct = viewModel.activeAccountProfile {
                Button {
                    activeTab = .accounts
                } label: {
                    HStack(spacing: 4) {
                        AccountAvatarView(
                            iconName: activeAcct.iconName,
                            iconColor: activeAcct.iconColor,
                            initials: activeAcct.displayInitials,
                            isActive: true,
                            size: 14,
                            palette: palette
                        )
                        Text(activeAcct.label)
                            .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                            .foregroundColor(palette.secondaryText)
                            .lineLimit(1)
                    }
                    .padding(.leading, 3)
                    .padding(.trailing, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(palette.controlFill))
                }
                .buttonStyle(.plain)
                .frame(maxWidth: 124, alignment: .leading)
                .help("Active Antigravity account: \(activeAcct.email)")
            }

            Spacer()

            Button {
                Task { await viewModel.refreshNow(forceExternal: true, userInitiated: true) }
            } label: {
                HStack(spacing: 4) {
                    if viewModel.isManualRefreshing {
                        ProgressView()
                            .controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    Text(viewModel.isManualRefreshing ? "Syncing" : "Refresh")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                }
            }
            .controlSize(.small)
            .disabled(viewModel.isManualRefreshing)
        }
    }

    // MARK: - Usage | Analytics Switcher

    private var popoverTabSwitcher: some View {
        HStack(spacing: 4) {
            ForEach(PopoverTab.allCases) { tab in
                let isActive = activeTab == tab
                Button {
                    activeTab = tab
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: tab.iconName)
                            .font(.system(size: 10, weight: .semibold))
                        Text(tab.rawValue)
                            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    }
                    .foregroundColor(isActive ? palette.primaryText : palette.secondaryText)
                    .frame(maxWidth: .infinity)
                    .frame(height: 24)
                    .background(
                        Capsule()
                            .fill(isActive ? palette.tabActiveFill : Color.clear)
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2.5)
        .background(
            Capsule()
                .fill(palette.tabContainerFill)
                .overlay(
                    Capsule()
                        .strokeBorder(palette.controlBorder, lineWidth: 0.6)
                )
        )
    }

    // MARK: - Bounded Content Area (Never overflows screen or desyncs MenuBarExtra frame)

    private var estimatedUsageContentHeight: CGFloat {
        let groups = viewModel.visibleQuotaGroups
        let statusCards = viewModel.visibleStatusCards
        var h: CGFloat = viewModel.estimatedAggregateCardHeight(
            includeSpacing: !groups.isEmpty || !statusCards.isEmpty
        )
        for (idx, group) in groups.enumerated() {
            h += group.buckets.count >= 2 ? 82 : 72
            if idx > 0 { h += 9 }
        }
        for idx in 0..<statusCards.count {
            if !groups.isEmpty || idx > 0 { h += 9 }
            h += 44
        }
        return h
    }

    @ViewBuilder
    private var boundedContentArea: some View {
        if activeTab == .usage {
            VStack(alignment: .leading, spacing: 9) {
                if viewModel.enabledProviders.count > 1 {
                    ProviderFilterBarView(viewModel: viewModel)
                }
                if estimatedUsageContentHeight > 330 {
                    ScrollView(.vertical, showsIndicators: true) {
                        QuotaBentoContentListView(viewModel: viewModel, cardNamespace: "menubar")
                    }
                    .frame(height: 330)
                } else {
                    QuotaBentoContentListView(viewModel: viewModel, cardNamespace: "menubar")
                }
            }
        } else if activeTab == .analytics {
            AnalyticsDrawerView(viewModel: viewModel, cardNamespace: "menubar")
        } else {
            AccountSwitcherPanelView(viewModel: viewModel, palette: palette)
        }
    }

    private var hiddenHudBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "eye.slash")
                .font(.system(size: 10.5))
                .foregroundColor(palette.secondaryText)
            Text("HUD hidden via shortcut")
                .font(.system(size: 10.5, weight: .medium, design: .rounded))
                .foregroundColor(palette.secondaryText)
            Spacer()
            Button("Show HUD") {
                viewModel.toggleHUDVisibilityByHotkey()
            }
            .buttonStyle(.link)
            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(palette.controlFill)
        )
    }

    // MARK: - Quick Display Mode Strip

    private var quickDisplayModeBar: some View {
        HStack(spacing: 5) {
            ForEach(WidgetDisplayMode.allCases) { mode in
                let isSelected = viewModel.displayMode == mode
                Button {
                    viewModel.displayMode = mode
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: mode.iconName)
                            .font(.system(size: 9.5, weight: .semibold))
                        Text(shortModeLabel(mode))
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    .foregroundColor(isSelected ? palette.primaryText : palette.secondaryText)
                    .padding(.horizontal, 4)
                    .frame(maxWidth: .infinity)
                    .frame(height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(isSelected ? palette.controlActiveFill : palette.controlFill.opacity(0.55))
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(
                                        isSelected ? palette.semanticHealthy.opacity(0.6) : palette.controlBorder.opacity(0.4),
                                        lineWidth: isSelected ? 0.9 : 0.5
                                    )
                            )
                    )
                }
                .buttonStyle(.plain)
                .help(mode.title)
            }

            if viewModel.displayMode != .menuBarOnly {
                Button {
                    viewModel.isCompactMode.toggle()
                } label: {
                    Image(systemName: viewModel.isCompactMode ? "rectangle.expand.vertical" : "rectangle.compress.vertical")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(viewModel.isCompactMode ? palette.semanticHealthy : palette.secondaryText)
                        .frame(width: 26, height: 24)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(viewModel.isCompactMode ? palette.controlActiveFill : palette.controlFill.opacity(0.55))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .strokeBorder(palette.controlBorder.opacity(0.5), lineWidth: 0.6)
                                )
                        )
                }
                .buttonStyle(.plain)
                .help(viewModel.isCompactMode ? "Switch to Full Bento Widget" : "Switch to Compact 52px Pill")
            }
        }
    }

    private func shortModeLabel(_ mode: WidgetDisplayMode) -> String {
        switch mode {
        case .floatingHUD: return "Float"
        case .desktopPinned: return "Desktop"
        case .both: return "Both"
        case .menuBarOnly: return "Bar"
        }
    }

    // MARK: - Footer

    private var footerBar: some View {
        HStack(spacing: 8) {
            Button {
                activeTab = activeTab == .analytics ? .usage : .analytics
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chart.bar.xaxis")
                        .font(.system(size: 9.5, weight: .semibold))
                    Text("Today: \(TokenFormatter.format(viewModel.snapshot.tokenUsage.todayTotalTokens))")
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                }
                .foregroundColor(palette.secondaryText)
            }
            .buttonStyle(.plain)
            .help("View Burn Rate & 7-Day Token Analytics")

            Spacer()

            Button {
                viewModel.openSettings(tab: .general)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 10))
                    Text("Settings")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                }
            }
            .controlSize(.small)

            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.borderedProminent)
            .tint(Color(red: 1.0, green: 0.32, blue: 0.32).opacity(0.85))
            .controlSize(.small)
        }
    }
}
