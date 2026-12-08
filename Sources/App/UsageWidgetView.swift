import SwiftUI
import AppKit
#if canImport(AntigravityUsageCore)
import AntigravityUsageCore
#endif

/// Native macOS translucent glass backdrop (true behind-window wallpaper blur).
struct GlassVisualEffectView: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    var cornerRadius: CGFloat = 24

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .active
        view.isEmphasized = true
        view.wantsLayer = true
        view.layer?.cornerRadius = cornerRadius
        view.layer?.cornerCurve = .continuous
        view.layer?.masksToBounds = true
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.layer?.cornerRadius = cornerRadius
    }
}

/// Reusable inner frosted glass card (Bento tile) with top-left specular border and hover highlight.
struct GlassBentoCard<Content: View>: View {
    let palette: ThemePalette
    var cornerRadius: CGFloat = 16
    var padding: CGFloat = 12
    @ViewBuilder let content: () -> Content
    @State private var isHovered: Bool = false

    var body: some View {
        content()
            .padding(padding)
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(isHovered ? palette.cardHoverFill : palette.cardFill)

                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: isHovered ? palette.cardHoverBorder : palette.cardBorder,
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 0.8
                        )
                }
            )
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.15)) {
                    isHovered = hovering
                }
            }
    }
}

/// Precision circular progress ring using tabular numerals and semantic status colors.
struct GlassCircularGauge: View {
    let fraction: Double
    var size: CGFloat = 46
    var lineWidth: CGFloat = 4.5
    var showPercentageText: Bool = true
    var fontSize: CGFloat = 13
    var palette: ThemePalette = .forTheme(.obsidian)

    private var clamped: Double {
        min(max(fraction, 0.0), 1.0)
    }

    private var percentage: Int {
        Int((clamped * 100.0).rounded())
    }

    static func semanticColor(for fraction: Double, palette: ThemePalette = .forTheme(.obsidian)) -> Color {
        palette.semanticColor(for: fraction)
    }

    var body: some View {
        let color = palette.semanticColor(for: clamped)
        ZStack {
            Circle()
                .stroke(palette.trackFill, lineWidth: lineWidth)

            Circle()
                .trim(from: 0, to: CGFloat(max(clamped, 0.02)))
                .stroke(
                    color,
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))

            if showPercentageText {
                HStack(alignment: .firstTextBaseline, spacing: 0.5) {
                    Text("\(percentage)")
                        .font(.system(size: fontSize, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(palette.primaryText)
                    Text("%")
                        .font(.system(size: fontSize * 0.65, weight: .semibold, design: .rounded))
                        .foregroundColor(palette.mutedText)
                }
            }
        }
        .frame(width: size, height: size)
    }
}

/// Linear glass progress bar with subtle track and crisp fill.
struct GlassProgressBar: View {
    let fraction: Double
    var height: CGFloat = 4.5
    var palette: ThemePalette = .forTheme(.obsidian)

    private var clamped: Double {
        min(max(fraction, 0.0), 1.0)
    }

    var body: some View {
        let color = palette.semanticColor(for: clamped)
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(palette.trackFill)
                    .frame(height: height)

                Capsule()
                    .fill(color)
                    .frame(width: max(geo.size.width * CGFloat(clamped), height), height: height)
            }
        }
        .frame(height: height)
    }
}

/// Shared dynamic layout dimensions and provider colors for UsageWidgetView and WidgetWindowManager.
enum UsageWidgetLayout {
    static func accentColor(for providerId: String) -> Color {
        switch providerId {
        case QuotaProviderID.claudeCode.rawValue:
            return Color(red: 0.91, green: 0.57, blue: 0.42)
        case QuotaProviderID.codex.rawValue:
            return Color(red: 0.22, green: 0.74, blue: 0.97)
        case QuotaProviderID.cursor.rawValue:
            return Color(red: 0.65, green: 0.55, blue: 0.98)
        case QuotaProviderID.githubCopilot.rawValue:
            return Color(red: 0.51, green: 0.65, blue: 1.0)
        case QuotaProviderID.openRouter.rawValue:
            return Color(red: 0.96, green: 0.45, blue: 0.71)
        case QuotaProviderID.gemini.rawValue:
            return Color(red: 0.31, green: 0.67, blue: 1.0)
        default:
            return Color(red: 0.24, green: 0.86, blue: 0.58)
        }
    }

    static func shortBadge(for providerId: String) -> String {
        QuotaProviderID(rawValue: providerId)?.shortBadge ?? String(providerId.prefix(3)).uppercased()
    }

    @MainActor
    static func targetSize(for viewModel: UsageViewModel) -> CGSize {
        if viewModel.isCompactMode {
            let visibleItems = viewModel.snapshot
                .iosRingItems(relativeTo: viewModel.snapshot.timestamp)
                .filter { viewModel.isRingItemVisible($0) }
            let width: CGFloat
            switch visibleItems.count {
            case 0: width = 264
            case 1...2: width = 252
            case 3: width = 308
            case 4...5: width = 356
            default: width = 416
            }
            return CGSize(width: width, height: 52)
        }

        let tabsExtra: CGFloat = viewModel.enabledProviders.count > 1 ? 32 : 0
        let updateBannerExtra: CGFloat = viewModel.isUpdateBannerVisible ? 46 : 0
        let smartSwitchExtra: CGFloat = (viewModel.suggestedSwitchTarget != nil || viewModel.pendingRestartAction != nil) ? 44 : 0
        let analyticsExtra: CGFloat = viewModel.isAnalyticsDrawerOpen
            ? (viewModel.snapshot.tokenUsage.modelBreakdowns.isEmpty ? 186 : 254)
            : 0
        let visibleGroups = viewModel.visibleQuotaGroups
        let statusCards = viewModel.visibleStatusCards
        let aggregateExtra = viewModel.estimatedAggregateCardHeight(
            includeSpacing: !visibleGroups.isEmpty || !statusCards.isEmpty
        )

        if visibleGroups.isEmpty && statusCards.isEmpty {
            return CGSize(width: 356, height: min(112 + tabsExtra + updateBannerExtra + smartSwitchExtra + analyticsExtra + aggregateExtra, 640))
        }

        // Outer vertical padding (26) + header (22) + spacing (9)
        var height: CGFloat = 57 + tabsExtra + updateBannerExtra + smartSwitchExtra + analyticsExtra + aggregateExtra
        for (idx, group) in visibleGroups.enumerated() {
            height += group.buckets.count >= 2 ? 78 : 70
            if idx > 0 { height += 9 }
        }
        for idx in 0..<statusCards.count {
            if !visibleGroups.isEmpty || idx > 0 { height += 9 }
            height += 40
        }
        return CGSize(width: 356, height: min(max(height, 112), 640))
    }
}

/// Crisp vector logo for each supported AI coding provider (Antigravity, Claude Code, Codex CLI).
struct ProviderLogoView: View {
    let providerId: String
    var size: CGFloat = 11
    var color: Color? = nil

    private var resolvedColor: Color {
        color ?? UsageWidgetLayout.accentColor(for: providerId)
    }

    var body: some View {
        Group {
            switch providerId {
            case QuotaProviderID.claudeCode.rawValue:
                claudeStarburst
            case QuotaProviderID.codex.rawValue:
                codexHexKnot
            case QuotaProviderID.cursor.rawValue:
                cursorCubeGlyph
            case QuotaProviderID.githubCopilot.rawValue:
                copilotVisorGlyph
            case QuotaProviderID.openRouter.rawValue:
                openRouterNodesGlyph
            case QuotaProviderID.gemini.rawValue:
                OrbitHUDSparkleCoreShape().fill(resolvedColor)
            default:
                antigravityArch
            }
        }
        .frame(width: size, height: size)
    }

    private var cursorCubeGlyph: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            Path { p in
                p.move(to: CGPoint(x: w * 0.50, y: h * 0.08))
                p.addLine(to: CGPoint(x: w * 0.90, y: h * 0.30))
                p.addLine(to: CGPoint(x: w * 0.90, y: h * 0.72))
                p.addLine(to: CGPoint(x: w * 0.50, y: h * 0.94))
                p.addLine(to: CGPoint(x: w * 0.10, y: h * 0.72))
                p.addLine(to: CGPoint(x: w * 0.10, y: h * 0.30))
                p.closeSubpath()
                p.move(to: CGPoint(x: w * 0.50, y: h * 0.08))
                p.addLine(to: CGPoint(x: w * 0.50, y: h * 0.52))
                p.addLine(to: CGPoint(x: w * 0.90, y: h * 0.72))
                p.move(to: CGPoint(x: w * 0.50, y: h * 0.52))
                p.addLine(to: CGPoint(x: w * 0.10, y: h * 0.72))
            }
            .stroke(resolvedColor, style: StrokeStyle(lineWidth: max(size * 0.12, 1.1), lineCap: .round, lineJoin: .round))
        }
    }

    private var copilotVisorGlyph: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack {
                RoundedRectangle(cornerRadius: h * 0.30, style: .continuous)
                    .stroke(resolvedColor, lineWidth: max(size * 0.13, 1.15))
                    .frame(width: w * 0.88, height: h * 0.58)
                HStack(spacing: w * 0.20) {
                    Circle().fill(resolvedColor).frame(width: w * 0.17, height: w * 0.17)
                    Circle().fill(resolvedColor).frame(width: w * 0.17, height: w * 0.17)
                }
            }
            .frame(width: w, height: h)
        }
    }

    private var openRouterNodesGlyph: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack {
                Path { p in
                    p.move(to: CGPoint(x: w * 0.18, y: h * 0.50))
                    p.addLine(to: CGPoint(x: w * 0.50, y: h * 0.50))
                    p.addLine(to: CGPoint(x: w * 0.82, y: h * 0.22))
                    p.move(to: CGPoint(x: w * 0.50, y: h * 0.50))
                    p.addLine(to: CGPoint(x: w * 0.82, y: h * 0.78))
                }
                .stroke(resolvedColor, style: StrokeStyle(lineWidth: max(size * 0.12, 1.1), lineCap: .round, lineJoin: .round))
                Circle().fill(resolvedColor).frame(width: w * 0.22, height: w * 0.22).position(x: w * 0.18, y: h * 0.50)
                Circle().fill(resolvedColor).frame(width: w * 0.22, height: w * 0.22).position(x: w * 0.82, y: h * 0.22)
                Circle().fill(resolvedColor).frame(width: w * 0.22, height: w * 0.22).position(x: w * 0.82, y: h * 0.78)
            }
        }
    }

    private var antigravityArch: some View {
        // Exact scaled path from assets/antigravity-logo.svg (viewBox 0 0 113 113)
        GeometryReader { geo in
            let s = min(geo.size.width, geo.size.height) / 113.0
            Path { p in
                p.move(to: CGPoint(x: 89.6992 * s, y: 93.695 * s))
                p.addCurve(
                    to: CGPoint(x: 94.9492 * s, y: 88.445 * s),
                    control1: CGPoint(x: 94.3659 * s, y: 97.195 * s),
                    control2: CGPoint(x: 101.366 * s, y: 94.8617 * s)
                )
                p.addCurve(
                    to: CGPoint(x: 55.8659 * s, y: 18.445 * s),
                    control1: CGPoint(x: 75.6992 * s, y: 69.7783 * s),
                    control2: CGPoint(x: 79.7825 * s, y: 18.445 * s)
                )
                p.addCurve(
                    to: CGPoint(x: 16.7825 * s, y: 88.445 * s),
                    control1: CGPoint(x: 31.9492 * s, y: 18.445 * s),
                    control2: CGPoint(x: 36.0325 * s, y: 69.7783 * s)
                )
                p.addCurve(
                    to: CGPoint(x: 22.0325 * s, y: 93.695 * s),
                    control1: CGPoint(x: 9.78251 * s, y: 95.445 * s),
                    control2: CGPoint(x: 17.3658 * s, y: 97.195 * s)
                )
                p.addCurve(
                    to: CGPoint(x: 55.8659 * s, y: 59.8617 * s),
                    control1: CGPoint(x: 40.1159 * s, y: 81.445 * s),
                    control2: CGPoint(x: 38.9492 * s, y: 59.8617 * s)
                )
                p.addCurve(
                    to: CGPoint(x: 89.6992 * s, y: 93.695 * s),
                    control1: CGPoint(x: 72.7825 * s, y: 59.8617 * s),
                    control2: CGPoint(x: 71.6159 * s, y: 81.445 * s)
                )
                p.closeSubpath()
            }
            .fill(resolvedColor)
        }
    }

    private var claudeStarburst: some View {
        ZStack {
            ForEach(0..<12, id: \.self) { i in
                Capsule()
                    .fill(resolvedColor)
                    .frame(width: max(size * 0.11, 1.1), height: size * 0.42)
                    .offset(y: -size * 0.25)
                    .rotationEffect(.degrees(Double(i) * 30.0))
            }
        }
    }

    private var codexHexKnot: some View {
        ZStack {
            ForEach(0..<6, id: \.self) { i in
                Path { p in
                    let s = size / 24.0
                    p.move(to: CGPoint(x: 12 * s, y: 4.2 * s))
                    p.addCurve(
                        to: CGPoint(x: 16.4 * s, y: 8.4 * s),
                        control1: CGPoint(x: 14.6 * s, y: 4.2 * s),
                        control2: CGPoint(x: 16.4 * s, y: 6.0 * s)
                    )
                    p.addLine(to: CGPoint(x: 16.4 * s, y: 12.0 * s))
                    p.addLine(to: CGPoint(x: 12.0 * s, y: 14.5 * s))
                }
                .stroke(
                    resolvedColor,
                    style: StrokeStyle(lineWidth: max(size * 0.11, 1.1), lineCap: .round, lineJoin: .round)
                )
                .rotationEffect(.degrees(Double(i) * 60.0))
            }
        }
    }
}

/// Segmented glass filter bar shown when 2+ providers are enabled.
struct ProviderFilterBarView: View {
    @ObservedObject var viewModel: UsageViewModel

    private var palette: ThemePalette {
        ThemePalette.forTheme(viewModel.resolvedTheme)
    }

    private var needsHorizontalScroll: Bool {
        viewModel.orderedEnabledProviders.count >= 4
    }

    var body: some View {
        Group {
            if needsHorizontalScroll {
                ScrollView(.horizontal, showsIndicators: false) {
                    tabRow(scrollable: true)
                }
            } else {
                tabRow(scrollable: false)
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

    private func tabRow(scrollable: Bool) -> some View {
        HStack(spacing: 4) {
            filterTab(id: "all", title: "All", providerId: nil, iconColor: nil, scrollable: scrollable)
            ForEach(viewModel.orderedEnabledProviders) { provider in
                let st = viewModel.providerStatuses[provider]?.state
                let iconColor: Color = {
                    if st == .authRequired || st == .rateLimited {
                        return palette.semanticWarning
                    } else if st == .disconnected {
                        return palette.mutedText
                    }
                    return UsageWidgetLayout.accentColor(for: provider.rawValue)
                }()
                filterTab(id: provider.rawValue, title: provider.shortTabName, providerId: provider.rawValue, iconColor: iconColor, scrollable: scrollable)
            }
        }
    }

    private func filterTab(id: String, title: String, providerId: String?, iconColor: Color?, scrollable: Bool) -> some View {
        let isActive = viewModel.activeProviderFilter == id
        return Button {
            viewModel.setProviderFilter(id)
        } label: {
            HStack(spacing: 4) {
                if let providerId {
                    ProviderLogoView(providerId: providerId, size: 10.5, color: iconColor)
                }
                Text(title)
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundColor(isActive ? palette.primaryText : palette.secondaryText)
                    .lineLimit(1)
            }
            .padding(.horizontal, scrollable ? 9 : 4)
            .frame(maxWidth: scrollable ? nil : .infinity)
            .frame(height: 20)
            .background(
                Capsule()
                    .fill(isActive ? palette.tabActiveFill : Color.clear)
            )
        }
        .buttonStyle(.plain)
    }
}

/// Shared Glassmorphic Bento Cards View used inside BOTH the Desktop/Floating Widget AND the Menu Bar Popover.
struct QuotaBentoContentListView: View {
    @ObservedObject var viewModel: UsageViewModel
    let cardNamespace: String

    private var palette: ThemePalette {
        ThemePalette.forTheme(viewModel.resolvedTheme)
    }

    private var showProviderBadge: Bool {
        viewModel.enabledProviders.count > 1 && viewModel.activeProviderFilter == "all"
    }

    var body: some View {
        let now = viewModel.snapshot.timestamp
        let allGroups = viewModel.snapshot.quotaGroups
        let visibleGroups = viewModel.visibleQuotaGroups
        let statusCards = viewModel.visibleStatusCards
        let aggregate = viewModel.aggregatedAccountsUsage(relativeTo: now)

        VStack(alignment: .leading, spacing: 9) {
            if let aggregate {
                AggregatedAccountsBentoCardView(
                    aggregate: aggregate,
                    now: now,
                    viewModel: viewModel,
                    palette: palette
                )
                .padding(.bottom, 2)
            }

            if allGroups.isEmpty && statusCards.isEmpty {
                emptyStateBento
            } else if visibleGroups.isEmpty && statusCards.isEmpty && !allGroups.isEmpty {
                if viewModel.activeProviderFilter != "all",
                   let pid = QuotaProviderID(rawValue: viewModel.activeProviderFilter),
                   !allGroups.contains(where: { $0.providerId == pid.rawValue }) {
                    providerUnconfiguredBento(pid)
                } else {
                    allHiddenStateBento
                }
            } else {
                ForEach(visibleGroups) { group in
                    if group.buckets.count >= 2 {
                        dualWindowBentoCard(
                            cardId: "\(cardNamespace)-\(group.id)",
                            group: group,
                            now: now
                        )
                    } else {
                        singleWindowBentoCard(
                            cardId: "\(cardNamespace)-\(group.id)",
                            group: group,
                            now: now
                        )
                    }
                }

                ForEach(statusCards, id: \.providerId) { status in
                    providerStatusBentoCard(status: status)
                }
            }
        }
    }

    @ViewBuilder
    private func providerMicroBadge(_ providerId: String) -> some View {
        if showProviderBadge {
            let accent = UsageWidgetLayout.accentColor(for: providerId)
            ProviderLogoView(providerId: providerId, size: 11, color: accent)
                .frame(width: 19, height: 19)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(accent.opacity(0.14))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(accent.opacity(0.34), lineWidth: 0.6)
                        )
                )
        }
    }

    private func providerStatusBentoCard(status: ProviderStatusInfo) -> some View {
        let accent = UsageWidgetLayout.accentColor(for: status.providerId.rawValue)
        let dotColor: Color = (status.state == .authRequired || status.state == .rateLimited)
            ? palette.semanticWarning
            : palette.mutedText

        return GlassBentoCard(palette: palette, cornerRadius: 14, padding: 9) {
            HStack(spacing: 7) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 5.5, height: 5.5)

                ProviderLogoView(providerId: status.providerId.rawValue, size: 11, color: accent)
                    .frame(width: 19, height: 19)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(accent.opacity(0.14))
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(accent.opacity(0.34), lineWidth: 0.6)
                            )
                    )

                Text(status.message ?? "\(status.providerId.displayName) unavailable")
                    .font(.system(size: 10.5, weight: .medium, design: .rounded))
                    .foregroundColor(palette.secondaryText)
                    .lineLimit(1)

                Spacer()

                if status.state == .authRequired {
                    Button("Configure") {
                        viewModel.openSettings(tab: .providers)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                }
            }
        }
    }

    /// Bento card for groups with multiple windows (e.g. 5h + Weekly).
    private func dualWindowBentoCard(cardId: String, group: QuotaGroup, now: Date) -> some View {
        let primaryBucket = group.buckets.first(where: { $0.window.lowercased() == "5h" })
            ?? group.buckets.first(where: { $0.window.lowercased() == "daily" })
            ?? group.buckets.first
        let secondaryBucket = group.buckets.first(where: { $0.id != primaryBucket?.id && $0.window.lowercased() == "weekly" })
            ?? group.buckets.first(where: { $0.id != primaryBucket?.id })

        let primaryPrefix: String = {
            let w = (primaryBucket?.window ?? "").lowercased()
            if w == "5h" || w == "5hr" || w == "five_hour" { return "5h" }
            if w == "weekly" { return "Wk" }
            if w == "daily" { return "1d" }
            if w == "monthly" { return "Mo" }
            return primaryBucket?.window ?? ""
        }()

        return GlassBentoCard(palette: palette, cornerRadius: 15, padding: 11) {
            HStack(spacing: 12) {
                if let primary = primaryBucket {
                    GlassCircularGauge(
                        fraction: primary.remainingFraction,
                        size: 46,
                        lineWidth: 4.5,
                        fontSize: 13,
                        palette: palette
                    )
                }

                VStack(alignment: .leading, spacing: 5) {
                    // Header + primary limit row
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        providerMicroBadge(group.providerId)

                        Text(group.displayName)
                            .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                            .foregroundColor(palette.primaryText)
                            .lineLimit(1)

                        Spacer()

                        if let primary = primaryBucket {
                            let prefix = primaryPrefix.isEmpty ? "" : "\(primaryPrefix): "
                            Text(
                                primary.remainingPercentage < 100
                                    ? "\(prefix)\(primary.remainingPercentage)% · \(primary.formattedResetDuration(relativeTo: now) ?? "soon")"
                                    : "\(prefix)100% left"
                            )
                            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundColor(palette.semanticColor(for: primary.remainingFraction))
                        }
                    }

                    // Secondary limit row + progress bar
                    if let secondary = secondaryBucket {
                        VStack(alignment: .leading, spacing: 3.5) {
                            HStack {
                                Text(secondary.windowLabel)
                                    .font(.system(size: 10.5, weight: .medium, design: .rounded))
                                    .foregroundColor(palette.mutedText)

                                Spacer()

                                Text(
                                    secondary.remainingPercentage < 100
                                        ? "\(secondary.remainingPercentage)% left · \(secondary.formattedResetDuration(relativeTo: now) ?? "")"
                                        : "100% left"
                                )
                                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .foregroundColor(palette.secondaryText)
                            }

                            GlassProgressBar(fraction: secondary.remainingFraction, height: 4, palette: palette)
                        }
                    }
                }
            }
        }
    }

    private func providerUnconfiguredBento(_ provider: QuotaProviderID) -> some View {
        let accent = UsageWidgetLayout.accentColor(for: provider.rawValue)
        return GlassBentoCard(palette: palette, cornerRadius: 15, padding: 12) {
            HStack(spacing: 9) {
                ProviderLogoView(providerId: provider.rawValue, size: 12, color: accent)
                    .frame(width: 22, height: 22)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(accent.opacity(0.14))
                    )
                Text("\(provider.displayName) — Not connected yet")
                    .font(.system(size: 11.5, weight: .medium, design: .rounded))
                    .foregroundColor(palette.secondaryText)
                    .lineLimit(1)
                Spacer()
                Button("Configure") {
                    viewModel.openSettings(tab: .providers)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    private var allHiddenStateBento: some View {
        GlassBentoCard(palette: palette, cornerRadius: 15, padding: 12) {
            HStack(spacing: 10) {
                Text("All models are hidden")
                    .font(.system(size: 11.5, weight: .medium, design: .rounded))
                    .foregroundColor(palette.secondaryText)
                Spacer()
                Button("Show All") {
                    viewModel.showAllGroups()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    /// Compact Bento card for single-bucket groups (Gemini 4 Argon Weekly limit).
    private func singleWindowBentoCard(cardId: String, group: QuotaGroup, now: Date) -> some View {
        let bucket = group.buckets.first
        let fraction = bucket?.remainingFraction ?? 1.0
        let pct = bucket?.remainingPercentage ?? 100
        let resetText: String = {
            guard let b = bucket else { return "Weekly limit" }
            if b.remainingPercentage < 100, let dur = b.formattedResetDuration(relativeTo: now) {
                return "\(b.windowLabel) · Resets in \(dur)"
            }
            return "\(b.windowLabel) · Full"
        }()

        return GlassBentoCard(palette: palette, cornerRadius: 15, padding: 11) {
            HStack(spacing: 12) {
                GlassCircularGauge(
                    fraction: fraction,
                    size: 42,
                    lineWidth: 4.2,
                    fontSize: 12,
                    palette: palette
                )

                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        providerMicroBadge(group.providerId)

                        Text(group.displayName)
                            .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                            .foregroundColor(palette.primaryText)
                            .lineLimit(1)

                        Spacer()

                        Text("\(pct)% left")
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundColor(palette.semanticColor(for: fraction))
                    }

                    GlassProgressBar(fraction: fraction, height: 4, palette: palette)

                    Text(resetText)
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(palette.mutedText)
                }
            }
        }
    }

    private var emptyStateBento: some View {
        GlassBentoCard(palette: palette, cornerRadius: 15, padding: 14) {
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Connecting to Antigravity...")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundColor(palette.primaryText)
                    Text("Keep Antigravity open to stream live usage.")
                        .font(.system(size: 10.5, weight: .regular, design: .rounded))
                        .foregroundColor(palette.mutedText)
                }
                Spacer()
            }
        }
    }
}

struct UsageWidgetView: View {
    @ObservedObject var viewModel: UsageViewModel
    let windowRole: WidgetDisplayMode
    @State private var isWidgetHovered: Bool = false

    private var palette: ThemePalette {
        ThemePalette.forTheme(viewModel.resolvedTheme)
    }

    private var isFloatingWindow: Bool {
        windowRole == .floatingHUD
    }

    var body: some View {
        let targetSize = UsageWidgetLayout.targetSize(for: viewModel)
        ZStack {
            GlassVisualEffectView(
                material: palette.visualEffectMaterial,
                cornerRadius: viewModel.isCompactMode ? 22 : 24
            )

            RoundedRectangle(cornerRadius: viewModel.isCompactMode ? 22 : 24, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: palette.windowGradient,
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            RoundedRectangle(cornerRadius: viewModel.isCompactMode ? 22 : 24, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: palette.windowBorder,
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )

            if viewModel.isCompactMode {
                compactGlassPillView
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
            } else {
                VStack(alignment: .leading, spacing: 9) {
                    headerBar
                    if viewModel.isUpdateBannerVisible {
                        UpdateBannerView(viewModel: viewModel)
                    }
                    if viewModel.suggestedSwitchTarget != nil || viewModel.pendingRestartAction != nil {
                        SmartSwitchBannerView(viewModel: viewModel, palette: palette)
                    }
                    if viewModel.enabledProviders.count > 1 {
                        ProviderFilterBarView(viewModel: viewModel)
                    }
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 9) {
                            QuotaBentoContentListView(viewModel: viewModel, cardNamespace: windowRole.rawValue)
                            if viewModel.isAnalyticsDrawerOpen {
                                AnalyticsDrawerView(viewModel: viewModel, cardNamespace: windowRole.rawValue)
                            }
                        }
                    }
                }
                .padding(13)
            }
        }
        .frame(width: targetSize.width, height: targetSize.height)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.16)) {
                isWidgetHovered = hovering
            }
        }
        .environment(\.colorScheme, palette.colorScheme)
    }

    // MARK: - Header Bar
    private var headerBar: some View {
        HStack(spacing: 6) {
            HStack(spacing: 6) {
                OrbitHUDLogoVectorView(size: 15)

                Text("OrbitHUD")
                    .font(.system(size: 12.5, weight: .bold, design: .rounded))
                    .foregroundColor(palette.primaryText)

                Circle()
                    .fill(
                        viewModel.snapshot.isLanguageServerConnected
                            ? palette.semanticHealthy
                            : palette.mutedText
                    )
                    .frame(width: 5.5, height: 5.5)

                Text(isFloatingWindow ? "Float" : "Desktop")
                    .font(.system(size: 9.5, weight: .medium, design: .rounded))
                    .foregroundColor(palette.mutedText)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(
                        Capsule()
                            .fill(palette.controlFill)
                    )

                if viewModel.shouldShowAccountHeaderBadge, let acct = viewModel.activeAccountProfile {
                    Button {
                        viewModel.openSettings(tab: .accounts)
                    } label: {
                        HStack(spacing: 4) {
                            AccountAvatarView(
                                iconName: acct.iconName,
                                iconColor: acct.iconColor,
                                initials: acct.displayInitials,
                                isActive: true,
                                size: 13,
                                palette: palette
                            )
                            Text(acct.label)
                                .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                                .foregroundColor(palette.secondaryText)
                                .lineLimit(1)
                        }
                        .padding(.leading, 3)
                        .padding(.trailing, 6)
                        .padding(.vertical, 1.5)
                        .background(
                            Capsule()
                                .fill(palette.controlFill)
                        )
                    }
                    .buttonStyle(.plain)
                    .frame(maxWidth: 108, alignment: .leading)
                    .help("Active Antigravity account: \(acct.email) · Click to manage accounts")
                }
            }

            Spacer()

            HStack(spacing: 5) {
                if !isFloatingWindow {
                    glassIconButton(
                        systemName: viewModel.isDesktopPositionLocked ? "lock.fill" : "lock.open",
                        isActive: viewModel.isDesktopPositionLocked,
                        help: viewModel.isDesktopPositionLocked ? "Unlock Position" : "Lock Desktop Position"
                    ) {
                        viewModel.isDesktopPositionLocked.toggle()
                    }
                }

                glassPillButton(
                    title: isFloatingWindow ? "Pin Desktop" : "Float Top",
                    systemName: isFloatingWindow ? "macwindow" : "pip.fill"
                ) {
                    viewModel.setSingleMode(isFloatingWindow ? .desktopPinned : .floatingHUD)
                }

                glassIconButton(
                    systemName: "chart.bar.xaxis",
                    isActive: viewModel.isAnalyticsDrawerOpen,
                    help: viewModel.isAnalyticsDrawerOpen ? "Hide Burn Rate & 7-Day Analytics" : "Show Burn Rate & 7-Day Analytics"
                ) {
                    withAnimation(.easeOut(duration: 0.16)) {
                        viewModel.isAnalyticsDrawerOpen.toggle()
                    }
                }

                glassIconButton(
                    systemName: "rectangle.compress.vertical",
                    help: "Minimize to Compact Glass Pill"
                ) {
                    viewModel.isCompactMode = true
                }

                glassIconButton(
                    systemName: "arrow.clockwise",
                    help: "Refresh Now"
                ) {
                    Task { await viewModel.refreshNow(forceExternal: true, userInitiated: true) }
                }

                glassIconButton(
                    systemName: "gearshape",
                    help: "OrbitHUD Settings"
                ) {
                    viewModel.openSettings(tab: .general)
                }
            }
            .opacity(isWidgetHovered ? 1.0 : 0.0)
            .allowsHitTesting(isWidgetHovered)
        }
        .frame(height: 22)
    }

    // MARK: - Compact Floating Glass Pill Layout (Dynamic visible metrics)
    private var compactGlassPillView: some View {
        let items = viewModel.snapshot
            .iosRingItems(relativeTo: viewModel.snapshot.timestamp)
            .filter { viewModel.isRingItemVisible($0) }
        let multiProvider = viewModel.enabledProviders.count > 1

        return HStack(spacing: 6) {
            if items.isEmpty && !viewModel.snapshot.quotaGroups.isEmpty {
                Text("Models hidden")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundColor(palette.secondaryText)
                Spacer()
                glassPillButton(title: "Show All", systemName: "eye") {
                    viewModel.showAllGroups()
                }
            } else if items.isEmpty, let status = viewModel.visibleStatusCards.first {
                Circle()
                    .fill(status.state == .authRequired || status.state == .rateLimited
                          ? palette.semanticWarning
                          : palette.mutedText)
                    .frame(width: 5.5, height: 5.5)
                Text(status.message ?? "\(status.providerId.displayName) unavailable")
                    .font(.system(size: 10.5, weight: .medium, design: .rounded))
                    .foregroundColor(palette.secondaryText)
                    .lineLimit(1)
                Spacer()
            } else if items.isEmpty {
                Text("Waiting for live quota...")
                    .font(.system(size: 10.5, weight: .medium, design: .rounded))
                    .foregroundColor(palette.mutedText)
                    .lineLimit(1)
                Spacer()
            } else {
                ForEach(items.prefix(6)) { item in
                    HStack(spacing: 4.5) {
                        GlassCircularGauge(
                            fraction: item.remainingFraction,
                            size: 24,
                            lineWidth: 2.8,
                            showPercentageText: false,
                            palette: palette
                        )

                        VStack(alignment: .leading, spacing: 0.5) {
                            Text("\(item.remainingPercentage)%")
                                .font(.system(size: 10.5, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .foregroundColor(palette.primaryText)

                            HStack(spacing: 3) {
                                if multiProvider {
                                    Circle()
                                        .fill(UsageWidgetLayout.accentColor(for: item.providerId))
                                        .frame(width: 4, height: 4)
                                }
                                Text(shortPillLabel(item.title))
                                    .font(.system(size: 8.5, weight: .medium, design: .rounded))
                                    .foregroundColor(palette.mutedText)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            glassIconButton(
                systemName: "rectangle.expand.vertical",
                help: "Expand to Bento Glass View"
            ) {
                viewModel.isCompactMode = false
            }
        }
    }

    private func glassIconButton(
        systemName: String,
        isActive: Bool = false,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(isActive ? palette.semanticWarning : palette.secondaryText)
                .frame(width: 22, height: 22)
                .background(
                    Circle()
                        .fill(isActive ? palette.controlActiveFill : palette.controlFill)
                        .overlay(
                            Circle()
                                .strokeBorder(palette.controlBorder, lineWidth: 0.6)
                        )
                )
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func glassPillButton(
        title: String,
        systemName: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: systemName)
                    .font(.system(size: 9, weight: .semibold))
                Text(title)
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
            }
            .foregroundColor(palette.primaryText)
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(
                Capsule()
                    .fill(palette.controlFill)
                    .overlay(
                        Capsule()
                            .strokeBorder(palette.controlBorder, lineWidth: 0.6)
                    )
            )
        }
        .buttonStyle(.plain)
    }

    private func shortPillLabel(_ raw: String) -> String {
        switch raw {
        case "Gemini 5h": return "Gem 5h"
        case "Gemini Wk": return "Gem Wk"
        case "Claude 5h": return "Cld 5h"
        case "Claude Wk": return "Cld Wk"
        case "Argon 4": return "Argon"
        default: return raw
        }
    }
}
