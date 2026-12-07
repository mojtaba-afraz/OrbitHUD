import AppKit
import CoreGraphics
import Foundation
import SwiftUI

@main
struct ShowcaseBannerRenderer {
    static let cEmerald = NSColor(calibratedRed: 0.24, green: 0.86, blue: 0.58, alpha: 1.0) // #3DDB94
    static let cCyan    = NSColor(calibratedRed: 0.13, green: 0.83, blue: 0.93, alpha: 1.0) // #22D3EE
    static let cSky     = NSColor(calibratedRed: 0.22, green: 0.74, blue: 0.97, alpha: 1.0) // #38BDF8
    static let cCoral   = NSColor(calibratedRed: 0.91, green: 0.57, blue: 0.42, alpha: 1.0) // #E8926B
    static let cViolet  = NSColor(calibratedRed: 0.65, green: 0.55, blue: 0.98, alpha: 1.0) // #A78BFA
    static let cIndigo  = NSColor(calibratedRed: 0.51, green: 0.55, blue: 0.97, alpha: 1.0) // #818CF8
    static let cPink    = NSColor(calibratedRed: 0.96, green: 0.45, blue: 0.71, alpha: 1.0) // #F472B6
    static let cBlue    = NSColor(calibratedRed: 0.38, green: 0.65, blue: 0.98, alpha: 1.0) // #60A5FA

    @MainActor
    static func main() {
        _ = NSApplication.shared

        let cwd = FileManager.default.currentDirectoryPath
        let logoPath = "\(cwd)/assets/logo.png"
        let showcaseOut = "\(cwd)/assets/orbithud-showcase.png"
        let docsSocialOut = "\(cwd)/docs/social-preview.png"
        let assetsSocialOut = "\(cwd)/assets/social-preview.png"
        let backdropPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : nil

        let logoCG = loadCGImage(path: logoPath)
        let backdropCG = backdropPath.flatMap { loadCGImage(path: $0) }

        let now = Date()
        let snapshot = AntigravityUsageSnapshot(
            timestamp: now,
            isLanguageServerConnected: true,
            quotaGroups: [
                QuotaGroup(
                    id: "Gemini Models",
                    providerId: QuotaProviderID.antigravity.rawValue,
                    displayName: "Gemini Models",
                    buckets: [
                        QuotaBucket(
                            id: "gemini-5h",
                            displayName: "5h Limit",
                            window: "5h",
                            remainingFraction: 0.68,
                            resetTime: now.addingTimeInterval(2 * 3600 + 40 * 60)
                        ),
                        QuotaBucket(
                            id: "gemini-wk",
                            displayName: "Weekly Limit",
                            window: "weekly",
                            remainingFraction: 0.82,
                            resetTime: now.addingTimeInterval(5 * 86400 + 4 * 3600)
                        )
                    ]
                ),
                QuotaGroup(
                    id: "claude-code::primary",
                    providerId: QuotaProviderID.claudeCode.rawValue,
                    displayName: "Claude Code",
                    buckets: [
                        QuotaBucket(
                            id: "cc-5h",
                            displayName: "5h Limit",
                            window: "5h",
                            remainingFraction: 0.34,
                            resetTime: now.addingTimeInterval(1 * 3600 + 15 * 60)
                        ),
                        QuotaBucket(
                            id: "cc-wk",
                            displayName: "Weekly Limit",
                            window: "weekly",
                            remainingFraction: 0.78,
                            resetTime: now.addingTimeInterval(6 * 86400 + 2 * 3600)
                        )
                    ]
                ),
                QuotaGroup(
                    id: "codex::primary",
                    providerId: QuotaProviderID.codex.rawValue,
                    displayName: "Codex CLI",
                    buckets: [
                        QuotaBucket(
                            id: "cdx-5h",
                            displayName: "5h Limit",
                            window: "5h",
                            remainingFraction: 0.92,
                            resetTime: now.addingTimeInterval(4 * 3600 + 12 * 60)
                        ),
                        QuotaBucket(
                            id: "cdx-wk",
                            displayName: "Weekly Limit",
                            window: "weekly",
                            remainingFraction: 0.91,
                            resetTime: now.addingTimeInterval(5 * 86400 + 18 * 3600)
                        )
                    ]
                )
            ],
            modelQuotas: [],
            tokenUsage: TokenUsageSummary(),
            statusMessage: "Live"
        )

        let compactSnapshot = AntigravityUsageSnapshot(
            timestamp: now,
            isLanguageServerConnected: true,
            quotaGroups: [
                snapshot.quotaGroups[0],
                QuotaGroup(
                    id: "claude-code::primary",
                    providerId: QuotaProviderID.claudeCode.rawValue,
                    displayName: "Claude Code",
                    buckets: [snapshot.quotaGroups[1].buckets[0]]
                ),
                QuotaGroup(
                    id: "codex::primary",
                    providerId: QuotaProviderID.codex.rawValue,
                    displayName: "Codex CLI",
                    buckets: [snapshot.quotaGroups[2].buckets[0]]
                )
            ],
            modelQuotas: [],
            tokenUsage: TokenUsageSummary(),
            statusMessage: "Live"
        )

        let personalAccount = AntigravityAccountProfile(
            id: "acc_personal",
            label: "Personal",
            email: "personal@gmail.com",
            plan: "Free",
            isActive: false,
            fiveHourFraction: 1.0,
            fiveHourResetTime: nil,
            weeklyFraction: 0.92,
            weeklyResetTime: now.addingTimeInterval(6 * 86400)
        )

        let accounts: [AntigravityAccountProfile] = [
            AntigravityAccountProfile(
                id: "acc_work",
                label: "Work",
                email: "work@acme.dev",
                plan: "Pro",
                isActive: true,
                fiveHourFraction: 0.08,
                fiveHourResetTime: now.addingTimeInterval(1 * 3600 + 12 * 60),
                weeklyFraction: 0.76,
                weeklyResetTime: now.addingTimeInterval(5 * 86400)
            ),
            personalAccount,
            AntigravityAccountProfile(
                id: "acc_backup",
                label: "Backup",
                email: "backup@acme.dev",
                plan: "Pro",
                isActive: false,
                fiveHourFraction: 0.04,
                fiveHourResetTime: now.addingTimeInterval(42 * 60),
                weeklyFraction: 0.64,
                weeklyResetTime: now.addingTimeInterval(4 * 86400)
            )
        ]

        // 1. Real Full Bento HUD (Antigravity filter active so all 3 account cards + Gemini Models fit cleanly without scroll clipping)
        let fullSnapshot = AntigravityUsageSnapshot(
            timestamp: now,
            isLanguageServerConnected: true,
            quotaGroups: [snapshot.quotaGroups[0]],
            modelQuotas: [],
            tokenUsage: TokenUsageSummary(),
            statusMessage: "Live"
        )

        let fullVM = UsageViewModel.makePreview(
            snapshot: fullSnapshot,
            enabledProviders: [.antigravity, .claudeCode, .codex],
            activeProviderFilter: "all",
            isCompactMode: false,
            selectedTheme: .obsidian,
            accountSwitcherEnabled: true,
            isAccountPoolExpanded: true,
            savedAccounts: accounts,
            suggestedSwitchTarget: personalAccount,
            providerStatuses: [
                .antigravity: ProviderStatusInfo(providerId: .antigravity, state: .connected),
                .claudeCode: ProviderStatusInfo(providerId: .claudeCode, state: .connected),
                .codex: ProviderStatusInfo(providerId: .codex, state: .connected)
            ]
        )

        let compactVM = UsageViewModel.makePreview(
            snapshot: compactSnapshot,
            enabledProviders: [.antigravity, .claudeCode, .codex],
            activeProviderFilter: "all",
            isCompactMode: true,
            selectedTheme: .obsidian,
            accountSwitcherEnabled: true,
            isAccountPoolExpanded: true,
            savedAccounts: accounts
        )

        guard let (fullWidgetCG, fullSize) = renderFullBentoHUD(viewModel: fullVM, scale: 3.0),
              let (compactWidgetCG, compactSize) = renderCompactPillHUD(viewModel: compactVM, scale: 3.0) else {
            fputs("❌ Failed to render SwiftUI UsageWidgetView offscreen\n", stderr)
            exit(1)
        }

        print("Rendered 1:1 SwiftUI widgets -> Full: \(Int(fullSize.width))x\(Int(fullSize.height))pt, Compact: \(Int(compactSize.width))x\(Int(compactSize.height))pt")

        renderShowcase(
            outPath: showcaseOut,
            backdropCG: backdropCG,
            logoCG: logoCG,
            fullWidgetCG: fullWidgetCG,
            fullLogicalSize: fullSize,
            compactWidgetCG: compactWidgetCG,
            compactLogicalSize: compactSize
        )

        renderSocialPreview(
            outPath: docsSocialOut,
            backdropCG: backdropCG,
            logoCG: logoCG,
            fullWidgetCG: fullWidgetCG,
            fullLogicalSize: fullSize
        )

        try? FileManager.default.removeItem(atPath: assetsSocialOut)
        try? FileManager.default.copyItem(atPath: docsSocialOut, toPath: assetsSocialOut)
        print("✅ Generated \(showcaseOut), \(docsSocialOut), and \(assetsSocialOut)")
    }

    @MainActor
    static func renderFullBentoHUD(viewModel: UsageViewModel, scale: CGFloat) -> (CGImage, CGSize)? {
        let palette = ThemePalette.forTheme(viewModel.resolvedTheme)
        let view = ZStack {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.068, green: 0.088, blue: 0.138).opacity(0.92),
                            Color(red: 0.035, green: 0.047, blue: 0.078).opacity(0.96)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: palette.windowGradient,
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: palette.windowBorder,
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )

            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 6) {
                    OrbitHUDLogoVectorView(size: 15)

                    Text("OrbitHUD")
                        .font(.system(size: 12.5, weight: .bold, design: .rounded))
                        .foregroundColor(palette.primaryText)
                        .fixedSize()

                    Circle()
                        .fill(palette.semanticHealthy)
                        .frame(width: 5.5, height: 5.5)

                    Text("Float")
                        .font(.system(size: 9.5, weight: .medium, design: .rounded))
                        .foregroundColor(palette.mutedText)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(palette.controlFill))

                    if let acct = viewModel.activeAccountProfile {
                        Text(acct.label)
                            .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                            .foregroundColor(palette.secondaryText)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(palette.controlFill))
                    }

                    Spacer()
                }
                .frame(height: 22)

                if viewModel.suggestedSwitchTarget != nil {
                    SmartSwitchBannerView(viewModel: viewModel, palette: palette)
                }

                if viewModel.enabledProviders.count > 1 {
                    ProviderFilterBarView(viewModel: viewModel)
                }

                QuotaBentoContentListView(viewModel: viewModel, cardNamespace: "showcase")
            }
            .padding(13)
        }
        .frame(width: 356)
        .fixedSize(horizontal: false, vertical: true)
        .environment(\.colorScheme, palette.colorScheme)

        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        renderer.isOpaque = false
        guard let cg = renderer.cgImage else { return nil }
        return (cg, CGSize(width: CGFloat(cg.width) / scale, height: CGFloat(cg.height) / scale))
    }

    @MainActor
    static func renderCompactPillHUD(viewModel: UsageViewModel, scale: CGFloat) -> (CGImage, CGSize)? {
        let palette = ThemePalette.forTheme(viewModel.resolvedTheme)
        let items = viewModel.snapshot
            .iosRingItems(relativeTo: viewModel.snapshot.timestamp)
            .filter { viewModel.isRingItemVisible($0) }
        let multiProvider = viewModel.enabledProviders.count > 1

        let view = ZStack {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.068, green: 0.088, blue: 0.138).opacity(0.92),
                            Color(red: 0.035, green: 0.047, blue: 0.078).opacity(0.96)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: palette.windowGradient,
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: palette.windowBorder,
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )

            HStack(spacing: 6) {
                ForEach(items.prefix(4)) { item in
                    HStack(spacing: 4.5) {
                        GlassCircularGauge(
                            fraction: item.remainingFraction,
                            size: 24,
                            lineWidth: 2.8,
                            showPercentageText: false,
                            palette: palette
                        )

                        VStack(alignment: .leading, spacing: 0.5) {
                            Text("\(item.remainingPercentage)%")
                                .font(.system(size: 10.5, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .foregroundColor(palette.primaryText)

                            HStack(spacing: 3) {
                                if multiProvider {
                                    Circle()
                                        .fill(UsageWidgetLayout.accentColor(for: item.providerId))
                                        .frame(width: 4, height: 4)
                                }
                                Text(shortPillLabel(item.title))
                                    .font(.system(size: 8.5, weight: .medium, design: .rounded))
                                    .foregroundColor(palette.mutedText)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                Image(systemName: "rectangle.expand.vertical")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(palette.secondaryText)
                    .frame(width: 22, height: 22)
                    .background(
                        Circle()
                            .fill(palette.controlFill)
                            .overlay(
                                Circle()
                                    .strokeBorder(palette.controlBorder, lineWidth: 0.6)
                            )
                    )
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .frame(width: 356, height: 52)
        .environment(\.colorScheme, palette.colorScheme)

        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        renderer.isOpaque = false
        guard let cg = renderer.cgImage else { return nil }
        return (cg, CGSize(width: CGFloat(cg.width) / scale, height: CGFloat(cg.height) / scale))
    }

    static func shortPillLabel(_ raw: String) -> String {
        switch raw {
        case "Gemini 5h": return "Gem 5h"
        case "Gemini Wk": return "Gem Wk"
        case "Claude 5h": return "Cld 5h"
        case "Claude Wk": return "Cld Wk"
        case "Argon 4": return "Argon"
        default: return raw
        }
    }

    static func renderShowcase(
        outPath: String,
        backdropCG: CGImage?,
        logoCG: CGImage?,
        fullWidgetCG: CGImage,
        fullLogicalSize: CGSize,
        compactWidgetCG: CGImage,
        compactLogicalSize: CGSize
    ) {
        let w = 1920
        let h = 960
        guard let ctx = makeContext(width: w, height: h) else { return }

        drawBackdrop(ctx, width: w, height: h, backdropCG: backdropCG)

        // Left Column
        let leftX: CGFloat = 104
        if let logoCG {
            drawSquircleIcon(ctx, image: logoCG, rect: CGRect(x: leftX, y: CGFloat(h) - 178, width: 88, height: 88), radius: 20)
        }
        drawText(ctx, "OrbitHUD", at: CGPoint(x: leftX + 108, y: CGFloat(h) - 142), fontSize: 54, weight: .bold, color: .white)
        drawPill(ctx, text: "v1.5", x: leftX + 356, y: CGFloat(h) - 130, bg: cCyan.withAlphaComponent(0.16), stroke: cCyan.withAlphaComponent(0.55), textColor: cCyan, fontSize: 20)
        drawText(ctx, "Local AI Quota Manager & Smart Account Switcher", at: CGPoint(x: leftX + 110, y: CGFloat(h) - 174), fontSize: 23, weight: .semibold, color: cEmerald)

        drawText(ctx, "Track every AI quota.", at: CGPoint(x: leftX, y: CGFloat(h) - 315), fontSize: 70, weight: .heavy, color: .white)
        drawGradientHeadline(ctx, "Switch accounts before", at: CGPoint(x: leftX, y: CGFloat(h) - 402), fontSize: 70, weight: .heavy)
        drawGradientHeadline(ctx, "you hit zero.", at: CGPoint(x: leftX, y: CGFloat(h) - 486), fontSize: 70, weight: .heavy)

        drawText(
            ctx,
            "Live usage across 7 AI coding tools, multi-account pooling, burn-rate analytics,\nand encrypted OS Keychain switching — zero proxy, zero telemetry.",
            at: CGPoint(x: leftX, y: CGFloat(h) - 568),
            fontSize: 25,
            weight: .regular,
            color: NSColor(calibratedWhite: 0.78, alpha: 1.0),
            maxWidth: 860
        )

        // 7-Provider Pills (2 compact rows)
        let row1: [(String, NSColor)] = [("Antigravity", cEmerald), ("Claude Code", cCoral), ("Codex CLI", cSky), ("Cursor", cViolet)]
        let row2: [(String, NSColor)] = [("Copilot", cIndigo), ("OpenRouter", cPink), ("Gemini", cBlue)]
        var px = leftX
        for (label, dot) in row1 {
            px += drawDotPill(ctx, text: label, dotColor: dot, x: px, y: CGFloat(h) - 676, fontSize: 19) + 12
        }
        px = leftX
        for (label, dot) in row2 {
            px += drawDotPill(ctx, text: label, dotColor: dot, x: px, y: CGFloat(h) - 730, fontSize: 19) + 12
        }

        // Bottom platform strip
        let plats = ["Homebrew", "WinGet", "AUR", "macOS · Win · Linux"]
        var bx = leftX
        for p in plats {
            bx += drawPill(ctx, text: p, x: bx, y: 120, bg: NSColor.white.withAlphaComponent(0.06), stroke: NSColor.white.withAlphaComponent(0.16), textColor: NSColor(calibratedWhite: 0.85, alpha: 1.0), fontSize: 17) + 10
        }
        drawText(ctx, "github.com/mojtaba-afraz/OrbitHUD", at: CGPoint(x: leftX, y: 64), fontSize: 22, weight: .semibold, color: cSky)

        // Right Column: 1:1 SwiftUI Full Bento + Compact Pill
        let rightCenterX: CGFloat = 1440
        let compactScale: CGFloat = 1.38
        let compactW = compactLogicalSize.width * compactScale
        let compactH = compactLogicalSize.height * compactScale

        let maxFullH: CGFloat = 740
        let fullScale = min(1.44, maxFullH / fullLogicalSize.height)
        let fullW = fullLogicalSize.width * fullScale
        let fullH = fullLogicalSize.height * fullScale

        let totalRightH = fullH + 26 + compactH + 34
        let topY = CGFloat(h) - (CGFloat(h) - totalRightH) / 2.0
        let fullRect = CGRect(x: rightCenterX - fullW / 2.0, y: topY - fullH, width: fullW, height: fullH)
        let compactRect = CGRect(x: rightCenterX - compactW / 2.0, y: fullRect.minY - 26 - compactH, width: compactW, height: compactH)

        drawImageWithShadow(ctx, image: fullWidgetCG, rect: fullRect)
        drawImageWithShadow(ctx, image: compactWidgetCG, rect: compactRect)
        drawText(
            ctx,
            "52px Compact Coding Pill  •  1:1 Native SwiftUI HUD",
            at: CGPoint(x: rightCenterX - 300, y: compactRect.minY - 34),
            fontSize: 18,
            weight: .medium,
            color: NSColor(calibratedWhite: 0.64, alpha: 1.0),
            align: .center,
            maxWidth: 600
        )

        savePNG(ctx, to: outPath)
    }

    static func renderSocialPreview(
        outPath: String,
        backdropCG: CGImage?,
        logoCG: CGImage?,
        fullWidgetCG: CGImage,
        fullLogicalSize: CGSize
    ) {
        let w = 1280
        let h = 640
        guard let ctx = makeContext(width: w, height: h) else { return }

        drawBackdrop(ctx, width: w, height: h, backdropCG: backdropCG)

        let leftX: CGFloat = 68
        if let logoCG {
            drawSquircleIcon(ctx, image: logoCG, rect: CGRect(x: leftX, y: CGFloat(h) - 146, width: 72, height: 72), radius: 16)
        }
        drawText(ctx, "OrbitHUD", at: CGPoint(x: leftX + 88, y: CGFloat(h) - 118), fontSize: 40, weight: .bold, color: .white)
        drawText(ctx, "Local AI Quota Manager & Smart Account Switcher", at: CGPoint(x: leftX + 90, y: CGFloat(h) - 144), fontSize: 16, weight: .semibold, color: cEmerald)

        drawText(ctx, "Track every AI quota.", at: CGPoint(x: leftX, y: CGFloat(h) - 246), fontSize: 48, weight: .heavy, color: .white)
        drawGradientHeadline(ctx, "Switch accounts", at: CGPoint(x: leftX, y: CGFloat(h) - 306), fontSize: 48, weight: .heavy)
        drawGradientHeadline(ctx, "before you hit zero.", at: CGPoint(x: leftX, y: CGFloat(h) - 366), fontSize: 48, weight: .heavy)

        drawText(
            ctx,
            "7 AI coding tools · Multi-account pooling · Zero proxy · Zero telemetry",
            at: CGPoint(x: leftX, y: CGFloat(h) - 430),
            fontSize: 18,
            weight: .medium,
            color: NSColor(calibratedWhite: 0.76, alpha: 1.0),
            maxWidth: 620
        )

        let badges: [(String, NSColor)] = [
            ("7 AI Tools", cEmerald),
            ("Smart Switch", cSky),
            ("Native SwiftUI", cViolet),
            ("Zero Telemetry", cCyan)
        ]
        var px = leftX
        for (label, dot) in badges {
            px += drawDotPill(ctx, text: label, dotColor: dot, x: px, y: 88, fontSize: 15) + 10
        }

        // Right Column: 1:1 SwiftUI Full Bento scaled cleanly to fit 640px height
        let maxWidgetH: CGFloat = 560
        let scale = min(maxWidgetH / fullLogicalSize.height, 1.12)
        let widW = fullLogicalSize.width * scale
        let widH = fullLogicalSize.height * scale
        let widX: CGFloat = 980 - widW / 2.0
        let widY: CGFloat = (CGFloat(h) - widH) / 2.0

        drawImageWithShadow(ctx, image: fullWidgetCG, rect: CGRect(x: widX, y: widY, width: widW, height: widH))

        savePNG(ctx, to: outPath)
    }

    // MARK: - Drawing Primitives

    static func makeContext(width: Int, height: Int) -> CGContext? {
        CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    }

    static func drawBackdrop(_ ctx: CGContext, width: Int, height: Int, backdropCG: CGImage?) {
        let cs = CGColorSpaceCreateDeviceRGB()

        if let backdropCG {
            let bw = CGFloat(backdropCG.width)
            let bh = CGFloat(backdropCG.height)
            let scale = max(CGFloat(width) / bw, CGFloat(height) / bh)
            let dw = bw * scale
            let dh = bh * scale
            ctx.draw(backdropCG, in: CGRect(x: (CGFloat(width) - dw) / 2.0, y: (CGFloat(height) - dh) / 2.0, width: dw, height: dh))
            return
        }

        // Rich Obsidian-Navy Studio Gradient + Volumetric Emerald & Cyan Aurora Glow
        let baseGrad = CGGradient(
            colorsSpace: cs,
            colors: [
                NSColor(calibratedRed: 0.028, green: 0.036, blue: 0.062, alpha: 1.0).cgColor,
                NSColor(calibratedRed: 0.045, green: 0.068, blue: 0.118, alpha: 1.0).cgColor,
                NSColor(calibratedRed: 0.032, green: 0.044, blue: 0.078, alpha: 1.0).cgColor
            ] as CFArray,
            locations: [0.0, 0.55, 1.0]
        )!
        ctx.drawLinearGradient(baseGrad, start: CGPoint(x: 0, y: CGFloat(height)), end: CGPoint(x: CGFloat(width), y: 0), options: [])

        // Subtle dark technical grid
        ctx.saveGState()
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.025).cgColor)
        ctx.setLineWidth(1.0)
        let step: CGFloat = CGFloat(width) / 24.0
        var gx: CGFloat = 0
        while gx <= CGFloat(width) {
            ctx.move(to: CGPoint(x: gx, y: 0))
            ctx.addLine(to: CGPoint(x: gx, y: CGFloat(height)))
            gx += step
        }
        var gy: CGFloat = 0
        while gy <= CGFloat(height) {
            ctx.move(to: CGPoint(x: 0, y: gy))
            ctx.addLine(to: CGPoint(x: CGFloat(width), y: gy))
            gy += step
        }
        ctx.strokePath()
        ctx.restoreGState()

        // Volumetric Aurora Glows behind HUD
        drawRadialGlow(ctx, center: CGPoint(x: CGFloat(width) * 0.72, y: CGFloat(height) * 0.62), radius: CGFloat(width) * 0.34, color: cEmerald.withAlphaComponent(0.20))
        drawRadialGlow(ctx, center: CGPoint(x: CGFloat(width) * 0.86, y: CGFloat(height) * 0.34), radius: CGFloat(width) * 0.30, color: cSky.withAlphaComponent(0.20))
        drawRadialGlow(ctx, center: CGPoint(x: CGFloat(width) * 0.14, y: CGFloat(height) * 0.85), radius: CGFloat(width) * 0.25, color: cEmerald.withAlphaComponent(0.10))
    }

    static func drawRadialGlow(_ ctx: CGContext, center: CGPoint, radius: CGFloat, color: NSColor) {
        let cs = CGColorSpaceCreateDeviceRGB()
        let grad = CGGradient(
            colorsSpace: cs,
            colors: [color.cgColor, color.withAlphaComponent(0.0).cgColor] as CFArray,
            locations: [0.0, 1.0]
        )!
        ctx.drawRadialGradient(grad, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
    }

    static func drawSquircleIcon(_ ctx: CGContext, image: CGImage, rect: CGRect, radius: CGFloat) {
        ctx.saveGState()
        let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        ctx.addPath(path)
        ctx.clip()
        ctx.draw(image, in: rect)
        ctx.restoreGState()
    }

    static func drawImageWithShadow(_ ctx: CGContext, image: CGImage, rect: CGRect) {
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 36, color: NSColor.black.withAlphaComponent(0.58).cgColor)
        ctx.draw(image, in: rect)
        ctx.restoreGState()
    }

    static func drawRoundedRect(_ ctx: CGContext, rect: CGRect, radius: CGFloat, fill: NSColor, stroke: NSColor? = nil, lineWidth: CGFloat = 1.0) {
        let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        ctx.saveGState()
        ctx.addPath(path)
        ctx.setFillColor(fill.cgColor)
        ctx.fillPath()
        if let stroke {
            ctx.addPath(path)
            ctx.setStrokeColor(stroke.cgColor)
            ctx.setLineWidth(lineWidth)
            ctx.strokePath()
        }
        ctx.restoreGState()
    }

    @discardableResult
    static func drawPill(_ ctx: CGContext, text: String, x: CGFloat, y: CGFloat, bg: NSColor, stroke: NSColor, textColor: NSColor, fontSize: CGFloat) -> CGFloat {
        let font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        let sz = (text as NSString).size(withAttributes: [.font: font])
        let padX: CGFloat = 14
        let pillH = sz.height + 12
        let pillW = sz.width + padX * 2
        drawRoundedRect(ctx, rect: CGRect(x: x, y: y, width: pillW, height: pillH), radius: pillH / 2, fill: bg, stroke: stroke, lineWidth: 1.0)
        drawText(ctx, text, at: CGPoint(x: x + padX, y: y + 6), fontSize: fontSize, weight: .semibold, color: textColor)
        return pillW
    }

    @discardableResult
    static func drawDotPill(_ ctx: CGContext, text: String, dotColor: NSColor, x: CGFloat, y: CGFloat, fontSize: CGFloat) -> CGFloat {
        let font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        let sz = (text as NSString).size(withAttributes: [.font: font])
        let padX: CGFloat = 14
        let dotSize: CGFloat = 8
        let gap: CGFloat = 8
        let pillH = sz.height + 14
        let pillW = padX * 2 + dotSize + gap + sz.width
        drawRoundedRect(
            ctx,
            rect: CGRect(x: x, y: y, width: pillW, height: pillH),
            radius: pillH / 2,
            fill: NSColor.white.withAlphaComponent(0.065),
            stroke: NSColor.white.withAlphaComponent(0.15),
            lineWidth: 1.0
        )
        ctx.saveGState()
        ctx.setFillColor(dotColor.cgColor)
        ctx.fillEllipse(in: CGRect(x: x + padX, y: y + (pillH - dotSize) / 2.0, width: dotSize, height: dotSize))
        ctx.restoreGState()
        drawText(ctx, text, at: CGPoint(x: x + padX + dotSize + gap, y: y + 7), fontSize: fontSize, weight: .semibold, color: NSColor(calibratedWhite: 0.92, alpha: 1.0))
        return pillW
    }

    static func drawText(
        _ ctx: CGContext,
        _ text: String,
        at point: CGPoint,
        fontSize: CGFloat,
        weight: NSFont.Weight = .regular,
        color: NSColor = .white,
        align: NSTextAlignment = .left,
        maxWidth: CGFloat = 1100
    ) {
        let font = NSFont.systemFont(ofSize: fontSize, weight: weight)
        let para = NSMutableParagraphStyle()
        para.alignment = align
        para.lineSpacing = 4
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: para
        ]
        let attrStr = NSAttributedString(string: text, attributes: attrs)
        let rect = attrStr.boundingRect(with: CGSize(width: maxWidth, height: 400), options: [.usesLineFragmentOrigin, .usesFontLeading])
        NSGraphicsContext.saveGraphicsState()
        let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.current = nsCtx
        attrStr.draw(in: CGRect(x: point.x, y: point.y, width: maxWidth, height: ceil(rect.height)))
        NSGraphicsContext.restoreGraphicsState()
    }

    static func drawGradientHeadline(_ ctx: CGContext, _ text: String, at point: CGPoint, fontSize: CGFloat, weight: NSFont.Weight) {
        drawText(ctx, text, at: point, fontSize: fontSize, weight: weight, color: cEmerald)
    }

    static func loadCGImage(path: String) -> CGImage? {
        guard let img = NSImage(contentsOfFile: path),
              let tiff = img.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.cgImage
    }

    static func savePNG(_ ctx: CGContext, to path: String) {
        guard let cgImg = ctx.makeImage() else { return }
        let rep = NSBitmapImageRep(cgImage: cgImg)
        guard let data = rep.representation(using: .png, properties: [:]) else { return }
        try? data.write(to: URL(fileURLWithPath: path), options: .atomic)
    }
}
