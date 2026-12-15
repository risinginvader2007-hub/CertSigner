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
struct PrismOptics: View, Animatable {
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
    /// Only the crystal's reflections, for laying over live content such as an app icon.
    var reflectionOnly = false
    /// Screen points per point of the drawing, so the object looks the same at every size.
    var unit: CGFloat = 1

    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var animatableData: AnimatablePair<AnimatablePair<Double, Double>, CGPoint.AnimatableData> {
        get { .init(.init(darkness, fraction), light.animatableData) }
        set {
            darkness = newValue.first.first
            fraction = newValue.first.second
            light.animatableData = newValue.second
        }
    }

    var body: some View {
        GeometryReader { proxy in
            Rectangle()
                .colorEffect(shader(size: proxy.size))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func shader(size: CGSize) -> Shader {
        ShaderLibrary.prismOptics(
            .float2(CGSize(width: size.width / unit, height: size.height / unit)), .float(displayScale * unit), .float(unit),
            .float2(light), .float(Float(material.rawValue)), .float(darkness),
            .float(fraction), .float3(accent.x, accent.y, accent.z), .float(lensRadius), .float2(lensCenter),
            .float(Float(shape.rawValue)), .float(reflectionOnly ? 1 : 0), .float(cornerRadius),
            .float(contrast == .increased ? 0 : 1), .float(reduceTransparency ? 1 : 0))
    }

    /// Builds the GPU pipeline ahead of the first certificate on screen, so opening one doesn't
    /// pay for shader compilation in the middle of a transition.
    static func prewarm() async {
        let sample = PrismOptics(darkness: 0, fraction: 0, accent: PrismOptics.valid)
        do { try await sample.shader(size: CGSize(width: 358, height: 226)).compile(as: .colorEffect) }
        catch { AppLog.error("optics: shader prewarm failed, \(error.localizedDescription)") }
    }

    // Leading-tick colours (linear light, matched to the approved render).
    static let valid = SIMD3<Float>(0.16, 0.80, 0.46)
    static let expiring = SIMD3<Float>(1.0, 0.56, 0.10)
    static let expired = SIMD3<Float>(0.5, 0.5, 0.5)
    static let working = SIMD3<Float>(0.16, 0.50, 1.0)
    static let failed = SIMD3<Float>(1.0, 0.27, 0.24)
}
