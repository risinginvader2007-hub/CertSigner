import SwiftUI

extension CertificateStore {
    /// Only an accepted user switch earns feedback. Reload, import and automatic defaults
    /// continue to use the store's original setActive path.
    func activateFromUI(_ id: UUID) -> Bool {
        guard id != activeID, certificates.contains(where: { $0.id == id }) else { return false }
        setActive(id)
        return true
    }
}

/// Every certificate as a deck. The one in front signs the apps; tapping another brings it to the
/// front, which is the same as making it active. Nothing is re-signed by that.
struct CertificatesView: View {
    @EnvironmentObject private var certificates: CertificateStore
    @EnvironmentObject private var signedApps: SignedAppsStore
    @EnvironmentObject private var toasts: ToastCenter
    @EnvironmentObject private var importer: ImportCoordinator
    /// Cards playing the shared delete animation.
    @State private var deletePhases: [UUID: DeletePhase] = [:]
    @State private var opened: UUID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    @Namespace private var zoom

    /// Back to front.
    private var deck: [Certificate] {
        certificates.certificates.filter { $0.id != certificates.activeID } + [certificates.active].compactMap { $0 }
    }

    /// Pushed from Settings and Home, so no NavigationStack of its own.
    var body: some View {
        PrismScreen("Certificates") {
            if deck.isEmpty {
                PrismStatement("No certificates", message: "A .p12 file and its .mobileprovision are all it takes to sign apps.", large: true) {
                    Button {
                        importer.showCertificateImport = true
                    } label: {
                        Label("Add a Certificate", systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(.app(.primary))
                    .prismEdge()
                }
                .padding(.top, Space.x8)
                .emptyStateEntrance()
            } else {
                cards.prismEdge()
                if let active = certificates.active { summary(active).padding(.top, Space.x8) }
            }
        }
        .refreshable { certificates.reload() }
        .animation(PrismMotion.animation(.elevation, reduceMotion: reduceMotion), value: deck.map(\.id))
        .navigationDestination(item: $opened) { CertificateDetailView(certificateID: $0).prismCertificatePage($0, namespace: zoom) }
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
                Button {
                    importer.showCertificateImport = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Add a certificate")
            }
        }
    }

    @ViewBuilder
    private var cards: some View {
        let deck = deck
        if typeSize.isAccessibilitySize {
            // Large text needs the whole card, so nothing overlaps.
            VStack(spacing: Space.x4) { ForEach(deck.reversed()) { card($0, front: $0.id == deck.last?.id) } }
        } else {
            CertificateDeck {
                ForEach(Array(deck.enumerated()), id: \.element.id) { index, certificate in
                    card(certificate, front: index == deck.count - 1).zIndex(Double(index))
                }
            }
        }
    }

    private func card(_ certificate: Certificate, front: Bool) -> some View {
        Button {
            if front && certificate.id == certificates.activeID { opened = certificate.id } else { activate(certificate) }
        } label: {
            let face = CertificateFace(certificate)
            PrismLiveCertificate(face: face, active: front && opened == nil)
                .background { if face.material == .crystal { DeckBacking() } }
        }
        .buttonStyle(PressableButtonStyle(scale: 0.985))
        .prismCertificateSource(certificate.id, namespace: zoom, isOpen: opened == certificate.id)
        .deleteExit(deletePhases[certificate.id], clip: false)
        .contextMenu { menu(for: certificate) }
        .transition(.opacity)
        .accessibilityHint(front ? "Opens the certificate" : "Makes it the one that signs your apps")
        .accessibilityAddTraits(front ? .isSelected : [])
        .accessibilityAction(named: "Open") { opened = certificate.id }
    }

    private func summary(_ active: Certificate) -> some View {
        let signed = signedApps.apps.filter { $0.certificateID == active.id }.count
        let devices = active.profile.map { $0.provisionsAllDevices ? "Every device" : "\($0.devices.count) \($0.devices.count == 1 ? "device" : "devices")" }
        return VStack(alignment: .leading, spacing: Space.x8) {
            PrismStatement(active.status() == .expired ? "\(active.displayName) has expired" : "\(active.displayName) signs your apps",
                           message: deck.count > 1 ? "Tap another to bring it to the front." : "Tap it to see what it covers.")
            PrismFacts(facts: [
                PrismFact(label: "Signed with it", value: "\(signed) \(signed == 1 ? "app" : "apps")"),
                PrismFact(label: "Good on", value: devices ?? "Unknown", tone: active.profile == nil ? .bad : nil)
            ])
        }
    }

    private func activate(_ certificate: Certificate) {
        guard deletePhases[certificate.id] == nil, certificates.activateFromUI(certificate.id) else { return }
        Haptics.selection()
    }

    /// The shared delete animation plays, then the unchanged delete runs and the deck closes up.
    private func delete(_ certificate: Certificate) {
        guard deletePhases[certificate.id] == nil else { return }
        DeleteMotion.run(reduceMotion: reduceMotion, setPhase: { deletePhases[certificate.id] = $0 }) {
            certificates.delete(certificate.id)
            toasts.show("Removed \(certificate.displayName)", kind: .success)
        }
    }

    @ViewBuilder
    private func menu(for certificate: Certificate) -> some View {
        Button {
            opened = certificate.id
        } label: {
            Label("Open", systemImage: "person.text.rectangle")
        }
        if certificate.id != certificates.activeID {
            Button {
                activate(certificate)
            } label: {
                Label("Sign with This One", systemImage: "checkmark.seal")
            }
        }
        Button(role: .destructive) {
            delete(certificate)
        } label: {
            Label("Remove", systemImage: "trash")
        }
    }
}

/// Cards stacked back to front, each showing `peek` points above the next. One layout pass from the
/// width, with nothing measured into state, so it can't feed back on itself.
struct CertificateDeck: Layout {
    var peek: CGFloat = 98

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? PrismCertificateCard.design.width
        let heights = subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }
        let bottom = heights.enumerated().map { CGFloat($0.offset) * peek + $0.element }.max() ?? 0
        return CGSize(width: width, height: bottom)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (index, card) in subviews.enumerated() {
            card.place(at: CGPoint(x: bounds.minX, y: bounds.minY + CGFloat(index) * peek), anchor: .topLeading,
                       proposal: ProposedViewSize(width: bounds.width, height: nil))
        }
    }
}

/// Clouded crystal is see-through. On top of another card it stands on solid ground instead, so the
/// figures of the card behind don't show between its own.
private struct DeckBacking: View {
    var body: some View {
        GeometryReader { proxy in
            RoundedRectangle(cornerRadius: 28 * proxy.size.width / PrismCertificateCard.design.width, style: .continuous)
                .inset(by: 1)
                .fill(Prism.groundSolid)
        }
    }
}
