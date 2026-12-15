import OSLog
import SwiftUI

/// What a certificate is made of. Material encodes kind: development, distribution, expired.
enum PrismMaterial: Int, CaseIterable {
    case obsidian, titanium, crystal

    /// Text engraved in light ink (true) or dark ink.
    func litFace(dark: Bool) -> Bool { self == .obsidian || dark }
}

/// The Metal slab, lens and dial (`PrismOptics.metal`). One renderer for every certificate and for
/// the signing, install and update dials. It draws only when an input changes: a still light costs
/// nothing after the first frame.
struct PrismOptics: View, Animatable, Equatable {
    enum Shape: Int { case card, lens, slab }

    var material: PrismMaterial = .obsidian
    /// 0 light room … 1 dark room. Continuous, so an appearance change relights the object.
    var darkness: Double
    /// Lit share of the 60 ticks. Always a real value.
    var fraction: Double
    var accent: SIMD3<Float>
    var light: CGPoint = PrismLight.rest
    var shape: Shape = .card
    var lensRadius: CGFloat = 74
    /// From the centre, y up.
    var lensCenter = CGPoint(x: 86, y: 0)
    var cornerRadius: CGFloat = 28
    /// Screen points per point of the drawing, so the object looks the same at every size.
    var unit: CGFloat = 1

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

    /// What is drawn for these values. The dial has 60 ticks, so most steps of a progress animation
    /// change nothing in the picture; they are the same drawing here and cost no pixels.
    private var shown: PrismOptics {
        var copy = self
        copy.fraction = Self.ticks(fraction)
        return copy
    }

    /// The share that stands for every share lighting the same ticks. The shader lights tick `i` from
    /// `i + 0.5` and colours the last whole one, so the picture changes twice per tick and never between.
    static func ticks(_ share: Double) -> Double {
        // In the shader's own precision, so both round the same way on a boundary.
        let t = Float(share.isFinite ? min(1, max(0, share)) : 0) * 60
        let whole = (t + 0.001).rounded(.down), lit = (t + 0.5).rounded(.down)
        return (Double(whole) + (lit > whole ? 0.75 : 0.25)) / 60
    }

    /// The shader itself, for a screen of `scale` pixels per point.
    func shader(size: CGSize, scale: CGFloat, engraving: Bool = true, opaque: Bool = false) -> Shader {
        ShaderLibrary.prismOptics(
            .float2(CGSize(width: size.width / unit, height: size.height / unit)), .float(scale * unit), .float(unit),
            .float2(light), .float(Float(material.rawValue)), .float(darkness),
            .float(fraction), .float3(accent.x, accent.y, accent.z), .float(lensRadius), .float2(lensCenter),
            .float(Float(shape.rawValue)), .float(cornerRadius),
            .float(engraving ? 1 : 0), .float(opaque ? 1 : 0))
    }

    /// The expensive part: evaluated again only when the picture differs.
    private struct Drawing: View, Equatable {
        let optics: PrismOptics
        @Environment(\.displayScale) private var displayScale
        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
        @Environment(\.colorSchemeContrast) private var contrast

        private static let signposter = OSSignposter(subsystem: "CertSigner", category: .pointsOfInterest)

        nonisolated static func == (a: Drawing, b: Drawing) -> Bool { a.optics == b.optics }

        var body: some View {
            // Counts new pictures (not GPU time) in Instruments; free when nothing is recording.
            let _ = Self.signposter.emitEvent("Optics redraw")
            GeometryReader { proxy in
                Rectangle()
                    .colorEffect(optics.shader(size: proxy.size, scale: displayScale, engraving: contrast != .increased, opaque: reduceTransparency))
            }
        }
    }

    /// Builds the GPU pipeline ahead of the first certificate on screen, so opening one doesn't
    /// pay for shader compilation in the middle of a transition.
    static func prewarm() async {
        let sample = PrismOptics(darkness: 0, fraction: 0, accent: PrismOptics.valid)
        do { try await sample.shader(size: CGSize(width: 358, height: 226), scale: 3).compile(as: .colorEffect) }
        catch { AppLog.error("optics: shader prewarm failed, \(error.localizedDescription)") }
    }

    // Leading-tick colours (linear light, matched to the approved render).
    static let valid = SIMD3<Float>(0.16, 0.80, 0.46)
    static let expiring = SIMD3<Float>(1.0, 0.56, 0.10)
    static let expired = SIMD3<Float>(0.5, 0.5, 0.5)
    static let working = SIMD3<Float>(0.16, 0.50, 1.0)
    static let failed = SIMD3<Float>(1.0, 0.27, 0.24)
}
