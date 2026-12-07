import SwiftUI
import UniformTypeIdentifiers

struct HomeView: View {
    @EnvironmentObject private var certificates: CertificateStore
    @EnvironmentObject private var signedApps: SignedAppsStore
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var importer: ImportCoordinator
    @EnvironmentObject private var router: TabRouter
    @EnvironmentObject private var toasts: ToastCenter
    @EnvironmentObject private var queue: SigningQueue

    @State private var showPicker = false
    @State private var showCertificatePicker = false
    @State private var quickSignPick = false
    @State private var dropTargeted = false
    @State private var appeared = false
    @State private var path: [HomeRoute] = []
    @State private var askingURL = false
    @State private var urlText = ""
    /// Stable source IDs for the certificate and app-icon zoom transitions (iOS 18+).
    @Namespace private var zoom
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var updates = UpdateService.shared

    private var attentionApps: Int { signedApps.attentionCount }
    private var certificateNeedsAttention: Bool { certificates.active?.needsAttention ?? false }

    var body: some View {
        // Path-based so pushed screens don't depend on the links inside the slab staying alive
        // while the certificate store publishes changes.
        NavigationStack(path: $path) {
            ScrollView {
                VStack(spacing: Space.x5) {
                    certificateCard
                        .staggeredEntrance(0, active: appeared)
                    if let transfer = library.transfer {
                        importingCard(transfer)
                            .transition(.scale(scale: 0.97).combined(with: .opacity))
                    }
                    if let active = certificates.active, active.status() == .expired {
                        pausedCard(active)
                            .staggeredEntrance(1, active: appeared)
                    } else {
                        VStack(spacing: Space.x3) {
                            actionGroup
                            if certificates.certificates.isEmpty {
                                Text("Quick Sign and From URL need a certificate.")
                                    .font(Prism.Typeface.footnote)
                                    .foregroundStyle(Prism.ink2)
                                    .multilineTextAlignment(.center)
                            }
                        }
                        .staggeredEntrance(1, active: appeared)
                    }
                    if let app = attentionApp {
                        attentionRow(app)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    } else if certificateNeedsAttention, let active = certificates.active, active.status() != .expired {
                        certificateAttention(active)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                    recentlySigned
                        .staggeredEntrance(2, active: appeared)
                        .padding(.top, Space.x2)
                }
                .padding(.horizontal, Prism.Metrics.margin)
                .padding(.top, Space.x2)
                .padding(.bottom, Space.x6)
                .animation(PrismMotion.animation(.listEdit, reduceMotion: reduceMotion), value: library.transfer)
                .animation(PrismMotion.animation(.listEdit, reduceMotion: reduceMotion), value: attentionApps)
            }
            .background(PrismGround())
            .refreshable { await refreshHome() }
            .navigationTitle("Home")
            .toolbar {
                // System glass buttons on iOS 26; the slab stays one link, so every action is its
                // own VoiceOver element.
                ToolbarItemGroup(placement: .primaryAction) { certificateActions }
            }
            .alert("Import from URL", isPresented: $askingURL) {
                TextField("https://example.com/app.ipa", text: $urlText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                Button("Cancel", role: .cancel) { urlText = "" }
                Button("Import") { importFromURL() }
            } message: {
                Text("CertSigner downloads the IPA and adds it to your library.")
            }
            .navigationDestination(for: HomeRoute.self) { route in
                switch route {
                case .certificates:
                    CertificatesView()
                case .certificate(let id):
                    CertificateDetailView(certificateID: id)
                        .prismZoomDestination(.certificate(id), namespace: zoom, enabled: !reduceMotion)
                case .signedApp(let id):
                    SignedAppDetailView(appID: id)
                        .prismZoomDestination(.appIcon(id), namespace: zoom, enabled: !reduceMotion)
                }
            }
            .sheet(isPresented: $showPicker) {
                DocumentPicker(
                    contentTypes: [.item],
                    onPick: { url in
                        showPicker = false
                        importPicked(url)
                    },
                    onCancel: { showPicker = false }
                )
                .ignoresSafeArea()
            }
            .sheet(isPresented: $showCertificatePicker) {
                CertificatePickerSheet(selectedID: certificates.activeID) { id in
                    withAnimation(PrismMotion.animation(.selection, reduceMotion: reduceMotion)) { certificates.setActive(id) }
                }
                .sheetChrome()
            }
        }
        .onAppear { appeared = true }
    }

    private func refreshHome() async {
        try? await Task.sleep(nanoseconds: 300_000_000)
        certificates.reload()
        signedApps.load()
        Haptics.impact(.light)
    }

    // MARK: Attention

    /// The app that most needs attention (soonest to expire), shown as one lit row with Re-sign.
    private var attentionApp: SignedApp? {
        signedApps.apps.filter { $0.needsAttention() }
            .min { ($0.expiresAt ?? .distantFuture) < ($1.expiresAt ?? .distantFuture) }
    }

    private func attentionRow(_ app: SignedApp) -> some View {
        let status = app.status()
        let more = attentionApps - 1
        return HStack(spacing: Space.x3) {
            Button {
                router.attentionOnly = true
                Haptics.impact(.light)
                withAnimation(PrismMotion.animation(.navigation, reduceMotion: reduceMotion)) { router.tab = .library }
            } label: {
                HStack(spacing: Space.x3) {
                    PrismLitIcon(id: app.id, image: signedApps.icons[app.id], name: app.name, size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(app.name)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(Prism.ink)
                            .lineLimit(1)
                        (Text(status.attentionText).foregroundColor(PrismTone(status).color).fontWeight(.semibold)
                         + Text(" · \(more > 0 ? "\(more) more" : app.version)").foregroundColor(Prism.ink2))
                            .font(Prism.Typeface.footnote)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableButtonStyle(scale: 0.99))
            .accessibilityHint("Opens Library showing what needs attention")
            Button {
                resign(app)
            } label: {
                Label("Re-sign", systemImage: "checkmark.seal")
            }
            .buttonStyle(.app(.tinted, size: .compact))
        }
        .padding(.leading, Space.x3 + 2)
        .padding(.trailing, Space.x3)
        .padding(.vertical, Space.x3)
        .prismContent(cornerRadius: Prism.Radius.smallCard)
    }

    private func certificateAttention(_ active: Certificate) -> some View {
        NavigationLink(value: HomeRoute.certificate(active.id)) {
            HStack(spacing: Space.x3) {
                PrismCheck(state: .warn)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(active.displayName) is expiring")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Prism.ink)
                    Text(active.status().attentionText)
                        .font(Prism.Typeface.footnote.weight(.semibold))
                        .foregroundStyle(Prism.warn)
                }
                Spacer(minLength: 0)
                PrismChevron()
            }
            .padding(Space.x4)
            .prismContent(cornerRadius: Prism.Radius.smallCard)
        }
        .buttonStyle(PressableButtonStyle(scale: 0.99))
    }

    /// Expired active certificate: signing is paused (PrismF-HomeExpired).
    private func pausedCard(_ active: Certificate) -> some View {
        VStack(alignment: .leading, spacing: Space.x4) {
            HStack(alignment: .top, spacing: Space.x3) {
                PrismCheck(state: .bad)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Signing is paused")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Prism.ink)
                    Text("\(active.displayName) has expired. Apps already installed stop opening when their own signature ends.")
                        .font(Prism.Typeface.footnote)
                        .foregroundStyle(Prism.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: Space.x3) {
                Button {
                    importer.showCertificateImport = true
                } label: {
                    Label("Import Certificate", systemImage: "square.and.arrow.down")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.app(.primary, size: .medium))
                if certificates.certificates.count > 1 {
                    Button("Switch") { showCertificatePicker = true }
                        .buttonStyle(.app(.secondary, size: .medium))
                }
            }
        }
        .padding(Space.x4)
        .prismContent(cornerRadius: Prism.Radius.smallCard)
    }

    private func resign(_ app: SignedApp) {
        guard let active = certificates.active, active.status() != .expired else {
            toasts.show("Add a valid certificate first.", kind: .warning)
            importer.showCertificateImport = true
            return
        }
        queue.enqueueResign(app, certificateID: active.id)
        Haptics.impact(.medium)
        toasts.show("Re-signing \(app.name) with \(active.displayName)", kind: .info)
    }

    // MARK: Import

    private func importingCard(_ transfer: TransferState) -> some View {
        HStack(spacing: Space.x3) {
            ProgressView()
            Text(transfer.title)
                .font(Prism.Typeface.body.weight(.semibold))
                .foregroundStyle(Prism.ink)
                .lineLimit(1)
            Spacer()
        }
        .padding(Space.x4)
        .prismContent(cornerRadius: Prism.Radius.row)
        .accessibilityElement(children: .combine)
    }

    /// Import · Quick Sign · From URL as one glass tray. Dropping an .ipa anywhere on it imports it;
    /// while a file hovers, the Import third lifts into the Prism lens.
    private var actionGroup: some View {
        let hasCertificate = !certificates.certificates.isEmpty
        return HStack(spacing: 0) {
            Button {
                quickSignPick = false
                showPicker = true
            } label: {
                trayLabel("Import", systemImage: "square.and.arrow.down")
                    .background { PrismLens(lifted: true).padding(4).opacity(dropTargeted ? 1 : 0) }
            }
            .accessibilityLabel("Import IPA")
            .accessibilityHint("Opens the Files picker. You can also drop an .ipa here.")
            trayDivider
            Button {
                guard hasCertificate else { return needCertificate() }
                quickSignPick = true
                showPicker = true
            } label: {
                trayLabel("Quick Sign", systemImage: "checkmark.seal")
            }
            .foregroundStyle(hasCertificate ? Prism.ink : Prism.ink4)
            .accessibilityHint("Pick an IPA and sign it right away with your defaults")
            trayDivider
            Button {
                guard hasCertificate else { return needCertificate() }
                askingURL = true
            } label: {
                trayLabel("From URL", systemImage: "link")
            }
            .foregroundStyle(hasCertificate ? Prism.ink : Prism.ink4)
            .accessibilityHint("Downloads an IPA from a web address")
        }
        .padding(.horizontal, 6)
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(Prism.ink)
        .labelStyle(.titleAndIcon)
        .buttonStyle(PressableButtonStyle(scale: 0.97))
        .frame(height: 52)
        .prismGlass(in: Capsule())
        .animation(PrismMotion.animation(.selection, reduceMotion: reduceMotion), value: dropTargeted)
        .onDrop(of: [UTType.item], isTargeted: $dropTargeted, perform: handleDrop)
    }

    private func trayLabel(_ title: String, systemImage: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage).font(.subheadline.weight(.semibold))
            Text(title).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, minHeight: 52)
        .contentShape(Rectangle())
    }

    private var trayDivider: some View {
        Rectangle().fill(Prism.line2).frame(width: 1, height: 24).accessibilityHidden(true)
    }

    private func needCertificate() {
        toasts.show("Add a certificate first.", kind: .warning)
        importer.showCertificateImport = true
    }

    /// From URL: downloads the IPA, then imports it like a picked file.
    private func importFromURL() {
        let raw = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        urlText = ""
        guard let url = URL(string: raw), let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else {
            toasts.show("That isn't a web address.", kind: .error)
            return
        }
        toasts.show("Downloading \(url.lastPathComponent)…", kind: .info)
        Task {
            do {
                let (temp, response) = try await URLSession.shared.download(from: url)
                if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                    toasts.show("The server answered \(http.statusCode).", kind: .error)
                    return
                }
                let name = url.pathExtension.lowercased() == "ipa" ? url.lastPathComponent : "Downloaded.ipa"
                let destination = FileManager.default.temporaryDirectory.appendingPathComponent("url-\(UUID().uuidString).ipa")
                try FileManager.default.moveItem(at: temp, to: destination)
                await importer.importIPA(from: destination, name: name, moveSource: true, quickSign: false,
                                         library: library, toasts: toasts)
            } catch {
                toasts.show("Couldn't download the IPA: \(error.localizedDescription)", kind: .error)
            }
        }
    }

    // MARK: Recently signed

    private var recentApps: [SignedApp] {
        Array(signedApps.apps.sorted { $0.signedAt > $1.signedAt }.prefix(8))
    }

    private var recentlySigned: some View {
        VStack(alignment: .leading, spacing: Space.x3) {
            HStack {
                Text("Recently signed")
                    .font(Prism.Typeface.section)
                    .foregroundStyle(Prism.ink2)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if !recentApps.isEmpty {
                Button("See all \(signedApps.apps.count)") {
                    router.attentionOnly = false
                    withAnimation(PrismMotion.animation(.navigation, reduceMotion: reduceMotion)) { router.tab = .library }
                }
                .font(Prism.Typeface.footnote.weight(.semibold))
                .foregroundStyle(Prism.ink)
                .frame(minHeight: Prism.Metrics.minTarget)
                }
            }
            .padding(.horizontal, Space.x1)
            if recentApps.isEmpty {
                VStack(spacing: Space.x2) {
                    Image(systemName: "shippingbox").font(.title2.weight(.light)).foregroundStyle(Prism.ink3)
                    Text("Apps you sign appear here.").font(Prism.Typeface.footnote).foregroundStyle(Prism.ink2)
                }
                .frame(maxWidth: .infinity, minHeight: 112)
                .prismContent(cornerRadius: Prism.Radius.smallCard)
                .accessibilityElement(children: .combine)
            } else {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: Space.x3) {
                    ForEach(recentApps) { app in
                        NavigationLink(value: HomeRoute.signedApp(app.id)) {
                            RecentAppCard(app: app, icon: signedApps.icons[app.id])
                                .prismZoomSource(.appIcon(app.id), namespace: zoom, enabled: !reduceMotion)
                        }
                        .buttonStyle(PressableButtonStyle(scale: 0.97))
                    }
                }
                .padding(.horizontal, Prism.Metrics.margin)
                .padding(.vertical, Space.x4)
            }
            .padding(.horizontal, -Prism.Metrics.margin)
            .padding(.vertical, -Space.x4)
            }
        }
    }

    // MARK: Certificate

    @ViewBuilder
    private var certificateCard: some View {
        if let active = certificates.active {
            NavigationLink(value: HomeRoute.certificate(active.id)) {
                PrismCertificateSlab(certificate: active)
                    .prismZoomSource(.certificate(active.id), namespace: zoom, enabled: !reduceMotion)
            }
            .buttonStyle(PressableButtonStyle(scale: 0.985))
            .accessibilityHint("Shows certificate details")
            .scrollTilt()
        } else {
            VStack(alignment: .leading, spacing: 0) {
                PrismSealTile(systemImage: "person.text.rectangle")
                    .opacity(0.8)
                Text("No certificate yet")
                    .font(Prism.Typeface.title2)
                    .tracking(-0.4)
                    .foregroundStyle(Prism.ink)
                    .padding(.top, Space.x4)
                Text("Import a .p12 and its provisioning profile to start signing apps.")
                    .font(.subheadline)
                    .foregroundStyle(Prism.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, Space.x1)
                Spacer(minLength: Space.x5)
                Button {
                    importer.showCertificateImport = true
                } label: {
                    Label("Import Certificate", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.app(.primary, size: .medium))
            }
            .padding(.horizontal, Space.x5)
            .padding(.vertical, 22)
            .frame(maxWidth: .infinity, minHeight: 216, alignment: .topLeading)
            .prismContent(cornerRadius: Prism.Radius.slab)
        }
    }

    /// Import an IPA ("+", PrismF-Home) and Manage certificates (switching lives there and in the
    /// expired card).
    @ViewBuilder
    private var certificateActions: some View {
        Button {
            path.append(.certificates)
        } label: {
            Image(systemName: "person.text.rectangle")
                .glassIconButton()
        }
        .accessibilityLabel("Certificates")
        Button {
            quickSignPick = false
            showPicker = true
        } label: {
            Image(systemName: "plus")
                .glassIconButton()
        }
        .accessibilityLabel("Import an IPA")
    }

    // MARK: File handling

    private func importPicked(_ url: URL) {
        let quick = quickSignPick
        Task {
            await importer.importIPA(from: url, name: url.lastPathComponent, moveSource: true, quickSign: quick,
                                     library: library, toasts: toasts)
        }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        let name = provider.suggestedName.map { $0.hasSuffix(".ipa") ? $0 : $0 + ".ipa" } ?? "Dropped.ipa"
        provider.loadFileRepresentation(forTypeIdentifier: UTType.item.identifier) { url, error in
            // The provided file is deleted when this closure returns, so copy it first.
            var copied: URL?
            if let url {
                let destination = FileManager.default.temporaryDirectory.appendingPathComponent("drop-\(UUID().uuidString).ipa")
                if (try? FileManager.default.copyItem(at: url, to: destination)) != nil { copied = destination }
            }
            let message = error?.localizedDescription
            Task { @MainActor in
                if let copied {
                    await importer.importIPA(from: copied, name: name, moveSource: true, quickSign: false,
                                             library: library, toasts: toasts)
                } else {
                    toasts.show("Couldn't read the dropped file\(message.map { ": \($0)" } ?? ".")", kind: .error)
                }
            }
        }
        return true
    }
}

/// Screens Home pushes, declared at Home's NavigationStack root.
enum HomeRoute: Hashable {
    case certificates
    case certificate(UUID)
    case signedApp(UUID)
}

/// One card of the Recently signed carousel: the icon lit by its own colour, name, version and
/// days left (glyph + colour only when it needs attention).
private struct RecentAppCard: View {
    let app: SignedApp
    let icon: UIImage?

    var body: some View {
        let status = app.status()
        VStack(alignment: .leading, spacing: Space.x1) {
            PrismLitIcon(id: app.id, image: icon, name: app.name, size: 50)
                .padding(.bottom, Space.x3)
            Text(app.name)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Prism.ink)
                .lineLimit(1)
            Text(app.version)
                .font(Prism.Typeface.caption)
                .foregroundStyle(Prism.ink3)
                .lineLimit(1)
            Spacer(minLength: Space.x2)
            HStack(spacing: 4) {
                if status.needsGlyph {
                    Image(systemName: status == .expired ? "xmark.circle" : "clock")
                        .font(.caption.weight(.semibold))
                }
                Text(status.shortText)
                    .font(Prism.Typeface.footnote)
                    .lineLimit(1)
            }
            .foregroundStyle(status.needsGlyph ? PrismTone(status).color : Prism.ink2)
        }
        .padding(.horizontal, Space.x3)
        .padding(.top, 14)
        .padding(.bottom, 13)
        .frame(width: 116, height: 158, alignment: .topLeading)
        .prismContent(cornerRadius: Prism.Radius.smallCard)
        .contentShape(RoundedRectangle(cornerRadius: Prism.Radius.smallCard, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityHint("Shows app details")
    }
}

private extension CertificateStatus {
    var needsGlyph: Bool {
        switch self {
        case .expiringSoon, .expired: return true
        case .valid, .unknown: return false
        }
    }

    /// "Expires in 6 days" · "Expired".
    var attentionText: String {
        switch self {
        case .valid(let days), .expiringSoon(let days): return days == 1 ? "Expires tomorrow" : "Expires in \(days) days"
        case .expired: return "Expired"
        case .unknown: return "No expiry"
        }
    }

    var shortText: String {
        switch self {
        case .valid(let days), .expiringSoon(let days): return days == 1 ? "1 day left" : "\(days) days left"
        case .expired: return "Expired"
        case .unknown: return "No expiry"
        }
    }
}

extension View {
    /// Rolling-number animation on iOS 17+, no-op before.
    @ViewBuilder
    func numericTransition() -> some View {
        if #available(iOS 17.0, *) {
            self.contentTransition(.numericText())
        } else {
            self
        }
    }
}

/// The bevelled 38 pt seal tile of signature objects (slab header, certificate strips).
struct PrismSealTile: View {
    var systemImage = "checkmark.seal"
    var side: CGFloat = 38
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        let shape = RoundedRectangle(cornerRadius: side * 0.32, style: .continuous)
        Image(systemName: systemImage)
            .font(.system(size: side * 0.5, weight: .regular))
            .foregroundStyle(Prism.ink)
            .frame(width: side, height: side)
            .background {
                shape.fill(LinearGradient(colors: dark ? [Prism.rgb(0x2A2E3D), Prism.rgb(0x171922)] : [.white, Prism.rgb(0xEEF0F7)],
                                          startPoint: .top, endPoint: .bottom))
                    .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(dark ? 0.16 : 1), .clear],
                                                               startPoint: .top, endPoint: .center), lineWidth: 1))
                    .overlay(shape.strokeBorder(dark ? Color.black.opacity(0.8) : Prism.rgb(0x1E2860).opacity(0.11), lineWidth: 0.5))
                    .shadow(color: dark ? .black.opacity(0.8) : Prism.rgb(0x1E2860).opacity(0.24), radius: 4, x: 0, y: 3)
            }
            .accessibilityHidden(true)
    }
}
