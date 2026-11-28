import SwiftUI
import AppKit
#if canImport(AntigravityUsageCore)
import AntigravityUsageCore
#endif

/// Menu Bar popover that displays the exact same live Glassmorphism Usage Bento cards
/// at the top, followed by widget display controls.
struct MenuBarControlView: View {
    @ObservedObject var viewModel: UsageViewModel
    @State private var showKeyConfig: Bool = false
    @State private var keyDrafts: [QuotaProviderID: String] = [:]

    private let providerColumns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            // Top Header
            HStack(spacing: 7) {
                OrbitHUDLogoVectorView(size: 16)

                Text("OrbitHUD")
                    .font(.system(size: 13, weight: .bold, design: .rounded))

                Circle()
                    .fill(
                        viewModel.snapshot.isLanguageServerConnected
                            ? Color(red: 0.24, green: 0.86, blue: 0.58)
                            : Color.white.opacity(0.35)
                    )
                    .frame(width: 6, height: 6)

                Spacer()

                Button {
                    Task { await viewModel.refreshNow(forceExternal: true) }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10, weight: .semibold))
                        Text("Refresh")
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                    }
                }
                .controlSize(.small)
            }

            // Update Banner (when available / downloading / error)
            if viewModel.isUpdateBannerVisible {
                UpdateBannerView(viewModel: viewModel)
            }

            // Full Usage Bento Cards (Dynamic models)
            if viewModel.enabledProviders.count > 1 {
                ProviderFilterBarView(viewModel: viewModel)
            }
            QuotaBentoContentListView(viewModel: viewModel, cardNamespace: "menubar")

            if viewModel.isAnalyticsDrawerOpen {
                AnalyticsDrawerView(viewModel: viewModel, cardNamespace: "menubar")
            }

            Divider().overlay(Color.white.opacity(0.12))

            // Multi-Provider Mode (Opt-in)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Providers")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundColor(.secondary)
                    Spacer()
                    Button(showKeyConfig ? "Hide Keys" : "API Keys") {
                        withAnimation(.easeOut(duration: 0.15)) {
                            showKeyConfig.toggle()
                        }
                    }
                    .buttonStyle(.link)
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                }

                LazyVGrid(columns: providerColumns, alignment: .leading, spacing: 5) {
                    ForEach(QuotaProviderID.allCases) { provider in
                        Toggle(
                            isOn: Binding(
                                get: { viewModel.enabledProviders.contains(provider) },
                                set: { _ in viewModel.toggleProvider(provider) }
                            )
                        ) {
                            HStack(spacing: 4) {
                                ProviderLogoView(providerId: provider.rawValue, size: 10)
                                Text(provider.displayName)
                                    .font(.system(size: 10.5, design: .rounded))
                                    .lineLimit(1)
                            }
                        }
                        .disabled(viewModel.enabledProviders.contains(provider) && viewModel.enabledProviders.count <= 1)
                    }
                }

                if showKeyConfig {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Optional Keys (Stored in macOS Keychain)")
                            .font(.system(size: 9.5, weight: .medium, design: .rounded))
                            .foregroundColor(.secondary)

                        ForEach(QuotaProviderID.allCases.filter(\.supportsManualKey)) { provider in
                            HStack(spacing: 5) {
                                SecureField(
                                    viewModel.hasManualProviderKey(for: provider)
                                        ? "\(provider.shortTabName): Saved in Keychain"
                                        : provider.keyPlaceholder,
                                    text: Binding(
                                        get: { keyDrafts[provider] ?? "" },
                                        set: { keyDrafts[provider] = $0 }
                                    )
                                )
                                .textFieldStyle(.roundedBorder)
                                .controlSize(.small)
                                .font(.system(size: 10, design: .monospaced))

                                Button("Save") {
                                    let val = keyDrafts[provider] ?? ""
                                    viewModel.saveManualProviderKey(val, for: provider)
                                    keyDrafts[provider] = ""
                                }
                                .controlSize(.small)
                                .disabled((keyDrafts[provider] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                                if viewModel.hasManualProviderKey(for: provider) {
                                    Button {
                                        viewModel.saveManualProviderKey("", for: provider)
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.system(size: 9.5))
                                    }
                                    .buttonStyle(.borderless)
                                    .help("Remove saved \(provider.displayName) key")
                                }
                            }
                        }
                    }
                    .padding(.top, 3)
                }
            }

            if !viewModel.snapshot.quotaGroups.isEmpty {
                Divider().overlay(Color.white.opacity(0.12))

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Visible Models")
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundColor(.secondary)
                        Spacer()
                        if !viewModel.hiddenGroupIds.isEmpty {
                            Button("Show All") {
                                viewModel.showAllGroups()
                            }
                            .buttonStyle(.link)
                            .font(.system(size: 10.5, weight: .medium, design: .rounded))
                        }
                    }

                    ForEach(viewModel.snapshot.quotaGroups) { group in
                        let prefix = viewModel.enabledProviders.count > 1
                            ? "[\(UsageWidgetLayout.shortBadge(for: group.providerId))] "
                            : ""
                        Toggle(
                            "\(prefix)\(group.displayName)",
                            isOn: Binding(
                                get: { viewModel.isGroupVisible(group.id) },
                                set: { _ in viewModel.toggleGroupVisibility(group.id) }
                            )
                        )
                        .font(.system(size: 11, design: .rounded))
                    }
                }
            }

            Divider().overlay(Color.white.opacity(0.12))

            // Quick Widget Controls
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Widget Mode")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundColor(.secondary)
                    Spacer()
                    Picker("Mode", selection: $viewModel.displayMode) {
                        ForEach(WidgetDisplayMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 155)
                }

                HStack {
                    Text("Theme")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundColor(.secondary)
                    Spacer()
                    Picker("Theme", selection: $viewModel.selectedTheme) {
                        ForEach(HUDTheme.allCases) { theme in
                            Text(theme.title).tag(theme)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 155)
                }

                if viewModel.isHudHiddenByHotkey {
                    HStack {
                        Text("HUD hidden via shortcut")
                            .font(.system(size: 10.5, design: .rounded))
                            .foregroundColor(.secondary)
                        Spacer()
                        Button("Show HUD") {
                            viewModel.toggleHUDVisibilityByHotkey()
                        }
                        .buttonStyle(.link)
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    }
                }

                HStack {
                    Text("Refresh Interval")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundColor(.secondary)
                    Spacer()
                    Picker("Refresh Interval", selection: $viewModel.refreshIntervalSeconds) {
                        ForEach(RefreshIntervalPreset.allCases) { preset in
                            Text(preset.label).tag(preset.rawValue)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 155)
                }

                HStack {
                    Text("Menu Bar Metric")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundColor(.secondary)
                    Spacer()
                    Picker(
                        "Menu Bar Metric",
                        selection: Binding(
                            get: { viewModel.primaryQuotaSelection.storageValue },
                            set: { viewModel.primaryQuotaSelection = PrimaryQuotaSelection(storageValue: $0) }
                        )
                    ) {
                        Text("Auto (Lowest)").tag(PrimaryQuotaSelection.autoLowestStorageValue)
                        ForEach(viewModel.primaryQuotaOptions) { option in
                            Text(option.label).tag(option.id)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 155)
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text("Global Shortcuts")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundColor(.secondary)

                    HStack(spacing: 6) {
                        Text("Show / Hide")
                            .font(.system(size: 10.5, design: .rounded))
                            .foregroundColor(.secondary)
                        if viewModel.hotkeyStatuses[.toggleVisibility] == .conflict {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 9.5))
                                .foregroundColor(Color(red: 0.98, green: 0.72, blue: 0.22))
                                .help("Shortcut already in use by another app")
                        }
                        Spacer()
                        Picker("Show / Hide HUD", selection: $viewModel.toggleVisibilityHotkey) {
                            ForEach(GlobalHotkeyPreset.presets(for: .toggleVisibility)) { preset in
                                Text(preset.displayLabel).tag(preset)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 96)
                        .controlSize(.small)
                    }

                    HStack(spacing: 6) {
                        Text("Compact Pill")
                            .font(.system(size: 10.5, design: .rounded))
                            .foregroundColor(.secondary)
                        if viewModel.hotkeyStatuses[.toggleCompactLayout] == .conflict {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 9.5))
                                .foregroundColor(Color(red: 0.98, green: 0.72, blue: 0.22))
                                .help("Shortcut already in use by another app")
                        }
                        Spacer()
                        Picker("Toggle Compact Pill", selection: $viewModel.toggleCompactHotkey) {
                            ForEach(GlobalHotkeyPreset.presets(for: .toggleCompactLayout)) { preset in
                                Text(preset.displayLabel).tag(preset)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 96)
                        .controlSize(.small)
                    }
                }

                HStack(spacing: 14) {
                    Toggle("Compact Pill", isOn: $viewModel.isCompactMode)
                        .font(.system(size: 11, design: .rounded))
                    Toggle("Lock Desktop", isOn: $viewModel.isDesktopPositionLocked)
                        .font(.system(size: 11, design: .rounded))
                }

                Toggle(
                    "Launch at Login",
                    isOn: Binding(
                        get: { viewModel.launchAtLogin },
                        set: { viewModel.setLaunchAtLogin($0) }
                    )
                )
                .font(.system(size: 11, design: .rounded))

                VStack(alignment: .leading, spacing: 6) {
                    Toggle("Smart Quota Alerts", isOn: $viewModel.quotaAlertsEnabled)
                        .font(.system(size: 11, design: .rounded))

                    if viewModel.quotaAlertsEnabled {
                        HStack(spacing: 8) {
                            Text("Low at")
                                .font(.system(size: 10.5, design: .rounded))
                                .foregroundColor(.secondary)

                            Picker("Threshold", selection: $viewModel.lowQuotaAlertThreshold) {
                                ForEach(QuotaAlertConfig.thresholdPresets, id: \.self) { pct in
                                    Text("\(pct)%").tag(pct)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 68)
                            .controlSize(.small)

                            Spacer()

                            Toggle("Reset (100%)", isOn: $viewModel.notifyOnQuotaReset)
                                .font(.system(size: 10.5, design: .rounded))
                        }
                        .padding(.leading, 18)
                    }
                }

                HStack(spacing: 8) {
                    Text("Opacity")
                        .font(.system(size: 11, design: .rounded))
                        .foregroundColor(.secondary)
                    Slider(value: $viewModel.windowOpacity, in: 0.45...1.0, step: 0.05)
                    Text("\(Int(viewModel.windowOpacity * 100))%")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundColor(.secondary)
                        .frame(width: 34, alignment: .trailing)
                }
            }

            Divider().overlay(Color.white.opacity(0.12))

            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Button {
                        withAnimation(.easeOut(duration: 0.15)) {
                            viewModel.isAnalyticsDrawerOpen.toggle()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "chart.bar.xaxis")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text("Today: \(TokenFormatter.format(viewModel.snapshot.tokenUsage.todayTotalTokens)) tokens")
                                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                            Image(systemName: viewModel.isAnalyticsDrawerOpen ? "chevron.up" : "chevron.down")
                                .font(.system(size: 8.5, weight: .semibold))
                        }
                        .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Toggle Burn Rate & 7-Day Token Analytics Drawer")

                    HStack(spacing: 6) {
                        Text("v\(viewModel.currentAppVersion)")
                            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                            .foregroundColor(.secondary.opacity(0.75))

                        Button {
                            Task { await viewModel.checkForUpdates(userInitiated: true) }
                        } label: {
                            switch viewModel.updateState {
                            case .checking:
                                Text("Checking...")
                            case .upToDate:
                                Text("Up to date")
                            default:
                                Text("Check for Updates")
                            }
                        }
                        .buttonStyle(.link)
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .disabled({
                            switch viewModel.updateState {
                            case .checking, .downloading, .verifying, .installing:
                                return true
                            default:
                                return false
                            }
                        }())
                    }
                }
                Spacer()
                Button("Quit") {
                    NSApplication.shared.terminate(nil)
                }
                .buttonStyle(.borderedProminent)
                .tint(Color(red: 1.0, green: 0.32, blue: 0.32).opacity(0.85))
                .controlSize(.small)
            }
        }
        .padding(14)
        .frame(width: 356)
        .environment(\.colorScheme, ThemePalette.forTheme(viewModel.resolvedTheme).colorScheme)
        .onAppear {
            viewModel.refreshLaunchAtLoginStatus()
            Task { await viewModel.refreshNow() }
        }
    }
}
