import SwiftUI
import UniformTypeIdentifiers

struct HomeView: View {
    @EnvironmentObject private var certificates: CertificateStore
    @EnvironmentObject private var signedApps: SignedAppsStore
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var importer: ImportCoordinator
    @EnvironmentObject private var router: TabRouter
    @EnvironmentObject private var toasts: ToastCenter
    @Environment(\.themeAccent) private var accent

    @State private var showPicker = false
    @State private var showCertificatePicker = false
    @State private var quickSignPick = false
    @State private var dropTargeted = false
    @State private var appeared = false
    @State private var path: [HomeRoute] = []
    /// Stable source IDs for the certificate and app-icon zoom transitions (iOS 18+).
    @Namespace private var zoom
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.themeGradient) private var gradient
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
                    actionGroup
                        .staggeredEntrance(1, active: appeared)
                    if attentionApps > 0 || certificateNeedsAttention {
                        attentionBanner
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                    // Same condition as the red dot, so it shows from the saved check at launch too
                    // (the notes line fills in once the release details are loaded).
                    if let build = updates.dotBuild {
                        updateCard(build: build, note: updates.highlighted?.manifest.notes.first)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                    stats
                        .staggeredEntrance(2, active: appeared)
                    if !recentApps.isEmpty {
                        recentlySigned
                            .staggeredEntrance(3, active: appeared)
                    }
                }
                .padding(.horizontal, Prism.Metrics.margin)
                .padding(.vertical, Space.x2)
                .animation(PrismMotion.animation(.listEdit, reduceMotion: reduceMotion), value: library.transfer)
                .animation(PrismMotion.animation(.listEdit, reduceMotion: reduceMotion), value: attentionApps)
                .animation(PrismMotion.animation(.listEdit, reduceMotion: reduceMotion), value: updates.dotBuild)
            }
            .background(PrismGround())
            .refreshable { await refreshHome() }
            .navigationTitle("Home")
            .toolbar {
                // Switch and Manage live in the toolbar (system glass on iOS 26), so the slab stays
                // one link and every action is its own VoiceOver element.
                ToolbarItemGroup(placement: .primaryAction) { certificateActions }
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

    // MARK: Stats

    /// Certificates, signed apps and days left, as one quiet content strip.
    private var stats: some View {
        HStack(spacing: 0) {
            statColumn(value: "\(certificates.certificates.count)", label: "Certificates", tone: .neutral)
            Rectangle().fill(Prism.line).frame(width: 1, height: 32)
            statColumn(value: "\(signedApps.apps.count)", label: "Signed apps", tone: .neutral)
            Rectangle().fill(Prism.line).frame(width: 1, height: 32)
            statColumn(value: certificates.active?.daysLeft.map { "\($0)" } ?? "–", label: "Days left",
                       tone: certificateNeedsAttention ? .warn : .neutral)
        }
        .padding(.vertical, Space.x3)
        .prismContent(cornerRadius: Prism.Radius.row)
    }

    private func statColumn(value: String, label: String, tone: PrismTone) -> some View {
        VStack(spacing: Space.hair) {
            Text(value)
                .font(Prism.Typeface.title3)
                .monospacedDigit()
                .foregroundStyle(tone == .neutral ? Prism.ink : tone.color)
                .numericTransition()
            Text(label)
                .font(Prism.Typeface.caption)
                .foregroundStyle(Prism.ink3)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    // MARK: Update

    private func updateCard(build: Int, note: String?) -> some View {
        Button {
            Haptics.impact(.light)
            updates.sheetShown = true
        } label: {
            HStack(spacing: Space.x4) {
                Image(systemName: "arrow.down.circle")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Prism.ink)
                    .frame(width: 44, height: 44)
                    .prismContent(cornerRadius: 14, shadowed: false)
                VStack(alignment: .leading, spacing: Space.hair) {
                    Text("CertSigner build \(build) is available")
                        .font(Prism.Typeface.headline)
                        .foregroundStyle(Prism.ink)
                    Text(note ?? "Update from here with your own certificate.")
                        .font(Prism.Typeface.footnote)
                        .foregroundStyle(Prism.ink2)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: Space.x2)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(Prism.ink4)
            }
            .padding(Space.x4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .prismContent(cornerRadius: Prism.Radius.row)
            .contentShape(RoundedRectangle(cornerRadius: Prism.Radius.row, style: .continuous))
        }
        .buttonStyle(PressableButtonStyle(scale: 0.98))
        .accessibilityHint("Shows what's new and updates CertSigner")
    }

    // MARK: Attention

    /// The app (or certificate) that needs attention, with glyph + word, never colour alone.
    private var attentionBanner: some View {
        Button {
            router.attentionOnly = attentionApps > 0
            Haptics.impact(.medium)
            withAnimation(PrismMotion.animation(.navigation, reduceMotion: reduceMotion)) { router.tab = .library }
        } label: {
            HStack(spacing: Space.x4) {
                Image(systemName: "clock.badge.exclamationmark")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Prism.warn)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(Prism.warn.opacity(0.12)))
                VStack(alignment: .leading, spacing: Space.hair) {
                    Text("Needs attention")
                        .font(Prism.Typeface.headline)
                        .foregroundStyle(Prism.ink)
                    Text(attentionText)
                        .font(Prism.Typeface.footnote.weight(.medium))
                        .foregroundStyle(Prism.warn)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: Space.x2)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(Prism.ink4)
            }
            .padding(Space.x4)
            .prismContent(cornerRadius: Prism.Radius.row)
            .contentShape(RoundedRectangle(cornerRadius: Prism.Radius.row, style: .continuous))
        }
        .buttonStyle(PressableButtonStyle(scale: 0.98))
        .accessibilityHint("Opens Library showing these items")
    }

    private var attentionText: String {
        var parts: [String] = []
        if attentionApps > 0 {
            parts.append("\(attentionApps) signed app\(attentionApps == 1 ? "" : "s") expiring or expired")
        }
        if certificateNeedsAttention, let active = certificates.active {
            parts.append("\(active.nickname) is \(active.status().title.lowercased())")
        }
        return parts.joined(separator: " · ")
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

    /// Import and Quick Sign as one glass control. Dropping an .ipa anywhere on it imports it; while
    /// a file hovers, the Import half lifts into the Prism lens.
    private var actionGroup: some View {
        HStack(spacing: 0) {
            Button {
                quickSignPick = false
                showPicker = true
            } label: {
                Label("Import", systemImage: "square.and.arrow.down")
                    .frame(maxWidth: .infinity, minHeight: Prism.ButtonHeight.large)
                    .background { PrismLens(lifted: true).padding(4).opacity(dropTargeted ? 1 : 0) }
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Import IPA")
            .accessibilityHint("Opens the Files picker. You can also drop an .ipa here.")
            Rectangle().fill(Prism.line2).frame(width: 1, height: 26)
            Button {
                guard !certificates.certificates.isEmpty else {
                    toasts.show("Add a certificate first.", kind: .warning)
                    importer.showCertificateImport = true
                    return
                }
                quickSignPick = true
                showPicker = true
            } label: {
                Label("Quick Sign", systemImage: "checkmark.seal")
                    .frame(maxWidth: .infinity, minHeight: Prism.ButtonHeight.large)
                    .contentShape(Rectangle())
            }
            .accessibilityHint("Pick an IPA and sign it right away with your defaults")
        }
        .font(Prism.Typeface.headline)
        .foregroundStyle(Prism.ink)
        .labelStyle(.titleAndIcon)
        .buttonStyle(PressableButtonStyle(scale: 0.97))
        .prismGlass(in: Capsule())
        .animation(PrismMotion.animation(.selection, reduceMotion: reduceMotion), value: dropTargeted)
        .onDrop(of: [UTType.item], isTargeted: $dropTargeted, perform: handleDrop)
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
                Spacer()
                Button("See all \(signedApps.apps.count)") {
                    router.attentionOnly = false
                    withAnimation(PrismMotion.animation(.navigation, reduceMotion: reduceMotion)) { router.tab = .library }
                }
                .font(Prism.Typeface.footnote.weight(.semibold))
                .foregroundStyle(Prism.ink)
                .frame(minHeight: Prism.Metrics.minTarget)
            }
            .padding(.horizontal, Space.x1)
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
            VStack(alignment: .leading, spacing: Space.x4) {
                HStack(spacing: Space.x3) {
                    Image(systemName: "checkmark.seal")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Prism.ink)
                        .frame(width: 44, height: 44)
                        .prismContent(cornerRadius: 14, shadowed: false)
                    VStack(alignment: .leading, spacing: Space.hair) {
                        Text("No certificate yet").font(Prism.Typeface.headline).foregroundStyle(Prism.ink)
                        Text("Import your .p12 and profile to start signing.")
                            .font(Prism.Typeface.footnote)
                            .foregroundStyle(Prism.ink2)
                    }
                }
                Button {
                    importer.showCertificateImport = true
                } label: {
                    Label("Add Certificate", systemImage: "plus")
                }
                .buttonStyle(.app(.primary))
            }
            .padding(Space.x5)
            .prismContent(cornerRadius: Prism.Radius.slab)
        }
    }

    /// Switch (when there is more than one certificate) and Manage certificates.
    @ViewBuilder
    private var certificateActions: some View {
        if certificates.certificates.count > 1 {
            // A plain button + bottom sheet (a system Menu blurred the pill and left a square
            // snapshot behind when it closed).
            Button {
                showCertificatePicker = true
            } label: {
                Image(systemName: "arrow.left.arrow.right")
                    .glassIconButton()
            }
            .accessibilityLabel("Switch certificate")
        }
        Button {
            path.append(.certificates)
        } label: {
            Image(systemName: "slider.horizontal.3")
                .glassIconButton()
        }
        .accessibilityLabel("Manage certificates")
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
                .font(Prism.Typeface.headline)
                .foregroundStyle(Prism.ink)
                .lineLimit(1)
            Text(app.version)
                .font(Prism.Typeface.footnote)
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
        .padding(Space.x4)
        .frame(width: 128, height: 168, alignment: .topLeading)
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
