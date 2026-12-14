import SwiftUI
import UIKit

/// The signature certificate slab (M5): pearl crystal (light) / smoked crystal (dark), a static
/// refraction band and a dispersion rim. An expired certificate loses its spectrum.
struct PrismCertificateSlab<Actions: View>: View {
    let certificate: Certificate
    /// The slab's caption: "Active certificate", or "Certificate" for one that is not active.
    var caption: String = "Active certificate"
    @ViewBuilder var actions: () -> Actions

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @ScaledMetric(relativeTo: .largeTitle) private var readoutSize: CGFloat = 64

    private var status: CertificateStatus { certificate.status() }
    private var expired: Bool { status == .expired }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Prism.Radius.slab, style: .continuous) }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.x4) {
            header
            Text(certificate.displayName)
                .font(Prism.Typeface.title2)
                .foregroundStyle(Prism.ink)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .fixedSize(horizontal: false, vertical: true)
            readout
            if let remaining = certificate.lifetimeRemaining {
                PrismLifetimeTimeline(remaining: remaining, start: certificate.profile?.creationDate,
                                      end: certificate.expirationDate, spectral: !expired)
            }
            actions()
        }
        .id(certificate.id)
        .transition(.opacity)
        .animation(.easeInOut(duration: PrismMotion.retryFade), value: certificate.id)
        .padding(Space.x5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { surface }
        .overlay {
            PrismSpectralRim(shape: shape, strength: expired ? 0 : 1)
        }
        .clipShape(shape)
        .background {
            // One shadow for the slab (never per child).
            shape.fill(scheme == .dark ? Color.black : Prism.rgb(0x1E2860))
                .opacity(scheme == .dark ? 0.6 : 0.16)
                .blur(radius: 18)
                .offset(y: 12)
                .padding(.horizontal, 10)
        }
        .accessibilityElement(children: .contain)
    }

    private var header: some View {
        HStack(spacing: Space.x3) {
            Image(systemName: "checkmark.seal")
                .font(.body.weight(.semibold))
                .foregroundStyle(Prism.ink)
                .frame(width: 40, height: 40)
                .prismContent(cornerRadius: 12, shadowed: false)
                .accessibilityHidden(true)
            Text(caption)
                .font(Prism.Typeface.body)
                .foregroundStyle(Prism.ink3)
                .lineLimit(1)
            Spacer(minLength: Space.x2)
            PrismStatusPill(text: status.title, tone: PrismTone(status), systemImage: statusGlyph)
        }
    }

    private var statusGlyph: String? {
        switch status {
        case .valid: return nil
        case .expiringSoon: return "clock"
        case .expired: return "xmark"
        case .unknown: return "questionmark"
        }
    }

    private var readout: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .lastTextBaseline, spacing: Space.x3) {
                days
                Spacer(minLength: Space.x2)
                identity(alignment: .trailing)
            }
            VStack(alignment: .leading, spacing: Space.x2) {
                days
                identity(alignment: .leading)
            }
        }
    }

    private var days: some View {
        HStack(alignment: .lastTextBaseline, spacing: Space.x2) {
            Text(certificate.daysLeft.map { "\($0)" } ?? "–")
                .font(.system(size: readoutSize, weight: .light))
                .monospacedDigit()
                .tracking(-2.2)
                .foregroundStyle(Prism.ink)
                .numericTransition()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(certificate.daysLeft == 1 ? "day left" : "days left")
                .font(Prism.Typeface.body)
                .foregroundStyle(Prism.ink2)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }

    private func identity(alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: Space.x1) {
            if let raw = certificate.rawIDLine {
                Text(raw)
                    .font(Prism.Typeface.identifier)
                    .foregroundStyle(Prism.ink2)
                    .identifierText()
            }
            if let end = certificate.expirationDate {
                Text("until \(end.formatted(.dateTime.day().month(.abbreviated).year()))")
                    .font(Prism.Typeface.footnote)
                    .foregroundStyle(Prism.ink3)
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var surface: some View {
        let dark = scheme == .dark
        if reduceTransparency {
            shape.fill(Prism.surfaceSolid)
        } else {
            ZStack {
                shape.fill(dark
                    ? LinearGradient(colors: [Prism.rgb(0x1A1C26), Prism.rgb(0x101119), Prism.rgb(0x0B0C12)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing)
                    : LinearGradient(colors: [.white.opacity(0.92), Prism.rgb(0xF4F5FB).opacity(0.78), Prism.rgb(0xECEEF6).opacity(0.70)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                if !expired {
                    // Static refraction band: the key light dispersing through the slab.
                    LinearGradient(colors: Prism.spectrum, startPoint: .leading, endPoint: .trailing)
                        .frame(width: 70)
                        .rotationEffect(.degrees(24))
                        .offset(x: 70, y: -10)
                        .blur(radius: 22)
                        .opacity(dark ? 0.30 : 0.42)
                        .blendMode(dark ? .screen : .normal)
                }
                // Sheen from the top-left.
                LinearGradient(stops: [.init(color: .white.opacity(dark ? 0.07 : 0.55), location: 0),
                                       .init(color: .white.opacity(0), location: 0.36)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            .compositingGroup()
            .saturation(expired ? 0 : 1)
            .drawingGroup()
        }
    }
}

extension PrismCertificateSlab where Actions == EmptyView {
    init(certificate: Certificate, caption: String = "Active certificate") {
        self.init(certificate: certificate, caption: caption, actions: { EmptyView() })
    }
}

/// Twelve-segment certificate lifetime: elapsed segments in ink, remaining ones spectral.
struct PrismLifetimeTimeline: View {
    let remaining: Double
    let start: Date?
    let end: Date?
    var spectral = true

    private static let segments = 12

    var body: some View {
        let elapsed = Int((Double(Self.segments) * (1 - remaining)).rounded(.down))
        VStack(alignment: .leading, spacing: Space.x2) {
            HStack(spacing: 6) {
                ForEach(0..<Self.segments, id: \.self) { index in
                    Capsule()
                        .fill(color(index: index, elapsed: elapsed))
                        .frame(height: 6)
                }
            }
            HStack {
                Text(start.map { $0.formatted(.dateTime.month(.abbreviated).year()) } ?? "")
                Spacer()
                Text("today").opacity(elapsed > 0 && elapsed < Self.segments ? 1 : 0)
                Spacer()
                Text(end.map { $0.formatted(.dateTime.month(.abbreviated).year()) } ?? "")
            }
            .font(Prism.Typeface.footnote)
            .foregroundStyle(Prism.ink3)
            .lineLimit(1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Certificate lifetime")
        .accessibilityValue("\(Int((remaining * 100).rounded())) percent left")
    }

    private func color(index: Int, elapsed: Int) -> Color {
        if index < elapsed { return Prism.ink.opacity(0.85) }
        guard spectral else { return Prism.ink4.opacity(0.5) }
        let left = max(1, Self.segments - elapsed)
        let position = Double(index - elapsed) / Double(max(1, left - 1))
        let stops = Prism.spectrum
        return stops[min(stops.count - 1, Int((position * Double(stops.count - 1)).rounded()))]
    }
}

/// Contextual light around an app icon: the icon's average colour, measured once per app and kept.
@MainActor
enum IconLight {
    private static var cache: [UUID: Color] = [:]

    static func color(for id: UUID, image: UIImage?) -> Color? {
        if let cached = cache[id] { return cached }
        guard let cgImage = image?.cgImage else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        let drawn: Bool = pixel.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) in
            guard let context = CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                                          bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return true
        }
        guard drawn, pixel[3] > 0 else { return nil }
        let alpha = Double(pixel[3]) / 255
        let color = Color(red: Double(pixel[0]) / 255 / alpha, green: Double(pixel[1]) / 255 / alpha,
                          blue: Double(pixel[2]) / 255 / alpha)
        cache[id] = color
        return color
    }
}

/// An app icon lit by its own colour (one soft shadow; no blur layers).
struct PrismLitIcon: View {
    let id: UUID
    let image: UIImage?
    let name: String
    var size: CGFloat = 56

    var body: some View {
        AppIconView(image: image, name: name, size: size)
            .shadow(color: (IconLight.color(for: id, image: image) ?? Prism.ink3).opacity(0.42),
                    radius: size * 0.26, x: 0, y: size * 0.16)
    }
}
