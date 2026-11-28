import SwiftUI
#if canImport(AntigravityUsageCore)
import AntigravityUsageCore
#endif

/// Expandable glassmorphic analytics drawer showing live quota burn rate / time-to-depletion,
/// 7-day token activity bar chart, and top models breakdown.
struct AnalyticsDrawerView: View {
    @ObservedObject var viewModel: UsageViewModel
    let cardNamespace: String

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
                            .foregroundColor(Color(red: 0.98, green: 0.72, blue: 0.22))
                        Text("Burn Rate & Runway")
                            .font(.system(size: 10.5, weight: .bold, design: .rounded))
                            .foregroundColor(.white.opacity(0.92))
                        Spacer()
                        Text("Live")
                            .font(.system(size: 9, weight: .semibold, design: .rounded))
                            .foregroundColor(Color.white.opacity(0.45))
                    }

                    if insights.isEmpty {
                        Text("Collecting usage velocity samples...")
                            .font(.system(size: 10, design: .rounded))
                            .foregroundColor(Color.white.opacity(0.55))
                    } else {
                        ForEach(insights) { item in
                            let tag = PrimaryQuotaResolver.shortWindowTag(for: item.window)
                            let runwayColor: Color = {
                                if item.remainingPercentage <= 0 {
                                    return Color(red: 1.0, green: 0.32, blue: 0.32)
                                }
                                if item.willDepleteBeforeReset {
                                    return Color(red: 0.98, green: 0.72, blue: 0.22)
                                }
                                if item.burnRatePercentPerHour >= 0.1 {
                                    return Color(red: 0.24, green: 0.86, blue: 0.58)
                                }
                                return Color.white.opacity(0.52)
                            }()

                            HStack(spacing: 6) {
                                Text(tag.isEmpty ? item.groupName : "\(item.groupName) \(tag)")
                                    .font(.system(size: 10, weight: .medium, design: .rounded))
                                    .foregroundColor(Color.white.opacity(0.84))
                                    .lineLimit(1)

                                Spacer()

                                Text(item.formattedBurnRate)
                                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                    .foregroundColor(Color.white.opacity(0.66))

                                Text("·")
                                    .font(.system(size: 9.5))
                                    .foregroundColor(Color.white.opacity(0.35))

                                Text(item.formattedRunway(relativeTo: viewModel.snapshot.timestamp))
                                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundColor(runwayColor)
                                    .lineLimit(1)
                            }
                        }
                    }
                }

                Divider().overlay(Color.white.opacity(0.10))

                // 2. 7-Day Token Activity Chart
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Image(systemName: "chart.bar.fill")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundColor(Color(red: 0.22, green: 0.74, blue: 0.97))
                        Text("7-Day Tokens")
                            .font(.system(size: 10.5, weight: .bold, design: .rounded))
                            .foregroundColor(.white.opacity(0.92))
                        Spacer()
                        Text("Today \(TokenFormatter.format(tokenUsage.todayTotalTokens)) · 7d \(TokenFormatter.format(tokenUsage.sevenDayTotalTokens))")
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .foregroundColor(Color.white.opacity(0.68))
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
                                            .fill(Color.white.opacity(0.07))
                                            .frame(height: 36)

                                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                                            .fill(
                                                isToday
                                                    ? LinearGradient(
                                                        colors: [
                                                            Color(red: 0.24, green: 0.86, blue: 0.58),
                                                            Color(red: 0.22, green: 0.74, blue: 0.97)
                                                        ],
                                                        startPoint: .bottom,
                                                        endPoint: .top
                                                    )
                                                    : LinearGradient(
                                                        colors: [
                                                            Color.white.opacity(day.totalTokens > 0 ? 0.34 : 0.10),
                                                            Color.white.opacity(day.totalTokens > 0 ? 0.52 : 0.14)
                                                        ],
                                                        startPoint: .bottom,
                                                        endPoint: .top
                                                    )
                                            )
                                            .frame(height: barHeight)
                                    }

                                    Text(String(Self.weekdayFormatter.string(from: day.date).prefix(2)))
                                        .font(.system(size: 8.5, weight: isToday ? .bold : .medium, design: .rounded))
                                        .foregroundColor(isToday ? .white : Color.white.opacity(0.48))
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
                    Divider().overlay(Color.white.opacity(0.10))

                    VStack(alignment: .leading, spacing: 4.5) {
                        Text("Top Models (7d)")
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .foregroundColor(Color.white.opacity(0.76))

                        ForEach(topModels) { model in
                            let share = CGFloat(model.totalTokens) / CGFloat(maxModel)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(model.modelName)
                                        .font(.system(size: 9.5, weight: .medium, design: .rounded))
                                        .foregroundColor(Color.white.opacity(0.84))
                                        .lineLimit(1)
                                    Spacer()
                                    Text(TokenFormatter.format(model.totalTokens))
                                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                        .foregroundColor(Color.white.opacity(0.68))
                                }
                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Capsule()
                                            .fill(Color.white.opacity(0.08))
                                            .frame(height: 3)
                                        Capsule()
                                            .fill(Color(red: 0.22, green: 0.74, blue: 0.97).opacity(0.85))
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
                .foregroundColor(Color.white.opacity(0.48))
            Text(value)
                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                .foregroundColor(Color.white.opacity(0.78))
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(
            Capsule()
                .fill(Color.white.opacity(0.06))
        )
    }
}
