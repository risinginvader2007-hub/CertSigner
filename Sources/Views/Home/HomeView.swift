import SwiftUI
import UniformTypeIdentifiers

/// Home answers one question: can this iPhone sign apps right now? The certificate on top of the stack
/// is the answer, the two keys under it are what to do next, then what is being signed, the app that
/// needs attention, and what was signed last. The certificate opens where it lies (`CertificateStage`).
struct HomeView: View {
    @EnvironmentObject private var certificates: CertificateStore
    @EnvironmentObject private var signedApps: SignedAppsStore
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var importer: ImportCoordinator
    @EnvironmentObject private var router: TabRouter
    @EnvironmentObject private var toasts: ToastCenter
    @EnvironmentObject private var queue: SigningQueue

    @State private var showCertificatePicker = false
    @State private var dropTargeted = false
    @State private var path: [HomeRoute] = []
    @State private var stage = CertificateStage()
    @State private var position = ScrollPosition(edge: .top)
    @State private var askingURL = false
    @State private var urlText = ""
    @Namespace private var zoom
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    private var active: Certificate? { certificates.active }
    private var canSign: Bool { active?.canSign() ?? false }
    /// Another one that could sign while the default can't.
    private var another: Certificate? { canSign ? nil : certificates.signable.first }
    private var title: String { canSign ? "Ready to sign" : another != nil ? "Pick a certificate" : "Add a certificate" }

    var body: some View {
        // Path-based, so a pushed screen doesn't depend on a link that stays alive while the
        // certificate store publishes changes.
        NavigationStack(path: $path) {
            PrismScreen(title, standIn: stage.isOpen ? "Certificate" : nil, position: $position) {
                // One place to bring files to: a drop lands anywhere on the certificates or under them.
                VStack(alignment: .leading, spacing: 0) {
                    // Over what is under it: a card drawn out of the stack passes above the keys.
                    certificate.zIndex(1)
                    CertificateStageContent(stage: stage) { screen }
                }
                .contentShape(Rectangle())
                .onDrop(of: [UTType.item], isTargeted: $dropTargeted, perform: handleDrop)
            }
            .refreshable { await refreshHome() }
            .certificateStage(stage)
            .onChange(of: stage.isOpen) {
                withAnimation(PrismMotion.animation(.elevation, reduceMotion: reduceMotion)) { position.scrollTo(edge: .top) }
            }
            // Another certificate signs now, or this one is gone: what is open isn't in front any more.
            .onChange(of: certificates.activeID) { _, active in if stage.shown != active { stage.close() } }
            .toolbar { if !stage.isOpen { ToolbarItemGroup(placement: .primaryAction) { actions } } }
            .alert("Import from a URL", isPresented: $askingURL) {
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
                case .signedApp(let id):
                    SignedAppDetailView(appID: id)
                        .prismZoomDestination(.appIcon(id), namespace: zoom, enabled: !reduceMotion)
                }
            }
            .sheet(isPresented: $showCertificatePicker) {
                CertificatePickerSheet(title: "Switch Certificate", reason: nil, selectedID: certificates.activeID, playsSelectionHaptic: false) { id in
                    if certificates.activateFromUI(id) { Haptics.success() }
                }
                .sheetChrome()
            }
        }
        .prismBars()
    }

    /// Everything under the certificates.
    private var screen: some View {
        VStack(alignment: .leading, spacing: 0) {
            if typeSize.isAccessibilitySize && certificates.signable.count > 1 {
                // Large text leaves no room to stack them.
                Button { showCertificatePicker = true } label: { Label("Switch Certificate", systemImage: "person.text.rectangle") }
                    .buttonStyle(.app(.secondary))
                    .padding(.top, Space.x3)
            } else if certificates.certificates.count > Self.stackLimit {
                // The rest of a large collection is one level down, where every card has its place.
                Button { path.append(.certificates) } label: { PrismMoreLabel(title: "All \(certificates.certificates.count) certificates", showsChevron: true) }
                    .buttonStyle(.plain)
                    .frame(maxWidth: .infinity, minHeight: Prism.Metrics.minTarget)
                    .padding(.top, Space.x1)
            }
            explanation
            keys
                .scaleEffect(dropTargeted && !reduceMotion ? 1.02 : 1)
                .animation(PrismMotion.animation(.selection, reduceMotion: reduceMotion), value: dropTargeted)
                .padding(.top, certificates.certificates.count > Self.stackLimit ? Space.x1 : Space.x4)
            if let transfer = library.transfer {
                importing(transfer)
                    .padding(.top, Space.x4)
                    .transition(.opacity)
            }
            signing
            attention
            recentlySigned
        }
        .animation(PrismMotion.animation(.listEdit, reduceMotion: reduceMotion), value: library.transfer)
        .animation(PrismMotion.animation(.listEdit, reduceMotion: reduceMotion), value: attentionApp)
        .animation(PrismMotion.animation(.listEdit, reduceMotion: reduceMotion), value: certificates.activeID)
        .animation(PrismMotion.animation(.listEdit, reduceMotion: reduceMotion), value: queue.tasks.map(\.id))
    }

    private func refreshHome() async {
        certificates.reload()
        signedApps.load()
        Haptics.impact(.light)
    }

    // MARK: Certificate

    @ViewBuilder
    private var certificate: some View {
        if let front = active ?? certificates.certificates.first {
            CertificateStack(certificates: certificates.certificates, activeID: front.id, limit: typeSize.isAccessibilitySize ? 1 : Self.stackLimit,
                             open: stage.openness(reduceMotion: reduceMotion), isHeld: stage.shown != nil, isLive: path.isEmpty) { certificate in
                // Signs the next apps. What is being signed, or was, keeps the certificate it was given.
                if certificates.activateFromUI(certificate.id) { Haptics.selection() }
                // One that can't sign never becomes the default. It can be looked at.
                else if !certificate.canSign() { path.append(.certificate(certificate.id)) }
            } onOpen: {
                Haptics.impact(.light)
                stage.open($0.id, reduceMotion: reduceMotion)
            } actions: {
                menu(for: $0)
            }
            .transition(.handover)
        } else {
            CertificateSlot("No certificate yet", message: "Add a .p12 and its provisioning profile to sign apps.") {
                Button { importer.showCertificateImport = true } label: { Label("Add Certificate", systemImage: "plus") }
                    .buttonStyle(.app(.primary, size: .medium))
                    .fixedSize(horizontal: true, vertical: false)
            }
            .transition(.handover)
        }
    }

    /// The most cards on Home. Two behind are enough to switch between; more would push the keys away.
    private static let stackLimit = 3

    @ViewBuilder
    private func menu(for certificate: Certificate) -> some View {
        Button {
            if certificate.id == certificates.activeID { stage.open(certificate.id, reduceMotion: reduceMotion) } else { path.append(.certificate(certificate.id)) }
        } label: {
            Label("Open", systemImage: "person.text.rectangle")
        }
        if certificate.id != certificates.activeID, certificate.canSign() {
            Button {
                if certificates.activateFromUI(certificate.id) { Haptics.selection() }
            } label: {
                Label("Make Default", systemImage: "checkmark.seal")
            }
        }
        Button { path.append(.certificates) } label: { Label("All Certificates", systemImage: "rectangle.stack") }
    }

    @ViewBuilder
    private var actions: some View {
        Menu {
            Button { importer.picking = IPAPick(quickSign: false) } label: { Label("Import from Files", systemImage: "square.and.arrow.down") }
            Button {
                askingURL = true
            } label: {
                Label("Import from a URL", systemImage: "link")
            }
            Button {
                importer.showCertificateImport = true
            } label: {
                Label("Add Certificate", systemImage: "key")
            }
            Divider()
            Button { path.append(.certificates) } label: { Label("All Certificates", systemImage: "rectangle.stack") }
        } label: {
            Image(systemName: "plus")
        }
        .accessibilityLabel("Add")
    }

    // MARK: Keys

    /// Two equal keys. The stack above shows which certificate signs; Quick Sign says it aloud.
    private var keys: some View {
        KeyPair {
            Button { importer.picking = IPAPick(quickSign: false) } label: { Label { Text("Import IPA") } icon: { KeySymbol.Import() } }
                .buttonStyle(.app(.primary, alignment: .leading))
                .accessibilityHint("Opens Files. You can also drop an IPA here.")
        } other: {
            Button(action: quickSign) { Label { Text("Quick Sign") } icon: { KeySymbol.QuickSign() } }
                .buttonStyle(.app(.primary, alignment: .leading))
                .accessibilityLabel(canSign ? "Quick Sign with \(active?.displayName ?? "")" : "Quick Sign")
                .accessibilityHint(canSign ? "Pick an IPA and sign it right away with your defaults" : another != nil ? "Asks for another certificate first" : "Asks for a certificate first")
        }
    }

    private func quickSign() {
        Haptics.impact(.light)
        guard !canSign else { return importer.picking = IPAPick(quickSign: true) }
        importer.needCertificate(for: .quickSign, reason: active?.problemLine, hasAnother: another != nil)
    }

    private func importing(_ transfer: TransferState) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(transfer.title)
                .prismText(.row)
                .foregroundStyle(Prism.ink)
                .lineLimit(2)
            if let progress = transfer.progress { ProgressBar(progress: progress) } else { PrismWaitingBar() }
        }
        .padding(Prism.Metrics.inset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .prismTile()
        .accessibilityElement(children: .combine)
    }

    // MARK: What it means

    /// The default can't sign, or won't for long: what that means, and only what really fixes it.
    @ViewBuilder
    private var explanation: some View {
        if let front = active ?? certificates.certificates.first, !canSign {
            PrismNotice(front.canSign() || (active == nil && certificates.certificates.count > 1) ? "None of your certificates can sign" : front.problemLine ?? "",
                        message: another != nil ? "Installed apps keep opening until their own date. To sign, choose a valid certificate."
                                                : "No certificate here can sign. Installed apps keep opening until their own date.") {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { remedies }
                    VStack(alignment: .leading, spacing: 10) { remedies }
                }
                .buttonStyle(.app(.secondary, size: .compact))
            }
            .padding(.top, Space.x4)
        } else if let active, case .expiringSoon(let days) = active.status() {
            PrismNotice("This certificate expires \(days == 0 ? "today" : days == 1 ? "tomorrow" : "in \(days) days")",
                        message: "Apps signed with it stop opening on their own date. Import its replacement before then.")
                .padding(.top, Space.x4)
        }
    }

    // MARK: Attention

    /// Apps that stop opening soon or did. One that is being signed again has its own row above.
    private var needsAttention: [SignedApp] {
        let inHand = Set(queue.tasks.compactMap(\.replacingSignedID))
        return signedApps.apps.filter { $0.needsAttention() && !inHand.contains($0.id) }
    }

    /// The app that stops opening next; when none is left to, the one that stopped last.
    private var attentionApp: SignedApp? {
        let now = Date(), apps = needsAttention
        let coming = apps.filter { ($0.expiresAt ?? .distantPast) > now }.min { ($0.expiresAt ?? .distantFuture) < ($1.expiresAt ?? .distantFuture) }
        return coming ?? apps.max { ($0.expiresAt ?? .distantPast) < ($1.expiresAt ?? .distantPast) }
    }

    @ViewBuilder
    private var remedies: some View {
        if let another {
            Button("Use \(another.displayName)") { if certificates.activateFromUI(another.id) { Haptics.selection() } }
                .accessibilityLabel("Make \(another.displayName) the default")
        }
        Button { importer.showCertificateImport = true } label: { Label("Add Certificate", systemImage: "plus") }
    }

    @ViewBuilder
    private var attention: some View {
        if let app = attentionApp {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: Space.x3) {
                    Button(action: openAttention) {
                        AppRow(app.name, detail: Text(app.stopLine()), detailInk: Prism.signal) {
                            AppIconView(image: signedApps.icons[app.id], name: app.name, size: $0)
                        }
                    }
                    .buttonStyle(RowPressStyle())
                    .accessibilityHint("Opens Library showing what needs attention")
                    Button { resign(app) } label: { Label("Re-sign", systemImage: "arrow.trianglehead.2.clockwise") }
                        .buttonStyle(.app(.secondary, size: .medium))
                        .fixedSize(horizontal: true, vertical: false)
                        .accessibilityLabel("Re-sign \(app.name)\(canSign ? " with \(active?.displayName ?? "")" : "")")
                }
                .padding(.top, 6)
                if let stops = app.expiresAt {
                    LifeLine(signed: app.signedAt, stops: stops).padding(.top, 6).padding(.bottom, Space.x4)
                }
                let more = needsAttention.count - 1
                if more > 0 {
                    PrismHairline()
                    Button(action: openAttention) {
                        HStack(spacing: 10) {
                            PrismDot()
                            Text("\(more) more \(more == 1 ? "app needs" : "apps need") attention").prismText(.detail).fontWeight(.medium).foregroundStyle(Prism.ink)
                            Spacer(minLength: 0)
                            PrismChevron()
                        }
                        .frame(minHeight: 50)
                    }
                    .buttonStyle(RowPressStyle())
                }
            }
            .padding(.horizontal, Prism.Metrics.inset)
            .clipShape(RoundedRectangle(cornerRadius: Prism.Radius.tile, style: .continuous))
            .prismTile()
            .padding(.top, 22)
            .transition(.opacity)
        }
    }

    private func openAttention() {
        router.attentionOnly = true
        Haptics.impact(.light)
        router.tab = .library
    }

    private func resign(_ app: SignedApp) {
        guard let active, active.canSign() else {
            return importer.needCertificate(for: .resign(app.id), reason: active?.problemLine, hasAnother: another != nil)
        }
        router.follow(queue.enqueueResign(app, certificateID: active.id), in: queue)
    }

    // MARK: Being signed

    /// What was started and hidden again. A tap shows it.
    private var signing: some View {
        ForEach(queue.tasks.prefix(3)) { task in
            SigningTaskTile(task: task).padding(.top, Space.x4).transition(.opacity)
        }
    }

    // MARK: Recently signed

    private var recentApps: [SignedApp] {
        Array(signedApps.apps.sorted { $0.signedAt > $1.signedAt }.prefix(5))
    }

    @ViewBuilder
    private var recentlySigned: some View {
        if !recentApps.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                PrismSectionHeader("Signed recently") {
                    Button {
                        router.attentionOnly = false
                        router.tab = .library
                    } label: {
                        PrismMoreLabel(title: "All \(signedApps.apps.count)")
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("All \(signedApps.apps.count) signed apps")
                }
                PrismRows {
                    ForEach(recentApps) { app in
                        NavigationLink(value: HomeRoute.signedApp(app.id)) {
                            AppRow(app.name, detail: Text("\(app.version) \u{00B7} \(Certificate.friendlyName(app.certificateName))")) { side in
                                AppIconView(image: signedApps.icons[app.id], name: app.name, size: side)
                                    .prismZoomSource(.appIcon(app.id), side: side, namespace: zoom, enabled: !reduceMotion)
                            } trailing: {
                                Text(app.signedAt.recentText())
                                    .prismText(.rowDetail)
                                    .monospacedDigit()
                                    .foregroundStyle(Prism.ink2)
                            }
                        }
                        .buttonStyle(RowPressStyle())
                    }
                }
            }
            .padding(.top, 30)
        }
    }

    // MARK: Import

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

    /// An IPA goes to review, a .p12 or profile to certificate import, as when they are shared to the app.
    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        let suggested = provider.suggestedName
        provider.loadFileRepresentation(forTypeIdentifier: UTType.item.identifier) { url, error in
            // The provided file is deleted when this closure returns, so copy it first.
            let copied = url.flatMap { Self.copyDropped($0, suggestedName: suggested) }
            let message = error?.localizedDescription
            Task { @MainActor in
                guard let copied else {
                    toasts.show("Couldn't read the dropped file\(message.map { ": \($0)" } ?? ".")", kind: .error)
                    return
                }
                if ImportCoordinator.certificateExtensions.contains(copied.pathExtension.lowercased()) {
                    if case .unreadable(let name, let reason) = importer.handleIncoming(copied) {
                        toasts.show("Couldn't read \(name): \(reason)", kind: .error)
                    }
                    try? FileManager.default.removeItem(at: copied)
                } else {
                    await importer.importIPA(from: copied, name: copied.lastPathComponent, moveSource: true, quickSign: false,
                                             library: library, toasts: toasts)
                }
            }
        }
        return true
    }

    /// Keeps the file's own name. A suggested name often comes without its extension; the file has it.
    nonisolated private static func copyDropped(_ url: URL, suggestedName: String?) -> URL? {
        var name = ((suggestedName ?? url.lastPathComponent) as NSString).lastPathComponent
        if name.isEmpty { name = "Dropped" }
        let kinds = ImportCoordinator.certificateExtensions.union(["ipa"])
        if !kinds.contains((name as NSString).pathExtension.lowercased()) {
            let own = url.pathExtension.lowercased()
            name += "." + (kinds.contains(own) ? own : "ipa")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("drop-\(UUID().uuidString)", isDirectory: true)
        let destination = folder.appendingPathComponent(name)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: url, to: destination)
            return destination
        } catch {
            return nil
        }
    }
}

/// Screens Home pushes, declared at Home's NavigationStack root.
enum HomeRoute: Hashable {
    case certificates
    case certificate(UUID)
    case signedApp(UUID)
}
