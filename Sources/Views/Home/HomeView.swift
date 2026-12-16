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

    @State private var showPicker = false
    @State private var showCertificatePicker = false
    @State private var quickSignPick = false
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
    private var paused: Bool { active?.status() == .expired }
    private var title: String {
        guard active != nil else { return "Add your certificate" }
        return paused ? "Signing paused" : "Ready to sign"
    }

    var body: some View {
        // Path-based, so a pushed screen doesn't depend on a link that stays alive while the
        // certificate store publishes changes.
        NavigationStack(path: $path) {
            PrismScreen(title, standIn: stage.isOpen ? "Certificate" : nil, position: $position) {
                // One place to bring files to: a drop lands anywhere on the certificates or under them.
                VStack(alignment: .leading, spacing: 0) {
                    // Over what is under it: a card drawn out of the stack passes above the keys.
                    certificate.prismEdge().zIndex(1)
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
                CertificatePickerSheet(selectedID: certificates.activeID, playsSelectionHaptic: false) { id in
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
            if typeSize.isAccessibilitySize && certificates.certificates.count > 1 {
                // Large text leaves no room to stack them.
                Button("Switch Certificate") { showCertificatePicker = true }
                    .buttonStyle(.app(.text))
                    .padding(.top, Space.x3)
            } else if certificates.certificates.count > Self.stackLimit {
                // The rest of a large collection is one level down, where every card has its place.
                Button { path.append(.certificates) } label: { PrismMoreLabel(title: "All \(certificates.certificates.count) certificates") }
                    .buttonStyle(.plain)
                    .padding(.top, Space.x2)
            }
            keys
                .scaleEffect(dropTargeted && !reduceMotion ? 1.02 : 1)
                .animation(PrismMotion.animation(.selection, reduceMotion: reduceMotion), value: dropTargeted)
                .prismEdge()
                .padding(.top, certificates.certificates.count > Self.stackLimit ? Space.x2 : 26)
            if let transfer = library.transfer {
                importing(transfer)
                    .padding(.top, Space.x6)
                    .transition(.opacity)
            }
            explanation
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
        if active != nil {
            CertificateStack(certificates: certificates.certificates, activeID: certificates.activeID, peek: 66, limit: typeSize.isAccessibilitySize ? 1 : Self.stackLimit,
                             open: stage.openness(reduceMotion: reduceMotion), isHeld: stage.shown != nil, isLive: path.isEmpty) { certificate in
                // Signs the next apps. What is being signed, or was, keeps the certificate it was given.
                if certificates.activateFromUI(certificate.id) { Haptics.selection() }
            } onOpen: {
                stage.open($0.id, reduceMotion: reduceMotion)
            } actions: {
                menu(for: $0)
            }
            .transition(.opacity)
        } else {
            Button {
                importer.showCertificateImport = true
            } label: {
                CertificateSlot(title: "Your certificate goes here", systemImage: "plus")
            }
            .buttonStyle(PressableButtonStyle(scale: 0.985))
            .accessibilityLabel("Add your certificate")
            .transition(.opacity)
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
        if certificate.id != certificates.activeID {
            Button {
                if certificates.activateFromUI(certificate.id) { Haptics.selection() }
            } label: {
                Label("Sign with This One", systemImage: "checkmark.seal")
            }
        }
        Button { path.append(.certificates) } label: { Label("All Certificates", systemImage: "rectangle.stack") }
    }

    @ViewBuilder
    private var actions: some View {
        Button {
            path.append(.certificates)
        } label: {
            Image(systemName: "person.text.rectangle")
        }
        .accessibilityLabel("Certificates")
        Menu {
            Button {
                pick(quickSign: false)
            } label: {
                Label("Import from Files", systemImage: "square.and.arrow.down")
            }
            Button {
                askingURL = true
            } label: {
                Label("Import from a URL", systemImage: "link")
            }
            Button {
                importer.showCertificateImport = true
            } label: {
                Label("Add a Certificate", systemImage: "key")
            }
        } label: {
            Image(systemName: "plus")
        }
        .accessibilityLabel("Add")
    }

    // MARK: Keys

    @ViewBuilder
    private var keys: some View {
        if active == nil {
            KeyPair {
                Button {
                    importer.showCertificateImport = true
                } label: {
                    Label("Choose Files", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.app(.primary))
            } other: {
                quickSignKey
            }
        } else if paused {
            KeyPair {
                Button {
                    importer.showCertificateImport = true
                } label: {
                    Label(certificates.certificates.count > 1 ? "New Certificate" : "Import a New Certificate", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.app(.primary))
            } other: {
                if certificates.certificates.count > 1 {
                    Button("Switch") { showCertificatePicker = true }
                        .buttonStyle(.app(.secondary))
                }
            }
        } else {
            KeyPair {
                Button {
                    pick(quickSign: false)
                } label: {
                    Label("Import IPA", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.app(.primary))
                .accessibilityHint("Opens Files. You can also drop an IPA here.")
            } other: {
                quickSignKey
            }
        }
    }

    private var quickSignKey: some View {
        Button {
            guard active != nil else {
                toasts.show("Quick Sign needs a certificate. Add yours first.", kind: .warning)
                importer.showCertificateImport = true
                return
            }
            pick(quickSign: true)
        } label: {
            Label("Quick Sign", systemImage: "checkmark.seal")
        }
        .buttonStyle(.app(.secondary))
        .accessibilityHint(active == nil ? "Asks for your certificate first" : "Pick an IPA and sign it right away with your defaults")
    }

    private func pick(quickSign: Bool) {
        quickSignPick = quickSign
        showPicker = true
    }

    private func importing(_ transfer: TransferState) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(transfer.title)
                .prismText(.row)
                .foregroundStyle(Prism.ink)
                .lineLimit(2)
            if let progress = transfer.progress { ProgressBar(progress: progress) } else { PrismWaitingBar() }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: What it means

    @ViewBuilder
    private var explanation: some View {
        if active == nil {
            VStack(alignment: .leading, spacing: 0) {
                Text("It takes two files and one password.").prismText(.say).foregroundStyle(Prism.ink)
                fileLine("The .p12 file", "Your certificate and its private key. The key stays in this iPhone\u{2019}s Keychain.").padding(.top, Space.x4)
                fileLine("The .mobileprovision file", "The profile that came with it. It lists the devices and apps it covers.").padding(.top, 18)
            }
            .padding(.top, Space.x8)
        } else if paused, let active {
            PrismStatement("This certificate expired on \(active.expirationDate?.formatted(.dateTime.month(.wide).day()) ?? "an unknown day").",
                           message: "Installed apps keep opening until their own date.")
                .padding(.top, Space.x7)
        }
    }

    private func fileLine(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: Space.hair) {
            Text(title).prismText(.row).foregroundStyle(Prism.ink)
            Text(text).prismText(.detail).foregroundStyle(Prism.ink2)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    // MARK: Attention

    /// Apps that stop opening soon or did. One that is being signed again has its own row above.
    private var needsAttention: [SignedApp] {
        let inHand = Set(queue.tasks.compactMap(\.replacingSignedID))
        return signedApps.apps.filter { $0.needsAttention() && !inHand.contains($0.id) }
    }

    /// The app that stops opening first.
    private var attentionApp: SignedApp? {
        needsAttention.min { ($0.expiresAt ?? .distantFuture) < ($1.expiresAt ?? .distantFuture) }
    }

    @ViewBuilder
    private var attention: some View {
        if let app = attentionApp {
            HStack(spacing: 14) {
                Button {
                    openAttention()
                } label: {
                    HStack(spacing: 14) {
                        AppIconView(image: signedApps.icons[app.id], name: app.name, size: 52)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(app.name)
                                .prismText(.heading)
                                .foregroundStyle(Prism.ink)
                                .lineLimit(2)
                                .minimumScaleFactor(0.9)
                            stops(app).prismText(.detail).foregroundStyle(Prism.ink2)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(RowPressStyle())
                .accessibilityHint("Opens Library showing what needs attention")
                Button("Re-sign") { resign(app) }
                    .buttonStyle(.app(.secondary, size: .compact))
                    .disabled(paused)
            }
            .padding(.top, Space.x7)
            .transition(.opacity)
            let more = needsAttention.count - 1
            if more > 0 {
                Button {
                    openAttention()
                } label: {
                    PrismMoreLabel(title: "\(more) more \(more == 1 ? "needs" : "need") attention")
                }
                .buttonStyle(.plain)
                .padding(.leading, 66)
            }
        } else if let active, !paused, active.needsAttention {
            PrismStatement("This certificate expires \(active.daysLeft == 0 ? "today" : (active.daysLeft == 1 ? "tomorrow" : "in \(active.daysLeft ?? 0) days")).",
                           message: "Apps signed with it stop opening on their own date. Import its replacement before then.")
                .padding(.top, Space.x7)
        }
    }

    private func stops(_ app: SignedApp) -> Text {
        let expired = app.isExpired()
        let day = Text(app.stopDay()).foregroundStyle(expired ? Prism.bad : Prism.warn).fontWeight(.semibold)
        return expired ? Text("Stopped opening \(day)") : Text("Stops opening \(day)")
    }

    private func openAttention() {
        router.attentionOnly = true
        Haptics.impact(.light)
        router.tab = .library
    }

    private func resign(_ app: SignedApp) {
        guard let active, active.status() != .expired else {
            toasts.show("Add a valid certificate first.", kind: .warning)
            importer.showCertificateImport = true
            return
        }
        router.follow(queue.enqueueResign(app, certificateID: active.id), in: queue)
    }

    // MARK: Being signed

    /// What was started and hidden again. A tap shows it.
    @ViewBuilder
    private var signing: some View {
        if !queue.tasks.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                PrismSectionHeader(queue.tasks.contains { $0.status != .failed } ? "Signing now" : "Not signed")
                ForEach(queue.tasks.prefix(3)) { SigningTaskButton(task: $0) }
            }
            .padding(.top, Space.x6)
            .transition(.opacity)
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
                ForEach(recentApps) { app in
                    NavigationLink(value: HomeRoute.signedApp(app.id)) {
                        AppRow(app.name, detail: Text(app.version)) { _ in
                            AppIconView(image: signedApps.icons[app.id], name: app.name, size: 40)
                                .prismZoomSource(.appIcon(app.id), side: 40, namespace: zoom, enabled: !reduceMotion)
                        } trailing: {
                            Text(app.signedAt.recentText())
                                .prismText(.detail)
                                .monospacedDigit()
                                .foregroundStyle(Prism.ink2)
                        }
                    }
                    .buttonStyle(RowPressStyle())
                }
            }
            .padding(.top, Space.x6)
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

    private func importPicked(_ url: URL) {
        let quick = quickSignPick
        Task {
            await importer.importIPA(from: url, name: url.lastPathComponent, moveSource: true, quickSign: quick,
                                     library: library, toasts: toasts)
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
