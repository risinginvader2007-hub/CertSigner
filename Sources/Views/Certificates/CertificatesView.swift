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

/// Every certificate as one stack. The one in front signs the apps; tapping another draws it out and
/// lays it on top, which is the same as making it active. Nothing is re-signed by that.
struct CertificatesView: View {
    @EnvironmentObject private var certificates: CertificateStore
    @EnvironmentObject private var signedApps: SignedAppsStore
    @EnvironmentObject private var toasts: ToastCenter
    @EnvironmentObject private var importer: ImportCoordinator
    /// Cards playing the shared delete animation.
    @State private var deletePhases: [UUID: DeletePhase] = [:]
    /// A card further back, opened without making it active.
    @State private var opened: UUID?
    @State private var stage = CertificateStage()
    @State private var position = ScrollPosition(edge: .top)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Pushed from Settings and Home, so no NavigationStack of its own.
    var body: some View {
        PrismScreen("Certificates", style: .inline, standIn: stage.isOpen ? "Certificate" : nil, position: $position) {
            if certificates.certificates.isEmpty {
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
                CertificateStack(certificates: certificates.certificates, activeID: certificates.activeID,
                                 open: stage.openness(reduceMotion: reduceMotion), isHeld: stage.shown != nil, isLive: opened == nil,
                                 deleting: deletePhases, onSelect: activate) {
                    stage.open($0.id, reduceMotion: reduceMotion)
                } actions: {
                    menu(for: $0)
                }
                .prismEdge()
                .padding(.top, PrismPageArea.certificateTop)
                CertificateStageContent(stage: stage) {
                    if let active = certificates.active { summary(active).padding(.top, Space.x8) }
                }
            }
        }
        .refreshable { certificates.reload() }
        .certificateStage(stage)
        .onChange(of: stage.isOpen) {
            withAnimation(PrismMotion.animation(.elevation, reduceMotion: reduceMotion)) { position.scrollTo(edge: .top) }
        }
        // Another certificate signs now, or this one is gone: what is open isn't in front any more.
        .onChange(of: certificates.activeID) { _, active in if stage.shown != active { stage.close() } }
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
            if !stage.isOpen {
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
    }

    private func summary(_ active: Certificate) -> some View {
        let signed = signedApps.apps.filter { $0.certificateID == active.id }.count
        let devices = active.profile.map { $0.provisionsAllDevices ? "Every device" : "\($0.devices.count) \($0.devices.count == 1 ? "device" : "devices")" }
        return VStack(alignment: .leading, spacing: Space.x8) {
            PrismStatement(active.status() == .expired ? "\(active.displayName) has expired" : "\(active.displayName) signs your apps",
                           message: certificates.certificates.count > 1 ? "Tap another to bring it to the front." : "Tap it to see what it covers.")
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
            guard certificates.delete(certificate.id) else { return }
            toasts.show("Removed \(certificate.displayName)", kind: .success)
        }
    }

    @ViewBuilder
    private func menu(for certificate: Certificate) -> some View {
        Button {
            if certificate.id == certificates.activeID { stage.open(certificate.id, reduceMotion: reduceMotion) } else { opened = certificate.id }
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
