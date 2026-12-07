import SwiftUI
#if canImport(AntigravityUsageCore)
import AntigravityUsageCore
#endif

/// Reusable 1-click Smart Switch banner shown when active 5h quota drops below threshold
/// and a ready backup account is available.
struct SmartSwitchBannerView: View {
    @ObservedObject var viewModel: UsageViewModel
    let palette: ThemePalette

    var body: some View {
        if let target = viewModel.suggestedSwitchTarget {
            let pct = target.effectiveFiveHourPercent()
            HStack(spacing: 8) {
                Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(palette.semanticWarning)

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
}

/// Glassmorphic account profile card with inline rename, 5h/weekly quota bars,
/// live reset countdowns, confirmed switch, and delete action.
struct AccountProfileCardView: View {
    let profile: AntigravityAccountProfile
    @ObservedObject var viewModel: UsageViewModel
    let palette: ThemePalette
    var compact: Bool = false

    @State private var isEditingLabel: Bool = false
    @State private var labelDraft: String = ""
    @State private var confirmingSwitch: Bool = false
    @State private var confirmingDelete: Bool = false

    var body: some View {
        let now = Date()
        let status = profile.computedStatus(now: now)
        let fhPct = profile.effectiveFiveHourPercent(now: now)
        let wkPct = profile.effectiveWeeklyPercent(now: now)

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                avatarBadge

                VStack(alignment: .leading, spacing: 2) {
                    if isEditingLabel {
                        HStack(spacing: 4) {
                            TextField("Account label", text: $labelDraft)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11.5, weight: .medium, design: .rounded))
                                .onSubmit { commitRename() }

                            Button("Save") { commitRename() }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.mini)

                            Button("Cancel") { isEditingLabel = false }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                        }
                    } else {
                        HStack(spacing: 5) {
                            Text(profile.label)
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .foregroundColor(palette.primaryText)
                                .lineLimit(1)

                            Button {
                                labelDraft = profile.label
                                isEditingLabel = true
                            } label: {
                                Image(systemName: "pencil")
                                    .font(.system(size: 9.5, weight: .medium))
                                    .foregroundColor(palette.mutedText)
                            }
                            .buttonStyle(.plain)
                            .help("Rename account label")

                            planBadge(profile.plan)
                        }

                        Text(profile.email)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundColor(palette.mutedText)
                            .lineLimit(1)
                    }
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

    private func commitRename() {
        let trimmed = labelDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            viewModel.renameAccount(id: profile.id, label: trimmed)
        }
        isEditingLabel = false
    }

    private var avatarBadge: some View {
        ZStack {
            Circle()
                .fill(
                    LinearGradient(
                        colors: profile.isActive
                            ? [palette.semanticHealthy, Color(red: 0.22, green: 0.74, blue: 0.97)]
                            : [palette.controlActiveFill, palette.controlFill],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: 28, height: 28)

            Text(profile.displayInitials)
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundColor(profile.isActive ? Color.black.opacity(0.85) : palette.primaryText)
        }
    }

    private func planBadge(_ plan: String) -> some View {
        Text(plan)
            .font(.system(size: 9, weight: .bold, design: .rounded))
            .foregroundColor(plan.lowercased().contains("pro") ? palette.semanticHealthy : palette.secondaryText)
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
        HStack(spacing: 6) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.system(size: 11))
                .foregroundColor(isError ? palette.semanticWarning : palette.semanticHealthy)
            Text(text)
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundColor(palette.primaryText)
                .lineLimit(3)
            Spacer()
            Button {
                viewModel.clearAccountBannerMessages()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(palette.mutedText)
            }
            .buttonStyle(.plain)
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
        VStack(spacing: 7) {
            ForEach(viewModel.savedAccounts) { profile in
                AccountProfileCardView(
                    profile: profile,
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
/// alongside separate per-account Bento cards with live 5h/weekly gauges and 1-click switch actions.
struct AggregatedAccountsBentoCardView: View {
    let aggregate: AggregatedAccountsUsage
    let now: Date
    @ObservedObject var viewModel: UsageViewModel
    let palette: ThemePalette

    var body: some View {
        let agyAccent = UsageWidgetLayout.accentColor(for: QuotaProviderID.antigravity.rawValue)

        return VStack(alignment: .leading, spacing: 7) {
            GlassBentoCard(palette: palette, cornerRadius: 15, padding: 11) {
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
            }

            if viewModel.isAccountPoolExpanded {
                ForEach(aggregate.accounts) { item in
                    individualAccountCard(item)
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

    private func individualAccountCard(_ item: AccountUsageBreakdownItem) -> some View {
        let statusColor: Color = {
            switch item.status {
            case .active: return palette.semanticHealthy
            case .ready: return palette.accentCyan
            case .cooldown: return palette.semanticWarning
            case .needsRelogin: return palette.semanticCritical
            }
        }()

        let showSwitchButton = !item.isActive && item.status == .ready

        return GlassBentoCard(palette: palette, cornerRadius: 13, padding: 9) {
            HStack(spacing: 10) {
                if item.status == .needsRelogin {
                    ZStack {
                        GlassCircularGauge(
                            fraction: 0.0,
                            size: 34,
                            lineWidth: 3.4,
                            showPercentageText: false,
                            palette: palette
                        )
                        Text("!")
                            .font(.system(size: 12, weight: .bold, design: .rounded))
                            .foregroundColor(palette.semanticCritical)
                    }
                } else {
                    GlassCircularGauge(
                        fraction: item.fiveHourFraction,
                        size: 34,
                        lineWidth: 3.4,
                        fontSize: 10,
                        palette: palette
                    )
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(statusColor)
                            .frame(width: 6, height: 6)

                        Text(item.label)
                            .font(.system(size: 11.5, weight: item.isActive ? .semibold : .medium, design: .rounded))
                            .foregroundColor(palette.primaryText)
                            .lineLimit(1)

                        Text(item.status.displayTitle)
                            .font(.system(size: 8.5, weight: .bold, design: .rounded))
                            .foregroundColor(statusColor)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(statusColor.opacity(0.15)))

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
                                    .font(.system(size: 9.5, weight: .medium, design: .rounded))
                                    .foregroundColor(palette.mutedText)

                                Spacer()

                                Text(
                                    showSwitchButton && item.fiveHourShortReset != nil
                                        ? "5h ↻ \(item.fiveHourShortReset!) · Wk \(item.weeklyPercent)%"
                                        : "\(item.weeklyPercent)% left"
                                )
                                .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .foregroundColor(palette.secondaryText)
                            }

                            GlassProgressBar(fraction: item.weeklyFraction, height: 3.5, palette: palette)
                        }
                    }
                }
            }
        }
    }
}
