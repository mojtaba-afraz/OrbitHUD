import SwiftUI
import AppKit
#if canImport(AntigravityUsageCore)
import AntigravityUsageCore
#endif

// MARK: - Window backdrop

/// Native macOS translucent glass backdrop (true behind-window wallpaper blur).
struct GlassVisualEffectView: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    var cornerRadius: CGFloat = DS.Radius.window

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .active
        view.isEmphasized = true
        view.wantsLayer = true
        view.layer?.cornerRadius = cornerRadius
        view.layer?.cornerCurve = .continuous
        view.layer?.masksToBounds = true
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.layer?.cornerRadius = cornerRadius
    }
}

/// Full glass window chrome: blur + tint + single hairline border.
struct DSWindowBackground: View {
    let palette: ThemePalette
    var cornerRadius: CGFloat = DS.Radius.window

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        ZStack {
            GlassVisualEffectView(material: palette.visualEffectMaterial, cornerRadius: cornerRadius)
            shape.fill(LinearGradient(colors: palette.windowGradient, startPoint: .top, endPoint: .bottom))
            shape.strokeBorder(
                LinearGradient(colors: palette.windowBorder, startPoint: .top, endPoint: .bottom),
                lineWidth: 1
            )
        }
    }
}

// MARK: - Surface

/// Flat, low-contrast surface used for grouped content.
struct DSSurface<Content: View>: View {
    let palette: ThemePalette
    var padding: CGFloat = DS.Space.m
    var highlightOnHover: Bool = false
    var tint: Color? = nil
    @ViewBuilder let content: () -> Content
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DS.Radius.surface, style: .continuous)
        content()
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                ZStack {
                    shape.fill(isHovered ? palette.cardHoverFill : palette.cardFill)
                    if let tint {
                        shape.fill(tint.opacity(0.10))
                    }
                    shape.strokeBorder(
                        tint.map { $0.opacity(0.35) } ?? (isHovered ? (palette.cardHoverBorder.first ?? palette.surfaceBorder) : palette.surfaceBorder),
                        lineWidth: 1
                    )
                }
            )
            .onHover { hovering in
                guard highlightOnHover else { return }
                withAnimation(DS.Motion.quick) { isHovered = hovering }
            }
    }
}

// MARK: - Ring

/// Circular remaining-quota ring. 0% shows an empty track (no fake sliver).
struct DSRing: View {
    let fraction: Double
    var size: CGFloat = 40
    var lineWidth: CGFloat = 4
    var showsLabel: Bool = true
    var labelFont: Font? = nil
    var palette: ThemePalette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var clamped: Double { min(max(fraction, 0), 1) }
    private var percentage: Int { Int((clamped * 100).rounded()) }

    var body: some View {
        let color = palette.semanticColor(for: clamped)
        ZStack {
            Circle().stroke(palette.trackFill, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: CGFloat(clamped))
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .opacity(clamped > 0 ? 1 : 0)
            if showsLabel {
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Text("\(percentage)")
                        .font(labelFont ?? DS.Font.number(size * 0.30, weight: .semibold))
                        .foregroundColor(palette.primaryText)
                        .dsNumericTransition(Double(percentage))
                    Text("%")
                        .font(.system(size: size * 0.15, weight: .semibold))
                        .foregroundColor(palette.mutedText)
                }
            }
        }
        .frame(width: size, height: size)
        .animation(reduceMotion ? nil : DS.Motion.value, value: clamped)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(percentage) percent remaining, \(palette.semanticLabel(for: clamped))")
    }
}

// MARK: - Meter

/// Linear remaining-quota bar.
struct DSMeter: View {
    let fraction: Double
    var height: CGFloat = 4
    var palette: ThemePalette
    var color: Color? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var clamped: Double { min(max(fraction, 0), 1) }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(palette.trackFill)
                Capsule()
                    .fill(color ?? palette.semanticColor(for: clamped))
                    .frame(width: clamped > 0 ? max(geo.size.width * CGFloat(clamped), height) : 0)
            }
        }
        .frame(height: height)
        .animation(reduceMotion ? nil : DS.Motion.value, value: clamped)
        .accessibilityHidden(true)
    }
}

// MARK: - Small atoms

struct DSStatusDot: View {
    let color: Color
    var size: CGFloat = 6
    var pulsing: Bool = false
    @State private var pulse = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if pulsing && !reduceMotion {
                Circle()
                    .fill(color.opacity(0.35))
                    .frame(width: size * 2.2, height: size * 2.2)
                    .scaleEffect(pulse ? 1 : 0.4)
                    .opacity(pulse ? 0 : 1)
                    .onAppear {
                        withAnimation(.easeOut(duration: 1.6).repeatForever(autoreverses: false)) { pulse = true }
                    }
            }
            Circle().fill(color).frame(width: size, height: size)
        }
        .frame(width: size, height: size)
    }
}

/// Small capsule label, optionally with a leading status dot.
struct DSChip: View {
    let text: String
    var dot: Color? = nil
    var tint: Color? = nil
    var palette: ThemePalette

    var body: some View {
        HStack(spacing: DS.Space.xs) {
            if let dot { DSStatusDot(color: dot, size: 5) }
            Text(text)
                .font(DS.Font.captionStrong)
                .monospacedDigit()
                .foregroundColor(tint ?? palette.secondaryText)
                .lineLimit(1)
        }
        .padding(.horizontal, 7)
        .frame(height: 18)
        .background(Capsule().fill(tint.map { $0.opacity(0.14) } ?? palette.controlFill))
        .fixedSize()
    }
}

/// Provider identity tile: tinted rounded square with the provider glyph.
struct ProviderBadge: View {
    let providerId: String
    var size: CGFloat = 20
    var color: Color? = nil

    var body: some View {
        let accent = color ?? UsageWidgetLayout.accentColor(for: providerId)
        ProviderLogoView(providerId: providerId, size: size * 0.56, color: accent)
            .frame(width: size, height: size)
            .background(
                RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
                    .fill(accent.opacity(0.15))
            )
            .accessibilityHidden(true)
    }
}

struct DSSectionHeader<Trailing: View>: View {
    let title: String
    var providerId: String? = nil
    var palette: ThemePalette
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: DS.Space.s - 2) {
            if let providerId {
                ProviderLogoView(providerId: providerId, size: 11)
            }
            Text(title.uppercased())
                .font(.system(size: 11, weight: .semibold))
                .kerning(0.5)
                .foregroundColor(palette.mutedText)
                .lineLimit(1)
            Spacer(minLength: DS.Space.xs)
            trailing()
        }
        .padding(.horizontal, DS.Space.xs)
        .accessibilityAddTraits(.isHeader)
    }
}

extension DSSectionHeader where Trailing == EmptyView {
    init(title: String, providerId: String? = nil, palette: ThemePalette) {
        self.init(title: title, providerId: providerId, palette: palette, trailing: { EmptyView() })
    }
}

// MARK: - Buttons

enum DSButtonKind {
    case icon
    case secondary
    case primary
    case ghost
}

/// One ButtonStyle for every custom control: consistent hover / pressed / disabled behaviour.
struct DSButtonStyle: ButtonStyle {
    let kind: DSButtonKind
    let palette: ThemePalette
    var tint: Color? = nil
    var isActive: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        DSButtonBody(configuration: configuration, kind: kind, palette: palette, tint: tint, isActive: isActive)
    }

    private struct DSButtonBody: View {
        let configuration: ButtonStyle.Configuration
        let kind: DSButtonKind
        let palette: ThemePalette
        let tint: Color?
        let isActive: Bool
        @State private var isHovered = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            let pressed = configuration.isPressed
            configuration.label
                .font(kind == .icon ? .system(size: 12, weight: .semibold) : DS.Font.captionStrong)
                .foregroundColor(foreground)
                .padding(.horizontal, kind == .icon ? 0 : 10)
                .frame(width: kind == .icon ? 24 : nil, height: kind == .icon ? 24 : 24)
                .background(
                    RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
                        .fill(background(pressed: pressed))
                )
                .contentShape(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
                .scaleEffect(pressed ? 0.96 : 1)
                .opacity(isEnabled ? 1 : 0.45)
                .animation(DS.Motion.quick, value: pressed)
                .onHover { hovering in
                    withAnimation(DS.Motion.quick) { isHovered = hovering }
                }
        }

        private var foreground: Color {
            switch kind {
            case .primary: return palette.resolved.isLight ? .white : Color.black.opacity(0.85)
            case .icon, .ghost: return isActive ? (tint ?? palette.primaryText) : (isHovered ? palette.primaryText : palette.secondaryText)
            case .secondary: return tint ?? palette.primaryText
            }
        }

        private func background(pressed: Bool) -> Color {
            switch kind {
            case .primary:
                let base = tint ?? palette.semanticHealthy
                return pressed ? base.opacity(0.75) : (isHovered ? base.opacity(0.92) : base)
            case .secondary:
                if let tint { return tint.opacity(pressed ? 0.28 : (isHovered ? 0.22 : 0.16)) }
                return pressed ? palette.controlActiveFill : (isHovered ? palette.controlHoverFill : palette.controlFill)
            case .icon, .ghost:
                if isActive { return palette.controlActiveFill }
                return pressed ? palette.controlActiveFill : (isHovered ? palette.controlHoverFill : .clear)
            }
        }
    }
}

extension View {
    func dsButton(_ kind: DSButtonKind, palette: ThemePalette, tint: Color? = nil, isActive: Bool = false) -> some View {
        buttonStyle(DSButtonStyle(kind: kind, palette: palette, tint: tint, isActive: isActive))
    }

    /// Animated digit roll on macOS 14+, plain swap before.
    @ViewBuilder
    func dsNumericTransition(_ value: Double) -> some View {
        if #available(macOS 14.0, *) {
            self.contentTransition(.numericText(value: value))
        } else {
            self
        }
    }
}

/// Spinning refresh glyph that rotates while a sync is in flight.
struct DSRefreshGlyph: View {
    let isSpinning: Bool
    @State private var angle: Double = 0

    var body: some View {
        Image(systemName: "arrow.clockwise")
            .rotationEffect(.degrees(angle))
            .onAppear { updateSpin(isSpinning) }
            .onChange(of: isSpinning) { updateSpin($0) }
    }

    private func updateSpin(_ spinning: Bool) {
        if spinning {
            angle = 0
            withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) { angle = 360 }
        } else {
            withAnimation(.easeOut(duration: 0.2)) { angle = 0 }
        }
    }
}

// MARK: - Segmented control

struct DSSegmentItem: Identifiable, Equatable {
    let id: String
    let title: String
    var systemImage: String? = nil
    var providerId: String? = nil
    var badgeColor: Color? = nil
    /// When true the title is only shown while the segment is selected (icon-only otherwise).
    var collapsesTitle: Bool = false
}

/// Pill-style segmented control with a sliding selection indicator.
struct DSSegmentedControl: View {
    let items: [DSSegmentItem]
    let selection: String
    let palette: ThemePalette
    var fillsWidth: Bool = true
    let onSelect: (String) -> Void
    @Namespace private var indicator

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items) { item in
                let isActive = item.id == selection
                Button {
                    withAnimation(DS.Motion.standard) { onSelect(item.id) }
                } label: {
                    HStack(spacing: 5) {
                        if let providerId = item.providerId {
                            ProviderLogoView(providerId: providerId, size: 11, color: item.badgeColor)
                        } else if let systemImage = item.systemImage {
                            Image(systemName: systemImage).font(.system(size: 11, weight: .semibold))
                        }
                        if !item.collapsesTitle || isActive {
                            Text(item.title)
                                .font(DS.Font.captionStrong)
                                .lineLimit(1)
                                .fixedSize()
                        }
                    }
                    .foregroundColor(isActive ? palette.primaryText : palette.secondaryText)
                    .padding(.horizontal, 10)
                    .frame(maxWidth: fillsWidth ? .infinity : nil)
                    .layoutPriority(isActive ? 1 : 0)
                    .frame(height: 24)
                    .background {
                        if isActive {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(palette.tabActiveFill)
                                .shadow(color: palette.tabActiveShadow, radius: 1.5, y: 0.5)
                                .matchedGeometryEffect(id: "segment", in: indicator)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(item.title)
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(isActive ? .isSelected : [])
            }
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.control + 1, style: .continuous)
                .fill(palette.tabContainerFill)
        )
    }
}

// MARK: - State view

enum DSStateKind {
    case loading(title: String, message: String)
    case empty(title: String, message: String)
    case attention(title: String, message: String, providerId: String?)
    case info(title: String, message: String)
}

/// One component for loading / empty / attention / info states, with an optional action.
struct DSStateView: View {
    let kind: DSStateKind
    let palette: ThemePalette
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        DSSurface(palette: palette, padding: DS.Space.m) {
            HStack(alignment: .center, spacing: DS.Space.m) {
                leading
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(DS.Font.bodyStrong)
                        .foregroundColor(palette.primaryText)
                        .lineLimit(1)
                    Text(message)
                        .font(DS.Font.caption)
                        .foregroundColor(palette.mutedText)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: DS.Space.xs)
                if let actionTitle, let action {
                    Button(actionTitle, action: action)
                        .dsButton(.secondary, palette: palette)
                }
            }
        }
    }

    @ViewBuilder
    private var leading: some View {
        switch kind {
        case .loading:
            ProgressView().controlSize(.small).frame(width: 24, height: 24)
        case .empty:
            Image(systemName: "tray")
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(palette.mutedText)
                .frame(width: 24, height: 24)
        case .attention(_, _, let providerId):
            if let providerId {
                ProviderBadge(providerId: providerId, size: 24)
            } else {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 13))
                    .foregroundColor(palette.semanticWarning)
                    .frame(width: 24, height: 24)
            }
        case .info:
            Image(systemName: "eye.slash")
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(palette.mutedText)
                .frame(width: 24, height: 24)
        }
    }

    private var title: String {
        switch kind {
        case .loading(let t, _), .empty(let t, _), .attention(let t, _, _), .info(let t, _): return t
        }
    }

    private var message: String {
        switch kind {
        case .loading(_, let m), .empty(_, let m), .attention(_, let m, _), .info(_, let m): return m
        }
    }
}

/// Shimmering placeholder rows shown while the first snapshot loads.
struct DSSkeletonRows: View {
    let palette: ThemePalette
    var count: Int = 3
    @State private var phase: CGFloat = -1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: DS.Space.m) {
            ForEach(0..<count, id: \.self) { idx in
                HStack(spacing: DS.Space.s) {
                    RoundedRectangle(cornerRadius: 5).frame(width: 20, height: 20)
                    VStack(alignment: .leading, spacing: 6) {
                        RoundedRectangle(cornerRadius: 3).frame(width: idx == 1 ? 90 : 120, height: 8)
                        RoundedRectangle(cornerRadius: 2).frame(height: 4)
                    }
                    RoundedRectangle(cornerRadius: 3).frame(width: 32, height: 10)
                }
                .foregroundColor(palette.trackFill)
            }
        }
        .overlay(
            GeometryReader { geo in
                LinearGradient(
                    colors: [.clear, palette.primaryText.opacity(0.06), .clear],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: geo.size.width * 0.5)
                .offset(x: phase * geo.size.width)
            }
            .allowsHitTesting(false)
        )
        .clipped()
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.linear(duration: 1.3).repeatForever(autoreverses: false)) { phase = 1.5 }
        }
        .accessibilityLabel("Loading quotas")
    }
}

// MARK: - Measured size reporting

struct DSSizePreferenceKey: PreferenceKey {
    static var defaultValue: CGSize = .zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        let next = nextValue()
        if next != .zero { value = next }
    }
}

extension View {
    /// Reports this view's laid-out size up the tree.
    func dsReportSize() -> some View {
        background(
            GeometryReader { geo in
                Color.clear.preference(key: DSSizePreferenceKey.self, value: geo.size)
            }
        )
    }
}

// MARK: - Relative time

enum DSRelativeTime {
    /// "just now", "12s ago", "4m ago", "2h ago".
    static func short(since date: Date, now: Date = Date()) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(date)))
        if seconds < 5 { return "just now" }
        if seconds < 60 { return "\(seconds)s ago" }
        if seconds < 3600 { return "\(seconds / 60)m ago" }
        return "\(seconds / 3600)h ago"
    }
}

// MARK: - Banner

/// Compact tinted notice with an icon, two lines of text, trailing actions and optional dismiss.
struct DSBanner<Leading: View, Actions: View>: View {
    let title: String
    var message: String? = nil
    let tint: Color
    let palette: ThemePalette
    var onDismiss: (() -> Void)? = nil
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        HStack(spacing: DS.Space.s + 2) {
            leading()
                .frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(DS.Font.bodyStrong)
                    .foregroundColor(palette.primaryText)
                    .lineLimit(1)
                if let message {
                    Text(message)
                        .font(DS.Font.caption)
                        .foregroundColor(palette.secondaryText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            Spacer(minLength: DS.Space.xs)
            actions()
                .fixedSize()
                .layoutPriority(2)
            if let onDismiss {
                Button(action: onDismiss) {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
                }
                .dsButton(.icon, palette: palette)
                .help("Dismiss")
            }
        }
        .padding(.leading, DS.Space.s + 2)
        .padding(.trailing, DS.Space.xs + 2)
        .padding(.vertical, DS.Space.s)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.surface, style: .continuous)
                .fill(tint.opacity(palette.resolved.isLight ? 0.10 : 0.13))
                .overlay(
                    RoundedRectangle(cornerRadius: DS.Radius.surface, style: .continuous)
                        .strokeBorder(tint.opacity(0.30), lineWidth: 1)
                )
        )
        .transition(.opacity.combined(with: .move(edge: .top)))
    }
}

extension DSBanner where Actions == EmptyView {
    init(title: String, message: String? = nil, tint: Color, palette: ThemePalette, onDismiss: (() -> Void)? = nil, @ViewBuilder leading: @escaping () -> Leading) {
        self.init(title: title, message: message, tint: tint, palette: palette, onDismiss: onDismiss, leading: leading, actions: { EmptyView() })
    }
}

extension View {
    /// Fades the bottom edge when content overflows, so a cut-off row reads as "scroll for more".
    @ViewBuilder
    func dsScrollFade(_ active: Bool) -> some View {
        if active {
            self.mask(
                VStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, .black.opacity(0)], startPoint: .top, endPoint: .bottom)
                        .frame(height: 24)
                }
            )
        } else {
            self
        }
    }
}

// MARK: - Drag to reorder

private struct DSRowHeightsKey: PreferenceKey {
    static var defaultValue: [String: CGFloat] = [:]
    static func reduce(value: inout [String: CGFloat], nextValue: () -> [String: CGFloat]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}

/// Vertical stack whose items can be reordered by dragging (DragGesture-based, so it works inside
/// non-activating panels and the menu bar popover where AppKit drag sessions are unreliable).
///
/// While dragging, the item follows the pointer and its neighbours slide aside; on release
/// `onReorder` receives the new id order. Nested stacks work: a child's gesture wins over its parent's.
struct DSReorderableStack<Item: Identifiable, Content: View>: View where Item.ID == String {
    let items: [Item]
    var spacing: CGFloat = 0
    var isEnabled: Bool = true
    let onReorder: ([String]) -> Void
    @ViewBuilder let content: (Item, _ isDragging: Bool) -> Content

    @State private var heights: [String: CGFloat] = [:]
    @State private var workingOrder: [String]? = nil
    @State private var draggingId: String? = nil
    @State private var translation: CGFloat = 0
    @State private var startTop: CGFloat = 0

    private var order: [String] { workingOrder ?? items.map(\.id) }

    var body: some View {
        let byId = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        VStack(spacing: spacing) {
            ForEach(order.compactMap { byId[$0] }) { item in
                let isDragging = item.id == draggingId
                content(item, isDragging)
                    .background(
                        GeometryReader { geo in
                            Color.clear.preference(key: DSRowHeightsKey.self, value: [item.id: geo.size.height])
                        }
                    )
                    .offset(y: isDragging ? dragOffset(for: item.id) : 0)
                    .zIndex(isDragging ? 1 : 0)
                    .gesture(isEnabled ? dragGesture(for: item.id) : nil)
                    .accessibilityAction(named: "Move up") { move(item.id, by: -1) }
                    .accessibilityAction(named: "Move down") { move(item.id, by: 1) }
            }
        }
        .onPreferenceChange(DSRowHeightsKey.self) { heights = $0 }
    }

    /// Top edge of `id` in the current working order.
    private func top(of id: String, in ids: [String]) -> CGFloat {
        var y: CGFloat = 0
        for other in ids {
            if other == id { return y }
            y += (heights[other] ?? 0) + spacing
        }
        return y
    }

    /// Visual offset = pointer travel minus how far the row's slot has already moved.
    private func dragOffset(for id: String) -> CGFloat {
        translation - (top(of: id, in: order) - startTop)
    }

    private func dragGesture(for id: String) -> some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { value in
                if draggingId == nil {
                    draggingId = id
                    workingOrder = items.map(\.id)
                    startTop = top(of: id, in: items.map(\.id))
                }
                translation = value.translation.height
                updateTarget(for: id)
            }
            .onEnded { _ in
                let final = order
                withAnimation(DS.Motion.standard) {
                    draggingId = nil
                    translation = 0
                }
                if final != items.map(\.id) { onReorder(final) }
                workingOrder = nil
            }
    }

    /// Moves the dragged id to the slot whose midpoint its center has passed.
    private func updateTarget(for id: String) {
        let height = heights[id] ?? 0
        let center = startTop + translation + height / 2
        var others = order.filter { $0 != id }
        var y: CGFloat = 0
        var insertAt = others.count
        for (index, other) in others.enumerated() {
            let h = heights[other] ?? 0
            if center < y + h / 2 { insertAt = index; break }
            y += h + spacing
        }
        others.insert(id, at: insertAt)
        if others != order {
            withAnimation(DS.Motion.standard) { workingOrder = others }
        }
    }

    private func move(_ id: String, by delta: Int) {
        var ids = items.map(\.id)
        guard let index = ids.firstIndex(of: id), ids.indices.contains(index + delta) else { return }
        ids.swapAt(index, index + delta)
        onReorder(ids)
    }
}

/// Grip shown on reorderable rows in arrange mode.
struct DSDragHandle: View {
    let palette: ThemePalette

    var body: some View {
        Image(systemName: "line.3.horizontal")
            .font(.system(size: 11, weight: .semibold))
            .foregroundColor(palette.mutedText)
            .frame(width: 16, height: 16)
            .accessibilityHidden(true)
    }
}

extension View {
    /// Lifted look for the item being dragged.
    func dsDragLift(_ isDragging: Bool, palette: ThemePalette) -> some View {
        self
            .scaleEffect(isDragging ? 1.02 : 1)
            .shadow(color: Color.black.opacity(isDragging ? (palette.resolved.isLight ? 0.18 : 0.45) : 0), radius: isDragging ? 10 : 0, y: isDragging ? 4 : 0)
            .animation(DS.Motion.quick, value: isDragging)
    }
}
