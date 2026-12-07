import SwiftUI

// Prism material tiers (DESIGN.md · PRISM-SPEC §2). One key light from the top-left.
// M0 ground · M1 content · M2/M3 functional Liquid Glass · M4 lens · M5 signature.
// Rules: one shadow per surface, never per row; no blur in lists; Liquid Glass never on content;
// Reduce Transparency makes M1–M4 opaque and keeps spectral detail only on M5.

// MARK: - M0 Ground

/// Pearl (light) / obsidian (dark) ground: static washes, a faint key-light caustic and two light
/// streaks. Never animates; rasterized once per size and appearance (`drawingGroup`). The glow
/// level setting scales the washes.
struct PrismGround: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.prismKeyLight) private var keyLight
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @AppStorage(SettingsKeys.glowIntensityLight) private var lightLevel: GlowLevel = .normal
    @AppStorage(SettingsKeys.glowIntensityDark) private var darkLevel: GlowLevel = .normal

    var body: some View {
        Group {
            if reduceTransparency {
                Prism.groundSolid
            } else {
                GeometryReader { proxy in
                    PrismGroundArt(size: proxy.size, dark: scheme == .dark,
                                   gain: (scheme == .dark ? darkLevel : lightLevel).multiplier, keyLight: keyLight)
                        .equatable()
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct PrismGroundArt: View, Equatable {
    let size: CGSize
    let dark: Bool
    let gain: Double
    /// The user's accent: tints the key light's wash (top-right) only.
    var keyLight: Color? = nil

    private struct Wash { let color: Color; let opacity: Double; let rx, ry, x, y: CGFloat; let reach: CGFloat }

    private var washes: [Wash] {
        dark ? [
            Wash(color: keyLight ?? Prism.rgb(0x8496FF), opacity: keyLight == nil ? 0.17 : 0.15, rx: 0.95, ry: 0.50, x: 0.82, y: -0.08, reach: 0.62),
            Wash(color: Prism.rgb(0xFF78B0), opacity: 0.065, rx: 0.70, ry: 0.42, x: -0.08, y: 0.32, reach: 0.70),
            Wash(color: Prism.rgb(0x50D6C4), opacity: 0.055, rx: 0.80, ry: 0.50, x: 1.08, y: 0.80, reach: 0.70)
        ] : [
            Wash(color: .white, opacity: 1, rx: 1.20, ry: 0.55, x: 0.88, y: -0.12, reach: 0.62),
            Wash(color: keyLight ?? .clear, opacity: keyLight == nil ? 0 : 0.10, rx: 0.70, ry: 0.32, x: 0.95, y: 0.02, reach: 0.70),
            Wash(color: Prism.rgb(0xFFD6E8), opacity: 0.34, rx: 0.75, ry: 0.45, x: -0.05, y: 0.30, reach: 0.70),
            Wash(color: Prism.rgb(0xCEE0FF), opacity: 0.46, rx: 0.85, ry: 0.55, x: 1.05, y: 0.62, reach: 0.70),
            Wash(color: Prism.rgb(0xD6F6E8), opacity: 0.36, rx: 0.70, ry: 0.40, x: 0.15, y: 1.02, reach: 0.70)
        ]
    }

    var body: some View {
        let w = max(size.width, 1), h = max(size.height, 1)
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: dark ? [Prism.rgb(0x0C0D13), Prism.rgb(0x07080C), Prism.rgb(0x040508)]
                                        : [Prism.rgb(0xF9F9FC), Prism.rgb(0xF1F2F7), Prism.rgb(0xECEDF4)],
                           startPoint: .top, endPoint: .bottom)
            ForEach(washes.indices, id: \.self) { index in
                let wash = washes[index]
                EllipticalGradient(colors: [wash.color.opacity(min(1, wash.opacity * gain)), wash.color.opacity(0)],
                                   center: .center, startRadiusFraction: 0, endRadiusFraction: wash.reach / 2)
                    .frame(width: wash.rx * w * 2, height: wash.ry * h * 2)
                    .position(x: wash.x * w, y: wash.y * h)
            }
            // Key-light caustic: dispersion where light leaves the glass, top-right, very soft.
            LinearGradient(colors: Prism.spectrum, startPoint: .leading, endPoint: .trailing)
                .frame(width: w * 0.55, height: 46)
                .rotationEffect(.degrees(-58))
                .position(x: w * 0.80, y: h * 0.10)
                .blur(radius: 26)
                .opacity((dark ? 0.10 : 0.16) * gain)
            // Two specular streaks of the key light.
            Path { path in
                path.move(to: CGPoint(x: w * 0.56, y: h * 0.135))
                path.addLine(to: CGPoint(x: w * 0.62, y: h * 0.09))
                path.move(to: CGPoint(x: w * 0.71, y: h * 0.17))
                path.addLine(to: CGPoint(x: w * 0.86, y: h * 0.065))
            }
            .stroke(Color.white.opacity(dark ? 0.10 : 0.55), style: StrokeStyle(lineWidth: 1, lineCap: .round))
        }
        .frame(width: w, height: h)
        .clipped()
        .drawingGroup()
    }
}

// MARK: - Rims

/// The neutral rim of content and functional glass: bright where the key light hits (top-left),
/// clear across the middle, a faint catch at the lower-right.
struct PrismRim<S: InsettableShape>: View {
    let shape: S
    var lineWidth: CGFloat = 1
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let dark = scheme == .dark
        if contrast == .increased {
            shape.strokeBorder(Prism.ink.opacity(dark ? 0.45 : 0.35), lineWidth: lineWidth)
        } else {
            shape.strokeBorder(
                LinearGradient(stops: [
                    .init(color: .white.opacity(dark ? 0.30 : 1), location: 0),
                    .init(color: .white.opacity(dark ? 0.09 : 0.6), location: 0.24),
                    .init(color: .white.opacity(0), location: 0.52),
                    .init(color: dark ? .white.opacity(0.10) : Prism.rgb(0x606CB4).opacity(0.16), location: 1)
                ], startPoint: .topLeading, endPoint: .bottomTrailing),
                lineWidth: lineWidth
            )
        }
    }
}

/// Signature (M5) dispersion rim: white where light enters, spectral where it leaves (lower-right).
/// Colour is a property of the edge, so it moves and scales with its glass; never a separate line.
struct PrismSpectralRim<S: InsettableShape>: View {
    let shape: S
    var lineWidth: CGFloat = 1.25
    var strength: Double = 1
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        ZStack {
            PrismRim(shape: shape, lineWidth: lineWidth)
            shape.strokeBorder(AngularGradient(colors: Prism.spectrumLoop, center: .center, angle: .degrees(-30)),
                               lineWidth: lineWidth)
                .mask(LinearGradient(stops: [.init(color: .clear, location: 0.42), .init(color: .white, location: 1)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .opacity((dark ? 0.75 : 0.85) * strength)
        }
        .allowsHitTesting(false)
    }
}

// MARK: - M1 Content

/// Content glass (lists, groups, cards): a fill, never a blur. One shadow per surface.
struct PrismContentSurface<S: InsettableShape>: ViewModifier {
    let shape: S
    var shadowed = true
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let dark = scheme == .dark
        content.background {
            ZStack {
                Group {
                    if reduceTransparency {
                        shape.fill(Prism.surfaceSolid)
                    } else if dark {
                        shape.fill(Prism.rgb(0x0E0F16).opacity(0.55))
                            .overlay(shape.fill(LinearGradient(colors: [.white.opacity(0.07), .white.opacity(0.028)],
                                                               startPoint: .top, endPoint: .bottom)))
                    } else {
                        shape.fill(LinearGradient(colors: [.white.opacity(0.74), .white.opacity(0.52)],
                                                  startPoint: .top, endPoint: .bottom))
                    }
                }
                .compositingGroup()
                .shadow(color: dark ? .black.opacity(shadowed ? 0.55 : 0) : Prism.rgb(0x1E2860).opacity(shadowed ? 0.13 : 0),
                        radius: dark ? 18 : 16, x: 0, y: dark ? 10 : 9)
                PrismRim(shape: shape)
            }
            .allowsHitTesting(false)
        }
    }
}

// MARK: - M2/M3 Functional glass

/// The functional layer that floats above content (bar, search, sheets' chrome, secondary and icon
/// buttons, toasts). iOS 26+: Apple's Liquid Glass. iOS 16–25: material + Prism rim + top glow.
struct PrismGlass<S: InsettableShape>: ViewModifier {
    let shape: S
    var interactive = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            if reduceTransparency {
                fallback(content)
            } else {
                content.glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
            }
        } else {
            fallback(content)
        }
        #else
        fallback(content)
        #endif
    }

    private func fallback(_ content: Content) -> some View {
        let dark = scheme == .dark
        return content
            .background {
                ZStack {
                    if reduceTransparency {
                        shape.fill(Prism.surfaceSolid)
                    } else {
                        shape.fill(.ultraThinMaterial)
                        // Inner edge glow: thickness catching the key light.
                        shape.fill(LinearGradient(colors: [.white.opacity(dark ? 0.10 : 0.42), .white.opacity(0)],
                                                  startPoint: .top, endPoint: .center))
                    }
                }
                .shadow(color: .black.opacity(dark ? 0.40 : 0.10), radius: 12, x: 0, y: 6)
            }
            .overlay(PrismRim(shape: shape).allowsHitTesting(false))
    }
}

// MARK: - M4 Lens

/// The selected lens (custom fallback controls: legacy tab bar, segment thumb). Denser glass with a
/// 1 pt spectral tint inside its own lower-right rim, so the colour moves with the lens.
struct PrismLens: View {
    var lifted = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let dark = scheme == .dark
        ZStack {
            if reduceTransparency {
                Capsule().fill(Prism.surfaceSolid)
            } else {
                Capsule().fill(dark
                    ? LinearGradient(colors: [.white.opacity(0.17), .white.opacity(0.08)], startPoint: .top, endPoint: .bottom)
                    : LinearGradient(colors: [.white, Prism.rgb(0xF6F7FC).opacity(0.96)], startPoint: .top, endPoint: .bottom))
            }
            PrismRim(shape: Capsule())
            if !reduceTransparency {
                Capsule().strokeBorder(AngularGradient(colors: Prism.spectrumLoop, center: .center), lineWidth: 1)
                    .mask(LinearGradient(stops: [.init(color: .clear, location: 0.5), .init(color: .white, location: 1)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .opacity(dark ? (lifted ? 0.50 : 0.40) : (lifted ? 0.42 : 0.30))
            }
        }
        .shadow(color: dark ? .black.opacity(0.45) : Prism.rgb(0x1E2860).opacity(0.18), radius: lifted ? 10 : 6, x: 0, y: lifted ? 6 : 3)
        .allowsHitTesting(false)
    }
}

extension View {
    /// M1 content glass in a continuous rounded rectangle.
    func prismContent(cornerRadius: CGFloat = Prism.Radius.card, shadowed: Bool = true) -> some View {
        modifier(PrismContentSurface(shape: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous), shadowed: shadowed))
    }

    /// M2/M3 functional glass (Liquid Glass on iOS 26+).
    func prismGlass<S: InsettableShape>(in shape: S, interactive: Bool = false) -> some View {
        modifier(PrismGlass(shape: shape, interactive: interactive))
    }
}

// MARK: - Status

/// Status is always glyph + word + colour (never colour alone).
enum PrismTone: Equatable {
    case ok, warn, bad, neutral

    var color: Color {
        switch self {
        case .ok: return Prism.ok
        case .warn: return Prism.warn
        case .bad: return Prism.bad
        case .neutral: return Prism.ink3
        }
    }

    init(_ status: CertificateStatus) {
        switch status {
        case .valid: self = .ok
        case .expiringSoon: self = .warn
        case .expired: self = .bad
        default: self = .neutral
        }
    }
}

/// A small status capsule: dot glyph + word, on a faint tone wash.
struct PrismStatusPill: View {
    let text: String
    let tone: PrismTone
    var systemImage: String? = nil

    var body: some View {
        HStack(spacing: 6) {
            if let systemImage {
                Image(systemName: systemImage).font(.caption2.weight(.bold))
            } else {
                Circle().frame(width: 6, height: 6)
            }
            Text(text).font(Prism.Typeface.footnote.weight(.semibold))
        }
        .foregroundStyle(tone.color)
        .padding(.horizontal, 10)
        .frame(minHeight: 26)
        .background(Capsule().fill(tone.color.opacity(0.11)))
        .overlay(Capsule().strokeBorder(tone.color.opacity(0.22), lineWidth: 0.75))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Environment

private struct PrismKeyLightKey: EnvironmentKey {
    static let defaultValue: Color? = nil
}

extension EnvironmentValues {
    /// The user's accent colour, used only to tint the ground's key light.
    var prismKeyLight: Color? {
        get { self[PrismKeyLightKey.self] }
        set { self[PrismKeyLightKey.self] = newValue }
    }
}

// MARK: - Toggle

/// Native switch (Liquid Glass knob on iOS 26) in Prism ink: near-black track in light mode; in dark
/// mode a cool slate so the white knob stays visible. No accent colour.
struct PrismToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Toggle(configuration)
            .toggleStyle(.switch)
            .tint(Prism.toggleOn)
    }
}

