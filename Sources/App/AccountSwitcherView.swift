import SwiftUI
#if canImport(AntigravityUsageCore)
import AntigravityUsageCore
#endif

/// Shared compact button that gracefully restarts Antigravity Desktop and applies any staged
/// account switch or clean new-account sign-in between quit and relaunch.
struct RestartAntigravityButtonView: View {
    @ObservedObject var viewModel: UsageViewModel
    let palette: ThemePalette

    var body: some View {
        Button {
            Task { await viewModel.restartAntigravityToApplyPendingAction() }
        } label: {
            HStack(spacing: 4) {
                if viewModel.isRestartingAntigravity {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 9.5, weight: .semibold))
                }
                Text(viewModel.isRestartingAntigravity ? "Restarting..." : "Restart Antigravity")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
            }
        }
        .buttonStyle(.borderedProminent)
        .tint(palette.semanticHealthy)
        .controlSize(.mini)
        .disabled(viewModel.isRestartingAntigravity)
    }
}

/// Reusable 1-click Smart Switch / Pending Restart banner shown when a switch or sign-in
/// requires restarting Antigravity, or when active 5h quota drops below threshold.
struct SmartSwitchBannerView: View {
    @ObservedObject var viewModel: UsageViewModel
    let palette: ThemePalette

    var body: some View {
        if let pending = viewModel.pendingRestartAction {
            HStack(spacing: 8) {
                Image(systemName: "arrow.clockwise.circle.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(palette.semanticWarning)

                VStack(alignment: .leading, spacing: 1) {
                    Text(pendingTitle(pending))
                        .font(.system(size: 10.5, weight: .bold, design: .rounded))
                        .foregroundColor(palette.primaryText)
                        .lineLimit(1)
                    Text("Restart Antigravity to apply")
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundColor(palette.secondaryText)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                RestartAntigravityButtonView(viewModel: viewModel, palette: palette)

                Button {
                    viewModel.clearAccountBannerMessages()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(palette.mutedText)
                }
                .buttonStyle(.plain)
                .help("Dismiss")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(palette.semanticWarning.opacity(0.12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(palette.semanticWarning.opacity(0.45), lineWidth: 0.8)
                    )
            )
        } else if let target = viewModel.suggestedSwitchTarget {
            let pct = target.effectiveFiveHourPercent()
            HStack(spacing: 8) {
                AccountAvatarView(
                    iconName: target.iconName ?? "arrow.triangle.2.circlepath",
                    iconColor: target.iconColor ?? AccountColorPreset.amber.rawValue,
                    initials: target.displayInitials,
                    isActive: false,
                    size: 22,
                    palette: palette
                )

                VStack(alignment: .leading, spacing: 1) {
                    Text("5h quota low")
                        .font(.system(size: 10.5, weight: .bold, design: .rounded))
                        .foregroundColor(palette.primaryText)
                    Text("Switch to \(target.label) (\(pct)% 5h)")
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundColor(palette.secondaryText)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Button {
                    Task { await viewModel.switchToAccount(id: target.id) }
                } label: {
                    Text(viewModel.isSwitchingAccount ? "Switching..." : "Switch")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                }
                .buttonStyle(.borderedProminent)
                .tint(palette.semanticHealthy)
                .controlSize(.mini)
                .disabled(viewModel.isSwitchingAccount)

                Button {
                    viewModel.dismissSuggestedSwitch()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(palette.mutedText)
                }
                .buttonStyle(.plain)
                .help("Dismiss suggestion")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(palette.semanticWarning.opacity(0.12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(palette.semanticWarning.opacity(0.45), lineWidth: 0.8)
                    )
            )
        }
    }

    private func pendingTitle(_ action: PendingAntigravityRestartAction) -> String {
        switch action {
        case .switchToProfile(_, let label):
            return "Switch staged: \(label)"
        case .addNewAccount:
            return "Ready for new sign-in"
        }
    }
}

/// Resolves a stored `AccountColorPreset` key into a theme-aware `Color`.
enum AccountAvatarStyle {
    static func color(for key: String?, isActive: Bool, palette: ThemePalette) -> Color {
        if let key, let preset = AccountColorPreset(rawValue: key) {
            switch preset {
            case .emerald: return palette.semanticHealthy
            case .cyan: return palette.accentCyan
            case .indigo: return Color(red: 0.48, green: 0.52, blue: 0.98)
            case .amber: return palette.semanticWarning
            case .rose: return Color(red: 0.98, green: 0.42, blue: 0.54)
            case .slate: return palette.secondaryText
            }
        }
        return isActive ? palette.semanticHealthy : palette.secondaryText
    }

    static func initials(from label: String, email: String = "") -> String {
        let cleaned = label.trimmingCharacters(in: .whitespacesAndNewlines)
        if let first = cleaned.first {
            return String(first).uppercased()
        }
        let emailClean = email.trimmingCharacters(in: .whitespacesAndNewlines)
        if let first = emailClean.first {
            return String(first).uppercased()
        }
        return "A"
    }
}

/// Reusable circular avatar badge showing either the user's chosen SF Symbol icon or initials.
struct AccountAvatarView: View {
    let iconName: String?
    let iconColor: String?
    let initials: String
    let isActive: Bool
    var size: CGFloat = 28
    let palette: ThemePalette

    var body: some View {
        let hasCustomColor = (iconColor != nil && AccountColorPreset(rawValue: iconColor!) != nil)
        let accent = AccountAvatarStyle.color(for: iconColor, isActive: isActive, palette: palette)

        ZStack {
            Circle()
                .fill(
                    hasCustomColor || isActive
                        ? accent.opacity(isActive ? 0.22 : 0.16)
                        : palette.controlFill
                )
                .overlay(
                    Circle()
                        .strokeBorder(
                            (hasCustomColor || isActive)
                                ? accent.opacity(isActive ? 0.85 : 0.48)
                                : palette.controlBorder.opacity(0.5),
                            lineWidth: isActive ? 1.2 : 0.8
                        )
                )
                .frame(width: size, height: size)

            if let iconName, !iconName.isEmpty {
                Image(systemName: iconName)
                    .font(.system(size: size * 0.45, weight: .semibold))
                    .foregroundColor((hasCustomColor || isActive) ? accent : palette.primaryText)
            } else {
                Text(initials)
                    .font(.system(size: size * 0.43, weight: .bold, design: .rounded))
                    .foregroundColor((hasCustomColor || isActive) ? accent : palette.primaryText)
            }
        }
    }
}

/// Compact popover for editing an account's display name, preset icon, and accent color.
struct AccountAppearancePopoverView: View {
    let profile: AntigravityAccountProfile
    @ObservedObject var viewModel: UsageViewModel
    let palette: ThemePalette
    @Binding var isPresented: Bool

    @State private var labelDraft: String
    @State private var selectedIcon: String?
    @State private var selectedColor: String?

    init(
        profile: AntigravityAccountProfile,
        viewModel: UsageViewModel,
        palette: ThemePalette,
        isPresented: Binding<Bool>
    ) {
        self.profile = profile
        self.viewModel = viewModel
        self.palette = palette
        self._isPresented = isPresented
        _labelDraft = State(initialValue: profile.label)
        _selectedIcon = State(initialValue: profile.iconName)
        _selectedColor = State(initialValue: profile.iconColor)
    }

    private let iconColumns = Array(repeating: GridItem(.fixed(26), spacing: 6), count: 8)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                AccountAvatarView(
                    iconName: selectedIcon,
                    iconColor: selectedColor,
                    initials: AccountAvatarStyle.initials(from: labelDraft, email: profile.email),
                    isActive: profile.isActive,
                    size: 28,
                    palette: palette
                )

                VStack(alignment: .leading, spacing: 1) {
                    Text("Customize Account")
                        .font(.system(size: 11.5, weight: .bold, design: .rounded))
                        .foregroundColor(palette.primaryText)
                    Text(profile.email)
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundColor(palette.mutedText)
                        .lineLimit(1)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Display Name")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundColor(palette.secondaryText)
                TextField("Account name", text: $labelDraft)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5, weight: .medium, design: .rounded))
                    .onSubmit { saveChanges() }
            }

            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("Icon")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundColor(palette.secondaryText)
                    Spacer()
                    Button("Initials") {
                        selectedIcon = nil
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    .foregroundColor(selectedIcon == nil ? palette.semanticHealthy : palette.mutedText)
                }

                LazyVGrid(columns: iconColumns, spacing: 6) {
                    ForEach(AccountIconPreset.allCases) { preset in
                        let isSelected = selectedIcon == preset.rawValue
                        let tint = AccountAvatarStyle.color(for: selectedColor, isActive: profile.isActive, palette: palette)
                        Button {
                            selectedIcon = preset.rawValue
                        } label: {
                            Image(systemName: preset.rawValue)
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundColor(isSelected ? tint : palette.secondaryText)
                                .frame(width: 26, height: 26)
                                .background(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(isSelected ? tint.opacity(0.20) : palette.controlFill)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                .strokeBorder(
                                                    isSelected ? tint.opacity(0.85) : palette.controlBorder.opacity(0.35),
                                                    lineWidth: isSelected ? 1.1 : 0.6
                                                )
                                        )
                                )
                        }
                        .buttonStyle(.plain)
                        .help(preset.title)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 5) {
                Text("Color")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundColor(palette.secondaryText)

                HStack(spacing: 8) {
                    Button {
                        selectedColor = nil
                    } label: {
                        Text("Auto")
                            .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                            .foregroundColor(selectedColor == nil ? palette.primaryText : palette.mutedText)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(
                                Capsule()
                                    .fill(selectedColor == nil ? palette.controlActiveFill : palette.controlFill)
                                    .overlay(
                                        Capsule()
                                            .strokeBorder(
                                                selectedColor == nil ? palette.primaryText.opacity(0.45) : palette.controlBorder.opacity(0.4),
                                                lineWidth: 0.8
                                            )
                                    )
                            )
                    }
                    .buttonStyle(.plain)

                    ForEach(AccountColorPreset.allCases) { preset in
                        let swatch = AccountAvatarStyle.color(for: preset.rawValue, isActive: false, palette: palette)
                        let isSelected = selectedColor == preset.rawValue
                        Button {
                            selectedColor = preset.rawValue
                        } label: {
                            Circle()
                                .fill(swatch)
                                .frame(width: 16, height: 16)
                                .overlay(
                                    Circle()
                                        .strokeBorder(Color.white.opacity(isSelected ? 0.95 : 0.0), lineWidth: 2)
                                )
                                .overlay(
                                    Circle()
                                        .strokeBorder(swatch.opacity(0.85), lineWidth: isSelected ? 1 : 0)
                                        .padding(-2)
                                )
                        }
                        .buttonStyle(.plain)
                        .help(preset.title)
                    }
                }
            }

            HStack {
                Spacer()
                Button("Cancel") {
                    isPresented = false
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("Save") {
                    saveChanges()
                }
                .buttonStyle(.borderedProminent)
                .tint(palette.semanticHealthy)
                .controlSize(.small)
            }
        }
        .padding(12)
        .frame(width: 274)
        .environment(\.colorScheme, palette.colorScheme)
    }

    private func saveChanges() {
        let trimmed = labelDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        viewModel.updateAccountAppearance(
            id: profile.id,
            label: trimmed.isEmpty ? profile.label : trimmed,
            iconName: selectedIcon,
            iconColor: selectedColor
        )
        isPresented = false
    }
}

/// Glassmorphic account profile card with inline icon/name customization, 5h/weekly quota bars,
/// live reset countdowns, confirmed switch, and delete action.
struct AccountProfileCardView: View {
    let profile: AntigravityAccountProfile
    var isBestRecommended: Bool = false
    @ObservedObject var viewModel: UsageViewModel
    let palette: ThemePalette
    var compact: Bool = false

    @State private var isEditingAppearance: Bool = false
    @State private var confirmingSwitch: Bool = false
    @State private var confirmingDelete: Bool = false

    var body: some View {
        let now = Date()
        let status = profile.computedStatus(now: now)
        let fhPct = profile.effectiveFiveHourPercent(now: now)
        let wkPct = profile.effectiveWeeklyPercent(now: now)

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                Button {
                    isEditingAppearance = true
                } label: {
                    avatarBadge
                }
                .buttonStyle(.plain)
                .help("Customize icon, color & name")
                .popover(isPresented: $isEditingAppearance, arrowEdge: .bottom) {
                    AccountAppearancePopoverView(
                        profile: profile,
                        viewModel: viewModel,
                        palette: palette,
                        isPresented: $isEditingAppearance
                    )
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(profile.label)
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .foregroundColor(palette.primaryText)
                            .lineLimit(1)

                        Button {
                            isEditingAppearance = true
                        } label: {
                            Image(systemName: "pencil")
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundColor(palette.mutedText)
                        }
                        .buttonStyle(.plain)
                        .help("Customize icon, color & name")

                        planBadge(profile.plan)

                        if isBestRecommended {
                            bestBadge
                        }
                    }

                    Text(profile.email)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(palette.mutedText)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                statusBadge(status)
            }

            // Dual quota bars (5h & Weekly)
            HStack(spacing: 10) {
                quotaMiniColumn(
                    title: "5h Limit",
                    percent: fhPct,
                    fraction: profile.effectiveFiveHourFraction(now: now),
                    countdown: profile.formattedResetCountdown(for: profile.fiveHourResetTime, now: now)
                )

                quotaMiniColumn(
                    title: "Weekly",
                    percent: wkPct,
                    fraction: profile.effectiveWeeklyFraction(now: now),
                    countdown: profile.formattedResetCountdown(for: profile.weeklyResetTime, now: now)
                )
            }

            // Action row
            if !profile.isActive {
                if confirmingSwitch {
                    HStack(spacing: 6) {
                        Text("Switch Antigravity to \(profile.label)?")
                            .font(.system(size: 10.5, weight: .medium, design: .rounded))
                            .foregroundColor(palette.primaryText)
                            .lineLimit(1)
                        Spacer()
                        Button("Cancel") { confirmingSwitch = false }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        Button("Confirm") {
                            confirmingSwitch = false
                            Task { await viewModel.switchToAccount(id: profile.id) }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(palette.semanticHealthy)
                        .controlSize(.mini)
                        .disabled(viewModel.isSwitchingAccount)
                    }
                    .padding(.top, 2)
                } else if confirmingDelete {
                    HStack(spacing: 6) {
                        Text("Remove \(profile.label) from vault?")
                            .font(.system(size: 10.5, weight: .medium, design: .rounded))
                            .foregroundColor(palette.semanticWarning)
                            .lineLimit(1)
                        Spacer()
                        Button("Cancel") { confirmingDelete = false }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        Button("Remove") {
                            confirmingDelete = false
                            viewModel.deleteAccount(id: profile.id)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Color.red.opacity(0.85))
                        .controlSize(.mini)
                    }
                    .padding(.top, 2)
                } else {
                    HStack(spacing: 6) {
                        Spacer()
                        Button {
                            confirmingDelete = true
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundColor(palette.mutedText)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .help("Remove saved account")
                        .disabled(viewModel.isSwitchingAccount)

                        Button {
                            confirmingSwitch = true
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.left.arrow.right")
                                    .font(.system(size: 9.5, weight: .semibold))
                                Text("Switch")
                                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(palette.semanticHealthy)
                        .controlSize(.mini)
                        .disabled(viewModel.isSwitchingAccount)
                    }
                }
            }
        }
        .padding(compact ? 9 : 11)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(profile.isActive ? palette.controlActiveFill.opacity(0.85) : palette.cardFill)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(
                            profile.isActive ? palette.semanticHealthy.opacity(0.55) : palette.controlBorder.opacity(0.55),
                            lineWidth: profile.isActive ? 1.0 : 0.7
                        )
                )
        )
    }

    private var avatarBadge: some View {
        AccountAvatarView(
            iconName: profile.iconName,
            iconColor: profile.iconColor,
            initials: profile.displayInitials,
            isActive: profile.isActive,
            size: 28,
            palette: palette
        )
    }

    private var bestBadge: some View {
        HStack(spacing: 2.5) {
            Image(systemName: "sparkles")
                .font(.system(size: 8, weight: .bold))
            Text("Best")
                .font(.system(size: 8.5, weight: .bold, design: .rounded))
        }
        .foregroundColor(palette.accentCyan)
        .padding(.horizontal, 5)
        .padding(.vertical, 1.5)
        .background(
            Capsule()
                .fill(palette.accentCyan.opacity(0.15))
        )
    }

    private func planBadge(_ plan: String) -> some View {
        let lower = plan.lowercased()
        let color: Color = {
            if lower.contains("ultra") { return palette.accentCyan }
            if lower.contains("pro") || lower.contains("plus") || lower.contains("enterprise") {
                return palette.semanticHealthy
            }
            return palette.secondaryText
        }()

        return Text(plan)
            .font(.system(size: 9, weight: .bold, design: .rounded))
            .foregroundColor(color)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(
                Capsule()
                    .fill(palette.controlFill)
            )
    }

    private func statusBadge(_ status: AccountProfileStatus) -> some View {
        let color: Color = {
            switch status {
            case .active: return palette.semanticHealthy
            case .ready: return Color(red: 0.22, green: 0.74, blue: 0.97)
            case .cooldown: return palette.semanticWarning
            case .needsRelogin: return Color(red: 1.0, green: 0.36, blue: 0.36)
            }
        }()

        return Text(status.displayTitle)
            .font(.system(size: 9.5, weight: .bold, design: .rounded))
            .foregroundColor(color)
            .padding(.horizontal, 6.5)
            .padding(.vertical, 2)
            .background(
                Capsule()
                    .fill(color.opacity(0.15))
            )
    }

    private func quotaMiniColumn(title: String, percent: Int, fraction: Double, countdown: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title)
                    .font(.system(size: 9.5, weight: .medium, design: .rounded))
                    .foregroundColor(palette.mutedText)
                Spacer()
                Text("\(percent)%")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(palette.semanticColor(for: fraction))
            }
            GlassProgressBar(fraction: fraction, height: 3.5, palette: palette)
            Text(countdown)
                .font(.system(size: 9, weight: .medium, design: .rounded))
                .foregroundColor(palette.mutedText)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Compact Accounts panel embedded inside the Menu Bar popover (`Accounts` tab).
struct AccountSwitcherPanelView: View {
    @ObservedObject var viewModel: UsageViewModel
    let palette: ThemePalette

    var body: some View {
        if !viewModel.accountSwitcherEnabled {
            optInOnboardingCard
        } else {
            VStack(alignment: .leading, spacing: 8) {
                if viewModel.isAwaitingNewAccountLogin {
                    awaitingLoginBanner
                }

                if let err = viewModel.accountSwitcherError {
                    statusBanner(text: err, isError: true)
                } else if let notice = viewModel.accountSwitcherNotice {
                    statusBanner(text: notice, isError: false)
                }

                if viewModel.savedAccounts.isEmpty {
                    emptyVaultCard
                } else if viewModel.savedAccounts.count > 2 {
                    ScrollView(.vertical, showsIndicators: true) {
                        accountsList
                    }
                    .frame(height: 230)
                } else {
                    accountsList
                }

                actionFooter
            }
        }
    }

    private var optInOnboardingCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Image(systemName: "person.2.circle.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(palette.semanticHealthy)

                VStack(alignment: .leading, spacing: 1.5) {
                    Text("Antigravity Account Switcher")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundColor(palette.primaryText)
                    Text("Opt-in multi-account switching with encrypted Keychain vault.")
                        .font(.system(size: 10.5, design: .rounded))
                        .foregroundColor(palette.mutedText)
                }
            }

            Text("• Stores backup sessions encrypted in macOS Keychain\n• Preserves all chat history and workspaces\n• Zero DOM injection or third-party proxy")
                .font(.system(size: 10.5, design: .rounded))
                .foregroundColor(palette.secondaryText)
                .lineSpacing(2)

            HStack {
                Button("Enable Account Switcher") {
                    viewModel.setAccountSwitcherEnabled(true)
                }
                .buttonStyle(.borderedProminent)
                .tint(palette.semanticHealthy)
                .controlSize(.small)

                Spacer()

                Button("Settings") {
                    viewModel.openSettings(tab: .accounts)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(palette.cardFill)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(palette.controlBorder.opacity(0.6), lineWidth: 0.7)
                )
        )
    }

    private var awaitingLoginBanner: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.mini)
            Text("Waiting for new Google sign-in in Antigravity...")
                .font(.system(size: 10.5, weight: .medium, design: .rounded))
                .foregroundColor(palette.primaryText)
                .lineLimit(2)
            Spacer()
            Button("Cancel") {
                viewModel.cancelAddAccountFlow()
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color(red: 0.22, green: 0.74, blue: 0.97).opacity(0.14))
        )
    }

    private func statusBanner(text: String, isError: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .font(.system(size: 11))
                    .foregroundColor(isError ? palette.semanticWarning : palette.semanticHealthy)
                    .padding(.top, 1)
                Text(text)
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundColor(palette.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Button {
                    viewModel.clearAccountBannerMessages()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(palette.mutedText)
                }
                .buttonStyle(.plain)
            }

            if viewModel.pendingRestartAction != nil {
                HStack {
                    Spacer()
                    RestartAntigravityButtonView(viewModel: viewModel, palette: palette)
                }
            }
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill((isError ? palette.semanticWarning : palette.semanticHealthy).opacity(0.12))
        )
    }

    private var emptyVaultCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("No saved accounts yet")
                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                .foregroundColor(palette.primaryText)
            Text("Click \"Snapshot Current\" while signed into Antigravity to save your first account.")
                .font(.system(size: 10.5, design: .rounded))
                .foregroundColor(palette.mutedText)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(palette.cardFill)
        )
    }

    private var accountsList: some View {
        let now = Date()
        let ordered = viewModel.sortedSavedAccounts(relativeTo: now)
        let bestId = viewModel.bestAccountId(relativeTo: now)
        return VStack(spacing: 7) {
            ForEach(ordered) { profile in
                AccountProfileCardView(
                    profile: profile,
                    isBestRecommended: profile.id == bestId,
                    viewModel: viewModel,
                    palette: palette,
                    compact: true
                )
            }
        }
    }

    private var actionFooter: some View {
        HStack(spacing: 6) {
            Button {
                Task { await viewModel.snapshotCurrentAccount() }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "camera")
                        .font(.system(size: 10))
                    Text("Snapshot")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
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
                        .font(.system(size: 10))
                    Text("Add Account")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(palette.semanticHealthy)
            .controlSize(.small)
            .disabled(viewModel.isSwitchingAccount || viewModel.isAwaitingNewAccountLogin)

            Spacer()

            Button {
                viewModel.openSettings(tab: .accounts)
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 10.5))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Configure Smart Switch & Auto-Switch")
        }
    }
}

/// Bento card in the Usage tab showing pooled/aggregated quota across all saved Antigravity accounts
/// alongside an unmistakably nested drawer of per-account sub-rows sorted by current value.
struct AggregatedAccountsBentoCardView: View {
    let aggregate: AggregatedAccountsUsage
    let now: Date
    @ObservedObject var viewModel: UsageViewModel
    let palette: ThemePalette

    var body: some View {
        let agyAccent = UsageWidgetLayout.accentColor(for: QuotaProviderID.antigravity.rawValue)

        return GlassBentoCard(palette: palette, cornerRadius: 15, padding: 11) {
            VStack(alignment: .leading, spacing: 8) {
                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        viewModel.isAccountPoolExpanded.toggle()
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(spacing: 12) {
                            GlassCircularGauge(
                                fraction: aggregate.fiveHourAverageFraction,
                                size: 46,
                                lineWidth: 4.5,
                                fontSize: 13,
                                palette: palette
                            )

                            VStack(alignment: .leading, spacing: 5) {
                                HStack(alignment: .firstTextBaseline, spacing: 5) {
                                    Image(systemName: "person.2.fill")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundColor(agyAccent)
                                        .frame(width: 19, height: 19)
                                        .background(
                                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                .fill(agyAccent.opacity(0.14))
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                        .strokeBorder(agyAccent.opacity(0.34), lineWidth: 0.6)
                                                )
                                        )

                                    Text("All Accounts")
                                        .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                                        .foregroundColor(palette.primaryText)
                                        .lineLimit(1)

                                    Text("\(aggregate.totalAccounts)")
                                        .font(.system(size: 9.5, weight: .bold, design: .rounded))
                                        .monospacedDigit()
                                        .foregroundColor(palette.secondaryText)
                                        .padding(.horizontal, 5.5)
                                        .padding(.vertical, 1.5)
                                        .background(Capsule().fill(palette.controlFill))

                                    Spacer()

                                    Text("5h: \(aggregate.formattedFiveHourPool)")
                                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                                        .monospacedDigit()
                                        .foregroundColor(palette.semanticColor(for: aggregate.fiveHourAverageFraction))
                                }

                                VStack(alignment: .leading, spacing: 3.5) {
                                    HStack {
                                        Text("Weekly pool")
                                            .font(.system(size: 10.5, weight: .medium, design: .rounded))
                                            .foregroundColor(palette.mutedText)

                                        Spacer()

                                        Text("\(aggregate.weeklyAveragePercent)% · \(aggregate.formattedWeeklyPool)")
                                            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                                            .monospacedDigit()
                                            .foregroundColor(palette.secondaryText)
                                    }

                                    GlassProgressBar(fraction: aggregate.weeklyAverageFraction, height: 4, palette: palette)
                                }
                            }
                        }

                        HStack(spacing: 6) {
                            statusChip(
                                color: aggregate.usableAccountsCount > 0 ? palette.semanticHealthy : palette.mutedText,
                                text: "\(aggregate.usableAccountsCount)/\(aggregate.totalAccounts) usable"
                            )

                            if aggregate.cooldownCount > 0 {
                                statusChip(
                                    color: palette.semanticWarning,
                                    text: "\(aggregate.cooldownCount) cooldown"
                                )
                            }

                            if aggregate.needsReloginCount > 0 {
                                statusChip(
                                    color: palette.semanticCritical,
                                    text: "\(aggregate.needsReloginCount) re-login"
                                )
                            }

                            if aggregate.fiveHourAveragePercent < 100,
                               let nextReset = aggregate.formattedNextFiveHourReset(relativeTo: now) {
                                Text("↻ \(nextReset)")
                                    .font(.system(size: 9.5, weight: .medium, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundColor(palette.mutedText)
                                    .lineLimit(1)
                            }

                            Spacer(minLength: 4)

                            Image(systemName: viewModel.isAccountPoolExpanded ? "chevron.up" : "chevron.down")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundColor(palette.mutedText)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if viewModel.isAccountPoolExpanded {
                    Divider()
                        .overlay(palette.divider)

                    VStack(spacing: 6) {
                        ForEach(aggregate.accounts) { item in
                            nestedAccountRow(item)
                        }
                    }
                    .padding(.leading, 10)
                    .overlay(alignment: .leading) {
                        Capsule()
                            .fill(agyAccent.opacity(0.42))
                            .frame(width: 2)
                            .padding(.vertical, 3)
                    }
                    .padding(.leading, 8)
                }
            }
        }
    }

    private func statusChip(color: Color, text: String) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 5, height: 5)
            Text(text)
                .font(.system(size: 9.5, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundColor(palette.secondaryText)
                .lineLimit(1)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(Capsule().fill(palette.controlFill))
    }

    private func nestedAccountRow(_ item: AccountUsageBreakdownItem) -> some View {
        let statusColor: Color = {
            switch item.status {
            case .active: return palette.semanticHealthy
            case .ready: return palette.accentCyan
            case .cooldown: return palette.semanticWarning
            case .needsRelogin: return palette.semanticCritical
            }
        }()

        let showSwitchButton = !item.isActive && item.status == .ready

        return HStack(spacing: 8) {
            if item.status == .needsRelogin {
                ZStack {
                    GlassCircularGauge(
                        fraction: 0.0,
                        size: 30,
                        lineWidth: 3.0,
                        showPercentageText: false,
                        palette: palette
                    )
                    Text("!")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundColor(palette.semanticCritical)
                }
            } else {
                GlassCircularGauge(
                    fraction: item.fiveHourFraction,
                    size: 30,
                    lineWidth: 3.0,
                    fontSize: 9.5,
                    palette: palette
                )
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4.5) {
                    AccountAvatarView(
                        iconName: item.iconName,
                        iconColor: item.iconColor,
                        initials: AccountAvatarStyle.initials(from: item.label, email: item.email),
                        isActive: item.isActive,
                        size: 17,
                        palette: palette
                    )

                    Text(item.label)
                        .font(.system(size: 11, weight: item.isActive ? .semibold : .medium, design: .rounded))
                        .foregroundColor(palette.primaryText)
                        .lineLimit(1)

                    Text(item.status.displayTitle)
                        .font(.system(size: 8, weight: .bold, design: .rounded))
                        .foregroundColor(statusColor)
                        .padding(.horizontal, 4.5)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(statusColor.opacity(0.15)))

                    if item.isRecommended {
                        HStack(spacing: 2) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 7.5, weight: .bold))
                            Text("Best")
                                .font(.system(size: 8, weight: .bold, design: .rounded))
                        }
                        .foregroundColor(palette.accentCyan)
                        .padding(.horizontal, 4.5)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(palette.accentCyan.opacity(0.14)))
                    }

                    Spacer(minLength: 4)

                    if showSwitchButton {
                        Button("Switch") {
                            Task { await viewModel.switchToAccount(id: item.id) }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                        .disabled(viewModel.isSwitchingAccount)
                    } else if item.status != .needsRelogin {
                        Text(
                            item.fiveHourShortReset.map { "5h: \(item.fiveHourPercent)% · \($0)" }
                                ?? "5h \(item.fiveHourPercent)%"
                        )
                        .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(palette.semanticColor(for: item.fiveHourFraction))
                    }
                }

                if item.status == .needsRelogin {
                    Text("Session expired — sign in to restore")
                        .font(.system(size: 9.5, weight: .medium, design: .rounded))
                        .foregroundColor(palette.semanticCritical)
                        .lineLimit(1)
                } else {
                    VStack(alignment: .leading, spacing: 2.5) {
                        HStack {
                            Text("Weekly")
                                .font(.system(size: 9, weight: .medium, design: .rounded))
                                .foregroundColor(palette.mutedText)

                            Spacer()

                            Text(
                                showSwitchButton && item.fiveHourShortReset != nil
                                    ? "5h ↻ \(item.fiveHourShortReset!) · Wk \(item.weeklyPercent)%"
                                    : "\(item.weeklyPercent)% left"
                            )
                            .font(.system(size: 9, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundColor(palette.secondaryText)
                        }

                        GlassProgressBar(fraction: item.weeklyFraction, height: 3, palette: palette)
                    }
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(item.isActive ? palette.controlActiveFill.opacity(0.50) : palette.controlFill.opacity(0.45))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(
                            item.isActive
                                ? palette.semanticHealthy.opacity(0.42)
                                : palette.controlBorder.opacity(0.28),
                            lineWidth: item.isActive ? 0.9 : 0.6
                        )
                )
        )
    }
}
