import SwiftUI
import AppKit
#if canImport(AntigravityUsageCore)
import AntigravityUsageCore
#endif

/// Compact update notice shown in the HUD and the menu bar popover while an update is
/// available, downloading, verifying, installing, or failed.
struct UpdateBannerView: View {
    @ObservedObject var viewModel: UsageViewModel

    private var palette: ThemePalette { ThemePalette.forTheme(viewModel.resolvedTheme) }

    var body: some View {
        if viewModel.isUpdateBannerVisible {
            content
        }
    }

    private func icon(_ name: String, _ color: Color) -> some View {
        Image(systemName: name)
            .font(.system(size: 14, weight: .semibold))
            .foregroundColor(color)
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.updateState {
        case .available(let info):
            DSBanner(
                title: "OrbitHUD \(info.latestVersion) is available",
                message: "You're on \(viewModel.currentAppVersion)",
                tint: palette.semanticHealthy,
                palette: palette,
                onDismiss: { viewModel.dismissUpdateBanner() },
                leading: { icon("arrow.down.circle.fill", palette.semanticHealthy) },
                actions: {
                    Button("Update") { Task { await viewModel.installAvailableUpdate() } }
                        .dsButton(.primary, palette: palette)
                }
            )

        case .downloading(let version, let progress):
            let clamped = min(max(progress, 0), 100)
            DSBanner(
                title: "Downloading \(version)…",
                tint: palette.accentCyan,
                palette: palette,
                leading: { icon("arrow.down.circle", palette.accentCyan) },
                actions: {
                    HStack(spacing: DS.Space.s) {
                        DSMeter(fraction: Double(clamped) / 100, height: 4, palette: palette, color: palette.accentCyan)
                            .frame(width: 70)
                        Text("\(clamped)%")
                            .font(DS.Font.number(11, weight: .semibold))
                            .foregroundColor(palette.secondaryText)
                            .frame(width: 34, alignment: .trailing)
                    }
                }
            )

        case .verifying(let version):
            DSBanner(
                title: "Verifying \(version)…",
                message: "Checking SHA256 signature",
                tint: palette.accentCyan,
                palette: palette,
                leading: { ProgressView().controlSize(.small) }
            )

        case .installing(let version):
            DSBanner(
                title: "Installing \(version)…",
                message: "OrbitHUD will relaunch automatically",
                tint: palette.accentCyan,
                palette: palette,
                leading: { ProgressView().controlSize(.small) }
            )

        case .error(let message, let releaseURL):
            DSBanner(
                title: "Update failed",
                message: message,
                tint: palette.semanticWarning,
                palette: palette,
                onDismiss: { viewModel.dismissUpdateBanner() },
                leading: { icon("exclamationmark.triangle.fill", palette.semanticWarning) },
                actions: {
                    if let releaseURL {
                        Button("Open Release") { NSWorkspace.shared.open(releaseURL) }
                            .dsButton(.secondary, palette: palette)
                    }
                }
            )

        case .idle, .checking, .upToDate:
            EmptyView()
        }
    }
}
