import SwiftUI
#if canImport(AntigravityUsageCore)
import AntigravityUsageCore
#endif

// MARK: - Hero

/// Summary of the quota closest to running out. Used-up (0%) buckets are never picked — they carry no
/// actionable information — and are summarized on a separate "used up · back in …" line instead.
struct QuotaHeroView: View {
    @ObservedObject var viewModel: UsageViewModel
    let palette: ThemePalette
    @Environment(\.dsMetrics) private var metrics

    private struct Exhausted {
        let group: QuotaGroup
        let bucket: QuotaBucket
    }

    var body: some View {
        let now = viewModel.snapshot.timestamp
        let groups = viewModel.visibleQuotaGroups
        if let pick = PrimaryQuotaResolver.lowestUsable(in: groups) {
            let exhausted = groups.flatMap { g in
                g.buckets.filter { !PrimaryQuotaResolver.isUsable($0) }.map { Exhausted(group: g, bucket: $0) }
            }
            .sorted { ($0.bucket.resetTime ?? .distantFuture) < ($1.bucket.resetTime ?? .distantFuture) }

            DSSurface(palette: palette, padding: DS.Space.m) {
                VStack(alignment: .leading, spacing: DS.Space.s + 2) {
                    if pick.isExhausted {
                        allUsedUp(soonest: exhausted.first, now: now)
                    } else {
                        usable(group: pick.group, bucket: pick.bucket, now: now)
                        if !exhausted.isEmpty {
                            Rectangle().fill(palette.divider).frame(height: 1)
                            exhaustedLine(exhausted, now: now)
                        }
                    }
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func usable(group: QuotaGroup, bucket: QuotaBucket, now: Date) -> some View {
        let fraction = bucket.remainingFraction
        let allFull = fraction >= 0.999
        let insight = viewModel.visibleBurnRateInsights.first { $0.groupId == group.id && $0.bucketId == bucket.id }

        return HStack(spacing: DS.Space.m + 2) {
            DSRing(
                fraction: fraction,
                size: metrics.heroRingSize,
                lineWidth: 5,
                labelFont: DS.Font.number(metrics.heroRingSize * 0.30, weight: .bold),
                palette: palette
            )

            VStack(alignment: .leading, spacing: 3) {
                overline(allFull ? "ALL QUOTAS FULL" : "CLOSEST TO RUNNING OUT")

                HStack(spacing: DS.Space.xs + 2) {
                    ProviderLogoView(providerId: group.providerId, size: 12)
                    Text(allFull ? "You're good to go" : "\(group.displayName) · \(DSWindowName.short(bucket.window))")
                        .font(DS.Font.title)
                        .foregroundColor(palette.primaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                HStack(spacing: DS.Space.xs + 2) {
                    if !allFull, let reset = bucket.formattedResetDuration(relativeTo: now) {
                        Label("Resets in \(reset)", systemImage: "arrow.counterclockwise")
                            .labelStyle(DSCompactLabelStyle())
                            .foregroundColor(palette.secondaryText)
                    }
                    if let insight, !allFull, insight.burnRatePercentPerHour > 0.05 {
                        Text("·").foregroundColor(palette.mutedText)
                        Text(insight.willDepleteBeforeReset ? "Runs out in \(insight.formattedRunway(relativeTo: now))" : insight.formattedBurnRate)
                            .foregroundColor(insight.willDepleteBeforeReset ? palette.semanticWarning : palette.secondaryText)
                    }
                }
                .font(DS.Font.caption)
                .monospacedDigit()
                .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }

    private func allUsedUp(soonest: Exhausted?, now: Date) -> some View {
        HStack(spacing: DS.Space.m + 2) {
            ZStack {
                Circle().stroke(palette.semanticCritical.opacity(0.35), lineWidth: 5)
                Image(systemName: "hourglass")
                    .font(.system(size: metrics.heroRingSize * 0.32, weight: .semibold))
                    .foregroundColor(palette.semanticCritical)
            }
            .frame(width: metrics.heroRingSize, height: metrics.heroRingSize)

            VStack(alignment: .leading, spacing: 3) {
                overline("ALL LIMITS USED UP")
                Text(soonest.flatMap { $0.bucket.formattedResetDuration(relativeTo: now) }.map { "Back in \($0)" } ?? "Waiting for reset")
                    .font(DS.Font.title)
                    .foregroundColor(palette.primaryText)
                    .monospacedDigit()
                if let soonest {
                    Text("\(soonest.group.displayName) · \(DSWindowName.short(soonest.bucket.window)) resets first")
                        .font(DS.Font.caption)
                        .foregroundColor(palette.secondaryText)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
    }

    /// "Claude & GPT · 5h used up · back in 52m" or "2 limits used up · next back in 52m".
    private func exhaustedLine(_ items: [Exhausted], now: Date) -> some View {
        let first = items[0]
        let back = first.bucket.formattedResetDuration(relativeTo: now)
        let text: String = {
            if items.count == 1 {
                let name = "\(first.group.displayName) · \(DSWindowName.short(first.bucket.window)) used up"
                return back.map { "\(name) · back in \($0)" } ?? name
            }
            let name = "\(items.count) limits used up"
            return back.map { "\(name) · next back in \($0)" } ?? name
        }()
        let canFilter = viewModel.enabledProviders.count > 1 && viewModel.activeProviderFilter == "all"

        return Button {
            if canFilter { viewModel.setProviderFilter(first.group.providerId) }
        } label: {
            HStack(spacing: DS.Space.xs + 2) {
                Image(systemName: "hourglass")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(palette.semanticCritical)
                Text(text)
                    .font(DS.Font.caption)
                    .monospacedDigit()
                    .foregroundColor(palette.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(items.map { "\($0.group.displayName) · \(DSWindowName.short($0.bucket.window))" + ($0.bucket.formattedResetDuration(relativeTo: now).map { " — back in \($0)" } ?? "") }.joined(separator: "\n"))
    }

    private func overline(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .kerning(0.6)
            .foregroundColor(palette.mutedText)
    }
}

struct DSCompactLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.icon.font(.system(size: 9.5, weight: .semibold))
            configuration.title
        }
    }
}

// MARK: - Rows

/// One quota group rendered as a compact row: name, then one meter line per window.
struct QuotaGroupRowView: View {
    let group: QuotaGroup
    let now: Date
    @ObservedObject var viewModel: UsageViewModel
    let palette: ThemePalette
    var showsProviderLogo: Bool = false
    @Environment(\.dsMetrics) private var metrics
    @State private var isHovered = false

    private var orderedBuckets: [QuotaBucket] {
        let rank: (QuotaBucket) -> Int = { bucket in
            switch bucket.window.lowercased() {
            case "5h", "5hr", "five_hour": return 0
            case "daily": return 1
            case "weekly": return 2
            case "monthly": return 3
            default: return 4
            }
        }
        return group.buckets.sorted { rank($0) < rank($1) }
    }

    var body: some View {
        let insight = viewModel.visibleBurnRateInsights.first { $0.groupId == group.id && $0.willDepleteBeforeReset }

        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: DS.Space.xs + 2) {
                if showsProviderLogo {
                    ProviderLogoView(providerId: group.providerId, size: 11)
                }
                Text(group.displayName)
                    .font(DS.Font.bodyStrong)
                    .foregroundColor(palette.primaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: DS.Space.xs)
                if let insight {
                    DSChip(text: "Runs out in \(insight.formattedRunway(relativeTo: now))", tint: palette.semanticWarning, palette: palette)
                }
            }

            ForEach(orderedBuckets) { bucket in
                bucketLine(bucket)
            }
        }
        .padding(.horizontal, DS.Space.s + 2)
        .padding(.vertical, metrics.rowVerticalPadding)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
                .fill(isHovered ? palette.controlFill : .clear)
        )
        .contentShape(Rectangle())
        .onHover { hovering in withAnimation(DS.Motion.quick) { isHovered = hovering } }
        .contextMenu { contextMenu }
        .accessibilityElement(children: .combine)
    }

    private func bucketLine(_ bucket: QuotaBucket) -> some View {
        let fraction = bucket.remainingFraction
        let pctColor = fraction <= 0.40 ? palette.semanticColor(for: fraction) : palette.primaryText
        let reset: String = {
            if bucket.remainingPercentage >= 100 { return "full" }
            return bucket.formattedResetDuration(relativeTo: now) ?? "—"
        }()

        return HStack(spacing: DS.Space.s) {
            Text(DSWindowName.short(bucket.window))
                .font(DS.Font.caption)
                .foregroundColor(palette.mutedText)
                .lineLimit(1)
                .frame(width: 40, alignment: .leading)
            DSMeter(fraction: fraction, height: 5, palette: palette)
            Text("\(bucket.remainingPercentage)%")
                .font(DS.Font.number(12, weight: .semibold))
                .foregroundColor(pctColor)
                .dsNumericTransition(Double(bucket.remainingPercentage))
                .frame(width: 38, alignment: .trailing)
            Text(reset)
                .font(DS.Font.number(11, weight: .medium))
                .foregroundColor(palette.mutedText)
                .lineLimit(1)
                .frame(width: 48, alignment: .trailing)
        }
        .help("\(group.displayName) · \(bucket.windowLabel): \(bucket.remainingPercentage)% left" + (bucket.formattedResetLine(relativeTo: now).map { " · \($0)" } ?? ""))
        .accessibilityLabel("\(DSWindowName.short(bucket.window)) \(bucket.remainingPercentage) percent left, \(reset == "full" ? "full" : "resets in \(reset)")")
    }

    @ViewBuilder
    private var contextMenu: some View {
        ForEach(orderedBuckets) { bucket in
            let key = "\(group.id)::\(bucket.id)"
            Button("Show \(group.displayName) · \(DSWindowName.short(bucket.window)) in Menu Bar") {
                viewModel.primaryQuotaSelection = .pinned(bucketKey: key)
            }
        }
        if viewModel.primaryQuotaSelection != .lowestPerProvider {
            Button("Menu Bar: Lowest per Provider") { viewModel.primaryQuotaSelection = .lowestPerProvider }
        }
        Divider()
        if viewModel.enabledProviders.count > 1, viewModel.activeProviderFilter != group.providerId,
           let pid = QuotaProviderID(rawValue: group.providerId) {
            Button("Show Only \(pid.displayName)") { viewModel.setProviderFilter(pid.rawValue) }
        }
        Button("Hide \(group.displayName)") {
            withAnimation(DS.Motion.standard) { viewModel.toggleGroupVisibility(group.id) }
        }
        Divider()
        Button("Arrange Items…") {
            withAnimation(DS.Motion.standard) { viewModel.isArrangingLayout = true }
        }
    }
}

/// A provider that is enabled but not delivering data (auth needed, rate limited, offline).
struct ProviderStatusRowView: View {
    let status: ProviderStatusInfo
    @ObservedObject var viewModel: UsageViewModel
    let palette: ThemePalette
    @Environment(\.dsMetrics) private var metrics

    var body: some View {
        let isWarning = status.state == .authRequired || status.state == .rateLimited
        HStack(spacing: DS.Space.s) {
            ProviderBadge(providerId: status.providerId.rawValue, size: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(status.providerId.displayName)
                    .font(DS.Font.bodyStrong)
                    .foregroundColor(palette.primaryText)
                Text(status.message ?? defaultMessage)
                    .font(DS.Font.caption)
                    .foregroundColor(isWarning ? palette.semanticWarning : palette.mutedText)
                    .lineLimit(1)
            }
            Spacer(minLength: DS.Space.xs)
            if status.state == .authRequired {
                Button("Set Up") { viewModel.openSettings(tab: .providers) }
                    .dsButton(.secondary, palette: palette)
            }
        }
        .padding(.horizontal, DS.Space.s + 2)
        .padding(.vertical, metrics.rowVerticalPadding)
    }

    private var defaultMessage: String {
        switch status.state {
        case .authRequired: return "Sign-in required"
        case .rateLimited: return "Rate limited — retrying shortly"
        case .disconnected: return "Not running"
        default: return "Unavailable"
        }
    }
}

// MARK: - Provider filter

/// Segmented provider filter; collapses overflow providers into a menu so it never scrolls or truncates.
struct ProviderFilterBarView: View {
    @ObservedObject var viewModel: UsageViewModel
    var maxInlineProviders: Int = 3

    private var palette: ThemePalette { ThemePalette.forTheme(viewModel.resolvedTheme) }

    var body: some View {
        let providers = viewModel.orderedEnabledProviders
        let selected = viewModel.activeProviderFilter
        var inline = Array(providers.prefix(maxInlineProviders))
        let overflow = Array(providers.dropFirst(maxInlineProviders))
        // Keep the currently selected provider visible even if it lives in the overflow.
        if let pid = QuotaProviderID(rawValue: selected), overflow.contains(pid), !inline.isEmpty {
            inline[inline.count - 1] = pid
        }
        let overflowRemaining = providers.filter { !inline.contains($0) }

        return HStack(spacing: DS.Space.xs) {
            DSSegmentedControl(
                items: [DSSegmentItem(id: "all", title: "All")] + inline.map { pid in
                    DSSegmentItem(
                        id: pid.rawValue,
                        title: pid.shortTabName,
                        providerId: pid.rawValue,
                        badgeColor: iconColor(pid),
                        collapsesTitle: providers.count > 2
                    )
                },
                selection: selected,
                palette: palette
            ) { viewModel.setProviderFilter($0) }

            if !overflowRemaining.isEmpty {
                Menu {
                    ForEach(overflowRemaining) { pid in
                        Button(pid.displayName) { viewModel.setProviderFilter(pid.rawValue) }
                    }
                } label: {
                    HStack(spacing: 2) {
                        Text("+\(overflowRemaining.count)")
                        Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
                    }
                    .font(DS.Font.captionStrong)
                    .foregroundColor(palette.secondaryText)
                    .padding(.horizontal, 8)
                    .frame(height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: DS.Radius.control + 1, style: .continuous)
                            .fill(palette.tabContainerFill)
                    )
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("More providers")
            }
        }
    }

    private func iconColor(_ pid: QuotaProviderID) -> Color {
        switch viewModel.providerStatuses[pid]?.state {
        case .authRequired?, .rateLimited?: return palette.semanticWarning
        case .disconnected?: return palette.mutedText
        default: return UsageWidgetLayout.accentColor(for: pid.rawValue)
        }
    }
}

// MARK: - Content list

/// Shared quota content used by the floating/desktop HUD and the menu bar popover.
struct QuotaContentListView: View {
    @ObservedObject var viewModel: UsageViewModel
    var showsHero: Bool = true
    @Environment(\.dsMetrics) private var metrics

    private var palette: ThemePalette { ThemePalette.forTheme(viewModel.resolvedTheme) }

    var body: some View {
        let now = viewModel.snapshot.timestamp
        let allGroups = viewModel.snapshot.quotaGroups
        let visibleGroups = viewModel.visibleQuotaGroups
        let statusCards = viewModel.visibleStatusCards
        let aggregate = viewModel.aggregatedAccountsUsage(relativeTo: now)

        VStack(alignment: .leading, spacing: metrics.sectionSpacing) {
            if showsHero && viewModel.showHeroSummary && !visibleGroups.isEmpty && !viewModel.isArrangingLayout {
                QuotaHeroView(viewModel: viewModel, palette: palette)
            }

            if allGroups.isEmpty && statusCards.isEmpty && aggregate == nil {
                emptyState
            } else if visibleGroups.isEmpty && statusCards.isEmpty && aggregate == nil {
                hiddenOrUnconfiguredState(allGroups: allGroups)
            } else {
                let items = sections(groups: visibleGroups, statuses: statusCards, hasAccounts: aggregate != nil)
                DSReorderableStack(
                    items: items,
                    spacing: metrics.sectionSpacing,
                    isEnabled: viewModel.isArrangingLayout,
                    onReorder: { viewModel.applySectionOrder($0) }
                ) { section, isDragging in
                    Group {
                        if viewModel.isArrangingLayout {
                            arrangeSection(section, aggregate: aggregate)
                        } else if section.id == UsageViewModel.accountsSectionId, let aggregate {
                            AccountPoolSectionView(aggregate: aggregate, now: now, viewModel: viewModel, palette: palette)
                        } else {
                            providerSection(section, now: now)
                        }
                    }
                    .dsDragLift(isDragging, palette: palette)
                }

                // Accounts can exist before any provider data arrives.
                if !viewModel.isArrangingLayout && statusCards.isEmpty {
                    if allGroups.isEmpty {
                        emptyState
                    } else if visibleGroups.isEmpty {
                        hiddenOrUnconfiguredState(allGroups: allGroups)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func hiddenOrUnconfiguredState(allGroups: [QuotaGroup]) -> some View {
        if viewModel.activeProviderFilter != "all",
           let pid = QuotaProviderID(rawValue: viewModel.activeProviderFilter),
           !allGroups.contains(where: { $0.providerId == pid.rawValue }) {
            DSStateView(
                kind: .attention(title: "\(pid.displayName) isn't connected", message: "Connect it in Settings to see its quota.", providerId: pid.rawValue),
                palette: palette,
                actionTitle: "Set Up",
                action: { viewModel.openSettings(tab: .providers) }
            )
        } else if !allGroups.isEmpty {
            DSStateView(
                kind: .info(title: "Everything is hidden", message: "You've hidden all quota groups for this view."),
                palette: palette,
                actionTitle: "Show All",
                action: { withAnimation(DS.Motion.standard) { viewModel.showAllGroups() } }
            )
        }
    }

    private struct ContentSection: Identifiable {
        let id: String
        let groups: [QuotaGroup]
        let statuses: [ProviderStatusInfo]
    }

    /// Sections in the user's `sectionOrder`, keeping only those with something to show.
    private func sections(groups: [QuotaGroup], statuses: [ProviderStatusInfo], hasAccounts: Bool) -> [ContentSection] {
        viewModel.sectionOrder.compactMap { id in
            if id == UsageViewModel.accountsSectionId {
                return hasAccounts ? ContentSection(id: id, groups: [], statuses: []) : nil
            }
            guard let pid = QuotaProviderID(rawValue: id), viewModel.enabledProviders.contains(pid) else { return nil }
            let g = groups.filter { $0.providerId == id }
            let s = statuses.filter { $0.providerId == pid }
            guard !g.isEmpty || !s.isEmpty else { return nil }
            return ContentSection(id: id, groups: g, statuses: s)
        }
    }

    @ViewBuilder
    private func providerSection(_ section: ContentSection, now: Date) -> some View {
        let showHeader = viewModel.enabledProviders.count > 1 && viewModel.activeProviderFilter == "all"
        VStack(alignment: .leading, spacing: DS.Space.xs + 2) {
            if showHeader, let pid = QuotaProviderID(rawValue: section.id) {
                DSSectionHeader(title: pid.displayName, providerId: pid.rawValue, palette: palette)
                    .contextMenu { arrangeMenuItem }
            }
            DSSurface(palette: palette, padding: DS.Space.xs) {
                VStack(alignment: .leading, spacing: metrics.rowSpacing) {
                    ForEach(Array(section.groups.enumerated()), id: \.element.id) { idx, group in
                        if idx > 0 { rowDivider }
                        QuotaGroupRowView(group: group, now: now, viewModel: viewModel, palette: palette, showsProviderLogo: !showHeader && viewModel.enabledProviders.count > 1)
                    }
                    ForEach(Array(section.statuses.enumerated()), id: \.element.providerId) { idx, status in
                        if idx > 0 || !section.groups.isEmpty { rowDivider }
                        ProviderStatusRowView(status: status, viewModel: viewModel, palette: palette)
                    }
                }
            }
        }
        .transition(.opacity)
    }

    private var arrangeMenuItem: some View {
        Button("Arrange Items…") {
            withAnimation(DS.Motion.standard) { viewModel.isArrangingLayout = true }
        }
    }

    // MARK: Arrange mode

    /// Compact, draggable version of a section: a header grip plus draggable group rows.
    private func arrangeSection(_ section: ContentSection, aggregate: AggregatedAccountsUsage?) -> some View {
        let isAccounts = section.id == UsageViewModel.accountsSectionId
        let pid = QuotaProviderID(rawValue: section.id)

        return VStack(alignment: .leading, spacing: DS.Space.xs + 2) {
            HStack(spacing: DS.Space.s) {
                DSDragHandle(palette: palette)
                if let pid {
                    ProviderLogoView(providerId: pid.rawValue, size: 12)
                } else {
                    Image(systemName: "person.2.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(UsageWidgetLayout.accentColor(for: QuotaProviderID.antigravity.rawValue))
                }
                Text(isAccounts ? "Accounts" : (pid?.displayName ?? section.id))
                    .font(DS.Font.bodyStrong)
                    .foregroundColor(palette.primaryText)
                Spacer(minLength: DS.Space.xs)
                if isAccounts {
                    Text("\(aggregate?.totalAccounts ?? 0) · sorted by value")
                        .font(DS.Font.caption)
                        .foregroundColor(palette.mutedText)
                }
            }
            .padding(.horizontal, DS.Space.s)
            .contentShape(Rectangle())

            if !section.groups.isEmpty {
                DSReorderableStack(
                    items: section.groups,
                    spacing: DS.Space.xs,
                    isEnabled: true,
                    onReorder: { viewModel.applyGroupOrder($0) }
                ) { group, isDragging in
                    arrangeGroupRow(group)
                        .dsDragLift(isDragging, palette: palette)
                }
            }

            ForEach(section.statuses, id: \.providerId) { status in
                HStack(spacing: DS.Space.s) {
                    Color.clear.frame(width: 16, height: 1)
                    Text(status.message ?? "\(status.providerId.displayName) unavailable")
                        .font(DS.Font.caption)
                        .foregroundColor(palette.mutedText)
                        .lineLimit(1)
                }
                .padding(.horizontal, DS.Space.s)
            }
        }
        .padding(DS.Space.s)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.surface, style: .continuous)
                .fill(palette.cardFill)
                .overlay(
                    RoundedRectangle(cornerRadius: DS.Radius.surface, style: .continuous)
                        .strokeBorder(palette.accentCyan.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                )
        )
    }

    private func arrangeGroupRow(_ group: QuotaGroup) -> some View {
        let lowest = group.buckets.map(\.remainingFraction).min() ?? 1
        return HStack(spacing: DS.Space.s) {
            DSDragHandle(palette: palette)
            Text(group.displayName)
                .font(DS.Font.body)
                .foregroundColor(palette.primaryText)
                .lineLimit(1)
            Spacer(minLength: DS.Space.xs)
            Text("\(Int((lowest * 100).rounded()))%")
                .font(DS.Font.number(11, weight: .medium))
                .foregroundColor(palette.mutedText)
        }
        .padding(.horizontal, DS.Space.s)
        .frame(height: 30)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
                .fill(palette.controlFill)
        )
        .contentShape(Rectangle())
        .help("Drag to reorder")
    }

    private var rowDivider: some View {
        Rectangle()
            .fill(palette.divider)
            .frame(height: 1)
            .padding(.horizontal, DS.Space.s + 2)
    }

    @ViewBuilder
    private var emptyState: some View {
        let providers = viewModel.orderedEnabledProviders
        if providers.isEmpty {
            DSStateView(
                kind: .empty(title: "No providers enabled", message: "Pick the AI tools you want to track."),
                palette: palette,
                actionTitle: "Choose",
                action: { viewModel.openSettings(tab: .providers) }
            )
        } else if providers == [.antigravity] {
            DSSurface(palette: palette, padding: DS.Space.m) {
                VStack(alignment: .leading, spacing: DS.Space.m) {
                    HStack(spacing: DS.Space.s) {
                        ProgressView().controlSize(.small)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Connecting to Antigravity…")
                                .font(DS.Font.bodyStrong)
                                .foregroundColor(palette.primaryText)
                            Text("Keep Antigravity open to stream live usage.")
                                .font(DS.Font.caption)
                                .foregroundColor(palette.mutedText)
                        }
                    }
                    DSSkeletonRows(palette: palette, count: 2)
                }
            }
        } else {
            DSSurface(palette: palette, padding: DS.Space.m) {
                VStack(alignment: .leading, spacing: DS.Space.m) {
                    HStack(spacing: DS.Space.s) {
                        ProgressView().controlSize(.small)
                        Text("Fetching usage from \(providers.count == 1 ? providers[0].displayName : "\(providers.count) providers")…")
                            .font(DS.Font.bodyStrong)
                            .foregroundColor(palette.primaryText)
                    }
                    DSSkeletonRows(palette: palette, count: min(providers.count, 3))
                }
            }
        }
    }
}
