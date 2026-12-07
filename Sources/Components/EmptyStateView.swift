import SwiftUI

/// Prism empty state: a tilted crystal tile holding the glyph (signature glass with its refraction
/// band and projected caustic), a title, one sentence and up to two actions. Static at rest: the
/// art settles in once, nothing loops.
struct EmptyStateView: View {
    let systemImage: String
    let title: String
    let message: String
    var actionTitle: String? = nil
    var actionSystemImage: String = "plus"
    var action: (() -> Void)? = nil
    var secondaryTitle: String? = nil
    var secondaryAction: (() -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    var body: some View {
        VStack(spacing: 0) {
            PrismEmptyArt(systemImage: systemImage)
                .scaleEffect(appeared || reduceMotion ? 1 : 0.92)
                .opacity(appeared ? 1 : 0)
                .accessibilityHidden(true)

            VStack(spacing: Space.x2) {
                Text(title)
                    .font(Prism.Typeface.title2)
                    .tracking(-0.4)
                    .foregroundStyle(Prism.ink)
                    .multilineTextAlignment(.center)
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(Prism.ink2)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, Space.x6)
            .padding(.horizontal, Space.x6)
            .opacity(appeared ? 1 : 0)
            .offset(y: appeared || reduceMotion ? 0 : 8)

            VStack(spacing: Space.x3) {
                if let actionTitle, let action {
                    PrimaryButton(title: actionTitle, systemImage: actionSystemImage, action: action)
                }
                if let secondaryTitle, let secondaryAction {
                    PrimaryButton(title: secondaryTitle, style: .tinted, action: secondaryAction)
                }
            }
            .frame(maxWidth: 310)
            .padding(.top, Space.x8)
            .opacity(appeared ? 1 : 0)
        }
        .padding(.horizontal, Space.x6)
        .padding(.vertical, Space.x4)
        .frame(maxWidth: .infinity)
        .onAppear {
            withAnimation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion)) { appeared = true }
        }
    }
}

/// The empty-state art: a 128 pt signature-glass tile rotated −8°, a soft caustic below.
struct PrismEmptyArt: View {
    let systemImage: String
    var side: CGFloat = 128

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        let shape = RoundedRectangle(cornerRadius: side * 0.265, style: .continuous)
        ZStack {
            // Projected caustic + contact shadow.
            Ellipse()
                .fill(LinearGradient(colors: Prism.spectrum, startPoint: .leading, endPoint: .trailing))
                .frame(width: side * 1.2, height: 34)
                .blur(radius: 16)
                .opacity(dark ? 0.22 : 0.28)
                .offset(y: side * 0.58)
            Ellipse()
                .fill(dark ? Color.black.opacity(0.6) : Prism.rgb(0x1E2860).opacity(0.16))
                .frame(width: side * 0.9, height: 14)
                .blur(radius: 8)
                .offset(y: side * 0.56)
            ZStack {
                PrismSignatureFill(shape: shape)
                Image(systemName: systemImage)
                    .font(.system(size: side * 0.31, weight: .regular))
                    .foregroundStyle(Prism.ink)
            }
            .frame(width: side, height: side)
            .rotationEffect(.degrees(-8))
        }
        .frame(width: side * 1.7, height: side * 1.5)
    }
}

/// Signature glass (M5) fill for any shape: pearl / smoked crystal, a blurred spectral refraction
/// band, the key-light sheen and the dispersion rim. Static (rasterized once).
struct PrismSignatureFill<S: InsettableShape>: View {
    let shape: S
    var bandOffset: CGFloat = 0.1
    var spent = false

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let dark = scheme == .dark
        ZStack {
            shape.fill(LinearGradient(
                colors: dark ? [Prism.rgb(0x34394C).opacity(0.80), Prism.rgb(0x14161F).opacity(0.74), Prism.rgb(0x1E212E).opacity(0.82)]
                             : [.white.opacity(0.86), Prism.rgb(0xF6F7FC).opacity(0.62), .white.opacity(0.74)],
                startPoint: .topLeading, endPoint: .bottomTrailing))
            if !reduceTransparency {
                GeometryReader { proxy in
                    LinearGradient(colors: Prism.spectrum, startPoint: .leading, endPoint: .trailing)
                        .frame(width: min(64, proxy.size.width * 0.36), height: proxy.size.height * 1.6)
                        .rotationEffect(.degrees(22))
                        .position(x: proxy.size.width * (0.5 + bandOffset), y: proxy.size.height / 2)
                        .blur(radius: 9)
                        .opacity((dark ? 0.26 : 0.42) * (spent ? 0.3 : 1))
                        .blendMode(dark ? .screen : .normal)
                }
                .clipShape(shape)
            }
            shape.fill(LinearGradient(stops: [.init(color: .white.opacity(dark ? 0.10 : 0.75), location: 0),
                                              .init(color: .white.opacity(0), location: 0.28)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing))
            PrismSpectralRim(shape: shape, strength: spent ? 0.2 : 1)
        }
        .compositingGroup()
        .saturation(spent ? 0.15 : 1)
        .shadow(color: dark ? .black.opacity(0.85) : Prism.rgb(0x1E2860).opacity(0.22), radius: 14, x: 0, y: 12)
    }
}
