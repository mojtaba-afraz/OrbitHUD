import SwiftUI
import AppKit
#if canImport(AntigravityUsageCore)
import AntigravityUsageCore
#endif

/// Semantic visual tokens for each resolved OrbitHUD theme ("Instrument Glass").
///
/// Rules:
/// - Surfaces are low-contrast and flat (single hairline border, no gradient strokes).
/// - Provider colors are only used for logos / identity dots.
/// - Semantic colors (healthy / warning / critical) only communicate state.
struct ThemePalette {
    let resolved: ResolvedHUDTheme
    let colorScheme: ColorScheme
    let nsAppearanceName: NSAppearance.Name
    let visualEffectMaterial: NSVisualEffectView.Material

    // Window
    let windowGradient: [Color]
    let windowBorder: [Color]
    let windowShadow: Color

    // Surfaces
    let cardFill: Color
    let cardHoverFill: Color
    let cardBorder: [Color]
    let cardHoverBorder: [Color]
    let surfaceInset: Color

    // Text
    let primaryText: Color
    let secondaryText: Color
    let mutedText: Color

    // Lines & tracks
    let trackFill: Color
    let divider: Color

    // Controls
    let controlFill: Color
    let controlHoverFill: Color
    let controlActiveFill: Color
    let controlBorder: Color
    let tabContainerFill: Color
    let tabActiveFill: Color
    let tabActiveShadow: Color

    // Semantic
    let semanticHealthy: Color
    let semanticWarning: Color
    let semanticCritical: Color
    let accentCyan: Color

    // Brand
    let logoTrack: Color
    let logoCore: Color

    /// Single hairline border color for surfaces.
    var surfaceBorder: Color { cardBorder.first ?? divider }

    func semanticColor(for fraction: Double) -> Color {
        if fraction <= 0.15 {
            return semanticCritical
        } else if fraction <= 0.40 {
            return semanticWarning
        } else {
            return semanticHealthy
        }
    }

    /// Human label for a semantic level (used for accessibility).
    func semanticLabel(for fraction: Double) -> String {
        if fraction <= 0.15 { return "critical" }
        if fraction <= 0.40 { return "low" }
        return "healthy"
    }

    static func forTheme(_ theme: ResolvedHUDTheme) -> ThemePalette {
        switch theme {
        case .obsidian:
            let ink = Color.white
            return ThemePalette(
                resolved: .obsidian,
                colorScheme: .dark,
                nsAppearanceName: .darkAqua,
                visualEffectMaterial: .hudWindow,
                windowGradient: [Color(red: 0.09, green: 0.10, blue: 0.12).opacity(0.62), Color(red: 0.04, green: 0.05, blue: 0.06).opacity(0.78)],
                windowBorder: [ink.opacity(0.20), ink.opacity(0.07)],
                windowShadow: Color.black.opacity(0.45),
                cardFill: ink.opacity(0.045),
                cardHoverFill: ink.opacity(0.075),
                cardBorder: [ink.opacity(0.075)],
                cardHoverBorder: [ink.opacity(0.13)],
                surfaceInset: Color.black.opacity(0.18),
                primaryText: ink.opacity(0.96),
                secondaryText: ink.opacity(0.72),
                mutedText: ink.opacity(0.52),
                trackFill: ink.opacity(0.10),
                divider: ink.opacity(0.08),
                controlFill: ink.opacity(0.07),
                controlHoverFill: ink.opacity(0.12),
                controlActiveFill: ink.opacity(0.16),
                controlBorder: ink.opacity(0.10),
                tabContainerFill: Color.black.opacity(0.22),
                tabActiveFill: ink.opacity(0.14),
                tabActiveShadow: Color.black.opacity(0.30),
                semanticHealthy: Color(red: 0.30, green: 0.85, blue: 0.60),
                semanticWarning: Color(red: 0.98, green: 0.74, blue: 0.28),
                semanticCritical: Color(red: 1.00, green: 0.40, blue: 0.40),
                accentCyan: Color(red: 0.36, green: 0.78, blue: 0.98),
                logoTrack: ink.opacity(0.16),
                logoCore: .white
            )

        case .frost:
            let ink = Color(red: 0.07, green: 0.09, blue: 0.14)
            return ThemePalette(
                resolved: .frost,
                colorScheme: .light,
                nsAppearanceName: .aqua,
                visualEffectMaterial: .popover,
                windowGradient: [Color(red: 0.98, green: 0.985, blue: 1.0).opacity(0.74), Color(red: 0.94, green: 0.955, blue: 0.975).opacity(0.86)],
                windowBorder: [Color.white.opacity(0.85), ink.opacity(0.10)],
                windowShadow: ink.opacity(0.18),
                cardFill: Color.white.opacity(0.58),
                cardHoverFill: Color.white.opacity(0.80),
                cardBorder: [ink.opacity(0.07)],
                cardHoverBorder: [ink.opacity(0.12)],
                surfaceInset: ink.opacity(0.04),
                primaryText: ink,
                secondaryText: ink.opacity(0.70),
                mutedText: ink.opacity(0.54),
                trackFill: ink.opacity(0.08),
                divider: ink.opacity(0.08),
                controlFill: ink.opacity(0.05),
                controlHoverFill: ink.opacity(0.09),
                controlActiveFill: ink.opacity(0.12),
                controlBorder: ink.opacity(0.10),
                tabContainerFill: ink.opacity(0.06),
                tabActiveFill: Color.white.opacity(0.95),
                tabActiveShadow: ink.opacity(0.12),
                semanticHealthy: Color(red: 0.05, green: 0.58, blue: 0.40),
                semanticWarning: Color(red: 0.80, green: 0.46, blue: 0.02),
                semanticCritical: Color(red: 0.84, green: 0.16, blue: 0.18),
                accentCyan: Color(red: 0.02, green: 0.50, blue: 0.78),
                logoTrack: ink.opacity(0.12),
                logoCore: ink
            )

        case .midnight:
            let ink = Color(red: 0.93, green: 0.95, blue: 1.0)
            let blue = Color(red: 0.55, green: 0.70, blue: 1.0)
            return ThemePalette(
                resolved: .midnight,
                colorScheme: .dark,
                nsAppearanceName: .darkAqua,
                visualEffectMaterial: .hudWindow,
                windowGradient: [Color(red: 0.08, green: 0.11, blue: 0.24).opacity(0.80), Color(red: 0.04, green: 0.05, blue: 0.14).opacity(0.90)],
                windowBorder: [blue.opacity(0.30), blue.opacity(0.10)],
                windowShadow: Color.black.opacity(0.50),
                cardFill: blue.opacity(0.07),
                cardHoverFill: blue.opacity(0.11),
                cardBorder: [blue.opacity(0.12)],
                cardHoverBorder: [blue.opacity(0.20)],
                surfaceInset: Color.black.opacity(0.20),
                primaryText: ink.opacity(0.97),
                secondaryText: ink.opacity(0.74),
                mutedText: Color(red: 0.62, green: 0.70, blue: 0.88),
                trackFill: blue.opacity(0.14),
                divider: blue.opacity(0.12),
                controlFill: blue.opacity(0.10),
                controlHoverFill: blue.opacity(0.16),
                controlActiveFill: blue.opacity(0.22),
                controlBorder: blue.opacity(0.16),
                tabContainerFill: Color.black.opacity(0.24),
                tabActiveFill: blue.opacity(0.24),
                tabActiveShadow: Color.black.opacity(0.30),
                semanticHealthy: Color(red: 0.32, green: 0.88, blue: 0.66),
                semanticWarning: Color(red: 0.99, green: 0.77, blue: 0.32),
                semanticCritical: Color(red: 1.00, green: 0.44, blue: 0.48),
                accentCyan: Color(red: 0.45, green: 0.82, blue: 1.0),
                logoTrack: blue.opacity(0.20),
                logoCore: .white
            )
        }
    }
}

/// SwiftUI vector view of the project's official `assets/logo.svg` (emerald-cyan outer orbital arc,
/// indigo-sky inner orbital arc, and luminous 4-point center core).
struct OrbitHUDLogoVectorView: View {
    var size: CGFloat = 16
    var palette: ThemePalette = .forTheme(.obsidian)

    var body: some View {
        ZStack {
            Circle()
                .stroke(palette.logoTrack, lineWidth: size * 0.11)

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

            OrbitHUDSparkleCoreShape()
                .fill(palette.logoCore)
                .frame(width: size * 0.42, height: size * 0.42)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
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
