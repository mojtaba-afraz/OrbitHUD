import SwiftUI
import AppKit
#if canImport(AntigravityUsageCore)
import AntigravityUsageCore
#endif

/// Root view of the floating / desktop HUD window.
///
/// Sizing is *measured*, never estimated: the view reports its real laid-out size through
/// `onSizeChange`, and `WidgetWindowManager` resizes the panel to match (top-right anchored).
struct UsageWidgetView: View {
    @ObservedObject var viewModel: UsageViewModel
    let windowRole: WidgetDisplayMode
    var maxHeight: CGFloat = 640
    var onSizeChange: ((CGSize) -> Void)? = nil

    @State private var scrollContentHeight: CGFloat = 0

    private var palette: ThemePalette { ThemePalette.forTheme(viewModel.resolvedTheme) }
    private var metrics: DS.Metrics { DS.Metrics.forDensity(viewModel.density) }

    var body: some View {
        Group {
            if viewModel.isCompactMode {
                CompactPillView(viewModel: viewModel, palette: palette)
                    .padding(.horizontal, DS.Space.s + 2)
                    .frame(height: 52)
                    .fixedSize()
                    .background(DSWindowBackground(palette: palette, cornerRadius: 24))
            } else {
                fullLayout
                    .frame(width: UsageWidgetLayout.width(for: viewModel))
                    .fixedSize(horizontal: false, vertical: true)
                    .background(DSWindowBackground(palette: palette))
            }
        }
        .dsReportSize()
        .onPreferenceChange(DSSizePreferenceKey.self) { size in
            onSizeChange?(size)
        }
        // While the panel catches up with a new measured size, keep content pinned top-right
        // (the panel's anchor) instead of centered, so nothing visibly shifts.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .environment(\.dsMetrics, metrics)
        .environment(\.colorScheme, palette.colorScheme)
    }

    // MARK: Full layout

    private var fullLayout: some View {
        // Chrome above the scroll area: header + optional banners + filter.
        let chromeAllowance: CGFloat = 140
        let scrollMax = max(maxHeight - chromeAllowance, 160)

        return VStack(alignment: .leading, spacing: metrics.sectionSpacing) {
            if viewModel.isArrangingLayout {
                HUDArrangeBar(viewModel: viewModel, palette: palette)
            } else {
                HUDHeaderView(viewModel: viewModel, palette: palette, windowRole: windowRole)
            }

            if viewModel.isUpdateBannerVisible && !viewModel.isArrangingLayout {
                UpdateBannerView(viewModel: viewModel)
            }
            if (viewModel.isSwitchingAccount || viewModel.isRestartingAntigravity || viewModel.suggestedSwitchTarget != nil || viewModel.pendingRestartAction != nil || viewModel.accountSwitcherError != nil) && !viewModel.isArrangingLayout {
                SmartSwitchBannerView(viewModel: viewModel, palette: palette)
            }
            if viewModel.enabledProviders.count > 1 && !viewModel.isArrangingLayout {
                ProviderFilterBarView(viewModel: viewModel, maxInlineProviders: viewModel.widthPreset == .narrow ? 4 : 5)
            }

            ScrollView(.vertical, showsIndicators: scrollContentHeight > scrollMax) {
                VStack(alignment: .leading, spacing: metrics.sectionSpacing) {
                    QuotaContentListView(viewModel: viewModel)
                    if viewModel.isAnalyticsDrawerOpen && !viewModel.isArrangingLayout {
                        AnalyticsDrawerView(viewModel: viewModel, cardNamespace: windowRole.rawValue)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
                .background(
                    GeometryReader { geo in
                        Color.clear
                            .onAppear { scrollContentHeight = geo.size.height }
                            .onChange(of: geo.size.height) { scrollContentHeight = $0 }
                    }
                )
            }
            .frame(height: min(scrollContentHeight, scrollMax))
            .dsScrollFade(scrollContentHeight > scrollMax + 1)
        }
        .padding(metrics.contentPadding)
        .animation(DS.Motion.standard, value: viewModel.isAnalyticsDrawerOpen)
        .animation(DS.Motion.standard, value: viewModel.activeProviderFilter)
        .animation(DS.Motion.standard, value: viewModel.isUpdateBannerVisible)
        .animation(DS.Motion.standard, value: viewModel.isArrangingLayout)
    }
}

// MARK: - Header

struct HUDHeaderView: View {
    @ObservedObject var viewModel: UsageViewModel
    let palette: ThemePalette
    let windowRole: WidgetDisplayMode?
    var showsMenu: Bool = true

    private var lastUpdated: Date { viewModel.snapshot.timestamp }

    private var staleThreshold: TimeInterval {
        max(Double(viewModel.refreshIntervalSeconds) * 3, 120)
    }

    var body: some View {
        HStack(spacing: DS.Space.s) {
            OrbitHUDLogoVectorView(size: 16, palette: palette)
            Text("OrbitHUD")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(palette.primaryText)
                .fixedSize()

            freshnessIndicator

            Spacer(minLength: DS.Space.xs)

            if viewModel.shouldShowAccountHeaderBadge, let acct = viewModel.activeAccountProfile {
                Button {
                    viewModel.openSettings(tab: .accounts)
                } label: {
                    HStack(spacing: 5) {
                        AccountAvatarView(
                            iconName: acct.iconName,
                            iconColor: acct.iconColor,
                            initials: acct.displayInitials,
                            isActive: true,
                            size: 16,
                            palette: palette
                        )
                        Text(acct.label)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .frame(maxWidth: 110)
                }
                .dsButton(.ghost, palette: palette)
                .help("Active Antigravity account: \(acct.email)")
            }

            Button {
                Task { await viewModel.refreshNow(forceExternal: true, userInitiated: true) }
            } label: {
                DSRefreshGlyph(isSpinning: viewModel.isManualRefreshing)
            }
            .dsButton(.icon, palette: palette)
            .disabled(viewModel.isManualRefreshing)
            .help("Refresh now")
            .keyboardShortcut("r", modifiers: .command)

            if showsMenu {
                HUDOverflowMenu(viewModel: viewModel, palette: palette, windowRole: windowRole)
            }
        }
        .frame(height: 24)
    }

    /// "● 14s ago" — green when fresh, amber when stale, grey when nothing is connected.
    private var freshnessIndicator: some View {
        TimelineView(.periodic(from: .now, by: 5)) { context in
            let age = context.date.timeIntervalSince(lastUpdated)
            let hasData = !viewModel.snapshot.quotaGroups.isEmpty
            let color: Color = !hasData ? palette.mutedText : (age > staleThreshold ? palette.semanticWarning : palette.semanticHealthy)
            HStack(spacing: 5) {
                DSStatusDot(color: color, size: 6, pulsing: viewModel.isManualRefreshing)
                Text(viewModel.isManualRefreshing ? "Syncing…" : (hasData ? DSRelativeTime.short(since: lastUpdated, now: context.date) : "Offline"))
                    .font(DS.Font.number(11, weight: .medium))
                    .foregroundColor(age > staleThreshold && hasData ? palette.semanticWarning : palette.mutedText)
                    .lineLimit(1)
                    .fixedSize()
            }
            .help(hasData ? "Last updated \(lastUpdated.formatted(date: .omitted, time: .standard))" : "Waiting for the first usage snapshot")
        }
    }
}

/// The single, always-visible "⋯" menu that replaces the old hover-only button row.
struct HUDOverflowMenu: View {
    @ObservedObject var viewModel: UsageViewModel
    let palette: ThemePalette
    let windowRole: WidgetDisplayMode?

    var body: some View {
        Menu {
            if viewModel.displayMode != .menuBarOnly {
                Button(viewModel.isCompactMode ? "Expand to Full View" : "Collapse to Pill") {
                    viewModel.isCompactMode.toggle()
                }
            }
            Toggle("Usage Analytics", isOn: $viewModel.isAnalyticsDrawerOpen)
            Button("Arrange Items…") {
                withAnimation(DS.Motion.standard) { viewModel.isArrangingLayout = true }
            }

            Divider()

            Picker("Display", selection: $viewModel.displayMode) {
                ForEach(WidgetDisplayMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            if windowRole == .desktopPinned || viewModel.displayMode == .both {
                Toggle("Lock Desktop Position", isOn: $viewModel.isDesktopPositionLocked)
            }
            Picker("Width", selection: $viewModel.widthPreset) {
                ForEach(HUDWidthPreset.allCases) { Text($0.title).tag($0) }
            }
            Picker("Density", selection: $viewModel.density) {
                ForEach(HUDDensity.allCases) { Text($0.title).tag($0) }
            }
            Picker("Theme", selection: $viewModel.selectedTheme) {
                ForEach(HUDTheme.allCases) { Text($0.title).tag($0) }
            }

            Divider()

            Button("Settings…") { viewModel.openSettings(tab: .general) }
            Button("Quit OrbitHUD") { NSApplication.shared.terminate(nil) }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(palette.secondaryText)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("More")
    }
}

/// Replaces the header while arranging items.
struct HUDArrangeBar: View {
    @ObservedObject var viewModel: UsageViewModel
    let palette: ThemePalette

    var body: some View {
        HStack(spacing: DS.Space.s) {
            Image(systemName: "hand.draw")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(palette.accentCyan)
            VStack(alignment: .leading, spacing: 0) {
                Text("Arrange items")
                    .font(DS.Font.bodyStrong)
                    .foregroundColor(palette.primaryText)
                Text("Drag sections and rows")
                    .font(DS.Font.caption)
                    .foregroundColor(palette.mutedText)
            }
            Spacer(minLength: DS.Space.xs)
            Button("Done") {
                withAnimation(DS.Motion.standard) { viewModel.isArrangingLayout = false }
            }
            .dsButton(.primary, palette: palette)
            .keyboardShortcut(.escape, modifiers: [])
        }
        .frame(height: 30)
    }
}

// MARK: - Compact pill

struct CompactPillView: View {
    @ObservedObject var viewModel: UsageViewModel
    let palette: ThemePalette

    var body: some View {
        let items = viewModel.orderedRingItems()
        let multiProvider = viewModel.enabledProviders.count > 1

        HStack(spacing: DS.Space.m) {
            OrbitHUDLogoVectorView(size: 14, palette: palette)

            if items.isEmpty && !viewModel.snapshot.quotaGroups.isEmpty {
                Text("All models hidden")
                    .font(DS.Font.caption)
                    .foregroundColor(palette.secondaryText)
                Button("Show") { viewModel.showAllGroups() }
                    .dsButton(.secondary, palette: palette)
            } else if items.isEmpty, let status = viewModel.visibleStatusCards.first {
                DSStatusDot(color: palette.semanticWarning)
                Text(status.message ?? "\(status.providerId.displayName) unavailable")
                    .font(DS.Font.caption)
                    .foregroundColor(palette.secondaryText)
                    .lineLimit(1)
                    .frame(maxWidth: 200)
            } else if items.isEmpty {
                ProgressView().controlSize(.mini)
                Text("Waiting for quota…")
                    .font(DS.Font.caption)
                    .foregroundColor(palette.mutedText)
            } else {
                ForEach(items.prefix(6)) { item in
                    HStack(spacing: 6) {
                        DSRing(fraction: item.remainingFraction, size: 22, lineWidth: 3, showsLabel: false, palette: palette)
                        VStack(alignment: .leading, spacing: 0) {
                            Text("\(item.remainingPercentage)%")
                                .font(DS.Font.number(12, weight: .semibold))
                                .foregroundColor(palette.primaryText)
                                .dsNumericTransition(Double(item.remainingPercentage))
                            HStack(spacing: 3) {
                                if multiProvider {
                                    Circle()
                                        .fill(UsageWidgetLayout.accentColor(for: item.providerId))
                                        .frame(width: 5, height: 5)
                                }
                                Text(item.title)
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundColor(palette.mutedText)
                                    .lineLimit(1)
                            }
                        }
                        .fixedSize()
                    }
                    .help("\(item.title) · \(item.subtitle)")
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(item.title), \(item.remainingPercentage) percent left")
                }
            }

            Button {
                viewModel.isCompactMode = false
            } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
            }
            .dsButton(.icon, palette: palette)
            .help("Expand to full view")
        }
        .contextMenu {
            Button("Expand to Full View") { viewModel.isCompactMode = false }
            Button("Refresh Now") { Task { await viewModel.refreshNow(forceExternal: true, userInitiated: true) } }
            Divider()
            Button("Settings…") { viewModel.openSettings(tab: .general) }
        }
    }
}
