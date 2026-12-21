import SwiftUI

/// The key family. Solids act: one raised key per screen carries its symbol on a solid disc; everything
/// else steps back to an outline or to words.
struct AppButtonStyle: ButtonStyle {
    enum Kind {
        /// The main action: raised, its symbol on a disc of solid ink.
        case primary
        /// Outlined.
        case secondary
        /// Removes or stops something.
        case destructive
        /// Words that can be tapped, in the accent.
        case text
        /// The same words, said quietly.
        case quiet
        case destructiveText
    }

    enum Size {
        /// 56 pt, as wide as it is given.
        case regular
        /// 44 pt, as wide as it is given.
        case medium
        /// 34 pt, hugs its label (44 pt to touch): the action of one row.
        case compact
    }

    var kind: Kind = .primary
    var size: Size = .regular
    var isLoading = false
    /// Where its words stand. Keys of one pair line their discs up at the leading edge.
    var alignment: Alignment = .center

    func makeBody(configuration: Configuration) -> some View {
        AppButtonBody(configuration: configuration, kind: kind, size: size, isLoading: isLoading, alignment: alignment)
    }
}

private struct AppButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let kind: AppButtonStyle.Kind
    let size: AppButtonStyle.Size
    let isLoading: Bool
    let alignment: Alignment

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.prismAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityShowButtonShapes) private var showsShapes
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.prismKeyBacking) private var backing
    @Environment(\.prismKeyIsTight) private var isTight

    private var isText: Bool { kind == .text || kind == .quiet || kind == .destructiveText }
    private var active: Bool { isEnabled || isLoading }
    private var isLarge: Bool { typeSize.isAccessibilitySize }

    var body: some View {
        // Engagement and compression resolve from the real isPressed, so a quick tap or a cancelled
        // touch retargets from the pose on screen and never jumps.
        let context = MotionContext(isVisible: true, isSceneActive: scenePhase == .active, reduceMotion: reduceMotion)
        let pose = PressPose(isPressed: configuration.isPressed, isEnabled: isEnabled, isLoading: isLoading, context: context)
        Group {
            if isText { words(pressed: pose.isEngaged) } else { key(pressed: pose.isEngaged) }
        }
        .environment(\.prismKeyIsPressed, pose.allowsCompression)
        .scaleEffect(pose.allowsCompression && !isText ? 0.965 : 1)
        .animation(PrismMotion.animation(pose.isEngaged ? .press : .release, reduceMotion: reduceMotion), value: pose)
        .frame(minHeight: Prism.Metrics.minTarget)
        .contentShape(Rectangle())
    }

    private var wordInk: Color {
        guard active else { return Prism.inkDisabled }
        switch kind {
        case .destructiveText: return Prism.signal
        case .quiet: return Prism.ink2
        default: return accent.text
        }
    }

    private func words(pressed: Bool) -> some View {
        configuration.label
            .labelStyle(KeyLabelStyle(disc: nil, symbol: 17, gap: Space.x2))
            .prismText(size == .regular ? .button : .keySmall)
            .fontWeight(.medium)
            .multilineTextAlignment(.leading)
            .underline(showsShapes && active)
            .foregroundStyle(wordInk)
            .opacity(pressed ? 0.5 : 1)
    }

    private func key(pressed: Bool) -> some View {
        configuration.label
            .labelStyle(KeyLabelStyle(disc: disc, symbol: size == .regular ? 18 : size == .medium ? 16 : 14, gap: size == .regular && !isTight ? 12 : 8, edge: (size == .regular ? 8 : 6) - sides, isActive: active))
            .prismText(size == .regular ? .button : size == .medium ? .keyMedium : .keySmall)
            .lineLimit(isLarge ? 3 : 1)
            .minimumScaleFactor(0.8)
            .foregroundStyle(ink)
            .padding(.horizontal, sides)
            .padding(.vertical, isLarge ? 9 : 0)
            .frame(maxWidth: size == .compact ? nil : .infinity, minHeight: height, alignment: alignment)
            .background { surface(pressed: pressed) }
            .contentShape(Capsule())
            .contentShape(.hoverEffect, Capsule())
            .hoverEffect(.highlight)
    }

    /// The side of the disc the symbol of a raised key stands on.
    private var disc: CGFloat? {
        guard kind == .primary, size != .compact else { return nil }
        return size == .regular ? 40 : 32
    }

    private var sides: CGFloat {
        switch size {
        case .regular: return isTight ? 13 : 20
        case .medium: return 16
        case .compact: return 14
        }
    }

    private var height: CGFloat {
        switch size {
        case .regular: return isLarge ? 64 : Prism.Metrics.key
        case .medium: return isLarge ? 56 : 44
        case .compact: return isLarge ? 48 : 34
        }
    }

    private var ink: Color {
        guard active else { return Prism.inkDisabled }
        return kind == .destructive ? Prism.signal : Prism.ink
    }

    @ViewBuilder
    private func surface(pressed: Bool) -> some View {
        ZStack {
            if let backing { Capsule().fill(backing) }
            if !active {
                Capsule().strokeBorder(Prism.outline, lineWidth: 1)
            } else {
                switch kind {
                case .primary: Color.clear.prismRaised(Capsule())
                case .destructive: Capsule().fill(Prism.signalWash)
                default: Capsule().strokeBorder(Prism.outline, lineWidth: 1)
                }
                Capsule().fill(Prism.pressed).opacity(pressed ? 1 : 0)
            }
        }
    }
}

/// Symbol and title. On a raised key the symbol has its own disc, 8 pt from the key's edge.
private struct KeyLabelStyle: LabelStyle {
    var disc: CGFloat?
    let symbol: CGFloat
    let gap: CGFloat
    /// From the words' margin to the disc's: the disc is as far from the key's end as from its sides.
    var edge: CGFloat = 0
    var isActive = true

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: gap) {
            if let disc {
                configuration.icon
                    .font(.system(size: symbol, weight: .semibold))
                    .foregroundStyle(isActive ? Prism.onSolid : Prism.ink3)
                    .frame(width: disc, height: disc)
                    .background { KeyDisc(isActive: isActive) }
                    .padding(.leading, edge)
            } else {
                configuration.icon.font(.system(size: symbol, weight: .semibold))
            }
            configuration.title
        }
    }
}

/// The small solid disc on a raised key.
struct KeyDisc: View {
    var isActive = true
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if isActive {
            Circle().fill(Prism.solid)
                .overlay { Circle().strokeBorder(LinearGradient(stops: [.init(color: .white.opacity(scheme == .dark ? 0.6 : 0.2), location: 0), .init(color: .clear, location: 0.2)],
                                                                startPoint: .top, endPoint: .bottom), lineWidth: 0.75) }
                .shadow(color: .black.opacity(scheme == .dark ? 0.5 : 0.28), radius: 1.5, y: 1)
                .shadow(color: .black.opacity(scheme == .dark ? 0 : 0.18), radius: 4, y: 3)
        } else {
            Color.clear.prismRecess(Circle())
        }
    }
}

extension ButtonStyle where Self == AppButtonStyle {
    static func app(_ kind: AppButtonStyle.Kind = .primary, size: AppButtonStyle.Size = .regular, alignment: Alignment = .center) -> AppButtonStyle {
        AppButtonStyle(kind: kind, size: size, alignment: alignment)
    }
}

extension EnvironmentValues {
    /// The key a symbol stands on is down.
    @Entry var prismKeyIsPressed = false
    /// Beside another key where there is little room.
    @Entry var prismKeyIsTight = false
}

/// The two symbols of Home's pair, drawn on one 24 pt grid so they weigh the same. Each answers the press
/// and nothing runs by itself.
enum KeySymbol {
    /// One bolt, one cut: two equal halves that close up under the finger.
    struct QuickSign: View {
        @Environment(\.prismKeyIsPressed) private var isPressed

        var body: some View {
            ZStack {
                Polygon([(14.2, 2.2), (4.8, 13.6), (9.5, 13.6), (13, 9.4)]).fill().offset(x: isPressed ? 0.4 : 0, y: isPressed ? 0.33 : 0)
                Polygon([(9.2, 21.8), (19.2, 9.6), (14.5, 9.6), (11, 13.8)]).fill().offset(x: isPressed ? -0.4 : 0, y: isPressed ? -0.33 : 0)
            }
            .frame(width: 19, height: 19)
            .environment(\.layoutDirection, .leftToRight)
        }
    }

    /// An arrow that meets its tray.
    struct Import: View {
        @Environment(\.prismKeyIsPressed) private var isPressed

        var body: some View {
            let line = StrokeStyle(lineWidth: 2.1 * 19 / 24, lineCap: .butt, lineJoin: .miter)
            ZStack {
                ZStack {
                    Polygon([(12, 4), (12, 15)], isClosed: false).stroke(style: line)
                    Polygon([(7.5, 10.5), (12, 15), (16.5, 10.5)], isClosed: false).stroke(style: line)
                }
                .offset(y: isPressed ? 1.35 : 0)
                Polygon([(5, 20), (19, 20)], isClosed: false).stroke(style: line)
            }
            .frame(width: 19, height: 19)
        }
    }

    /// Points on the 24 pt grid.
    private struct Polygon: Shape {
        let points: [(CGFloat, CGFloat)]
        var isClosed = true

        init(_ points: [(CGFloat, CGFloat)], isClosed: Bool = true) {
            self.points = points
            self.isClosed = isClosed
        }

        func path(in rect: CGRect) -> Path {
            let unit = min(rect.width, rect.height) / 24
            return Path { path in
                path.addLines(points.map { CGPoint(x: rect.minX + $0.0 * unit, y: rect.minY + $0.1 * unit) })
                if isClosed { path.closeSubpath() }
            }
        }
    }
}

/// A certificate that is pressed: it gives way a little and nothing is laid over it.
struct CardPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.985 : 1)
            .animation(PrismMotion.animation(configuration.isPressed ? .press : .release, reduceMotion: reduceMotion), value: configuration.isPressed)
    }
}

/// Press feedback for a whole row: a faint wash over it, cut by the tile it lies on. No scale, so
/// nothing in a list shifts.
struct RowPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PrismPressStyle(scale: 1) { configuration, pose in
            configuration.label
                .contentShape(Rectangle())
                .background {
                    Rectangle().fill(Prism.pressed).opacity(pose.isEngaged ? 1 : 0).padding(.horizontal, -Prism.Metrics.inset)
                }
        }
        .makeBody(configuration: configuration)
    }
}

/// Compresses an object you can pick up (a certificate, a cover).
struct PressableButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.965

    func makeBody(configuration: Configuration) -> some View {
        PrismPressStyle(scale: scale) { configuration, _ in configuration.label }
            .makeBody(configuration: configuration)
    }
}

/// A full-width key with an optional symbol and a loading state.
struct PrimaryButton: View {
    let title: String
    var systemImage: String? = nil
    var kind: AppButtonStyle.Kind = .primary
    var size: AppButtonStyle.Size = .regular
    var isLoading = false
    /// Off when the action itself ends in a haptic.
    var playsActivationHaptic = true
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            guard !isLoading else { return }
            if playsActivationHaptic { Haptics.impact(.medium) }
            action()
        } label: {
            Group {
                if isLoading {
                    Label { Text(title) } icon: { ProgressView().controlSize(.small).tint(kind == .primary ? Prism.onSolid : Prism.ink) }
                } else if let systemImage {
                    Label(title, systemImage: systemImage)
                } else {
                    Text(title)
                }
            }
            .transition(.handover)
        }
        .buttonStyle(AppButtonStyle(kind: kind, size: size, isLoading: isLoading))
        .disabled(isLoading)
        .animation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion), value: isLoading)
        .accessibilityLabel(title)
    }
}

/// A round glass control that stands on the page, where the system has no bar for it.
struct RoundGlassButton: View {
    let title: String
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Prism.ink)
                .frame(width: 48, height: 48)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .prismGlass(in: Circle(), interactive: true)
        .accessibilityLabel(title)
    }
}

/// Two keys side by side. They stack where both don't fit at full size: narrow screens, large text.
struct KeyPair<Lead: View, Other: View>: View {
    var weights: (CGFloat, CGFloat) = (1, 1)
    @ViewBuilder var lead: Lead
    @ViewBuilder var other: Other
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            stacked
        } else {
            ViewThatFits(in: .horizontal) {
                WeightedRow(weights: [weights.0, weights.1], spacing: Space.x3) { lead; other }
                // A narrow iPhone: less air in the keys before one goes under the other.
                WeightedRow(weights: [weights.0, weights.1], spacing: 10) { lead; other }.environment(\.prismKeyIsTight, true)
                stacked
            }
        }
    }

    // Full height even where a list offers less, or the keys would touch.
    private var stacked: some View {
        VStack(spacing: Space.x3) { lead; other }.fixedSize(horizontal: false, vertical: true)
    }
}

/// Splits its width by weight, the way the approved key rows do.
private struct WeightedRow: Layout {
    let weights: [CGFloat]
    let spacing: CGFloat

    private func widths(_ count: Int, total: CGFloat) -> [CGFloat] {
        let used = (0..<count).map { $0 < weights.count ? weights[$0] : 1 }
        let room = max(0, total - spacing * CGFloat(max(0, count - 1)))
        let sum = max(used.reduce(0, +), 0.001)
        return used.map { room * $0 / sum }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        // Asked for its own width, it is the one at which no key has to shrink its words.
        let sum = weights.prefix(subviews.count).reduce(0, +)
        let total = proposal.width ?? zip(subviews, weights).map { $0.sizeThatFits(.unspecified).width * sum / $1 }.max().map { $0 + spacing * CGFloat(subviews.count - 1) } ?? 0
        let w = widths(subviews.count, total: total)
        let height = zip(subviews, w).map { $0.sizeThatFits(.init(width: $1, height: nil)).height }.max() ?? 0
        return CGSize(width: total, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (view, width) in zip(subviews, widths(subviews.count, total: bounds.width)) {
            view.place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading, proposal: .init(width: width, height: bounds.height))
            x += width + spacing
        }
    }
}
