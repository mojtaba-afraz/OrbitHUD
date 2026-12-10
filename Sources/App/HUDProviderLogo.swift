import SwiftUI
#if canImport(AntigravityUsageCore)
import AntigravityUsageCore
#endif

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

    /// Floating / desktop HUD width for the selected preset.
    @MainActor
    static func width(for viewModel: UsageViewModel) -> CGFloat {
        CGFloat(viewModel.widthPreset.points)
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
