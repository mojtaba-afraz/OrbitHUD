import SwiftUI
import AppKit
#if canImport(AntigravityUsageCore)
import AntigravityUsageCore
#endif

/// Semantic visual tokens for each resolved OrbitHUD glassmorphic theme.
struct ThemePalette {
    let resolved: ResolvedHUDTheme
    let colorScheme: ColorScheme
    let nsAppearanceName: NSAppearance.Name
    let visualEffectMaterial: NSVisualEffectView.Material
    let windowGradient: [Color]
    let windowBorder: [Color]
    let cardFill: Color
    let cardHoverFill: Color
    let cardBorder: [Color]
    let cardHoverBorder: [Color]
    let primaryText: Color
    let secondaryText: Color
    let mutedText: Color
    let trackFill: Color
    let divider: Color
    let controlFill: Color
    let controlActiveFill: Color
    let controlBorder: Color
    let tabContainerFill: Color
    let tabActiveFill: Color
    let semanticHealthy: Color
    let semanticWarning: Color
    let semanticCritical: Color
    let accentCyan: Color

    func semanticColor(for fraction: Double) -> Color {
        if fraction <= 0.15 {
            return semanticCritical
        } else if fraction <= 0.40 {
            return semanticWarning
        } else {
            return semanticHealthy
        }
    }

    static func forTheme(_ theme: ResolvedHUDTheme) -> ThemePalette {
        switch theme {
        case .obsidian:
            return ThemePalette(
                resolved: .obsidian,
                colorScheme: .dark,
                nsAppearanceName: .darkAqua,
                visualEffectMaterial: .hudWindow,
                windowGradient: [Color.white.opacity(0.08), Color.black.opacity(0.22)],
                windowBorder: [Color.white.opacity(0.36), Color.white.opacity(0.12), Color.white.opacity(0.20)],
                cardFill: Color.white.opacity(0.06),
                cardHoverFill: Color.white.opacity(0.10),
                cardBorder: [Color.white.opacity(0.20), Color.white.opacity(0.06), Color.white.opacity(0.02)],
                cardHoverBorder: [Color.white.opacity(0.32), Color.white.opacity(0.10), Color.white.opacity(0.04)],
                primaryText: .white,
                secondaryText: Color.white.opacity(0.80),
                mutedText: Color.white.opacity(0.55),
                trackFill: Color.white.opacity(0.12),
                divider: Color.white.opacity(0.12),
                controlFill: Color.white.opacity(0.10),
                controlActiveFill: Color.white.opacity(0.18),
                controlBorder: Color.white.opacity(0.20),
                tabContainerFill: Color.white.opacity(0.06),
                tabActiveFill: Color.white.opacity(0.16),
                semanticHealthy: Color(red: 0.24, green: 0.86, blue: 0.58),
                semanticWarning: Color(red: 0.98, green: 0.72, blue: 0.22),
                semanticCritical: Color(red: 1.0, green: 0.32, blue: 0.32),
                accentCyan: Color(red: 0.22, green: 0.74, blue: 0.97)
            )

        case .frost:
            return ThemePalette(
                resolved: .frost,
                colorScheme: .light,
                nsAppearanceName: .aqua,
                visualEffectMaterial: .popover,
                windowGradient: [
                    Color(red: 0.97, green: 0.98, blue: 1.0).opacity(0.76),
                    Color(red: 0.91, green: 0.94, blue: 0.98).opacity(0.84)
                ],
                windowBorder: [
                    Color.white.opacity(0.90),
                    Color(red: 0.06, green: 0.09, blue: 0.16).opacity(0.14),
                    Color.white.opacity(0.60)
                ],
                cardFill: Color.white.opacity(0.56),
                cardHoverFill: Color.white.opacity(0.74),
                cardBorder: [
                    Color.white.opacity(0.85),
                    Color(red: 0.06, green: 0.09, blue: 0.16).opacity(0.10),
                    Color(red: 0.06, green: 0.09, blue: 0.16).opacity(0.06)
                ],
                cardHoverBorder: [
                    Color.white.opacity(0.95),
                    Color(red: 0.06, green: 0.09, blue: 0.16).opacity(0.18),
                    Color(red: 0.06, green: 0.09, blue: 0.16).opacity(0.10)
                ],
                primaryText: Color(red: 0.06, green: 0.09, blue: 0.16),
                secondaryText: Color(red: 0.18, green: 0.24, blue: 0.34),
                mutedText: Color(red: 0.36, green: 0.43, blue: 0.54),
                trackFill: Color(red: 0.06, green: 0.09, blue: 0.16).opacity(0.11),
                divider: Color(red: 0.06, green: 0.09, blue: 0.16).opacity(0.12),
                controlFill: Color(red: 0.06, green: 0.09, blue: 0.16).opacity(0.07),
                controlActiveFill: Color(red: 0.06, green: 0.09, blue: 0.16).opacity(0.15),
                controlBorder: Color(red: 0.06, green: 0.09, blue: 0.16).opacity(0.16),
                tabContainerFill: Color(red: 0.06, green: 0.09, blue: 0.16).opacity(0.06),
                tabActiveFill: Color.white.opacity(0.88),
                semanticHealthy: Color(red: 0.02, green: 0.59, blue: 0.41),
                semanticWarning: Color(red: 0.85, green: 0.47, blue: 0.02),
                semanticCritical: Color(red: 0.86, green: 0.15, blue: 0.15),
                accentCyan: Color(red: 0.01, green: 0.52, blue: 0.78)
            )

        case .midnight:
            return ThemePalette(
                resolved: .midnight,
                colorScheme: .dark,
                nsAppearanceName: .darkAqua,
                visualEffectMaterial: .hudWindow,
                windowGradient: [
                    Color(red: 0.10, green: 0.16, blue: 0.36).opacity(0.76),
                    Color(red: 0.05, green: 0.07, blue: 0.20).opacity(0.88)
                ],
                windowBorder: [
                    Color(red: 0.49, green: 0.83, blue: 0.99).opacity(0.42),
                    Color(red: 0.51, green: 0.55, blue: 0.97).opacity(0.18),
                    Color(red: 0.49, green: 0.83, blue: 0.99).opacity(0.24)
                ],
                cardFill: Color(red: 0.35, green: 0.48, blue: 0.96).opacity(0.10),
                cardHoverFill: Color(red: 0.35, green: 0.48, blue: 0.96).opacity(0.16),
                cardBorder: [
                    Color(red: 0.56, green: 0.76, blue: 1.0).opacity(0.26),
                    Color(red: 0.51, green: 0.55, blue: 0.97).opacity(0.10),
                    Color.white.opacity(0.04)
                ],
                cardHoverBorder: [
                    Color(red: 0.56, green: 0.76, blue: 1.0).opacity(0.40),
                    Color(red: 0.51, green: 0.55, blue: 0.97).opacity(0.16),
                    Color.white.opacity(0.08)
                ],
                primaryText: Color(red: 0.95, green: 0.97, blue: 1.0),
                secondaryText: Color(red: 0.78, green: 0.85, blue: 0.98),
                mutedText: Color(red: 0.58, green: 0.68, blue: 0.86),
                trackFill: Color(red: 0.56, green: 0.76, blue: 1.0).opacity(0.16),
                divider: Color(red: 0.56, green: 0.76, blue: 1.0).opacity(0.16),
                controlFill: Color(red: 0.56, green: 0.76, blue: 1.0).opacity(0.12),
                controlActiveFill: Color(red: 0.38, green: 0.65, blue: 0.98).opacity(0.24),
                controlBorder: Color(red: 0.56, green: 0.76, blue: 1.0).opacity(0.24),
                tabContainerFill: Color(red: 0.35, green: 0.48, blue: 0.96).opacity(0.12),
                tabActiveFill: Color(red: 0.38, green: 0.65, blue: 0.98).opacity(0.26),
                semanticHealthy: Color(red: 0.24, green: 0.89, blue: 0.64),
                semanticWarning: Color(red: 0.99, green: 0.75, blue: 0.26),
                semanticCritical: Color(red: 1.0, green: 0.36, blue: 0.42),
                accentCyan: Color(red: 0.38, green: 0.82, blue: 1.0)
            )
        }
    }
}

/// SwiftUI vector view of the project's official `assets/logo.svg` (emerald-cyan outer orbital arc,
/// indigo-sky inner orbital arc, and luminous 4-point center core).
struct OrbitHUDLogoVectorView: View {
    var size: CGFloat = 16

    var body: some View {
        ZStack {
            // Outer orbital track
            Circle()
                .stroke(Color.white.opacity(0.16), lineWidth: size * 0.11)

            // Outer active orbital arc (Emerald -> Cyan)
            Circle()
                .trim(from: 0, to: 0.78)
                .stroke(
                    LinearGradient(
                        colors: [
                            Color(red: 0.24, green: 0.86, blue: 0.58),
                            Color(red: 0.13, green: 0.83, blue: 0.93)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    style: StrokeStyle(lineWidth: size * 0.11, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))

            // Inner active orbital arc (Sky -> Indigo)
            Circle()
                .trim(from: 0, to: 0.68)
                .stroke(
                    LinearGradient(
                        colors: [
                            Color(red: 0.22, green: 0.74, blue: 0.97),
                            Color(red: 0.51, green: 0.55, blue: 0.97)
                        ],
                        startPoint: .bottomLeading,
                        endPoint: .topTrailing
                    ),
                    style: StrokeStyle(lineWidth: size * 0.085, lineCap: .round)
                )
                .frame(width: size * 0.66, height: size * 0.66)
                .rotationEffect(.degrees(-45))

            // Center 4-point sparkle core
            OrbitHUDSparkleCoreShape()
                .fill(Color.white)
                .frame(width: size * 0.42, height: size * 0.42)
        }
        .frame(width: size, height: size)
    }
}

struct OrbitHUDSparkleCoreShape: Shape {
    func path(in rect: CGRect) -> Path {
        let cx = rect.midX
        let cy = rect.midY
        let r = min(rect.width, rect.height) / 2.0
        let c = r * 0.18

        var path = Path()
        path.move(to: CGPoint(x: cx, y: cy - r))
        path.addQuadCurve(to: CGPoint(x: cx + r, y: cy), control: CGPoint(x: cx + c, y: cy - c))
        path.addQuadCurve(to: CGPoint(x: cx, y: cy + r), control: CGPoint(x: cx + c, y: cy + c))
        path.addQuadCurve(to: CGPoint(x: cx - r, y: cy), control: CGPoint(x: cx - c, y: cy + c))
        path.addQuadCurve(to: CGPoint(x: cx, y: cy - r), control: CGPoint(x: cx - c, y: cy - c))
        path.closeSubpath()
        return path
    }
}
