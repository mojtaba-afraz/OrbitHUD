import SwiftUI
import Charts
#if canImport(AntigravityUsageCore)
import AntigravityUsageCore
#endif

/// Usage analytics: burn rate / runway, 7-day token activity, and top models.
struct AnalyticsDrawerView: View {
    @ObservedObject var viewModel: UsageViewModel
    let cardNamespace: String
    @State private var hoveredDayId: String?

    private var palette: ThemePalette { ThemePalette.forTheme(viewModel.resolvedTheme) }

    private static let weekdayFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "EEE"
        return df
    }()

    var body: some View {
        let insights = Array(viewModel.visibleBurnRateInsights.prefix(3))
        let tokenUsage = viewModel.snapshot.tokenUsage
        let topModels = Array(tokenUsage.modelBreakdowns.prefix(3))
        let maxModel = max(topModels.first?.totalTokens ?? 0, 1)

        VStack(alignment: .leading, spacing: DS.Space.xs + 2) {
            DSSectionHeader(title: "Analytics", palette: palette)

            DSSurface(palette: palette, padding: DS.Space.m) {
                VStack(alignment: .leading, spacing: DS.Space.m) {
                    // 1. Burn rate & runway
                    VStack(alignment: .leading, spacing: DS.Space.s - 2) {
                        subheading("Burn rate", systemImage: "flame.fill", tint: palette.semanticWarning)
                        if insights.isEmpty {
                            Text("Collecting samples — burn rate appears after a few refreshes.")
                                .font(DS.Font.caption)
                                .foregroundColor(palette.mutedText)
                                .fixedSize(horizontal: false, vertical: true)
                        } else {
                            ForEach(insights) { item in
                                burnRow(item)
                            }
                        }
                    }

                    divider

                    // 2. 7-day tokens
                    VStack(alignment: .leading, spacing: DS.Space.s) {
                        HStack(alignment: .firstTextBaseline) {
                            subheading("Tokens · 7 days", systemImage: "chart.bar.fill", tint: palette.accentCyan)
                            Spacer()
                            Text(hoverCaption(tokenUsage))
                                .font(DS.Font.number(11, weight: .medium))
                                .foregroundColor(palette.secondaryText)
                        }

                        if tokenUsage.dailyBuckets.isEmpty {
                            Text("No local token activity found yet.")
                                .font(DS.Font.caption)
                                .foregroundColor(palette.mutedText)
                        } else {
                            tokenChart(tokenUsage)
                        }

                        HStack(spacing: DS.Space.xs + 2) {
                            DSChip(text: "In \(TokenFormatter.format(tokenUsage.todayInputTokens))", palette: palette)
                            DSChip(text: "Out \(TokenFormatter.format(tokenUsage.todayOutputTokens))", palette: palette)
                            DSChip(text: "Cache \(TokenFormatter.format(tokenUsage.todayCacheReadTokens))", palette: palette)
                            Spacer(minLength: 0)
                        }
                    }

                    // 3. Top models
                    if !topModels.isEmpty {
                        divider
                        VStack(alignment: .leading, spacing: DS.Space.s - 2) {
                            subheading("Top models", systemImage: "cpu", tint: palette.secondaryText)
                            ForEach(topModels) { model in
                                HStack(spacing: DS.Space.s) {
                                    Text(model.modelName)
                                        .font(DS.Font.caption)
                                        .foregroundColor(palette.secondaryText)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                        .frame(width: 110, alignment: .leading)
                                    DSMeter(
                                        fraction: Double(model.totalTokens) / Double(maxModel),
                                        height: 4,
                                        palette: palette,
                                        color: palette.accentCyan.opacity(0.85)
                                    )
                                    Text(TokenFormatter.format(model.totalTokens))
                                        .font(DS.Font.number(11, weight: .medium))
                                        .foregroundColor(palette.mutedText)
                                        .frame(width: 48, alignment: .trailing)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private var divider: some View {
        Rectangle().fill(palette.divider).frame(height: 1)
    }

    private func subheading(_ title: String, systemImage: String, tint: Color) -> some View {
        HStack(spacing: 5) {
            Image(systemName: systemImage)
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(tint)
            Text(title)
                .font(DS.Font.captionStrong)
                .foregroundColor(palette.primaryText)
        }
    }

    private func burnRow(_ item: BucketBurnRateInsight) -> some View {
        let runwayColor: Color = {
            if item.remainingPercentage <= 0 { return palette.semanticCritical }
            if item.willDepleteBeforeReset { return palette.semanticWarning }
            return palette.secondaryText
        }()
        return HStack(spacing: DS.Space.s) {
            ProviderLogoView(providerId: item.providerId, size: 10)
            Text("\(item.groupName) · \(DSWindowName.short(item.window))")
                .font(DS.Font.caption)
                .foregroundColor(palette.secondaryText)
                .lineLimit(1)
            Spacer(minLength: DS.Space.xs)
            Text(item.formattedBurnRate)
                .font(DS.Font.number(11, weight: .medium))
                .foregroundColor(palette.mutedText)
            Text(item.formattedRunway(relativeTo: viewModel.snapshot.timestamp))
                .font(DS.Font.number(11, weight: .semibold))
                .foregroundColor(runwayColor)
                .lineLimit(1)
                .frame(minWidth: 56, alignment: .trailing)
        }
        .help(item.willDepleteBeforeReset ? "At the current pace this runs out before it resets" : "Burn rate and estimated runway")
    }

    private func hoverCaption(_ usage: TokenUsageSummary) -> String {
        if let id = hoveredDayId, let day = usage.dailyBuckets.first(where: { $0.id == id }) {
            return "\(Self.weekdayFormatter.string(from: day.date)) \(TokenFormatter.format(day.totalTokens))"
        }
        return "Today \(TokenFormatter.format(usage.todayTotalTokens)) · 7d \(TokenFormatter.format(usage.sevenDayTotalTokens))"
    }

    private func tokenChart(_ usage: TokenUsageSummary) -> some View {
        let lastId = usage.dailyBuckets.last?.id
        return Chart(usage.dailyBuckets) { day in
            BarMark(
                x: .value("Day", Self.weekdayFormatter.string(from: day.date)),
                y: .value("Tokens", day.totalTokens),
                width: .ratio(0.62)
            )
            .cornerRadius(3)
            .foregroundStyle(barColor(day: day, isToday: day.id == lastId))
        }
        .chartYAxis(.hidden)
        .chartXAxis {
            AxisMarks { _ in
                AxisValueLabel()
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(palette.mutedText)
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle()
                    .fill(Color.clear)
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let location):
                            let originX = geo[proxy.plotAreaFrame].origin.x
                            if let label: String = proxy.value(atX: location.x - originX) {
                                hoveredDayId = usage.dailyBuckets.first { Self.weekdayFormatter.string(from: $0.date) == label }?.id
                            }
                        case .ended:
                            hoveredDayId = nil
                        }
                    }
            }
        }
        .frame(height: 64)
        .accessibilityLabel("Token usage over the last 7 days")
    }

    private func barColor(day: DailyTokenBucket, isToday: Bool) -> Color {
        if hoveredDayId == day.id { return palette.accentCyan }
        if isToday { return palette.semanticHealthy }
        return palette.secondaryText.opacity(day.totalTokens > 0 ? 0.38 : 0.14)
    }
}
