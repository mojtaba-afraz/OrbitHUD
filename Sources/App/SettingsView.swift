import SwiftUI
#if canImport(AntigravityUsageCore)
import AntigravityUsageCore
#endif

/// macOS Settings: sidebar navigation + scrollable detail pane.
struct SettingsView: View {
    @ObservedObject var viewModel: UsageViewModel
    @ObservedObject var windowState: SettingsWindowState

    private var palette: ThemePalette {
        ThemePalette.forTheme(viewModel.resolvedTheme)
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 200)

            Rectangle().fill(palette.divider).frame(width: 1)

            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: DS.Space.l) {
                    Text(windowState.selectedTab.title)
                        .font(.system(size: 20, weight: .bold))
                        .foregroundColor(palette.primaryText)
                        .padding(.bottom, DS.Space.xs)

                    Group {
                        switch windowState.selectedTab {
                        case .general:
                            GeneralSettingsTab(viewModel: viewModel, palette: palette)
                        case .providers:
                            ProvidersSettingsTab(viewModel: viewModel, palette: palette)
                        case .accounts:
                            AccountsSettingsTab(viewModel: viewModel, palette: palette)
                        case .appearance:
                            AppearanceSettingsTab(viewModel: viewModel, palette: palette)
                        case .alerts:
                            AlertsShortcutsSettingsTab(viewModel: viewModel, palette: palette)
                        }
                    }
                }
                .padding(.horizontal, 28)
                .padding(.vertical, 24)
                .frame(maxWidth: 640, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(detailBackground.ignoresSafeArea())
        }
        .frame(minWidth: 720, idealWidth: 780, minHeight: 500, idealHeight: 600)
        .environment(\.colorScheme, palette.colorScheme)
    }

    private var detailBackground: Color {
        palette.resolved.isLight ? Color(nsColor: .windowBackgroundColor) : Color(red: 0.085, green: 0.09, blue: 0.11)
    }

    private var sidebarBackground: Color {
        palette.resolved.isLight ? Color(nsColor: .underPageBackgroundColor) : Color(red: 0.06, green: 0.065, blue: 0.08)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: DS.Space.s) {
                OrbitHUDLogoVectorView(size: 22, palette: palette)
                VStack(alignment: .leading, spacing: 0) {
                    Text("OrbitHUD")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(palette.primaryText)
                    Text("v\(viewModel.currentAppVersion)")
                        .font(DS.Font.caption)
                        .foregroundColor(palette.mutedText)
                }
            }
            .padding(.horizontal, DS.Space.s)
            .padding(.bottom, DS.Space.l)

            ForEach(SettingsTab.allCases) { tab in
                sidebarRow(tab)
            }
            Spacer()
        }
        .padding(DS.Space.m)
        .padding(.top, DS.Space.s)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(sidebarBackground.ignoresSafeArea())
    }

    private func sidebarRow(_ tab: SettingsTab) -> some View {
        let isActive = windowState.selectedTab == tab
        return Button {
            windowState.selectedTab = tab
        } label: {
            HStack(spacing: DS.Space.s + 2) {
                Image(systemName: tab.iconName)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(isActive ? palette.semanticHealthy : palette.secondaryText)
                    .frame(width: 18)
                Text(tab.title)
                    .font(.system(size: 13, weight: isActive ? .semibold : .regular))
                    .foregroundColor(palette.primaryText)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, DS.Space.s + 2)
            .frame(height: 30)
            .background(
                RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
                    .fill(isActive ? palette.controlActiveFill : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

// MARK: - Reusable Section Card

private struct SettingsSectionCard<Content: View>: View {
    let title: String
    var subtitle: String? = nil
    let palette: ThemePalette
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(palette.primaryText)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundColor(palette.mutedText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, DS.Space.xs)

            VStack(alignment: .leading, spacing: DS.Space.m) {
                content()
            }
            .padding(DS.Space.m + 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: DS.Radius.surface, style: .continuous)
                    .fill(palette.resolved.isLight ? Color.white.opacity(0.75) : Color.white.opacity(0.04))
                    .overlay(
                        RoundedRectangle(cornerRadius: DS.Radius.surface, style: .continuous)
                            .strokeBorder(palette.divider, lineWidth: 1)
                    )
            )
        }
    }
}

// MARK: - Tab 1: General

private struct GeneralSettingsTab: View {
    @ObservedObject var viewModel: UsageViewModel
    let palette: ThemePalette

    private let modeColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SettingsSectionCard(
                title: "Display Mode",
                subtitle: "Choose where OrbitHUD appears on your Mac.",
                palette: palette
            ) {
                LazyVGrid(columns: modeColumns, spacing: 8) {
                    ForEach(WidgetDisplayMode.allCases) { mode in
                        displayModeCard(mode)
                    }
                }
            }

            if viewModel.displayMode != .menuBarOnly {
                SettingsSectionCard(
                    title: "Widget Behavior",
                    subtitle: "Controls for your on-screen HUD window.",
                    palette: palette
                ) {
                    Toggle(isOn: $viewModel.isCompactMode) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Compact Pill Mode")
                                .font(.system(size: 13))
                            Text("Collapse cards into a slim 52px coding bar.")
                                .font(.system(size: 11))
                                .foregroundColor(palette.mutedText)
                        }
                    }

                    if viewModel.displayMode == .desktopPinned || viewModel.displayMode == .both {
                        Divider().overlay(palette.divider)
                        Toggle(isOn: $viewModel.isDesktopPositionLocked) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Lock Desktop Position")
                                    .font(.system(size: 13))
                                Text("Prevent accidental dragging of the desktop-pinned widget.")
                                    .font(.system(size: 11))
                                    .foregroundColor(palette.mutedText)
                            }
                        }
                    }
                }
            }

            SettingsSectionCard(
                title: "Menu Bar & Sync",
                subtitle: "Configure which metric stays pinned in the menu bar and how often local quotas refresh.",
                palette: palette
            ) {
                HStack {
                    Text("Menu Bar Metric")
                        .font(.system(size: 13))
                        .foregroundColor(palette.primaryText)
                    Spacer()
                    Picker(
                        "Menu Bar Metric",
                        selection: Binding(
                            get: { viewModel.primaryQuotaSelection.storageValue },
                            set: { viewModel.primaryQuotaSelection = PrimaryQuotaSelection(storageValue: $0) }
                        )
                    ) {
                        Text("Lowest per provider").tag(PrimaryQuotaSelection.lowestPerProviderStorageValue)
                        Text("Lowest overall").tag(PrimaryQuotaSelection.autoLowestStorageValue)
                        Divider()
                        ForEach(viewModel.primaryQuotaOptions) { option in
                            Text(option.label).tag(option.id)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 210)
                }

                if !viewModel.primaryQuotaSelection.isPinnedSelection {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Menu Bar Window")
                                .font(.system(size: 13))
                                .foregroundColor(palette.primaryText)
                            Text("Which limit the menu bar numbers follow")
                                .font(.system(size: 11))
                                .foregroundColor(palette.mutedText)
                        }
                        Spacer()
                        Picker("Menu Bar Window", selection: $viewModel.menuBarWindow) {
                            ForEach(MenuBarWindowPreference.allCases) { option in
                                Text(option.label).tag(option)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 210)
                    }
                }

                Divider().overlay(palette.divider)

                VStack(alignment: .leading, spacing: 6) {
                    Text("Refresh Interval")
                        .font(.system(size: 13))
                        .foregroundColor(palette.primaryText)
                    Picker("Refresh Interval", selection: $viewModel.refreshIntervalSeconds) {
                        ForEach(RefreshIntervalPreset.allCases) { preset in
                            Text(preset.label).tag(preset.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
            }

            SettingsSectionCard(
                title: "System & Updates",
                palette: palette
            ) {
                Toggle(
                    "Launch OrbitHUD at Login",
                    isOn: Binding(
                        get: { viewModel.launchAtLogin },
                        set: { viewModel.setLaunchAtLogin($0) }
                    )
                )
                .font(.system(size: 13))

                Divider().overlay(palette.divider)

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("OrbitHUD v\(viewModel.currentAppVersion)")
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundColor(palette.primaryText)
                        Text(updateStatusText)
                            .font(.system(size: 11))
                            .foregroundColor(palette.mutedText)
                    }

                    Spacer()

                    if case .available(let info) = viewModel.updateState {
                        Button("Install v\(info.latestVersion)") {
                            Task { await viewModel.installAvailableUpdate() }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    } else {
                        Button("Check for Updates") {
                            Task { await viewModel.checkForUpdates(userInitiated: true) }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(isUpdateBusy)
                    }
                }
            }
        }
    }

    private func displayModeCard(_ mode: WidgetDisplayMode) -> some View {
        let isSelected = viewModel.displayMode == mode
        return Button {
            viewModel.displayMode = mode
        } label: {
            HStack(spacing: 10) {
                Image(systemName: mode.iconName)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(isSelected ? palette.semanticHealthy : palette.secondaryText)
                    .frame(width: 24)

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(mode.title)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(palette.primaryText)
                    Text(modeSubtitle(mode))
                        .font(.system(size: 11))
                        .foregroundColor(palette.mutedText)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? palette.controlActiveFill : palette.controlFill.opacity(0.6))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(
                                isSelected ? palette.semanticHealthy.opacity(0.7) : palette.controlBorder.opacity(0.5),
                                lineWidth: isSelected ? 1.2 : 0.7
                            )
                    )
            )
        }
        .buttonStyle(.plain)
    }

    private func modeSubtitle(_ mode: WidgetDisplayMode) -> String {
        switch mode {
        case .floatingHUD: return "Always on top"
        case .desktopPinned: return "Pinned to wallpaper"
        case .both: return "Floating + Desktop"
        case .menuBarOnly: return "Menu bar icon only"
        }
    }

    private var isUpdateBusy: Bool {
        switch viewModel.updateState {
        case .checking, .downloading, .verifying, .installing:
            return true
        default:
            return false
        }
    }

    private var updateStatusText: String {
        switch viewModel.updateState {
        case .idle: return "Automatic SHA256-verified updates"
        case .checking: return "Checking GitHub Releases..."
        case .upToDate: return "You're on the latest version"
        case .available(let info): return "Version \(info.latestVersion) is ready"
        case .downloading(_, let pct): return "Downloading update (\(pct)%)..."
        case .verifying: return "Verifying SHA256 checksum..."
        case .installing: return "Installing & relaunching..."
        case .error(let msg, _): return msg
        }
    }
}

// MARK: - Tab 2: Providers

private struct ProvidersSettingsTab: View {
    @ObservedObject var viewModel: UsageViewModel
    let palette: ThemePalette
    @State private var expandedKeyProvider: QuotaProviderID? = nil
    @State private var keyDrafts: [QuotaProviderID: String] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SettingsSectionCard(
                title: "AI Providers (Opt-In)",
                subtitle: "Antigravity connects locally via 127.0.0.1. External providers are strictly opt-in and store optional keys in macOS Keychain.",
                palette: palette
            ) {
                ForEach(Array(viewModel.orderedAllProviders.enumerated()), id: \.element.id) { idx, provider in
                    if idx > 0 {
                        Divider().overlay(palette.divider)
                    }
                    providerRow(provider)
                }
            }

            if viewModel.orderedEnabledProviders.count > 1 {
                SettingsSectionCard(
                    title: "Order",
                    subtitle: "Sets the order of provider tabs and sections in the HUD and menu bar.",
                    palette: palette
                ) {
                    let enabled = viewModel.orderedEnabledProviders
                    ForEach(Array(enabled.enumerated()), id: \.element.id) { idx, provider in
                        if idx > 0 { Divider().overlay(palette.divider) }
                        HStack(spacing: DS.Space.s + 2) {
                            Text("\(idx + 1)")
                                .font(DS.Font.number(12, weight: .medium))
                                .foregroundColor(palette.mutedText)
                                .frame(width: 16)
                            ProviderBadge(providerId: provider.rawValue, size: 22)
                            Text(provider.displayName)
                                .font(.system(size: 13))
                                .foregroundColor(palette.primaryText)
                            Spacer()
                            Button { move(provider, by: -1) } label: { Image(systemName: "chevron.up") }
                                .dsButton(.icon, palette: palette)
                                .disabled(idx == 0)
                                .help("Move up")
                            Button { move(provider, by: 1) } label: { Image(systemName: "chevron.down") }
                                .dsButton(.icon, palette: palette)
                                .disabled(idx == enabled.count - 1)
                                .help("Move down")
                        }
                    }
                }
            }

            if !viewModel.snapshot.quotaGroups.isEmpty {
                SettingsSectionCard(
                    title: "Visible Quota Models",
                    subtitle: "Hide models you don't actively track from your HUD and Compact Pill.",
                    palette: palette
                ) {
                    if !viewModel.hiddenGroupIds.isEmpty {
                        HStack {
                            Spacer()
                            Button("Show All Models") {
                                viewModel.showAllGroups()
                            }
                            .buttonStyle(.link)
                            .font(.system(size: 11, weight: .semibold))
                        }
                    }

                    ForEach(Array(viewModel.snapshot.quotaGroups.enumerated()), id: \.element.id) { idx, group in
                        if idx > 0 {
                            Divider().overlay(palette.divider)
                        }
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
                        .font(.system(size: 11.5, weight: .medium))
                    }
                }
            }
        }
    }

    /// Moves an enabled provider past its enabled neighbour in the full ordering.
    private func move(_ provider: QuotaProviderID, by delta: Int) {
        let enabled = viewModel.orderedEnabledProviders
        guard let pos = enabled.firstIndex(of: provider) else { return }
        let targetPos = pos + delta
        guard enabled.indices.contains(targetPos) else { return }
        var all = viewModel.orderedAllProviders
        guard let from = all.firstIndex(of: provider),
              let to = all.firstIndex(of: enabled[targetPos]) else { return }
        all.swapAt(from, to)
        withAnimation(DS.Motion.standard) { viewModel.providerOrder = all }
    }

    private func providerRow(_ provider: QuotaProviderID) -> some View {
        let isEnabled = viewModel.enabledProviders.contains(provider)
        let hasKey = viewModel.hasManualProviderKey(for: provider)
        let status = viewModel.providerStatuses[provider]
        let isExpanded = expandedKeyProvider == provider

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                ProviderLogoView(providerId: provider.rawValue, size: 15)
                    .frame(width: 26, height: 26)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(UsageWidgetLayout.accentColor(for: provider.rawValue).opacity(0.14))
                    )

                VStack(alignment: .leading, spacing: 1.5) {
                    HStack(spacing: 6) {
                        Text(provider.displayName)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(palette.primaryText)

                        statusPill(isEnabled: isEnabled, status: status, hasKey: hasKey)
                    }

                    Text(authSourceDescription(for: provider))
                        .font(.system(size: 11))
                        .foregroundColor(palette.mutedText)
                }

                Spacer()

                if provider.supportsManualKey {
                    Button(hasKey ? "Key Saved" : "API Key") {
                        withAnimation(.easeOut(duration: 0.15)) {
                            expandedKeyProvider = isExpanded ? nil : provider
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .font(.system(size: 11, weight: .medium))
                }

                Toggle(
                    "",
                    isOn: Binding(
                        get: { isEnabled },
                        set: { _ in viewModel.toggleProvider(provider) }
                    )
                )
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(isEnabled && viewModel.enabledProviders.count <= 1)
            }

            if provider.supportsManualKey && isExpanded {
                HStack(spacing: 6) {
                    SecureField(
                        hasKey ? "Enter new key to replace saved Keychain value..." : provider.keyPlaceholder,
                        text: Binding(
                            get: { keyDrafts[provider] ?? "" },
                            set: { keyDrafts[provider] = $0 }
                        )
                    )
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .font(.system(size: 11, design: .monospaced))

                    Button("Save") {
                        let val = keyDrafts[provider] ?? ""
                        viewModel.saveManualProviderKey(val, for: provider)
                        keyDrafts[provider] = ""
                        expandedKeyProvider = nil
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled((keyDrafts[provider] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    if hasKey {
                        Button {
                            viewModel.saveManualProviderKey("", for: provider)
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 11))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Remove saved \(provider.displayName) key from Keychain")
                    }
                }
                .padding(.leading, 36)
            }
        }
    }

    private func statusPill(isEnabled: Bool, status: ProviderStatusInfo?, hasKey: Bool) -> some View {
        let (label, color): (String, Color) = {
            if !isEnabled {
                return hasKey ? ("Key saved", palette.accentCyan) : ("Off", palette.mutedText)
            }
            switch status?.state {
            case .connected:
                return ("Connected", palette.semanticHealthy)
            case .authRequired:
                return ("Login needed", palette.semanticWarning)
            case .rateLimited:
                return ("Rate limited", palette.semanticWarning)
            case .disconnected:
                return ("Disconnected", palette.mutedText)
            case nil:
                return ("Syncing", palette.mutedText)
            }
        }()

        return Text(label)
            .font(.system(size: 11, weight: .semibold))
            .foregroundColor(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(
                Capsule()
                    .fill(color.opacity(0.14))
            )
    }

    private func authSourceDescription(for provider: QuotaProviderID) -> String {
        switch provider {
        case .antigravity: return "Local Antigravity language server (127.0.0.1)"
        case .claudeCode: return "Reads Claude Code CLI / Keychain session"
        case .codex: return "Reads ~/.codex CLI credentials"
        case .cursor: return "Reads Cursor local DB or optional session token"
        case .githubCopilot: return "Reads GitHub CLI (gh) or optional OAuth token"
        case .openRouter: return "Uses OPENROUTER_API_KEY or Keychain API key"
        case .gemini: return "Reads Gemini CLI OAuth or GEMINI_API_KEY"
        }
    }
}

// MARK: - Tab 3: Appearance

private struct AppearanceSettingsTab: View {
    @ObservedObject var viewModel: UsageViewModel
    let palette: ThemePalette

    private let themeColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SettingsSectionCard(
                title: "Glassmorphic Theme",
                subtitle: "Applies across the Floating HUD, Desktop Widget, Menu Bar Popover, and Settings.",
                palette: palette
            ) {
                LazyVGrid(columns: themeColumns, spacing: 10) {
                    ForEach(HUDTheme.allCases) { theme in
                        themePreviewCard(theme)
                    }
                }
            }

            SettingsSectionCard(
                title: "Layout",
                subtitle: "Size and density of the Floating and Desktop widgets.",
                palette: palette
            ) {
                HStack {
                    Text("Width")
                        .font(.system(size: 13))
                        .foregroundColor(palette.primaryText)
                    Spacer()
                    Picker("Width", selection: $viewModel.widthPreset) {
                        ForEach(HUDWidthPreset.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 240)
                }
                Divider().overlay(palette.divider)
                HStack {
                    Text("Density")
                        .font(.system(size: 13))
                        .foregroundColor(palette.primaryText)
                    Spacer()
                    Picker("Density", selection: $viewModel.density) {
                        ForEach(HUDDensity.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 240)
                }
                Divider().overlay(palette.divider)
                HStack(spacing: DS.Space.m) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Highlight lowest quota")
                            .font(.system(size: 13))
                            .foregroundColor(palette.primaryText)
                        Text("Shows the quota closest to running out as a large summary at the top.")
                            .font(.system(size: 11))
                            .foregroundColor(palette.mutedText)
                    }
                    Spacer()
                    Toggle("Highlight lowest quota", isOn: $viewModel.showHeroSummary)
                        .toggleStyle(.switch)
                        .labelsHidden()
                }
            }

            SettingsSectionCard(
                title: "Window Opacity",
                subtitle: "Adjusts translucency for Floating and Desktop widget windows.",
                palette: palette
            ) {
                HStack(spacing: 10) {
                    Image(systemName: "circle.lefthalf.filled")
                        .font(.system(size: 12))
                        .foregroundColor(palette.secondaryText)

                    Slider(
                        value: $viewModel.windowOpacity,
                        in: 0.45...1.0,
                        step: 0.05,
                        onEditingChanged: { isEditing in
                            if !isEditing {
                                viewModel.persistWindowOpacity()
                            }
                        }
                    )

                    Text("\(Int((viewModel.windowOpacity * 100).rounded()))%")
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(palette.primaryText)
                        .frame(width: 40, alignment: .trailing)
                }

                if viewModel.displayMode == .menuBarOnly {
                    Text("Note: You are currently in Menu Bar Only mode. Switch to Floating or Desktop mode in General to see opacity changes on screen.")
                        .font(.system(size: 11))
                        .foregroundColor(palette.mutedText)
                }
            }
        }
    }

    private func themePreviewCard(_ theme: HUDTheme) -> some View {
        let isSelected = viewModel.selectedTheme == theme
        let previewPalette = ThemePalette.forTheme(
            theme == .auto ? (viewModel.isSystemDarkAppearance ? .obsidian : .frost) : theme.resolved(isSystemDark: true)
        )

        return Button {
            viewModel.selectedTheme = theme
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                // Mini visual glass preview
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: previewPalette.windowGradient,
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(previewPalette.resolved.isLight ? Color.white : Color(red: 0.06, green: 0.07, blue: 0.11))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(previewPalette.windowBorder.first ?? Color.white.opacity(0.25), lineWidth: 0.8)
                        )

                    HStack(spacing: 8) {
                        Circle()
                            .trim(from: 0, to: 0.78)
                            .stroke(previewPalette.semanticHealthy, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .frame(width: 20, height: 20)

                        VStack(alignment: .leading, spacing: 3) {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(previewPalette.primaryText.opacity(0.85))
                                .frame(width: 54, height: 4)
                            RoundedRectangle(cornerRadius: 2)
                                .fill(previewPalette.accentCyan.opacity(0.8))
                                .frame(width: 78, height: 3)
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                }
                .frame(height: 44)

                HStack {
                    Text(theme.title)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(palette.primaryText)
                    Spacer()
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundColor(palette.semanticHealthy)
                    }
                }
            }
            .padding(9)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(isSelected ? palette.controlActiveFill : palette.controlFill.opacity(0.5))
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(
                                isSelected ? palette.semanticHealthy.opacity(0.75) : palette.controlBorder.opacity(0.5),
                                lineWidth: isSelected ? 1.3 : 0.7
                            )
                    )
            )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Tab 4: Alerts & Shortcuts

private struct AlertsShortcutsSettingsTab: View {
    @ObservedObject var viewModel: UsageViewModel
    let palette: ThemePalette

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SettingsSectionCard(
                title: "Smart Quota Alerts",
                subtitle: "Receive native macOS notifications before a quota runs out or when it resets to 100%.",
                palette: palette
            ) {
                Toggle("Enable Smart Quota Alerts", isOn: $viewModel.quotaAlertsEnabled)
                    .font(.system(size: 13))

                if viewModel.quotaAlertsEnabled {
                    Divider().overlay(palette.divider)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Low Quota Threshold")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(palette.primaryText)

                        Picker("Low Quota Threshold", selection: $viewModel.lowQuotaAlertThreshold) {
                            ForEach(QuotaAlertConfig.thresholdPresets, id: \.self) { pct in
                                Text("\(pct)%").tag(pct)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }

                    Toggle("Notify when quota resets to 100%", isOn: $viewModel.notifyOnQuotaReset)
                        .font(.system(size: 11.5, weight: .medium))
                }
            }

            SettingsSectionCard(
                title: "Global Keyboard Shortcuts",
                subtitle: "System-wide Carbon hotkeys that work without Accessibility permissions.",
                palette: palette
            ) {
                hotkeyRow(
                    title: "Show / Hide HUD",
                    subtitle: "Quickly toggle the Floating or Desktop widget",
                    status: viewModel.hotkeyStatuses[.toggleVisibility],
                    selection: $viewModel.toggleVisibilityHotkey,
                    presets: GlobalHotkeyPreset.presets(for: .toggleVisibility)
                )

                Divider().overlay(palette.divider)

                hotkeyRow(
                    title: "Toggle Compact Pill",
                    subtitle: "Switch between full Bento cards and 52px Pill",
                    status: viewModel.hotkeyStatuses[.toggleCompactLayout],
                    selection: $viewModel.toggleCompactHotkey,
                    presets: GlobalHotkeyPreset.presets(for: .toggleCompactLayout)
                )
            }
        }
    }

    private func hotkeyRow(
        title: String,
        subtitle: String,
        status: GlobalHotkeyStatus?,
        selection: Binding<GlobalHotkeyPreset>,
        presets: [GlobalHotkeyPreset]
    ) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1.5) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(palette.primaryText)

                    hotkeyStatusBadge(status)
                }
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundColor(palette.mutedText)
            }

            Spacer()

            Picker(title, selection: selection) {
                ForEach(presets) { preset in
                    Text(preset.displayLabel).tag(preset)
                }
            }
            .labelsHidden()
            .frame(width: 110)
        }
    }

    @ViewBuilder
    private func hotkeyStatusBadge(_ status: GlobalHotkeyStatus?) -> some View {
        let (text, color): (String, Color) = {
            switch status {
            case .registered: return ("Active", palette.semanticHealthy)
            case .conflict: return ("In use", palette.semanticWarning)
            case .disabled, .none: return ("Off", palette.mutedText)
            }
        }()

        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundColor(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(Capsule().fill(color.opacity(0.14)))
    }
}

// MARK: - Tab 3: Accounts

private struct AccountsSettingsTab: View {
    @ObservedObject var viewModel: UsageViewModel
    let palette: ThemePalette

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SettingsSectionCard(
                title: "Antigravity Account Switcher (Opt-In)",
                subtitle: "Switch between multiple Google Antigravity accounts without losing chat history or workspaces. Backup sessions are stored encrypted in macOS Keychain.",
                palette: palette
            ) {
                Toggle(
                    isOn: Binding(
                        get: { viewModel.accountSwitcherEnabled },
                        set: { viewModel.setAccountSwitcherEnabled($0) }
                    )
                ) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Enable Antigravity Account Switcher")
                            .font(.system(size: 12, weight: .semibold))
                        Text("Reads and updates your local Antigravity Keychain item only when enabled.")
                            .font(.system(size: 11))
                            .foregroundColor(palette.mutedText)
                    }
                }
            }

            if viewModel.accountSwitcherEnabled {
                if viewModel.isAwaitingNewAccountLogin {
                    SettingsSectionCard(title: "Waiting for New Sign-In", palette: palette) {
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text("Sign in with your next Google account inside Antigravity. OrbitHUD will automatically detect and encrypt it into your vault.")
                                .font(.system(size: 11))
                                .foregroundColor(palette.secondaryText)
                            Spacer()
                            Button("Cancel") {
                                viewModel.cancelAddAccountFlow()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }

                if let err = viewModel.accountSwitcherError {
                    SettingsSectionCard(title: "Account Switcher Notice", palette: palette) {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundColor(palette.semanticWarning)
                                Text(err)
                                    .font(.system(size: 11))
                                    .foregroundColor(palette.primaryText)
                                Spacer()
                                Button("Dismiss") { viewModel.clearAccountBannerMessages() }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                            }
                            if viewModel.pendingRestartAction != nil {
                                HStack {
                                    Spacer()
                                    RestartAntigravityButtonView(viewModel: viewModel, palette: palette)
                                }
                            }
                        }
                    }
                } else if let notice = viewModel.accountSwitcherNotice {
                    SettingsSectionCard(title: "Account Switcher", palette: palette) {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundColor(palette.semanticHealthy)
                                Text(notice)
                                    .font(.system(size: 11))
                                    .foregroundColor(palette.primaryText)
                                Spacer()
                                Button("Dismiss") { viewModel.clearAccountBannerMessages() }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                            }
                            if viewModel.pendingRestartAction != nil {
                                HStack {
                                    Spacer()
                                    RestartAntigravityButtonView(viewModel: viewModel, palette: palette)
                                }
                            }
                        }
                    }
                }

                SettingsSectionCard(
                    title: "Saved Accounts",
                    subtitle: "Active account is queried live; inactive accounts show their latest stored quota snapshot and automatically project expired reset windows.",
                    palette: palette
                ) {
                    HStack(spacing: 8) {
                        Button {
                            Task { await viewModel.snapshotCurrentAccount() }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "camera")
                                Text("Snapshot Current")
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(viewModel.isSwitchingAccount)

                        Button {
                            Task { await viewModel.beginAddAccountFlow() }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "person.badge.plus")
                                Text("Add Account")
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(palette.semanticHealthy)
                        .controlSize(.small)
                        .disabled(viewModel.isSwitchingAccount || viewModel.isAwaitingNewAccountLogin)

                        Spacer()
                    }

                    if viewModel.savedAccounts.isEmpty {
                        Text("No saved profiles yet. Click \"Snapshot Current\" while signed into Antigravity.")
                            .font(.system(size: 11))
                            .foregroundColor(palette.mutedText)
                            .padding(.top, 4)
                    } else {
                        let now = Date()
                        let ordered = viewModel.sortedSavedAccounts(relativeTo: now)
                        let bestId = viewModel.bestAccountId(relativeTo: now)
                        ForEach(ordered) { profile in
                            AccountProfileCardView(
                                profile: profile,
                                isBestRecommended: profile.id == bestId,
                                viewModel: viewModel,
                                palette: palette,
                                compact: false
                            )
                        }
                    }
                }

                SettingsSectionCard(
                    title: "Smart Switch & Automation",
                    subtitle: "Optionally suggest or trigger a switch when your active 5-hour quota drops low and a ready backup account has >15% 5h and >10% weekly remaining.",
                    palette: palette
                ) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Mode")
                            .font(.system(size: 13))
                            .foregroundColor(palette.primaryText)
                        Picker("Smart Switch Mode", selection: $viewModel.accountSwitchMode) {
                            ForEach(AccountSwitchMode.allCases) { mode in
                                Text(mode.title).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()

                        Text(viewModel.accountSwitchMode.subtitle)
                            .font(.system(size: 11))
                            .foregroundColor(palette.mutedText)
                    }

                    if viewModel.accountSwitchMode != .off {
                        Divider().overlay(palette.divider)

                        HStack {
                            Text("5h Trigger Threshold")
                                .font(.system(size: 13))
                                .foregroundColor(palette.primaryText)
                            Spacer()
                            Picker("Threshold", selection: $viewModel.accountSwitchThresholdPercent) {
                                ForEach([5, 10, 15], id: \.self) { pct in
                                    Text("\(pct)%").tag(pct)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(width: 180)
                        }
                    }
                }
            }
        }
    }
}
