import SwiftUI

// Materials. The ground is one quiet colour. Tiles lie on it, recesses are let into it, keys are raised.
// The certificate and the signing instrument are the only glass the app draws; Liquid Glass is the
// system's, and stays on system controls and the round buttons that float above content.

/// The ground behind every screen.
struct PrismGround: View {
    var body: some View {
        Prism.ground
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

// MARK: - Floating glass

private struct PrismGlass<S: InsettableShape>: ViewModifier {
    let shape: S
    let interactive: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if reduceTransparency {
            content.background(Prism.raised, in: shape).overlay(shape.strokeBorder(Prism.outline, lineWidth: 1))
        } else {
            content.glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
        }
    }
}

extension View {
    /// Liquid Glass for the few controls that float above content.
    func prismGlass<S: InsettableShape>(in shape: S, interactive: Bool = false) -> some View { modifier(PrismGlass(shape: shape, interactive: interactive)) }
}

// MARK: - Status

/// What a word's colour says. One signal means that something needs doing.
enum PrismTone: Equatable {
    case ok, signal, neutral

    var color: Color {
        switch self {
        case .ok: return Prism.ok
        case .signal: return Prism.signal
        case .neutral: return Prism.ink2
        }
    }

    init(_ status: CertificateStatus) {
        switch status {
        case .valid: self = .ok
        case .expiringSoon, .expired: self = .signal
        case .unknown: self = .neutral
        }
    }
}

/// A dot beside a status line.
struct PrismDot: View {
    var color: Color = Prism.signal
    /// A ring: there is nothing to do.
    var isHollow = false
    @ScaledMetric(relativeTo: .subheadline) private var side: CGFloat = 7

    var body: some View {
        Circle()
            .strokeBorder(isHollow ? Prism.ink3 : color, lineWidth: isHollow ? 1.5 : side / 2)
            .frame(width: side, height: side)
            .accessibilityHidden(true)
    }
}

// MARK: - Switch

/// The app's switch: a recess when it is off, solid ink when it is on. It says its state three ways:
/// where the knob is, the fill, and the mark on the track. VoiceOver and Switch Control meet a toggle.
struct PrismToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View { Row(configuration: configuration) }

    // Not "Body": that name is the protocol's own associated type.
    private struct Row: View {
        let configuration: ToggleStyleConfiguration
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            HStack(spacing: Space.x4) {
                configuration.label.frame(maxWidth: .infinity, alignment: .leading)
                PrismSwitch(isOn: configuration.$isOn).opacity(isEnabled ? 1 : 0.45)
            }
            .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch) }
        }
    }
}

struct PrismSwitch: View {
    @Binding var isOn: Bool
    @Environment(\.prismAccent) private var accent
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The light in the knob comes on once it has arrived.
    @State private var isLit: Bool
    @State private var pull: CGFloat = 0
    @GestureState private var isHeld = false

    init(isOn: Binding<Bool>) {
        _isOn = isOn
        _isLit = State(initialValue: isOn.wrappedValue)
    }

    private static let travel: CGFloat = 24

    var body: some View {
        let dark = scheme == .dark, x = min(Self.travel, max(0, (isOn ? Self.travel : 0) + pull))
        ZStack(alignment: .leading) {
            Color.clear.prismRecess(Capsule())
            Capsule().strokeBorder(Prism.switchEdge, lineWidth: 1).opacity(isOn ? 0 : 1)
            Capsule().fill(Prism.solid).opacity(isOn ? 1 : 0)
            // I and O, as the system's own On/Off labels.
            Capsule().fill(Prism.onSolid.opacity(0.6)).frame(width: 2, height: 11).offset(x: 15).opacity(isOn ? 1 : 0)
            Circle().strokeBorder(Prism.ink3, lineWidth: 1.5).frame(width: 9, height: 9).offset(x: 38).opacity(isOn ? 0 : 1)
            Circle()
                .fill(isOn ? Prism.onSolid : dark ? Prism.rgb(0x8E9095) : .white)
                .overlay { Circle().strokeBorder(.black.opacity(0.14), lineWidth: 0.5) }
                .overlay { Circle().fill(accent.fill).frame(width: 6, height: 6).opacity(isLit && isOn ? 1 : 0) }
                .shadow(color: .black.opacity(dark ? 0.5 : 0.2), radius: 2.5, y: 1.5)
                .frame(width: isHeld ? 31 : 28, height: 28)
                .offset(x: 3 + x - (isHeld && x > Self.travel / 2 ? 3 : 0))
        }
        .frame(width: 58, height: 34)
        .contentShape(Rectangle().inset(by: -6))
        .onTapGesture { flip(to: !isOn) }
        .gesture(
            DragGesture(minimumDistance: 8)
                .updating($isHeld) { _, held, _ in held = true }
                .onChanged { pull = $0.translation.width }
                .onEnded { value in
                    let end = (isOn ? Self.travel : 0) + value.predictedEndTranslation.width
                    flip(to: end > Self.travel / 2)
                }
        )
        .onChange(of: isOn) { _, on in
            guard on else { isLit = false; return }
            withAnimation(.easeOut(duration: reduceMotion ? 0 : 0.16).delay(reduceMotion ? 0 : 0.18)) { isLit = true }
        }
        .animation(reduceMotion ? .easeOut(duration: 0.12) : PrismMotion.animation(.toggle), value: isOn)
        .animation(reduceMotion ? nil : PrismMotion.animation(.press), value: isHeld)
    }

    private func flip(to on: Bool) {
        withAnimation(reduceMotion ? .easeOut(duration: 0.12) : PrismMotion.animation(.toggle)) {
            pull = 0
            if on != isOn {
                Haptics.selection()
                isOn = on
            }
        }
    }
}
