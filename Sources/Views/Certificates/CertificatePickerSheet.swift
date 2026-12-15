import SwiftUI

// MARK: - Display names

extension Certificate {
    /// Never the raw ID as the main title: the nickname when it reads like a name, otherwise the
    /// certificate's common name, otherwise "Development certificate" / "Distribution certificate".
    var displayName: String {
        let nick = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        if !nick.isEmpty && !Self.looksLikeRawID(nick) { return nick }
        if let common = record.signingCertificate?.commonName.map(Self.personName), !common.isEmpty {
            return common
        }
        return "\(kindTitle) certificate"
    }

    /// The raw nickname, shown as small secondary text when the title is a friendlier name.
    var rawIDLine: String? {
        displayName == nickname ? nil : nickname
    }

    /// "Development" or "Distribution", from the profile type (or the certificate's common name).
    var kindTitle: String {
        switch profile?.type {
        case .development?: return "Development"
        case .adHoc?, .appStore?, .enterprise?: return "Distribution"
        case nil:
            let common = record.signingCertificate?.commonName?.lowercased() ?? ""
            return common.contains("distribution") ? "Distribution" : "Development"
        }
    }

    var kindShort: String { kindTitle == "Development" ? "Dev" : "Dist" }

    /// "Dev · Expires 7 May 2027".
    var typeAndExpiry: String {
        var parts = [kindShort]
        if let expiration = expirationDate {
            let text = expiration.formatted(.dateTime.day().month(.abbreviated).year())
            parts.append(expiration <= Date() ? "Expired \(text)" : "Expires \(text)")
        }
        return parts.joined(separator: " · ")
    }

    /// Long, space-free strings full of digits (UDIDs, "00008140-001A3C661E01801C_dev", hashes).
    static func looksLikeRawID(_ text: String) -> Bool {
        guard !text.contains(" ") else { return false }
        if text.range(of: "[0-9A-Fa-f]{8}-[0-9A-Fa-f]{12,}", options: .regularExpression) != nil { return true }
        let digits = text.filter(\.isNumber).count
        return text.count >= 16 && digits * 3 >= text.count
    }

    /// "Apple Development: Jane Doe (ABCDE12345)" → "Jane Doe".
    static func personName(_ commonName: String) -> String {
        var name = commonName
        if let colon = name.firstIndex(of: ":") { name = String(name[name.index(after: colon)...]) }
        if let paren = name.lastIndex(of: "("), name.hasSuffix(")") { name = String(name[..<paren]) }
        return name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Friendly form of a stored certificate name (e.g. on a signed app whose certificate was deleted).
    static func friendlyName(_ raw: String) -> String {
        looksLikeRawID(raw) ? "Certificate \(raw.prefix(6))…" : raw
    }
}

extension View {
    /// Long identifiers (bundle IDs, UDIDs, certificate / profile names): one line, shrink a little,
    /// then truncate in the middle. Never wraps mid-word or leaves a stray character.
    func identifierText(minimumScale: CGFloat = 0.75) -> some View {
        lineLimit(1)
            .minimumScaleFactor(minimumScale)
            .truncationMode(.middle)
    }
}

// MARK: - Certificate picker sheet

/// Choosing a certificate (Home, Review & Sign, Settings): one row each. A tap picks it and closes.
struct CertificatePickerSheet: View {
    var title = "Choose a certificate"
    let selectedID: UUID?
    var playsSelectionHaptic = true
    let onSelect: (UUID) -> Void

    @EnvironmentObject private var certificates: CertificateStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.prismAccent) private var accent

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                AdaptiveRow(alignment: .firstTextBaseline) {
                    Text(title)
                        .prismText(.heading)
                        .foregroundStyle(Prism.ink)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    Button("Done") { dismiss() }.buttonStyle(.app(.text)).accessibilityHint("Closes without changing anything")
                }
                .padding(.bottom, Space.x2)
                PrismGroup {
                    ForEach(certificates.certificates) { row($0) }
                }
            }
            .padding(.horizontal, Space.x6)
            .padding(.top, Space.x8)
            .padding(.bottom, Space.x6)
        }
        .prismSheetSurface()
        .presentationDetents([.medium, .large])
        .accessibilityAction(.escape) { dismiss() }
    }

    private func row(_ certificate: Certificate) -> some View {
        let selected = certificate.id == selectedID
        return Button {
            guard certificates.certificates.contains(where: { $0.id == certificate.id }) else { return }
            if playsSelectionHaptic { Haptics.impact(.light) }
            onSelect(certificate.id)
            dismiss()
        } label: {
            CertificateRow(certificate, detail: certificate.validityLine, tone: certificate.validityTone, chipWidth: 64) {
                Image(systemName: "checkmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(accent.text)
                    .opacity(selected ? 1 : 0)
            }
        }
        .buttonStyle(RowPressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(certificate.displayName), \(certificate.typeAndExpiry)")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}
