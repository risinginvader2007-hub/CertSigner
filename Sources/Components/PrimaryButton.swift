import SwiftUI

/// The button family. One solid key per screen; everything else steps back into the page.
struct AppButtonStyle: ButtonStyle {
    enum Kind {
        /// The main action: solid ink, one per screen.
        case primary
        /// A flat tonal fill.
        case secondary
        /// The same flat fill with a red label.
        case destructive
        /// On a cover: a pale key that reads on any picture.
        case cover
        /// Text that can be tapped: accent, underlined.
        case text
        case destructiveText
    }

    enum Size {
        /// 50 pt, as wide as it is given.
        case regular
        /// 42 pt, for a pair inside a list.
        case medium
        /// 34 pt, hugs its label (44 pt to touch): the action of one row.
        case compact
    }

    var kind: Kind = .primary
    var size: Size = .regular
    var isLoading = false

    func makeBody(configuration: Configuration) -> some View {
        AppButtonBody(configuration: configuration, kind: kind, size: size, isLoading: isLoading)
    }
}

private struct AppButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let kind: AppButtonStyle.Kind
    let size: AppButtonStyle.Size
    let isLoading: Bool

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.prismAccent) private var accent
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.prismKeyBacking) private var backing

    private var isText: Bool { kind == .text || kind == .destructiveText }
    private var active: Bool { isEnabled || isLoading }

    var body: some View {
        // Engagement and compression resolve from the real isPressed, so a quick tap or a cancelled
        // touch retargets from the pose on screen and never jumps.
        let context = MotionContext(isVisible: true, isSceneActive: scenePhase == .active, reduceMotion: reduceMotion)
        let pose = PressPose(isPressed: configuration.isPressed, isEnabled: isEnabled, isLoading: isLoading, context: context)
        Group {
            if isText { textLabel(pressed: pose.isEngaged) } else { key(pressed: pose.isEngaged) }
        }
        .scaleEffect(pose.allowsCompression && !isText ? 0.965 : 1)
        .animation(PrismMotion.animation(pose.isEngaged ? .press : .release, reduceMotion: reduceMotion), value: pose)
        .frame(minHeight: Prism.Metrics.minTarget)
        .contentShape(Rectangle())
    }

    private func textLabel(pressed: Bool) -> some View {
        let color = !active ? Prism.inkDisabled : (kind == .destructiveText ? Prism.bad : accent.text)
        return configuration.label
            .labelStyle(KeyLabelStyle())
            .prismText(.button)
            .multilineTextAlignment(.leading)
            .underline(active, color: color.opacity(0.36))
            .foregroundStyle(color)
            .opacity(pressed ? 0.55 : 1)
    }

    private func key(pressed: Bool) -> some View {
        let large = typeSize.isAccessibilitySize
        let shape = RoundedRectangle(cornerRadius: radius(large), style: .continuous)
        return configuration.label
            .labelStyle(KeyLabelStyle())
            .prismText(size == .regular ? .button : .keySmall)
            .lineLimit(large ? 2 : 1)
            .minimumScaleFactor(0.75)
            .foregroundStyle(ink)
            .padding(.horizontal, size == .regular ? 16 : 13)
            .padding(.vertical, large ? 8 : 0)
            .frame(maxWidth: size == .compact ? nil : .infinity, minHeight: height(large))
            .background {
                surface(shape, pressed: pressed)
                    .background { if let backing { shape.fill(backing) } }
            }
            .overlay {
                if contrast == .increased && active && kind != .primary && kind != .cover {
                    shape.strokeBorder(ink.opacity(0.6), lineWidth: 1)
                }
            }
            .contentShape(shape)
            .contentShape(.hoverEffect, shape)
            .hoverEffect(.highlight)
    }

    private func height(_ large: Bool) -> CGFloat {
        switch size {
        case .regular: return large ? 60 : 50
        case .medium: return large ? 56 : 42
        case .compact: return large ? 50 : 34
        }
    }

    private func radius(_ large: Bool) -> CGFloat {
        switch size {
        case .regular: return large ? 17 : Prism.Radius.key
        case .medium: return large ? 16 : Prism.Radius.keyMedium
        case .compact: return large ? 14 : Prism.Radius.keySmall
        }
    }

    private var ink: Color {
        guard active else { return Prism.inkDisabled }
        switch kind {
        case .primary: return Prism.onKey
        case .destructive: return Prism.bad
        case .cover: return Prism.rgb(0x171616)
        default: return Prism.ink
        }
    }

    @ViewBuilder
    private func surface(_ shape: RoundedRectangle, pressed: Bool) -> some View {
        let dark = scheme == .dark
        if !active {
            shape.fill(Prism.fillDisabled)
        } else if kind == .primary || kind == .cover {
            shape
                .fill(kind == .cover ? AnyShapeStyle(Prism.coverKey)
                                     : AnyShapeStyle(LinearGradient(colors: [Prism.keyTop, Prism.keyBottom], startPoint: .top, endPoint: .bottom)))
                .overlay {
                    // The lit top edge; gone while the key is down.
                    shape.strokeBorder(LinearGradient(stops: [.init(color: .white.opacity(dark || kind == .cover ? 1 : 0.22), location: 0),
                                                              .init(color: .white.opacity(0), location: 0.22)],
                                                      startPoint: .top, endPoint: .bottom), lineWidth: 0.5)
                        .opacity(pressed ? 0 : 1)
                }
                .overlay { shape.fill(.black.opacity(pressed ? (dark || kind == .cover ? 0.11 : 0.3) : 0)) }
                .shadow(color: dark ? .black.opacity(0.5) : Prism.rgb(0x362E26).opacity(0.30), radius: pressed ? 0 : 1, y: pressed ? 0 : 1)
        } else {
            shape.fill(pressed ? Prism.fillPressed : Prism.fill)
        }
    }
}

/// Icon and title, 8 pt apart.
private struct KeyLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: Space.x2) {
            configuration.icon.imageScale(.medium)
            configuration.title
        }
    }
}

extension ButtonStyle where Self == AppButtonStyle {
    static func app(_ kind: AppButtonStyle.Kind = .primary, size: AppButtonStyle.Size = .regular) -> AppButtonStyle {
        AppButtonStyle(kind: kind, size: size)
    }
}

/// Press feedback for a whole row: a faint wash that reaches a little past the text. No scale, so
/// nothing in a list shifts.
struct RowPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PrismPressStyle(scale: 1) { configuration, pose in
            configuration.label
                .contentShape(Rectangle())
                .background {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Prism.ink.opacity(pose.isEngaged ? 0.07 : 0))
                        .padding(.horizontal, -10)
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
            HStack(spacing: Space.x2) {
                if isLoading {
                    ProgressView().tint(kind == .primary ? Prism.onKey : Prism.ink)
                } else if let systemImage {
                    Image(systemName: systemImage)
                }
                Text(title)
            }
        }
        .buttonStyle(AppButtonStyle(kind: kind, isLoading: isLoading))
        .disabled(isLoading)
        .animation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion), value: isLoading)
        .accessibilityLabel(title)
    }
}

/// Two keys side by side, the first one wider. They stack at accessibility text sizes.
struct KeyPair<Lead: View, Other: View>: View {
    var weights: (CGFloat, CGFloat) = (1.5, 1)
    @ViewBuilder var lead: Lead
    @ViewBuilder var other: Other
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            // Full height even where a list offers less, or the keys would touch.
            VStack(spacing: 10) { lead; other }.fixedSize(horizontal: false, vertical: true)
        } else {
            WeightedRow(weights: [weights.0, weights.1], spacing: Space.x2) { lead; other }
        }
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
        let total = proposal.replacingUnspecifiedDimensions(by: CGSize(width: 320, height: 50)).width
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
