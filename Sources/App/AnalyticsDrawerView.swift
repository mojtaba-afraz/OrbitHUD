import SwiftUI
#if canImport(AntigravityUsageCore)
import AntigravityUsageCore
#endif

/// Expandable glassmorphic analytics drawer showing live quota burn rate / time-to-depletion,
/// 7-day token activity bar chart, and top models breakdown.
struct AnalyticsDrawerView: View {
    @ObservedObject var viewModel: UsageViewModel
    let cardNamespace: String

    private var palette: ThemePalette {
        ThemePalette.forTheme(viewModel.resolvedTheme)
    }

    private static let weekdayFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "E"
        return df
    }()

    var body: some View {
        let insights = Array(viewModel.visibleBurnRateInsights.prefix(3))
        let tokenUsage = viewModel.snapshot.tokenUsage
        let maxDaily = max(tokenUsage.dailyBuckets.map(\.totalTokens).max() ?? 0, 1)
        let topModels = Array(tokenUsage.modelBreakdowns.prefix(3))
        let maxModel = max(topModels.first?.totalTokens ?? 0, 1)

        GlassBentoCard(cardId: "\(cardNamespace)-analytics", viewModel: viewModel, cornerRadius: 15, padding: 11) {
            VStack(alignment: .leading, spacing: 9) {
                // 1. Burn Rate & Time-to-Depletion
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Image(systemName: "flame.fill")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundColor(palette.semanticWarning)
                        Text("Burn Rate & Runway")
                            .font(.system(size: 10.5, weight: .bold, design: .rounded))
                            .foregroundColor(palette.primaryText)
                        Spacer()
                        Text("Live")
                            .font(.system(size: 9, weight: .semibold, design: .rounded))
                            .foregroundColor(palette.mutedText)
                    }

                    if insights.isEmpty {
                        Text("Collecting usage velocity samples...")
                            .font(.system(size: 10, design: .rounded))
                            .foregroundColor(palette.mutedText)
                    } else {
                        ForEach(insights) { item in
                            let tag = PrimaryQuotaResolver.shortWindowTag(for: item.window)
                            let runwayColor: Color = {
                                if item.remainingPercentage <= 0 {
                                    return palette.semanticCritical
                                }
                                if item.willDepleteBeforeReset {
                                    return palette.semanticWarning
                                }
                                if item.burnRatePercentPerHour >= 0.1 {
                                    return palette.semanticHealthy
                                }
                                return palette.mutedText
                            }()

                            HStack(spacing: 6) {
                                Text(tag.isEmpty ? item.groupName : "\(item.groupName) \(tag)")
                                    .font(.system(size: 10, weight: .medium, design: .rounded))
                                    .foregroundColor(palette.secondaryText)
                                    .lineLimit(1)

                                Spacer()

                                Text(item.formattedBurnRate)
                                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                    .foregroundColor(palette.mutedText)

                                Text("·")
                                    .font(.system(size: 9.5))
                                    .foregroundColor(palette.mutedText)

                                Text(item.formattedRunway(relativeTo: viewModel.snapshot.timestamp))
                                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundColor(runwayColor)
                                    .lineLimit(1)
                            }
                        }
                    }
                }

                Divider().overlay(palette.divider)

                // 2. 7-Day Token Activity Chart
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Image(systemName: "chart.bar.fill")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundColor(palette.accentCyan)
                        Text("7-Day Tokens")
                            .font(.system(size: 10.5, weight: .bold, design: .rounded))
                            .foregroundColor(palette.primaryText)
                        Spacer()
                        Text("Today \(TokenFormatter.format(tokenUsage.todayTotalTokens)) · 7d \(TokenFormatter.format(tokenUsage.sevenDayTotalTokens))")
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .foregroundColor(palette.secondaryText)
                    }

                    if !tokenUsage.dailyBuckets.isEmpty {
                        HStack(alignment: .bottom, spacing: 6) {
                            ForEach(Array(tokenUsage.dailyBuckets.enumerated()), id: \.element.id) { idx, day in
                                let isToday = idx == tokenUsage.dailyBuckets.count - 1
                                let ratio = CGFloat(day.totalTokens) / CGFloat(maxDaily)
                                let barHeight = day.totalTokens > 0 ? max(ratio * 34.0, 4.0) : 3.0

                                VStack(spacing: 3) {
                                    ZStack(alignment: .bottom) {
                                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                                            .fill(palette.trackFill)
                                            .frame(height: 36)

                                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                                            .fill(
                                                isToday
                                                    ? LinearGradient(
                                                        colors: [palette.semanticHealthy, palette.accentCyan],
                                                        startPoint: .bottom,
                                                        endPoint: .top
                                                    )
                                                    : LinearGradient(
                                                        colors: [
                                                            palette.secondaryText.opacity(day.totalTokens > 0 ? 0.35 : 0.12),
                                                            palette.secondaryText.opacity(day.totalTokens > 0 ? 0.58 : 0.18)
                                                        ],
                                                        startPoint: .bottom,
                                                        endPoint: .top
                                                    )
                                            )
                                            .frame(height: barHeight)
                                    }

                                    Text(String(Self.weekdayFormatter.string(from: day.date).prefix(2)))
                                        .font(.system(size: 8.5, weight: isToday ? .bold : .medium, design: .rounded))
                                        .foregroundColor(isToday ? palette.primaryText : palette.mutedText)
                                }
                                .frame(maxWidth: .infinity)
                                .help("\(day.id): \(TokenFormatter.format(day.totalTokens)) tokens")
                            }
                        }
                    }

                    HStack(spacing: 8) {
                        tokenMicroStat(label: "In", value: TokenFormatter.format(tokenUsage.todayInputTokens))
                        tokenMicroStat(label: "Out", value: TokenFormatter.format(tokenUsage.todayOutputTokens))
                        tokenMicroStat(label: "Cache", value: TokenFormatter.format(tokenUsage.todayCacheReadTokens))
                        Spacer()
                    }
                }

                // 3. Top Models (7d)
                if !topModels.isEmpty {
                    Divider().overlay(palette.divider)

                    VStack(alignment: .leading, spacing: 4.5) {
                        Text("Top Models (7d)")
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .foregroundColor(palette.secondaryText)

                        ForEach(topModels) { model in
                            let share = CGFloat(model.totalTokens) / CGFloat(maxModel)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(model.modelName)
                                        .font(.system(size: 9.5, weight: .medium, design: .rounded))
                                        .foregroundColor(palette.secondaryText)
                                        .lineLimit(1)
                                    Spacer()
                                    Text(TokenFormatter.format(model.totalTokens))
                                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                        .foregroundColor(palette.mutedText)
                                }
                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Capsule()
                                            .fill(palette.trackFill)
                                            .frame(height: 3)
                                        Capsule()
                                            .fill(palette.accentCyan.opacity(0.85))
                                            .frame(width: max(geo.size.width * share, 4), height: 3)
                                    }
                                }
                                .frame(height: 3)
                            }
                        }
                    }
                }
            }
        }
    }

    private func tokenMicroStat(label: String, value: String) -> some View {
        HStack(spacing: 3) {
            Text(label)
                .font(.system(size: 8.5, weight: .medium, design: .rounded))
                .foregroundColor(palette.mutedText)
            Text(value)
                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                .foregroundColor(palette.secondaryText)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(
            Capsule()
                .fill(palette.controlFill)
        )
    }
}
