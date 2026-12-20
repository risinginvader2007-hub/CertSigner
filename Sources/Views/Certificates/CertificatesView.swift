import SwiftUI

extension CertificateStore {
    /// True when the default changed: only then is there something to feel.
    func activateFromUI(_ id: UUID) -> Bool { id != activeID && setActive(id) }
}

/// Every certificate, each card whole, with how it stands under it. One opens its page; the default is
/// changed here or on Home.
struct CertificatesView: View {
    @EnvironmentObject private var certificates: CertificateStore
    @EnvironmentObject private var signedApps: SignedAppsStore
    @EnvironmentObject private var toasts: ToastCenter
    @EnvironmentObject private var importer: ImportCoordinator
    /// Cards playing the shared delete animation.
    @State private var deletePhases: [UUID: DeletePhase] = [:]
    @State private var opened: UUID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Pushed from Settings and Home, so no NavigationStack of its own.
    var body: some View {
        PrismScreen("Certificates", style: .inline) {
            if certificates.certificates.isEmpty {
                CertificateSlot("No certificates", message: "Import a .p12 and its provisioning profile.") {
                    Button { importer.showCertificateImport = true } label: { Label("Add Certificate", systemImage: "plus") }
                        .buttonStyle(.app(.primary, size: .medium))
                        .fixedSize(horizontal: true, vertical: false)
                }
                .padding(.top, PrismPageArea.certificateTop)
                .emptyStateEntrance()
            } else {
                LazyVStack(spacing: Space.x5) {
                    ForEach(certificates.certificates) { certificate in
                        entry(certificate).deleteExit(deletePhases[certificate.id], clip: false)
                    }
                }
                .padding(.top, PrismPageArea.certificateTop)
                .animation(PrismMotion.animation(.selection, reduceMotion: reduceMotion), value: certificates.activeID)
            }
        }
        .refreshable { certificates.reload() }
        .navigationDestination(item: $opened) { CertificateDetailView(certificateID: $0) }
        // Remove from the certificate's page: it closes first, then the card leaves here.
        .onReceive(RowDeleteRequests.shared.$requested) { ids in
            for id in ids where certificates.certificates.contains(where: { $0.id == id }) {
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: DeleteMotion.popNanoseconds)
                    guard let certificate = certificates.certificates.first(where: { $0.id == id }),
                          RowDeleteRequests.shared.claim(id) else { return }
                    delete(certificate)
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { importer.showCertificateImport = true } label: { Image(systemName: "plus") }
                    .tint(Prism.ink)
                    .accessibilityLabel("Add a certificate")
            }
        }
    }

    private func entry(_ certificate: Certificate) -> some View {
        VStack(spacing: Space.x1) {
            Button {
                Haptics.impact(.light)
                opened = certificate.id
            } label: {
                PrismCertificateCard(face: CertificateFace(certificate))
            }
            .buttonStyle(CardPressStyle())
            .accessibilityHint("Opens the certificate")
            .contextMenu { menu(for: certificate) }
            CertificateStatusLine(certificate: certificate, note: LibraryTimeline.apps(signedApps.apps.count { $0.certificateID == certificate.id }))
        }
    }

    /// The shared delete animation plays, then the unchanged delete runs and the others close up.
    private func delete(_ certificate: Certificate) {
        guard deletePhases[certificate.id] == nil else { return }
        DeleteMotion.run(reduceMotion: reduceMotion, setPhase: { deletePhases[certificate.id] = $0 }) {
            guard certificates.delete(certificate.id) else { return }
            toasts.show("Removed \(certificate.displayName)", kind: .success)
        }
    }

    @ViewBuilder
    private func menu(for certificate: Certificate) -> some View {
        Button { opened = certificate.id } label: { Label("Open", systemImage: "person.text.rectangle") }
        if certificate.id != certificates.activeID, certificate.canSign() {
            Button { if certificates.activateFromUI(certificate.id) { Haptics.selection() } } label: { Label("Make Default", systemImage: "checkmark.seal") }
        }
        Button(role: .destructive) { delete(certificate) } label: { Label("Remove", systemImage: "trash") }
    }
}

/// How a certificate stands, under its card: the default, good but not the default, or why it can't sign.
struct CertificateStatusLine: View {
    let certificate: Certificate
    /// Said after it in a list.
    var note: String?
    @EnvironmentObject private var certificates: CertificateStore
    @Environment(\.prismAccent) private var accent

    private var isDefault: Bool { certificate.id == certificates.activeID }

    private var text: String {
        let can = certificate.canSign()
        guard let note else {
            if !can { return "\(certificate.validityLine) \u{00B7} can\u{2019}t sign" }
            return isDefault ? "Default \u{00B7} Quick Sign and imports use it" : "Valid \u{00B7} not the default"
        }
        let state = isDefault ? (can ? "Default" : "Default \u{00B7} \(certificate.validityLine.lowercasedFirst)") : certificate.validityLine
        return "\(state) \u{00B7} \(note)"
    }

    var body: some View {
        let can = certificate.canSign()
        HStack(spacing: Space.x2) {
            PrismDot(color: !can ? Prism.ink3 : isDefault ? accent.fill : certificate.validityTone == .signal ? Prism.signal : Prism.ok, isHollow: !can)
            Text(text).prismText(.detail).monospacedDigit().foregroundStyle(Prism.ink2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Space.x2)
            if can && !isDefault {
                Button("Make Default") { if certificates.activateFromUI(certificate.id) { Haptics.selection() } }
                    .buttonStyle(.app(.secondary, size: .compact))
                    .fixedSize()
                    .accessibilityLabel("Make \(certificate.displayName) the default")
            }
        }
        .frame(minHeight: Prism.Metrics.minTarget)
        .onGround()
    }
}

extension String {
    var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
