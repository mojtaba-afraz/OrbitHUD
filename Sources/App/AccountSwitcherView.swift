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
            HStack(spacing: 5) {
                if viewModel.isRestartingAntigravity {
                    ProgressView().controlSize(.mini)
                }
                Text(viewModel.isRestartingAntigravity ? "Restarting…" : "Restart")
            }
        }
        .dsButton(.primary, palette: palette)
        .disabled(viewModel.isRestartingAntigravity)
        .help("Restart Antigravity to apply")
    }
}

/// 1-click Smart Switch / pending-restart / live progress & error banner.
struct SmartSwitchBannerView: View {
    @ObservedObject var viewModel: UsageViewModel
    let palette: ThemePalette

    var body: some View {
        if viewModel.isSwitchingAccount || viewModel.isRestartingAntigravity {
            DSBanner(
                title: viewModel.isRestartingAntigravity ? "Restarting Antigravity…" : "Switching account…",
                message: viewModel.accountSwitcherNotice ?? "Applying credentials and verifying live session",
                tint: palette.accentCyan,
                palette: palette,
                leading: {
                    ProgressView().controlSize(.small)
                }
            )
        } else if let pending = viewModel.pendingRestartAction {
            DSBanner(
                title: pendingTitle(pending),
                message: viewModel.accountSwitcherError ?? "Restart Antigravity to apply",
                tint: palette.semanticWarning,
                palette: palette,
                onDismiss: { viewModel.clearAccountBannerMessages() },
                leading: {
                    Image(systemName: "arrow.clockwise.circle.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(palette.semanticWarning)
                },
                actions: { RestartAntigravityButtonView(viewModel: viewModel, palette: palette) }
            )
        } else if let err = viewModel.accountSwitcherError {
            DSBanner(
                title: "Account switch failed",
                message: err,
                tint: palette.semanticWarning,
                palette: palette,
                onDismiss: { viewModel.clearAccountBannerMessages() },
                leading: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(palette.semanticWarning)
                }
            )
        } else if let target = viewModel.suggestedSwitchTarget {
            let pct = target.effectiveFiveHourPercent()
            DSBanner(
                title: "5h quota running low",
                message: "Switch to \(target.label) · \(pct)% left",
                tint: palette.semanticWarning,
                palette: palette,
                onDismiss: { viewModel.dismissSuggestedSwitch() },
                leading: {
                    AccountAvatarView(
                        iconName: target.iconName,
                        iconColor: target.iconColor,
                        initials: target.displayInitials,
                        isActive: false,
                        size: 22,
                        palette: palette
                    )
                },
                actions: {
                    Button(viewModel.isSwitchingAccount ? "Switching…" : "Switch") {
                        Task { await viewModel.switchToAccount(id: target.id) }
                    }
                    .dsButton(.primary, palette: palette)
                    .disabled(viewModel.isSwitchingAccount)
                }
            )
        }
    }

    private func pendingTitle(_ action: PendingAntigravityRestartAction) -> String {
        switch action {
        case .switchToProfile(_, let label, _):
            return "Switch to \(label) is ready"
        case .addNewAccount:
            return "Ready for a new sign-in"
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

/// Account card: identity, 5h / weekly meters with reset countdowns, confirmed switch and remove.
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

        DSSurface(palette: palette, padding: compact ? DS.Space.s + 2 : DS.Space.m, tint: profile.isActive ? palette.semanticHealthy : nil) {
            VStack(alignment: .leading, spacing: DS.Space.s + 2) {
                HStack(spacing: DS.Space.s + 2) {
                    Button {
                        isEditingAppearance = true
                    } label: {
                        AccountAvatarView(
                            iconName: profile.iconName,
                            iconColor: profile.iconColor,
                            initials: profile.displayInitials,
                            isActive: profile.isActive,
                            size: 28,
                            palette: palette
                        )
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
                        HStack(spacing: DS.Space.xs + 1) {
                            Text(profile.label)
                                .font(DS.Font.bodyStrong)
                                .foregroundColor(palette.primaryText)
                                .lineLimit(1)
                            DSChip(text: profile.plan, tint: planColor(profile.plan), palette: palette)
                            if isBestRecommended && !profile.isActive {
                                DSChip(text: "Best", tint: palette.accentCyan, palette: palette)
                            }
                        }
                        Text(profile.email)
                            .font(DS.Font.caption)
                            .foregroundColor(palette.mutedText)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    Spacer(minLength: DS.Space.xs)

                    DSChip(text: status.displayTitle, dot: statusColor(status), palette: palette)
                }

                if status == .needsRelogin {
                    Text("Session expired — switch to this account and sign in again to restore it.")
                        .font(DS.Font.caption)
                        .foregroundColor(palette.semanticCritical)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    VStack(spacing: 5) {
                        quotaLine(
                            label: "5h",
                            percent: profile.effectiveFiveHourPercent(now: now),
                            fraction: profile.effectiveFiveHourFraction(now: now),
                            resetTime: profile.fiveHourResetTime,
                            now: now
                        )
                        quotaLine(
                            label: "Week",
                            percent: profile.effectiveWeeklyPercent(now: now),
                            fraction: profile.effectiveWeeklyFraction(now: now),
                            resetTime: profile.weeklyResetTime,
                            now: now
                        )
                    }
                }

                if !profile.isActive {
                    actionRow
                }
            }
        }
        .contextMenu {
            Button("Customize…") { isEditingAppearance = true }
            if !profile.isActive {
                Button("Switch to \(profile.label)") { confirmingSwitch = true }
                Divider()
                Button("Remove from Vault…") { confirmingDelete = true }
            }
        }
        .animation(DS.Motion.quick, value: confirmingSwitch)
        .animation(DS.Motion.quick, value: confirmingDelete)
    }

    @ViewBuilder
    private var actionRow: some View {
        if confirmingSwitch {
            HStack(spacing: DS.Space.xs + 2) {
                Text("Switch Antigravity to \(profile.label)?")
                    .font(DS.Font.caption)
                    .foregroundColor(palette.primaryText)
                    .lineLimit(1)
                Spacer(minLength: DS.Space.xs)
                Button("Cancel") { confirmingSwitch = false }
                    .dsButton(.ghost, palette: palette)
                Button("Switch") {
                    confirmingSwitch = false
                    Task { await viewModel.switchToAccount(id: profile.id) }
                }
                .dsButton(.primary, palette: palette)
                .disabled(viewModel.isSwitchingAccount)
            }
        } else if confirmingDelete {
            HStack(spacing: DS.Space.xs + 2) {
                Text("Remove \(profile.label) from the vault?")
                    .font(DS.Font.caption)
                    .foregroundColor(palette.semanticCritical)
                    .lineLimit(1)
                Spacer(minLength: DS.Space.xs)
                Button("Cancel") { confirmingDelete = false }
                    .dsButton(.ghost, palette: palette)
                Button("Remove") {
                    confirmingDelete = false
                    viewModel.deleteAccount(id: profile.id)
                }
                .dsButton(.primary, palette: palette, tint: palette.semanticCritical)
            }
        } else {
            HStack(spacing: DS.Space.xs + 2) {
                Spacer()
                Button {
                    confirmingDelete = true
                } label: {
                    Image(systemName: "trash")
                }
                .dsButton(.icon, palette: palette)
                .help("Remove saved account")
                .disabled(viewModel.isSwitchingAccount)

                Button {
                    confirmingSwitch = true
                } label: {
                    Label("Switch", systemImage: "arrow.left.arrow.right")
                }
                .dsButton(.secondary, palette: palette)
                .disabled(viewModel.isSwitchingAccount)
            }
        }
    }

    private func planColor(_ plan: String) -> Color? {
        let lower = plan.lowercased()
        if lower.contains("ultra") { return palette.accentCyan }
        if lower.contains("pro") || lower.contains("plus") || lower.contains("enterprise") { return palette.semanticHealthy }
        return nil
    }

    private func statusColor(_ status: AccountProfileStatus) -> Color {
        switch status {
        case .active: return palette.semanticHealthy
        case .ready: return palette.accentCyan
        case .cooldown: return palette.semanticWarning
        case .needsRelogin: return palette.semanticCritical
        }
    }

    /// Same compact column format as the quota rows: "4d 3h", or "full" once at 100% / refilled.
    private func shortCountdown(percent: Int, resetTime: Date?, now: Date) -> String {
        guard percent < 100, let resetTime, resetTime > now else { return "full" }
        let minutes = Int(resetTime.timeIntervalSince(now) / 60)
        let days = minutes / 1440, hours = (minutes % 1440) / 60, mins = minutes % 60
        if days > 0 { return hours > 0 ? "\(days)d \(hours)h" : "\(days)d" }
        if hours > 0 { return mins > 0 ? "\(hours)h \(mins)m" : "\(hours)h" }
        return "\(max(mins, 1))m"
    }

    private func quotaLine(label: String, percent: Int, fraction: Double, resetTime: Date?, now: Date) -> some View {
        let countdown = shortCountdown(percent: percent, resetTime: resetTime, now: now)
        return quotaLineBody(label: label, percent: percent, fraction: fraction, countdown: countdown)
            .help("\(label): \(percent)% left · \(profile.formattedResetCountdown(for: resetTime, now: now))")
    }

    private func quotaLineBody(label: String, percent: Int, fraction: Double, countdown: String) -> some View {
        HStack(spacing: DS.Space.s) {
            Text(label)
                .font(DS.Font.caption)
                .foregroundColor(palette.mutedText)
                .frame(width: 40, alignment: .leading)
            DSMeter(fraction: fraction, height: 5, palette: palette)
            Text("\(percent)%")
                .font(DS.Font.number(12, weight: .semibold))
                .foregroundColor(fraction <= 0.40 ? palette.semanticColor(for: fraction) : palette.primaryText)
                .frame(width: 38, alignment: .trailing)
            Text(countdown)
                .font(DS.Font.number(11, weight: .medium))
                .foregroundColor(palette.mutedText)
                .lineLimit(1)
                .fixedSize()
                .frame(minWidth: 48, alignment: .trailing)
        }
    }
}

/// Accounts tab of the menu bar popover.
struct AccountSwitcherPanelView: View {
    @ObservedObject var viewModel: UsageViewModel
    let palette: ThemePalette

    var body: some View {
        if !viewModel.accountSwitcherEnabled {
            optInOnboardingCard
        } else {
            VStack(alignment: .leading, spacing: DS.Space.s + 2) {
                if viewModel.isAwaitingNewAccountLogin {
                    DSBanner(
                        title: "Waiting for sign-in",
                        message: "Sign in with Google inside Antigravity",
                        tint: palette.accentCyan,
                        palette: palette,
                        leading: { ProgressView().controlSize(.small) },
                        actions: {
                            Button("Cancel") { viewModel.cancelAddAccountFlow() }
                                .dsButton(.secondary, palette: palette)
                        }
                    )
                }

                if let err = viewModel.accountSwitcherError {
                    statusBanner(text: err, isError: true)
                } else if let notice = viewModel.accountSwitcherNotice {
                    statusBanner(text: notice, isError: false)
                }

                if viewModel.savedAccounts.isEmpty {
                    DSStateView(
                        kind: .empty(title: "No saved accounts yet", message: "Snapshot the account you're signed into right now to start your vault."),
                        palette: palette
                    )
                } else {
                    accountsList
                }

                actionFooter
            }
        }
    }

    private var optInOnboardingCard: some View {
        DSSurface(palette: palette, padding: DS.Space.m) {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                HStack(spacing: DS.Space.s + 2) {
                    Image(systemName: "person.2.circle.fill")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundColor(palette.semanticHealthy)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Multiple Antigravity accounts")
                            .font(DS.Font.title)
                            .foregroundColor(palette.primaryText)
                        Text("Switch before you hit zero — without losing chats.")
                            .font(DS.Font.caption)
                            .foregroundColor(palette.mutedText)
                    }
                }

                VStack(alignment: .leading, spacing: 5) {
                    bullet("lock.fill", "Sessions are encrypted in your macOS Keychain")
                    bullet("bubble.left.and.bubble.right.fill", "Chat history and workspaces are preserved")
                    bullet("network.slash", "No proxy, no injection, nothing leaves your Mac")
                }

                HStack(spacing: DS.Space.s) {
                    Button("Enable Accounts") { viewModel.setAccountSwitcherEnabled(true) }
                        .dsButton(.primary, palette: palette)
                    Button("Learn More") { viewModel.openSettings(tab: .accounts) }
                        .dsButton(.ghost, palette: palette)
                    Spacer()
                }
            }
        }
    }

    private func bullet(_ icon: String, _ text: String) -> some View {
        HStack(spacing: DS.Space.s) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(palette.mutedText)
                .frame(width: 14)
            Text(text)
                .font(DS.Font.caption)
                .foregroundColor(palette.secondaryText)
        }
    }

    private func statusBanner(text: String, isError: Bool) -> some View {
        let tint = isError ? palette.semanticWarning : palette.semanticHealthy
        return DSBanner(
            title: isError ? "Something went wrong" : "Done",
            message: text,
            tint: tint,
            palette: palette,
            onDismiss: { viewModel.clearAccountBannerMessages() },
            leading: {
                Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .font(.system(size: 14))
                    .foregroundColor(tint)
            },
            actions: {
                if viewModel.pendingRestartAction != nil {
                    RestartAntigravityButtonView(viewModel: viewModel, palette: palette)
                }
            }
        )
        .help(text)
    }

    private var accountsList: some View {
        let now = Date()
        let ordered = viewModel.sortedSavedAccounts(relativeTo: now)
        let bestId = viewModel.bestAccountId(relativeTo: now)
        return VStack(spacing: DS.Space.s) {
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
        HStack(spacing: DS.Space.s - 2) {
            Button {
                Task { await viewModel.beginAddAccountFlow() }
            } label: {
                Label("Add Account", systemImage: "plus")
            }
            .dsButton(.primary, palette: palette)
            .disabled(viewModel.isSwitchingAccount || viewModel.isAwaitingNewAccountLogin)

            Button {
                Task { await viewModel.snapshotCurrentAccount() }
            } label: {
                Label("Save Current", systemImage: "square.and.arrow.down")
            }
            .dsButton(.secondary, palette: palette)
            .disabled(viewModel.isSwitchingAccount)
            .help("Save the account you're signed into right now")

            Spacer()

            Button {
                viewModel.openSettings(tab: .accounts)
            } label: {
                Image(systemName: "slider.horizontal.3")
            }
            .dsButton(.icon, palette: palette)
            .help("Smart Switch & Auto-Switch settings")
        }
    }
}

/// Pooled capacity across all saved Antigravity accounts, with an expandable per-account list
/// sorted by current value.
struct AccountPoolSectionView: View {
    let aggregate: AggregatedAccountsUsage
    let now: Date
    @ObservedObject var viewModel: UsageViewModel
    let palette: ThemePalette
    @Environment(\.dsMetrics) private var metrics

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs + 2) {
            Button {
                withAnimation(DS.Motion.standard) { viewModel.isAccountPoolExpanded.toggle() }
            } label: {
                DSSectionHeader(title: "Accounts · \(aggregate.totalAccounts)", palette: palette) {
                    HStack(spacing: DS.Space.xs) {
                        DSChip(
                            text: "\(aggregate.usableAccountsCount)/\(aggregate.totalAccounts) usable",
                            dot: aggregate.usableAccountsCount > 0 ? palette.semanticHealthy : palette.mutedText,
                            palette: palette
                        )
                        if aggregate.needsReloginCount > 0 {
                            DSChip(text: "\(aggregate.needsReloginCount) sign-in", dot: palette.semanticCritical, palette: palette)
                        }
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(palette.mutedText)
                            .rotationEffect(.degrees(viewModel.isAccountPoolExpanded ? 90 : 0))
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(viewModel.isAccountPoolExpanded ? "Collapse accounts" : "Expand accounts")

            DSSurface(palette: palette, padding: DS.Space.xs) {
                VStack(alignment: .leading, spacing: 0) {
                    poolSummary
                        .padding(.horizontal, DS.Space.s + 2)
                        .padding(.vertical, metrics.rowVerticalPadding)

                    if viewModel.isAccountPoolExpanded {
                        ForEach(aggregate.accounts) { item in
                            Rectangle().fill(palette.divider).frame(height: 1).padding(.horizontal, DS.Space.s + 2)
                            accountRow(item)
                        }
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
            }
        }
    }

    private var poolSummary: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: DS.Space.xs + 2) {
                Image(systemName: "person.2.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(UsageWidgetLayout.accentColor(for: QuotaProviderID.antigravity.rawValue))
                Text("Pooled capacity")
                    .font(DS.Font.bodyStrong)
                    .foregroundColor(palette.primaryText)
                Spacer(minLength: DS.Space.xs)
                if aggregate.fiveHourAveragePercent < 100,
                   let nextReset = aggregate.formattedNextFiveHourReset(relativeTo: now) {
                    Text("next reset \(nextReset)")
                        .font(DS.Font.number(11, weight: .medium))
                        .foregroundColor(palette.mutedText)
                }
            }
            poolLine(label: "5h", fraction: aggregate.fiveHourAverageFraction, percent: aggregate.fiveHourAveragePercent)
            poolLine(label: "Week", fraction: aggregate.weeklyAverageFraction, percent: aggregate.weeklyAveragePercent)
        }
        .help("Average remaining across \(aggregate.totalAccounts) accounts · 5h \(aggregate.formattedFiveHourPool) · Week \(aggregate.formattedWeeklyPool) account-equivalents")
    }

    private func poolLine(label: String, fraction: Double, percent: Int) -> some View {
        HStack(spacing: DS.Space.s) {
            Text(label)
                .font(DS.Font.caption)
                .foregroundColor(palette.mutedText)
                .frame(width: 40, alignment: .leading)
            DSMeter(fraction: fraction, height: 5, palette: palette)
            Text("\(percent)%")
                .font(DS.Font.number(12, weight: .semibold))
                .foregroundColor(fraction <= 0.40 ? palette.semanticColor(for: fraction) : palette.primaryText)
                .dsNumericTransition(Double(percent))
                .frame(width: 38, alignment: .trailing)
            Text("avg")
                .font(DS.Font.caption)
                .foregroundColor(palette.mutedText)
                .frame(width: 48, alignment: .trailing)
        }
    }

    private func accountRow(_ item: AccountUsageBreakdownItem) -> some View {
        let canSwitch = !item.isActive && item.status == .ready
        return HStack(spacing: DS.Space.s) {
            AccountAvatarView(
                iconName: item.iconName,
                iconColor: item.iconColor,
                initials: AccountAvatarStyle.initials(from: item.label, email: item.email),
                isActive: item.isActive,
                size: 22,
                palette: palette
            )

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: DS.Space.xs) {
                    Text(item.label)
                        .font(DS.Font.bodyStrong)
                        .foregroundColor(palette.primaryText)
                        .lineLimit(1)
                    if item.isActive {
                        DSChip(text: "Active", tint: palette.semanticHealthy, palette: palette)
                    } else if item.isRecommended {
                        DSChip(text: "Best", tint: palette.accentCyan, palette: palette)
                    }
                }
                Group {
                    if item.status == .needsRelogin {
                        Text("Session expired — sign in again")
                            .foregroundColor(palette.semanticCritical)
                    } else {
                        Text("Week \(item.weeklyPercent)%" + (item.fiveHourShortReset.map { " · 5h resets \($0)" } ?? ""))
                            .foregroundColor(palette.mutedText)
                    }
                }
                .font(DS.Font.caption)
                .monospacedDigit()
                .lineLimit(1)
            }

            Spacer(minLength: DS.Space.xs)

            if item.status != .needsRelogin {
                VStack(alignment: .trailing, spacing: 3) {
                    Text("\(item.fiveHourPercent)%")
                        .font(DS.Font.number(12, weight: .semibold))
                        .foregroundColor(item.fiveHourFraction <= 0.40 ? palette.semanticColor(for: item.fiveHourFraction) : palette.primaryText)
                    DSMeter(fraction: item.fiveHourFraction, height: 3, palette: palette)
                        .frame(width: 44)
                }
                .help("5h window: \(item.fiveHourPercent)% left")
            }

            if canSwitch {
                Button(viewModel.isSwitchingAccount ? "…" : "Switch") {
                    Task { await viewModel.switchToAccount(id: item.id) }
                }
                .dsButton(.secondary, palette: palette)
                .disabled(viewModel.isSwitchingAccount)
            }
        }
        .padding(.horizontal, DS.Space.s + 2)
        .padding(.vertical, metrics.rowVerticalPadding)
        .accessibilityElement(children: .combine)
    }
}
