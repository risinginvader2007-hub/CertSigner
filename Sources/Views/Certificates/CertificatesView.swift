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

/// Certificates (PrismF-Certificates): the active certificate as the signature slab, "Other
/// certificates" as their own cards with a selection ring, then Import and Make Active. Choosing
/// a ring only marks a candidate; Make Active commits it (nothing is re-signed).
struct CertificatesView: View {
    @EnvironmentObject private var certificates: CertificateStore
    @EnvironmentObject private var toasts: ToastCenter
    @EnvironmentObject private var importer: ImportCoordinator
    @AppStorage(SettingsKeys.deviceUDID) private var udid = ""
    /// Cards currently playing the shared delete animation.
    @State private var deletePhases: [UUID: DeletePhase] = [:]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false
    /// The certificate picked with a ring, not yet active.
    @State private var candidate: UUID?
    @Namespace private var zoom

    private var active: Certificate? { certificates.active }
    private var others: [Certificate] { certificates.certificates.filter { $0.id != certificates.activeID } }

    /// Pushed from Settings / Home, so no NavigationStack of its own.
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.x4) {
                if certificates.certificates.isEmpty {
                    EmptyStateView(
                        systemImage: "checkmark.seal",
                        title: "No certificates",
                        message: "Import your .p12 and matching .mobileprovision to start signing apps.",
                        actionTitle: "Import Certificate",
                        actionSystemImage: "square.and.arrow.down",
                        action: { importer.showCertificateImport = true }
                    )
                    .padding(.top, 60)
                    .emptyStateEntrance()
                } else {
                    if let active {
                        NavigationLink {
                            CertificateDetailView(certificateID: active.id)
                                .prismZoomDestination(.certificate(active.id), namespace: zoom, enabled: !reduceMotion)
                        } label: {
                            PrismCertificateSlab(certificate: active)
                                .prismZoomSource(.certificate(active.id), namespace: zoom, enabled: !reduceMotion)
                        }
                        .buttonStyle(PressableButtonStyle(scale: 0.985))
                        .deleteExit(deletePhases[active.id], cornerRadius: Prism.Radius.slab, clip: false)
                        .contextMenu { menu(for: active) }
                        .transition(.opacity)
                    }
                    if !others.isEmpty {
                        SectionHeader(active == nil ? "Certificates" : "Other certificates")
                            .padding(.top, Space.x3)
                        ForEach(Array(others.enumerated()), id: \.element.id) { index, certificate in
                            CertificateRow(certificate: certificate, selected: candidate == certificate.id) {
                                Haptics.selection()
                                withAnimation(PrismMotion.animation(.selection, reduceMotion: reduceMotion)) {
                                    candidate = candidate == certificate.id ? nil : certificate.id
                                }
                            }
                            .staggeredEntrance(index, active: appeared)
                            .deleteExit(deletePhases[certificate.id], cornerRadius: Prism.Radius.row, clip: false)
                            .contextMenu { menu(for: certificate) }
                            .transition(reduceMotion ? .opacity : .asymmetric(
                                insertion: .offset(y: -12).combined(with: .opacity), removal: .opacity))
                        }
                    }
                    Text(udid.isEmpty
                         ? "Signing uses the active certificate. Add your device UDID in Settings to check whether this iPhone is in each profile."
                         : "Signing uses the active certificate. Pick another one to make it active; nothing is re-signed until you ask.")
                        .font(Prism.Typeface.footnote)
                        .foregroundStyle(Prism.ink2)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, Space.x4)
                        .padding(.top, Space.x2)
                    HStack(spacing: Space.x3) {
                        Button {
                            importer.showCertificateImport = true
                        } label: {
                            Label("Import", systemImage: "square.and.arrow.down").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.app(.secondary))
                        if !others.isEmpty {
                            Button {
                                makeActive()
                            } label: {
                                Text("Make Active").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.app(.primary))
                            .disabled(candidate == nil)
                        }
                    }
                    .padding(.top, Space.x2)
                }
            }
            .padding(.horizontal, Prism.Metrics.margin)
            .padding(.top, Space.x2)
            .padding(.bottom, Space.x8)
            .animation(PrismMotion.animation(.listEdit, reduceMotion: reduceMotion), value: certificates.certificates.count)
            .animation(PrismMotion.animation(.selection, reduceMotion: reduceMotion), value: certificates.activeID)
        }
        .background(PrismGround())
        .refreshable { await reload() }
        .onAppear { appeared = true }
        .onChange(of: certificates.activeID) { _ in candidate = nil }
        .navigationTitle("Certificates")
        .navigationBarTitleDisplayMode(.inline)
        // Delete from the detail screen: it pops first, then the card leaves here.
        .onReceive(RowDeleteRequests.shared.$requested) { ids in
            for id in ids where certificates.certificates.contains(where: { $0.id == id }) {
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: DeleteMotion.popNanoseconds)
                    guard let certificate = certificates.certificates.first(where: { $0.id == id }),
                          RowDeleteRequests.shared.claim(id) else { return }
                    dissolveDelete(certificate)
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    importer.showCertificateImport = true
                } label: {
                    Image(systemName: "plus").glassIconButton()
                }
                .accessibilityLabel("Import certificate")
            }
        }
    }

    private func makeActive() {
        guard let id = candidate, let certificate = certificates.certificates.first(where: { $0.id == id }) else { return }
        activate(certificate)
    }

    private func activate(_ certificate: Certificate) {
        let id = certificate.id
        guard deletePhases[id] == nil, certificates.activateFromUI(id) else { return }
        candidate = nil
        toasts.show("\(certificate.displayName) is now active", kind: .success)
    }

    /// No confirmation: the shared delete animation plays, then the unchanged delete runs and the
    /// cards below move up.
    private func dissolveDelete(_ certificate: Certificate) {
        guard deletePhases[certificate.id] == nil else { return }
        DeleteMotion.run(reduceMotion: reduceMotion, setPhase: { deletePhases[certificate.id] = $0 }) {
            certificates.delete(certificate.id)
            toasts.show("Deleted \(certificate.displayName)", kind: .success)
        }
    }

    private func reload() async {
        try? await Task.sleep(nanoseconds: 300_000_000)
        certificates.reload()
    }

    @ViewBuilder
    private func menu(for certificate: Certificate) -> some View {
        if certificate.id != certificates.activeID {
            Button {
                activate(certificate)
            } label: {
                Label("Set as Active", systemImage: "checkmark.seal")
            }
        }
        Button(role: .destructive) {
            dissolveDelete(certificate)
        } label: {
            Label("Delete", systemImage: "trash")
        }
    }
}

/// One non-active certificate (PrismF-Certificates): its own card, seal tile, name, "Type ·
/// Wildcard", the days left and a selection ring. Tapping the card opens the certificate; the
/// ring marks it as the candidate for Make Active.
private struct CertificateRow: View {
    let certificate: Certificate
    let selected: Bool
    let onSelect: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var days: Int? {
        guard let date = certificate.expirationDate else { return nil }
        if date < Date() { return -1 }
        return max(0, Int(ceil(date.timeIntervalSinceNow / 86_400)))
    }

    private var detail: String {
        guard let profile = certificate.profile else { return "Profile unreadable" }
        return [profile.type.rawValue, profile.isWildcard ? "Wildcard" : nil].compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: Space.x3) {
            NavigationLink {
                CertificateDetailView(certificateID: certificate.id)
            } label: {
                HStack(spacing: Space.x3) {
                    PrismSealTile(side: 40)
                        .saturation(days == -1 ? 0 : 1)
                        .opacity(days == -1 ? 0.7 : 1)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(certificate.displayName)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(Prism.ink)
                            .identifierText(minimumScale: 0.85)
                        Text(detail)
                            .font(Prism.Typeface.footnote)
                            .foregroundStyle(Prism.ink2)
                            .lineLimit(1)
                    }
                    Spacer(minLength: Space.x2)
                    PrismValidity(days: days)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableButtonStyle(scale: 0.985))
            Button(action: onSelect) {
                ZStack {
                    Circle().strokeBorder(selected ? Prism.ink : Prism.line2, lineWidth: selected ? 0 : 1.5)
                    if selected {
                        Circle().fill(Prism.ink)
                        Image(systemName: "checkmark")
                            .font(.system(size: 12, weight: .heavy))
                            .foregroundStyle(Prism.onPrimary)
                            .transition(reduceMotion ? .opacity : .scale.combined(with: .opacity))
                    }
                }
                .frame(width: 26, height: 26)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableButtonStyle(scale: 0.88))
            .accessibilityLabel(selected ? "Selected to make active" : "Select to make active")
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
        .padding(.leading, Space.x4)
        .padding(.trailing, Space.x2)
        .frame(minHeight: 72)
        .prismContent(cornerRadius: Prism.Radius.row)
    }
}

struct CertificateStatusBadge: View {
    let status: CertificateStatus

    var body: some View {
        StatusBadge(text: status.title, systemImage: status.systemImage, kind: kind)
    }

    private var kind: StatusBadge.Kind {
        switch status {
        case .valid: return .success
        case .expiringSoon: return .warning
        case .expired: return .danger
        case .unknown: return .neutral
        }
    }
}

/// A certificate's tile: the Prism seal (pearl / graphite bevel, ink glyph). `seed` kept for call sites.
struct CertificateGlyph: View {
    let seed: String
    var size: CGFloat = 48

    var body: some View {
        PrismSealTile(side: size)
            .accessibilityHidden(true)
    }
}
