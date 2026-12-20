import SwiftUI

extension CertificateFace {
    /// For the miniatures in Appearance. Nobody's certificate.
    static let sample = CertificateFace(name: "Certificate", kind: "Development", material: .obsidian, state: .valid, days: 212, remaining: 0.58, expires: nil)
}

/// The certificate as a thumbnail: same slab, same lens, no text.
struct CertificateChip: View {
    let face: CertificateFace
    var width: CGFloat = 84
    @Environment(\.colorScheme) private var scheme
    @Environment(\.prismAccent) private var accent

    private var unit: CGFloat { width / PrismCertificateCard.design.width }

    var body: some View {
        let dark = scheme == .dark
        PrismOptics(material: face.material, darkness: dark ? 1 : 0, fraction: face.remaining, accent: face.accent(accent, dark: dark), unit: unit)
            .frame(width: width, height: PrismCertificateCard.design.height * unit)
            .shadow(color: .black.opacity(dark ? 0.6 : 0.22), radius: 2, y: 1.5)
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

    init(_ certificate: Certificate, detail: String, tone: PrismTone = .neutral, chipWidth: CGFloat = 84,
         @ViewBuilder trailing: () -> Trailing) {
        self.certificate = certificate
        self.detail = detail
        self.tone = tone
        self.chipWidth = chipWidth
        self.trailing = trailing()
    }

    var body: some View {
        let isLarge = typeSize.isAccessibilitySize
        let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.x3)) : AnyLayout(HStackLayout(spacing: 14))
        HStack(spacing: Space.x3) {
            layout {
                CertificateChip(face: CertificateFace(certificate), width: chipWidth)
                VStack(alignment: .leading, spacing: 3) {
                    Text(certificate.displayName)
                        .prismText(.row)
                        .foregroundStyle(Prism.ink)
                        .lineLimit(isLarge ? 3 : 1)
                    Text(detail)
                        .prismText(.rowDetail)
                        .monospacedDigit()
                        .foregroundStyle(tone.color)
                        .lineLimit(isLarge ? 3 : 2)
                }
            }
            Spacer(minLength: 0)
            trailing
        }
        .padding(.vertical, 11)
        .frame(minHeight: 66)
        .contentShape(Rectangle())
    }
}

extension CertificateRow where Trailing == EmptyView {
    init(_ certificate: Certificate, detail: String, tone: PrismTone = .neutral, chipWidth: CGFloat = 84) {
        self.init(certificate, detail: detail, tone: tone, chipWidth: chipWidth) { EmptyView() }
    }
}

/// The place a certificate will lie in: a recess of its size, with what is missing written in it.
struct CertificateSlot<Actions: View>: View {
    let title: String
    var message: String?
    var tone: Color
    private let actions: Actions

    init(_ title: String, message: String? = nil, tone: Color = Prism.ink, @ViewBuilder actions: () -> Actions) {
        self.title = title
        self.message = message
        self.tone = tone
        self.actions = actions()
    }

    var body: some View {
        VStack(spacing: 10) {
            Text(title).prismText(.row).foregroundStyle(tone).contentTransition(.opacity)
            if let message { Text(message).prismText(.detail).foregroundStyle(Prism.ink2).contentTransition(.opacity) }
            actions.padding(.top, Space.x2)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 52)
        .padding(.vertical, Space.x6)
        .frame(maxWidth: .infinity, minHeight: 252)
        .prismRecess(radius: Prism.Radius.slot)
        .contentShape(RoundedRectangle(cornerRadius: Prism.Radius.slot, style: .continuous))
    }
}

extension CertificateSlot where Actions == EmptyView {
    init(_ title: String, message: String? = nil, tone: Color = Prism.ink) { self.init(title, message: message, tone: tone) { EmptyView() } }
}

extension Certificate {
    /// "212 days left", "Expired Nov 30, 2026", "Not in its profile".
    var validityLine: String {
        switch problem() {
        case .expired: return "Expired \(record.signingCertificate?.notAfter?.shortDate ?? "")".trimmingCharacters(in: .whitespaces)
        case .profileExpired: return "Profile expired"
        case .noProfile: return "Profile can\u{2019}t be read"
        case .notInProfile: return "Not in its profile"
        case nil:
            guard let days = daysLeft else { return "No expiry date" }
            return days == 0 ? "Expires today" : days == 1 ? "1 day left" : "\(days) days left"
        }
    }

    /// The signal only when something has to be done.
    var validityTone: PrismTone {
        if case .expiringSoon = status() { return .signal }
        return canSign() ? .neutral : .signal
    }

    /// "Personal expired on November 30, 2026", for the place where it was going to sign. `nil`: it can.
    var problemLine: String? {
        func on(_ date: Date?) -> String { date.map { " on \($0.longDate)" } ?? "" }
        switch problem() {
        case .expired: return "\(displayName) expired\(on(record.signingCertificate?.notAfter))"
        case .profileExpired: return "\(displayName) has a profile that expired\(on(profile?.expirationDate))"
        case .noProfile: return "\(displayName) has a profile that can\u{2019}t be read"
        case .notInProfile: return "\(displayName) isn\u{2019}t in its profile"
        case nil: return nil
        }
    }
}
