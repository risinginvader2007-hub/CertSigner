import SwiftUI

/// The four lights of the signing arc, one per real `SigningStep`.
struct SigningArcState: Equatable {
    enum Light: Equatable {
        case waiting
        /// Filled by measured progress, 0…1 of this step.
        case measured(Double)
        /// Working with no measure: the light travels its part instead of pretending to fill it.
        case travelling
        case done
        /// Stopped here, with the share reached.
        case failed(Double)
    }

    var lights: [Light] = Array(repeating: .waiting, count: SigningArcState.parts.count)
    /// The signed app is saved. Only then do the lights join into one ring.
    var committed = false

    /// Each step's share of the channel: unpack, patch, sign, package.
    static let parts: [ClosedRange<Double>] = [0...0.30, 0.30...0.37, 0.37...0.85, 0.85...1]
    /// Dark gap between two steps, as a share of the circle.
    static let gap = 0.0105
    static let travelPeriod: TimeInterval = 1.9

    var isTravelling: Bool { !committed && lights.contains(.travelling) }

    /// The lit stretch of step `index`, as shares of the whole circle.
    func lit(_ index: Int) -> ClosedRange<Double>? {
        let part = Self.parts[index]
        if committed { return part }
        let a = part.lowerBound + Self.gap, b = part.upperBound - Self.gap
        switch lights[index] {
        case .waiting, .travelling: return nil
        case .done: return a...b
        case let .measured(f), let .failed(f): return a...(a + (b - a) * min(1, max(0, f.isFinite ? f : 0)))
        }
    }

    /// Steps that light at the same moment do it one after the other, in the order they were done.
    static let together = Array(repeating: TimeInterval.zero, count: parts.count)
    static let stagger: TimeInterval = 0.11

    static func delays(from old: SigningArcState, to new: SigningArcState) -> [TimeInterval] {
        var waiting = 0.0
        return parts.indices.map { index in
            // A step that was already lit, or is still filling, follows its own progress at once.
            guard old.lit(index) == nil, new.lit(index) != nil else { return 0 }
            defer { waiting += stagger }
            return waiting
        }
    }

    /// How long the travelling light of step `index` is.
    static func tail(_ index: Int) -> Double {
        let part = parts[index]
        return min(0.235, (part.upperBound - part.lowerBound - 2 * gap) * 0.55)
    }

    /// Where its head is at `phase` 0…1. It enters and leaves its part completely, so the loop has no jump.
    static func head(_ index: Int, phase: Double) -> Double {
        let part = parts[index], a = part.lowerBound + gap, b = part.upperBound - gap
        return a + (b - a + tail(index)) * min(1, max(0, phase))
    }
}

/// One continuous machined channel around the dial. The channel is a still layer; only the lights move.
struct PrismSigningArc: View {
    let state: SigningArcState
    var delays = SigningArcState.together
    /// False when hidden, in the background or with Reduce Motion: the travelling light rests mid-channel.
    var animates = true

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.prismAccent) private var accent

    /// The drawing: a 358 pt square, channel radius 166.5, 9.5 wide, light 5 wide.
    static let side: CGFloat = 358
    private static let radius: CGFloat = 166.5

    private var dark: Bool { scheme == .dark }
    private var moves: Bool { animates && !reduceMotion && state.isTravelling }

    var body: some View {
        GeometryReader { proxy in
            let unit = min(proxy.size.width, proxy.size.height) / Self.side
            ZStack {
                PrismArcChannel(dark: dark, unit: unit).equatable()
                ForEach(state.lights.indices, id: \.self) { index in
                    // Always there, so a light grows out of the start of its part instead of fading in.
                    let range = state.lit(index), start = SigningArcState.parts[index].lowerBound + SigningArcState.gap
                    light(range ?? start...start, tone(index), unit: unit)
                        .opacity(range == nil ? 0 : 1)
                        .animation(PrismMotion.animation(state.committed ? .elevation : .progress, reduceMotion: reduceMotion)
                            .delay(reduceMotion ? 0 : delays[index]), value: state)
                }
                if let index = state.lights.firstIndex(of: .travelling), !state.committed {
                    light(full(index), accent.light.opacity(0.20), glow: false, unit: unit)
                    PrismTraveller(index: index, color: accent.light, unit: unit, moves: moves)
                    .transition(.opacity)
                }
            }
            .frame(width: 2 * Self.radius * unit, height: 2 * Self.radius * unit)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
        .animation(PrismMotion.animation(state.committed ? .elevation : .progress, reduceMotion: reduceMotion), value: state)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func full(_ index: Int) -> ClosedRange<Double> {
        let part = SigningArcState.parts[index]
        return (part.lowerBound + SigningArcState.gap)...(part.upperBound - SigningArcState.gap)
    }

    private func tone(_ index: Int) -> Color {
        if state.committed { return Prism.done }
        if case .failed = state.lights[index] { return Prism.stopped }
        return accent.light
    }

    private func light(_ range: ClosedRange<Double>, _ color: Color, glow: Bool = true, unit: CGFloat) -> some View {
        let arc = Circle().trim(from: range.lowerBound, to: range.upperBound)
        return ZStack {
            if glow {
                arc.stroke(color.opacity(0.34), style: StrokeStyle(lineWidth: 8 * unit, lineCap: .round)).blur(radius: 5.5 * unit)
            }
            arc.stroke(color, style: StrokeStyle(lineWidth: 5 * unit, lineCap: .round))
        }
        .rotationEffect(.degrees(-90))
    }
}

/// The light that runs through a step nobody can measure. It is drawn once; while it runs only its
/// angle changes, and its part of the channel is a still mask.
private struct PrismTraveller: View {
    let index: Int
    let color: Color
    let unit: CGFloat
    let moves: Bool

    var body: some View {
        let part = SigningArcState.parts[index], gap = SigningArcState.gap, tail = SigningArcState.tail(index)
        // 60 a second is smooth at this speed, and a signing can take minutes.
        TimelineView(.animation(minimumInterval: 1 / 60, paused: !moves)) { context in
            let phase = moves
                ? (context.date.timeIntervalSinceReferenceDate / SigningArcState.travelPeriod).truncatingRemainder(dividingBy: 1)
                : 0.60
            let angle = Angle.degrees((SigningArcState.head(index, phase: phase) - tail) * 360)
            ZStack {
                Comet(tail: tail, color: color, unit: unit, glows: true).equatable().rotationEffect(angle).mask { softPart(part) }
                Comet(tail: tail, color: color, unit: unit, glows: false).equatable().rotationEffect(angle).mask {
                    Circle().trim(from: part.lowerBound + gap, to: part.upperBound - gap).stroke(style: StrokeStyle(lineWidth: 7 * unit))
                }
            }
        }
        .rotationEffect(.degrees(-90))
    }

    /// The glow thins out in the gaps to the neighbouring steps instead of being cut.
    private func softPart(_ part: ClosedRange<Double>) -> some View {
        let length = part.upperBound - part.lowerBound, edge = 2 * SigningArcState.gap / length
        return Circle().trim(from: part.lowerBound, to: part.upperBound)
            .stroke(AngularGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: edge),
                                            .init(color: .black, location: 1 - edge), .init(color: .clear, location: 1)],
                                    center: .center, startAngle: .degrees(part.lowerBound * 360), endAngle: .degrees(part.upperBound * 360)),
                    style: StrokeStyle(lineWidth: 34 * unit))
    }

    /// One picture, with its tail at angle zero.
    private struct Comet: View, Equatable {
        let tail: Double
        let color: Color
        let unit: CGFloat
        let glows: Bool

        var body: some View {
            let room = 18 * unit
            Circle().trim(from: 0, to: tail)
                .stroke(AngularGradient(stops: [.init(color: color.opacity(0), location: 0), .init(color: color.opacity(0.45), location: 0.6),
                                                .init(color: color, location: 0.95), .init(color: color, location: 1)],
                                        center: .center, startAngle: .zero, endAngle: .degrees(tail * 360)),
                        style: StrokeStyle(lineWidth: 5 * unit))
                .blur(radius: glows ? 5 * unit : 0)
                .opacity(glows ? 0.55 : 1)
                .padding(room)
                .drawingGroup()
                .padding(-room)
        }
    }
}

/// The recessed channel: a lit lower lip, the groove, and its inner shadow. Drawn once per size and appearance.
private struct PrismArcChannel: View, Equatable {
    let dark: Bool
    let unit: CGFloat

    var body: some View {
        let width = 9.5 * unit
        ZStack {
            Circle().stroke(Color.white.opacity(dark ? 0.10 : 0.9), lineWidth: width).offset(x: 0.6 * unit, y: 0.8 * unit)
            Circle().stroke(Prism.rgb(dark ? 0x151516 : 0xD6D1CB)
                .shadow(.inner(color: dark ? .black.opacity(0.9) : Color(red: 54 / 255, green: 46 / 255, blue: 38 / 255).opacity(0.62),
                               radius: 0.8 * unit, x: 0.8 * unit, y: 1.2 * unit)), lineWidth: width)
        }
    }
}

/// The instrument inside the arc: the certificate's own dial and crystal, with the app's icon at its
/// centre.
struct SigningDial<Icon: View>: View {
    /// Finished share of the run; lights the ticks.
    let share: Double
    let accent: SIMD3<Float>
    @ViewBuilder var icon: () -> Icon

    @Environment(\.colorScheme) private var scheme
    /// The drawing: a 264 pt square holding a crystal of radius 116.
    private static var side: CGFloat { 264 }

    var body: some View {
        GeometryReader { proxy in
            let unit = min(proxy.size.width, proxy.size.height) / Self.side
            ZStack {
                PrismOptics(darkness: scheme == .dark ? 1 : 0, fraction: share, accent: accent, shape: .lens, lensRadius: 116, lensCenter: .zero, unit: unit)
                    .background {
                        Circle().fill(.black).padding(4 * unit)
                            .shadow(color: scheme == .dark ? .black.opacity(0.7) : Prism.rgb(0x181410).opacity(0.28), radius: 8 * unit, x: -5 * unit, y: 14 * unit)
                    }
                icon()
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .animation(PrismMotion.animation(.progress), value: share)
        .accessibilityHidden(true)
    }
}
