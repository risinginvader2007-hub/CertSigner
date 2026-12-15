import SwiftUI

extension CertificateFace {
    /// For the miniatures in Appearance. Nobody's certificate.
    static let sample = CertificateFace(name: "Certificate", kind: "Development", material: .obsidian, state: .valid, days: 212, remaining: 0.58, expires: nil)
}

/// The certificate as a thumbnail: same slab, same dial, no text.
struct CertificateChip: View {
    let face: CertificateFace
    var width: CGFloat = 78
    @Environment(\.colorScheme) private var scheme

    private var unit: CGFloat { width / PrismCertificateCard.design.width }

    var body: some View {
        PrismOptics(material: face.material, darkness: scheme == .dark ? 1 : 0, fraction: face.remaining, accent: face.accent, unit: unit)
            .frame(width: width, height: PrismCertificateCard.design.height * unit)
            .shadow(color: .black.opacity(scheme == .dark ? 0.6 : 0.28), radius: 2, y: 1.5)
            .accessibilityHidden(true)
    }
}

/// One certificate in a list: thumbnail, name, one line about it, and whatever sits at the end.
struct CertificateRow<Trailing: View>: View {
    let certificate: Certificate
    let detail: String
    var tone: PrismTone
    var chipWidth: CGFloat
    private let trailing: Trailing
    @Environment(\.dynamicTypeSize) private var typeSize

    init(_ certificate: Certificate, detail: String, tone: PrismTone = .neutral, chipWidth: CGFloat = 78,
         @ViewBuilder trailing: () -> Trailing) {
        self.certificate = certificate
        self.detail = detail
        self.tone = tone
        self.chipWidth = chipWidth
        self.trailing = trailing()
    }

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.x3))
                                                  : AnyLayout(HStackLayout(spacing: 14))
        HStack(spacing: Space.x3) {
            layout {
                CertificateChip(face: CertificateFace(certificate), width: chipWidth)
                VStack(alignment: .leading, spacing: Space.hair) {
                    Text(certificate.displayName)
                        .prismText(.row)
                        .foregroundStyle(Prism.ink)
                        .lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
                    Text(detail)
                        .prismText(.detail)
                        .monospacedDigit()
                        .foregroundStyle(tone.color)
                        .lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
                }
            }
            Spacer(minLength: 0)
            trailing
        }
        .padding(.vertical, 9)
        .frame(minHeight: 58)
        .contentShape(Rectangle())
    }
}

extension CertificateRow where Trailing == EmptyView {
    init(_ certificate: Certificate, detail: String, tone: PrismTone = .neutral, chipWidth: CGFloat = 78) {
        self.init(certificate, detail: detail, tone: tone, chipWidth: chipWidth) { EmptyView() }
    }
}

/// The place a certificate will sit in: a recess with the card's outline and a smaller one for the
/// lens. It is empty, so it is drawn, not rendered.
struct CertificateSlot: View {
    let title: String
    let systemImage: String
    var tone: Color = Prism.ink
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let ratio = PrismCertificateCard.design.width / PrismCertificateCard.design.height
        GeometryReader { proxy in
            let unit = proxy.size.width / PrismCertificateCard.design.width
            let large = typeSize.isAccessibilitySize
            ZStack(alignment: .topLeading) {
                recess(RoundedRectangle(cornerRadius: 28 * unit, style: .continuous), depth: 1)
                recess(Circle(), depth: 0.9)
                    .frame(width: 148 * unit, height: 148 * unit)
                    .overlay {
                        Image(systemName: systemImage)
                            .font(.system(size: 34 * unit, weight: .light))
                            .foregroundStyle(tone)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .position(x: 265 * unit, y: 113 * unit)
                Text(title)
                    .prismText(.heading)
                    .foregroundStyle(Prism.ink2)
                    .contentTransition(.opacity)
                    .minimumScaleFactor(0.4)
                    .frame(width: (large ? 150 : 140) * unit, height: 180 * unit, alignment: .leading)
                    .padding(.leading, 26 * unit)
                    .padding(.top, 23 * unit)
            }
        }
        .aspectRatio(ratio, contentMode: .fit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
    }

    private func recess<S: InsettableShape>(_ shape: S, depth: Double) -> some View {
        let dark = scheme == .dark
        return shape
            .fill(Prism.ink.opacity(dark ? 0 : 0.012)
                .shadow(.inner(color: dark ? .black.opacity(0.75 * depth) : Prism.rgb(0x362E26).opacity(0.34 * depth), radius: 3, x: 2, y: 3))
                .shadow(.inner(color: .white.opacity(dark ? 0.10 : 0.95), radius: 1.5, x: -1.5, y: -2)))
            .background(shape.fill(dark ? Color.black.opacity(0.22) : Color.white.opacity(0.18)))
    }
}

extension Certificate {
    /// "212 days left", "Expired Nov 30, 2026".
    var validityLine: String {
        switch status() {
        case .expired: return "Expired \(expirationDate?.shortDate ?? "")".trimmingCharacters(in: .whitespaces)
        case .unknown: return "No expiry date"
        case .valid, .expiringSoon: return daysLeft.map { $0 == 1 ? "1 day left" : "\($0) days left" } ?? "No expiry date"
        }
    }

    /// Amber and red only when something has to be done.
    var validityTone: PrismTone {
        switch status() {
        case .expiringSoon: return .warn
        case .expired: return .bad
        case .valid, .unknown: return .neutral
        }
    }
}
