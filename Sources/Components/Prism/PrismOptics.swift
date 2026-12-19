import OSLog
import SwiftUI

/// What a certificate is made of. Material encodes kind: development, distribution, expired.
enum PrismMaterial: Int, CaseIterable {
    case obsidian, titanium, crystal

    /// Text engraved in light ink (true) or dark ink.
    func litFace(dark: Bool) -> Bool { self == .obsidian || dark }
}

/// The Metal slab with its crystal (`PrismOptics.metal`): one renderer for every certificate. It draws
/// only when an input changes, so a still certificate costs nothing after its first frame.
struct PrismOptics: View, Animatable, Equatable {
    enum Shape: Int { case card, lens, slab }

    var material: PrismMaterial = .obsidian
    /// 0 light room … 1 dark room. Continuous, so an appearance change relights the object.
    var darkness: Double
    /// Lit share of the 52 marks. Always a real value.
    var fraction: Double
    var accent: SIMD3<Float>
    /// The days printed under the crystal; nil leaves it empty.
    var days: Int?
    var light: CGPoint = PrismLight.rest
    var lensRadius: CGFloat = 74
    /// From the centre, y up.
    var lensCenter = CGPoint(x: 86, y: 0)
    var cornerRadius: CGFloat = 28
    /// Screen points per point of the drawing, so the object looks the same at every size.
    var unit: CGFloat = 1

    static let marks = 52

    var animatableData: AnimatablePair<AnimatablePair<Double, Double>, CGPoint.AnimatableData> {
        get { .init(.init(darkness, fraction), light.animatableData) }
        set {
            darkness = newValue.first.first
            fraction = newValue.first.second
            light.animatableData = newValue.second
        }
    }

    var body: some View {
        Drawing(optics: shown).equatable()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// What is drawn for these values. Most steps of a progress animation change nothing in the
    /// picture; they are the same drawing here and cost no pixels.
    private var shown: PrismOptics {
        var copy = self
        copy.fraction = Self.ticks(fraction)
        return copy
    }

    /// The share that stands for every share lighting the same marks. The shader lights mark `i` from
    /// `i + 0.5` and colours the last whole one, so the picture changes twice per mark and never between.
    static func ticks(_ share: Double) -> Double {
        // In the shader's own precision, so both round the same way on a boundary.
        let t = Float(share.isFinite ? min(1, max(0, share)) : 0) * Float(marks)
        let whole = (t + 0.001).rounded(.down), lit = (t + 0.5).rounded(.down)
        return (Double(whole) + (lit > whole ? 0.75 : 0.25)) / Double(marks)
    }

    /// The shader itself, for a screen of `scale` pixels per point.
    @MainActor
    func shader(size: CGSize, scale: CGFloat, plain: Bool = false) -> Shader {
        ShaderLibrary.prismCertificate(
            .float2(CGSize(width: size.width / unit, height: size.height / unit)), .float(scale * unit), .float(unit),
            .float2(light), .float(Float(material.rawValue)), .float(darkness), .float(fraction), .float3(accent.x, accent.y, accent.z),
            .float(lensRadius), .float2(lensCenter), .float(cornerRadius), .float(plain ? 1 : 0),
            .image(days.map(CrystalFigures.image(days:)) ?? CrystalFigures.none))
    }

    /// The expensive part: evaluated again only when the picture differs.
    private struct Drawing: View, Equatable {
        let optics: PrismOptics
        @Environment(\.displayScale) private var displayScale
        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

        private static let signposter = OSSignposter(subsystem: "CertSigner", category: .pointsOfInterest)

        nonisolated static func == (a: Drawing, b: Drawing) -> Bool { a.optics == b.optics }

        var body: some View {
            // Counts new pictures (not GPU time) in Instruments; free when nothing is recording.
            let _ = Self.signposter.emitEvent("Optics redraw")
            GeometryReader { proxy in
                Rectangle().colorEffect(optics.shader(size: proxy.size, scale: displayScale, plain: reduceTransparency))
            }
        }
    }

    /// Builds the GPU pipelines ahead of the first certificate and the first signing, so neither pays
    /// for shader compilation in the middle of a transition.
    @MainActor
    static func prewarm() async {
        let certificate = PrismOptics(darkness: 0, fraction: 0, accent: expired)
        do {
            try await certificate.shader(size: CGSize(width: 358, height: 226), scale: 3).compile(as: .colorEffect)
            try await InstrumentOptics(state: .init(), darkness: 0, accent: Accent(.aurora))
                .shader(size: CGSize(width: 316, height: 316), scale: 3).compile(as: .colorEffect)
        } catch {
            AppLog.error("optics: shader prewarm failed, \(error.localizedDescription)")
        }
    }

    // The leading mark, in linear light. A valid certificate's is the user's accent (`Accent.emitted`).
    static let expiring = emitted(255, 150, 60)
    static let expired = emitted(150, 150, 150)

    static func emitted(_ r: Double, _ g: Double, _ b: Double) -> SIMD3<Float> {
        func linear(_ v: Double) -> Float { Float(pow(v / 255, 2.2) * 1.1) }
        return SIMD3(linear(r), linear(g), linear(b))
    }
}

extension Accent {
    /// As the shader takes it: linear light.
    func emitted(dark: Bool) -> SIMD3<Float> {
        let c = dark ? resolved.fillDark : resolved.fillLight
        return PrismOptics.emitted(c.r * 255, c.g * 255, c.b * 255)
    }
}

// MARK: - The instrument

/// What a signing run looks like, from its real state. The instrument draws this and nothing else.
struct InstrumentState: Equatable {
    enum Phase: Int { case waiting, running, done, stopped }

    var phase: Phase = .waiting
    /// Measured share of the whole run.
    var share: Double = 0
    /// The signer is at work and gives no measure: its marks stay dark and one of them follows its lines.
    var isEstimated = false
    /// Lines the signer has written so far.
    var activity = 0
    /// It hasn't written one for a while.
    var isQuiet = false

    static let finished = InstrumentState(phase: .done, share: 1)

    static func stopped(at step: SigningStep, share: Double) -> InstrumentState {
        InstrumentState(phase: .stopped, share: step.progress(share))
    }

    /// Done needs the saved app; a full measure alone never closes the ring.
    init(step: SigningStep?, progress: Double, activity: Int = 0, isQuiet: Bool = false, failed: Bool, isCommitted: Bool) {
        if isCommitted { self = .finished; return }
        let share = progress.isFinite ? min(1, max(0, progress)) : 0
        if failed { self.init(phase: .stopped, share: share); return }
        self.init(phase: .running, share: min(share, SigningJob.uncommittedCeiling), isEstimated: step == .signing, activity: activity, isQuiet: isQuiet)
    }

    init(phase: Phase = .waiting, share: Double = 0, isEstimated: Bool = false, activity: Int = 0, isQuiet: Bool = false) {
        self.phase = phase
        self.share = share
        self.isEstimated = isEstimated
        self.activity = activity
        self.isQuiet = isQuiet
    }
}

/// The crystal alone, with the marks of a run printed on the dial under it. Two passes: the instrument,
/// and what its glass reflects, which belongs over the icon lying under the glass.
struct InstrumentOptics: View, Animatable, Equatable {
    var state: InstrumentState
    var share: Double
    /// 0 four parts … 1 one ring.
    var join: Double
    /// The light that goes round once when the app is saved.
    var sweep: Double
    /// The sign that it is over.
    var jewel: Double
    var darkness: Double
    var accent: Accent
    var light: CGPoint
    var isReflection: Bool

    init(state: InstrumentState, share: Double? = nil, join: Double = 0, sweep: Double = 1, jewel: Double = 0, darkness: Double, accent: Accent,
         light: CGPoint = PrismLight.rest, isReflection: Bool = false) {
        self.state = state
        self.share = share ?? state.share
        self.join = join
        self.sweep = sweep
        self.jewel = jewel
        self.darkness = darkness
        self.accent = accent
        self.light = light
        self.isReflection = isReflection
    }

    /// Shares of its side.
    static let lens: CGFloat = 0.44, icon: CGFloat = 0.30
    /// Under this many points 60 marks would be noise: one arc for each step instead.
    static let smallest: CGFloat = 120

    var animatableData: AnimatablePair<AnimatablePair<Double, Double>, AnimatablePair<AnimatablePair<Double, Double>, Double>> {
        get { .init(.init(share, join), .init(.init(sweep, jewel), darkness)) }
        set {
            share = newValue.first.first
            join = newValue.first.second
            sweep = newValue.second.first.first
            jewel = newValue.second.first.second
            darkness = newValue.second.second
        }
    }

    var body: some View {
        Drawing(optics: drawn).equatable()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// What is drawn for these values: most steps of a run change nothing in the picture.
    var drawn: InstrumentOptics {
        var copy = self
        copy.share = Self.ticks(share)
        // The reflection knows nothing of the run, so it is drawn once.
        if isReflection { (copy.state, copy.share, copy.join, copy.sweep, copy.jewel) = (InstrumentState(), 0, 0, 1, 0) }
        return copy
    }

    /// Sixty marks: mark `i` is lit once the share passes its middle, and nothing changes between two.
    static func ticks(_ share: Double) -> Double {
        let t = (share.isFinite ? min(1, max(0, share)) : 0) * 60
        return min(1, (t + 0.5).rounded(.down) / 60)
    }

    func shader(size: CGSize, scale: CGFloat, plain: Bool = false) -> Shader {
        let side = min(size.width, size.height), dark = darkness > 0.5
        func seen(_ c: RGBA) -> Shader.Argument { .float3(c.r, c.g, c.b) }
        let flags = (state.isEstimated ? 1 : 0) + (state.isQuiet ? 2 : 0) + (side < Self.smallest ? 4 : 0)
        return ShaderLibrary.prismInstrument(
            .float2(size), .float(scale), .float(1), .float2(light), .float(darkness), .float(side * Self.lens),
            .float4(share, Double(state.activity % 27), join, sweep), .float3(Double(state.phase.rawValue), Double(flags), jewel),
            seen(dark ? accent.resolved.fillDark : accent.resolved.fillLight), seen(Self.good(dark)), seen(Self.stop(dark)), seen(Self.line(dark)),
            .float(plain ? 1 : 0), .float(isReflection ? 1 : 0))
    }

    // As they are seen on the dial, which is darker than the page in a dark room and paler in a light one.
    static func good(_ dark: Bool) -> RGBA { RGBA(hex: dark ? "#58D394" : "#1E8A55") ?? .clear }
    static func stop(_ dark: Bool) -> RGBA { RGBA(hex: dark ? "#FF6A3D" : "#D23F14") ?? .clear }
    static func line(_ dark: Bool) -> RGBA { RGBA(hex: dark ? "#EEEDE8" : "#15161A") ?? .clear }

    private struct Drawing: View, Equatable {
        let optics: InstrumentOptics
        @Environment(\.displayScale) private var displayScale
        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

        nonisolated static func == (a: Drawing, b: Drawing) -> Bool { a.optics == b.optics }

        var body: some View {
            GeometryReader { proxy in
                Rectangle().colorEffect(optics.shader(size: proxy.size, scale: displayScale, plain: reduceTransparency))
            }
        }
    }
}

/// The signing instrument: the app under the crystal of the certificate that signs it, and the run as
/// sixty marks in its four real steps. It reads the state; it never makes progress of its own.
struct SigningInstrument: View {
    let state: InstrumentState
    let icon: UIImage?
    let name: String
    var size: CGFloat = 316

    @Environment(\.colorScheme) private var scheme
    @Environment(\.prismAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var join: Double
    @State private var sweep = 1.0
    @State private var jewel: Double
    @State private var share: Double

    init(state: InstrumentState, icon: UIImage?, name: String, size: CGFloat = 316) {
        self.state = state
        self.icon = icon
        self.name = name
        self.size = size
        // Opened on a run that is over: it stands finished, nothing plays again.
        _join = State(initialValue: state.phase == .done ? 1 : 0)
        _jewel = State(initialValue: state.phase == .done || state.phase == .stopped ? 1 : 0)
        _share = State(initialValue: state.share)
    }

    private func optics(reflection: Bool) -> InstrumentOptics {
        InstrumentOptics(state: state, share: share, join: join, sweep: sweep, jewel: jewel, darkness: scheme == .dark ? 1 : 0, accent: accent, isReflection: reflection)
    }

    var body: some View {
        let dark = scheme == .dark, stopped = state.phase == .stopped
        ZStack {
            optics(reflection: false)
            AppIconView(image: icon, name: name, size: size * InstrumentOptics.icon)
                .shadow(color: .black.opacity(0.45), radius: 3, y: 2)
                .saturation(stopped ? 0.35 : 1)
                .animation(PrismMotion.animation(.failure, reduceMotion: reduceMotion), value: stopped)
            optics(reflection: true)
        }
        .frame(width: size, height: size)
        .background {
            Circle().fill(.black).padding(size * 0.03)
                .shadow(color: .black.opacity(dark ? 0.6 : 0.22), radius: size * (dark ? 0.054 : 0.044), y: size * 0.057)
                .shadow(color: .black.opacity(dark ? 0 : 0.18), radius: size * 0.008, y: size * 0.01)
        }
        .onChange(of: state) { old, new in follow(old, new) }
        .accessibilityHidden(true)
    }

    private func follow(_ old: InstrumentState, _ new: InstrumentState) {
        guard old.phase != new.phase else {
            return withAnimation(PrismMotion.animation(.progress, reduceMotion: reduceMotion)) { share = new.share }
        }
        switch new.phase {
        case .done:
            // The four parts join into one ring, one light goes round it, and the jewel sets.
            withAnimation(PrismMotion.animation(.progress, reduceMotion: reduceMotion)) { share = 1 }
            guard !reduceMotion else {
                join = 1
                return withAnimation(.easeOut(duration: 0.24)) { jewel = 1 }
            }
            sweep = 0
            withAnimation(.easeOut(duration: 0.26)) { join = 1 }
            withAnimation(.linear(duration: 0.56).delay(0.22)) { sweep = 1 }
            withAnimation(.easeOut(duration: 0.24).delay(0.76)) { jewel = 1 }
        case .stopped:
            share = new.share
            withAnimation(.easeOut(duration: 0.22)) { jewel = 1 }
        case .waiting, .running:
            // Again from the start: the light goes back the way it came.
            sweep = 1
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.34)) { (join, jewel, share) = (0, 0, new.share) }
        }
    }
}
