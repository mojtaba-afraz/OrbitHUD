import SwiftUI
#if canImport(AntigravityUsageCore)
import AntigravityUsageCore
#endif

/// OrbitHUD design tokens ("Instrument Glass").
/// Every spacing, radius, type size and motion curve used by the UI comes from here —
/// views must not invent ad-hoc numbers.
enum DS {
    /// 4pt spacing grid.
    enum Space {
        static let xxs: CGFloat = 2
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 20
    }

    /// Three radii only: controls, surfaces, windows.
    enum Radius {
        static let control: CGFloat = 8
        static let surface: CGFloat = 12
        static let window: CGFloat = 20
    }

    /// Five-step type scale. Nothing smaller than `caption` (11pt).
    enum Font {
        static let caption = SwiftUI.Font.system(size: 11, weight: .medium)
        static let captionStrong = SwiftUI.Font.system(size: 11, weight: .semibold)
        static let body = SwiftUI.Font.system(size: 12.5, weight: .regular)
        static let bodyStrong = SwiftUI.Font.system(size: 12.5, weight: .semibold)
        static let title = SwiftUI.Font.system(size: 14, weight: .semibold)
        static let headline = SwiftUI.Font.system(size: 17, weight: .semibold)
        static let display = SwiftUI.Font.system(size: 30, weight: .semibold, design: .rounded)

        /// Numeric variant of a size: tabular digits so values never jitter.
        static func number(_ size: CGFloat, weight: SwiftUI.Font.Weight = .semibold) -> SwiftUI.Font {
            .system(size: size, weight: weight).monospacedDigit()
        }
    }

    enum Motion {
        static let quick = Animation.easeOut(duration: 0.14)
        static let standard = Animation.spring(response: 0.32, dampingFraction: 0.86)
        static let value = Animation.easeInOut(duration: 0.45)
    }

    /// Row metrics that depend on the user's density preference.
    struct Metrics {
        let rowVerticalPadding: CGFloat
        let sectionSpacing: CGFloat
        let rowSpacing: CGFloat
        let contentPadding: CGFloat
        let heroRingSize: CGFloat

        static func forDensity(_ density: HUDDensity) -> Metrics {
            switch density {
            case .comfortable:
                return Metrics(rowVerticalPadding: 8, sectionSpacing: 12, rowSpacing: 2, contentPadding: 14, heroRingSize: 64)
            case .compact:
                return Metrics(rowVerticalPadding: 5, sectionSpacing: 8, rowSpacing: 0, contentPadding: 12, heroRingSize: 54)
            }
        }
    }
}

private struct DSMetricsKey: EnvironmentKey {
    static let defaultValue = DS.Metrics.forDensity(.comfortable)
}

extension EnvironmentValues {
    var dsMetrics: DS.Metrics {
        get { self[DSMetricsKey.self] }
        set { self[DSMetricsKey.self] = newValue }
    }
}

/// Short, consistent window names used everywhere ("5h", "Week", "Day", "Month").
enum DSWindowName {
    static func short(_ window: String) -> String {
        switch window.lowercased() {
        case "5h", "5hr", "five_hour": return "5h"
        case "weekly": return "Week"
        case "daily": return "Day"
        case "monthly": return "Month"
        default: return window.isEmpty ? "Limit" : window
        }
    }
}
