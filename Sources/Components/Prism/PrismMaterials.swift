import SwiftUI

// Materials. The ground is quiet and lit from the top left. Keys are solid. The certificate is the
// only glass object the app draws; Liquid Glass is the system's, and stays on system controls and the
// few pieces that float above content.

// MARK: - Ground

/// The lit ground behind every screen. A still picture: nothing in it moves or redraws.
struct PrismGround: View {
    enum Tone { case plain, work }

    var tone: Tone = .plain
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @AppStorage(SettingsKeys.glowIntensityLight) private var lightLevel: GlowLevel = .normal
    @AppStorage(SettingsKeys.glowIntensityDark) private var darkLevel: GlowLevel = .normal

    var body: some View {
        Group {
            if reduceTransparency {
                Prism.groundSolid
            } else {
                let dark = scheme == .dark
                MeshGradient(width: 3, height: 5, points: Self.points,
                             colors: Self.colors(dark: dark, tone: tone, level: dark ? darkLevel : lightLevel).map(\.color))
                    .overlay { Self.grain.resizable(resizingMode: .tile).opacity(dark ? 0.55 : 0.7) }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private static let points: [SIMD2<Float>] = (0..<5).flatMap { row in
        (0..<3).map { SIMD2(Float($0) / 2, Float(row) / 4) }
    }

    /// Read from the approved drawing, left to right, top to bottom.
    private static let light = [0xFDFDFD, 0xFDFBF7, 0xF4F0EE, 0xFCF9F5, 0xF5F1EE, 0xECE7E6, 0xF1EDEA, 0xECE8E5,
                                0xE5E1E0, 0xE9E5E2, 0xE6E2DF, 0xE1DDDB, 0xE4E0DD, 0xE2DEDB, 0xDFDBD9]
    private static let dark = [0x333333, 0x2D2D2D, 0x272727, 0x2B2B2B, 0x272727, 0x242424, 0x262626, 0x242424,
                               0x202021, 0x222222, 0x1F1F1F, 0x1D1D1E, 0x1D1D1D, 0x1D1D1D, 0x1A1B1D]

    static func colors(dark isDark: Bool, tone: Tone, level: GlowLevel) -> [RGBA] {
        let stops = (isDark ? dark : light).map(rgba)
        let count = Double(stops.count)
        let mean = RGBA(r: stops.map(\.r).reduce(0, +) / count, g: stops.map(\.g).reduce(0, +) / count,
                        b: stops.map(\.b).reduce(0, +) / count, a: 1)
        // Signing is a shade cooler: the same room, working light.
        let cool = isDark ? rgba(0x1C2434) : rgba(0xE4E9F2)
        return stops.map { stop in
            func level1(_ c: Double, _ m: Double) -> Double { min(1, max(0, m + (c - m) * level.multiplier)) }
            let lit = RGBA(r: level1(stop.r, mean.r), g: level1(stop.g, mean.g), b: level1(stop.b, mean.b), a: 1)
            guard tone == .work else { return lit }
            return isDark ? lit.mixed(with: cool, 0.10)
                          : RGBA(r: lit.r * (0.8 + 0.2 * cool.r), g: lit.g * (0.8 + 0.2 * cool.g), b: lit.b * (0.8 + 0.2 * cool.b), a: 1)
        }
    }

    private static func rgba(_ hex: Int) -> RGBA {
        RGBA(r: Double((hex >> 16) & 0xFF) / 255, g: Double((hex >> 8) & 0xFF) / 255, b: Double(hex & 0xFF) / 255, a: 1)
    }

    /// A 128 px tile of very fine grain. It hides banding in the gradient and gives the ground a surface.
    private static let grain: Image = {
        let side = 128
        var seed: UInt32 = 20_071
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        for i in 0..<(side * side) {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            let noise = Double(seed >> 16) / 65_535 * 2 - 1          // −1…1
            let alpha = UInt8(abs(noise) * 7)                         // at most 7 of 255
            let value: UInt8 = noise > 0 ? alpha : 0                  // premultiplied white or black
            pixels[i * 4] = value; pixels[i * 4 + 1] = value; pixels[i * 4 + 2] = value; pixels[i * 4 + 3] = alpha
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let image = CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { return Image(uiImage: UIImage()) }
        return Image(decorative: image, scale: 3)
    }()
}

// MARK: - Floating glass

private struct PrismGlass<S: InsettableShape>: ViewModifier {
    let shape: S
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if reduceTransparency {
            content.background(Prism.sheet, in: shape).overlay(shape.strokeBorder(Prism.line, lineWidth: 1))
        } else {
            content.glassEffect(.regular, in: shape)
        }
    }
}

extension View {
    /// Liquid Glass for the few things that float above content (a toast).
    func prismGlass<S: InsettableShape>(in shape: S) -> some View { modifier(PrismGlass(shape: shape)) }
}

// MARK: - Status

enum PrismTone: Equatable {
    case ok, warn, bad, neutral

    var color: Color {
        switch self {
        case .ok: return Prism.ok
        case .warn: return Prism.warn
        case .bad: return Prism.bad
        case .neutral: return Prism.ink2
        }
    }

    init(_ status: CertificateStatus) {
        switch status {
        case .valid: self = .ok
        case .expiringSoon: self = .warn
        case .expired: self = .bad
        case .unknown: self = .neutral
        }
    }
}

// MARK: - Switch

/// The system switch. On is the accent.
struct PrismToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View { Switch(configuration: configuration) }

    // Not "Body": that name is the protocol's own associated type.
    private struct Switch: View {
        let configuration: ToggleStyleConfiguration
        @Environment(\.prismAccent) private var accent

        var body: some View {
            Toggle(configuration).toggleStyle(.switch).tint(accent.fill)
        }
    }
}
