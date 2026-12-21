import SwiftUI

@MainActor
final class TabRouter: ObservableObject {
    @Published var tab: AppTab = .home
    /// Library shows only signed apps that are expiring or expired.
    @Published var attentionOnly = false
    /// The signing run on screen, whichever screen started it. Runs started from "Review and sign"
    /// show in that same sheet instead.
    @Published var signing: SigningRun?

    /// Shows a run from its first moment. Watched at once: a small app can be signed before the sheet is up.
    func follow(_ task: SigningTask, in queue: SigningQueue) {
        queue.watch(task.id)
        signing = SigningRun(id: task.id)
    }
}

struct SigningRun: Identifiable, Equatable { let id: UUID }

struct RootView: View {
    @EnvironmentObject private var router: TabRouter
    @EnvironmentObject private var toasts: ToastCenter
    @EnvironmentObject private var importer: ImportCoordinator
    @EnvironmentObject private var certificateStore: CertificateStore
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var queue: SigningQueue
    @EnvironmentObject private var signedApps: SignedAppsStore
    @AppStorage(SettingsKeys.appearance) private var appearance: AppearanceOption = .system
    /// The selected accent's id. Ids from before 2.0 still resolve.
    @AppStorage(SettingsKeys.accent) private var accent = Accent.defaultID
    @StateObject private var theme = ThemeStore(accent: Accent.resolve(id: UserDefaults.standard.string(forKey: SettingsKeys.accent)))
    @Environment(\.scenePhase) private var scenePhase
    /// The intro plays once, on first launch.
    @AppStorage("ui.introSeen") private var introSeen = false
    @ObservedObject private var updates = UpdateService.shared
    /// The signed app being offered for installing.
    @State private var installing: SignedApp?

    private struct InstallTurn: Equatable { let next, showing: UUID? }

    var body: some View {
        TabShell()
            // Left alone, iOS fades changed words over the old ones whenever something near them moves.
            .contentTransition(.identity)
            .relit()
            .overlay {
                if !introSeen {
                    IntroOverlay {
                        withAnimation(PrismMotion.animation(.appearance)) { introSeen = true }
                    }
                    .transition(.opacity)
                    .zIndex(10)
                }
            }
            .tint(theme.accent.text)
            .toggleStyle(PrismToggleStyle())
            .environment(\.prismAccent, theme.accent)
            .environmentObject(theme)
            .background(AppearanceAnchor(option: appearance))
            .onChange(of: accent) { _, newValue in theme.apply(Accent.resolve(id: newValue)) }
            .onChange(of: appearance) { _, option in AppearanceSwitch.apply(option) }
            .onChange(of: scenePhase) { _, phase in
                // Back in the foreground: quiet update check (throttled to once a minute).
                if phase == .active { Task { await updates.checkIfDue() } }
            }
            .modifier(ToastHost(center: toasts))
            .sheet(isPresented: $importer.showCertificateImport, onDismiss: carryOn) {
                ImportCertificateView()
                    .sheetChrome()
            }
            .sheet(item: $importer.choice, onDismiss: carryOn) { choice in
                CertificatePickerSheet(reason: choice.reason, selectedID: nil, onAdd: { importer.importInstead() }) { importer.chose($0) }
                    .sheetChrome()
            }
            .sheet(item: $importer.picking) { pick in
                DocumentPicker(
                    contentTypes: [.item],
                    onPick: { url in
                        importer.picking = nil
                        Task {
                            await importer.importIPA(from: url, name: url.lastPathComponent, moveSource: true, quickSign: pick.quickSign,
                                                     certificateID: pick.certificateID, library: library, toasts: toasts)
                        }
                    },
                    onCancel: { importer.picking = nil }
                )
                .ignoresSafeArea()
            }
            .sheet(item: $importer.review, onDismiss: { for app in importer.takeUnsigned() { library.delete(app) } }) { request in
                SignAppSheet(app: request.app, autoStart: request.quickSign, installWhenDone: request.installWhenDone, preferredCertificateID: request.certificateID) {
                    importer.started(request.app)
                }
                    .sheetChrome()
            }
            .sheet(item: $router.signing) { run in
                SigningLogSheet(taskID: run.id)
                    .sheetChrome()
            }
            .sheet(item: $installing) { app in
                InstallSheet(app: app)
                    .sheetChrome()
            }
            .sheet(isPresented: $updates.sheetShown) {
                UpdateSheet()
                    .sheetChrome()
            }
            .task(id: InstallTurn(next: queue.installOffers.first?.id, showing: installing?.id)) { await offerNextInstall() }
            .onOpenURL { url in handleIncoming(url) }
            .onReceive(StorageReports.shared.$messages) { _ in
                Task {
                    let messages = StorageReports.shared.take()
                    if !messages.isEmpty { toasts.show(messages.joined(separator: "\n"), kind: .warning, duration: 7) }
                }
            }
            .task { await PrismOptics.prewarm() }
            .task {
                try? await Task.sleep(nanoseconds: 900_000_000)
                // "Updated to build N" after an in-app update, then the check for a newer one (when due).
                let updated = updates.launch(toasts: toasts)
                // Once per signature: which certificate this copy was signed with (e.g. after the web installer).
                guard let message = LaunchSignature.confirmationIfNew(LaunchSignature.current()) else { return }
                if updated { try? await Task.sleep(nanoseconds: 3_000_000_000) }
                toasts.show(message, kind: .success)
                AppLog.info("launch: \(message)")
            }
    }

    /// Shows the next signed app to install as soon as nothing else is open, whatever opened it: an offer
    /// made under another sheet would never appear.
    private func offerNextInstall() async {
        guard installing == nil, !queue.installOffers.isEmpty else { return }
        while PresentedSheet.isOpen {
            do { try await Task.sleep(nanoseconds: 300_000_000) } catch { return }
        }
        installing = queue.takeInstallOffer()
    }

    /// There is a certificate now for what was about to be signed. Every check runs as if it had been there
    /// from the start.
    private func carryOn() {
        guard let (intent, certificateID) = importer.carryOn() else { return }
        switch intent {
        case .quickSign: importer.picking = IPAPick(quickSign: true, certificateID: certificateID)
        case .resign(let id):
            guard let app = signedApps.apps.first(where: { $0.id == id }) else { return }
            router.follow(queue.enqueueResign(app, certificateID: certificateID), in: queue)
        case .retry(let id):
            if let first = queue.retry(id, with: certificateID).first { toasts.show(first.message, kind: .error) }
            else if let task = queue.tasks.first(where: { $0.id == id }) { router.follow(task, in: queue) }
        }
    }

    /// Certificate hand-off from the Get CertSigner page (certsigner://import#…).
    private func importFromWeb(_ url: URL) async {
        do {
            let payload = try WebImport.parse(url)
            if let existing = certificateStore.existing(p12Data: payload.p12, profileData: payload.profile) {
                let isDefault = certificateStore.setActive(existing.id)
                toasts.show("\(existing.displayName) is already in CertSigner", kind: .success)
                AppLog.info("web import: already present\(isDefault ? ", made the default" : "")")
                return
            }
            let result = try await certificateStore.importCertificate(nickname: payload.name, p12Data: payload.p12,
                                                                      profileData: payload.profile, password: payload.password)
            let ready = certificateStore.setActive(result.certificate.id)
            let name = result.certificate.displayName
            toasts.show(result.warning ?? (ready ? "Imported \(name). Ready to sign." : "Imported \(name), but it can't sign apps."),
                        kind: ready && result.warning == nil ? .success : .warning)
            AppLog.info("web import: imported \(result.certificate.displayName)")
        } catch {
            toasts.show("Couldn't import the certificate. \(error.localizedDescription)", kind: .error)
            AppLog.error("web import: \(error.localizedDescription)")
        }
    }

    /// "Open in" / Share → CertSigner.
    private func handleIncoming(_ url: URL) {
        if WebImport.isImportLink(url) {
            Task { await importFromWeb(url) }
            return
        }
        guard url.isFileURL else { return }
        switch importer.handleIncoming(url) {
        case .certificateFile:
            break // the certificate import sheet opens and shows its own toast
        case .ipa(let tempURL, let name):
            Task {
                await importer.importIPA(from: tempURL, name: name, moveSource: true, quickSign: false,
                                         library: library, toasts: toasts)
            }
        case .unsupported(let name):
            toasts.show("CertSigner can't open \(name).", kind: .error)
        case .unreadable(let name, let reason):
            toasts.show("Couldn't read \(name): \(reason)", kind: .error)
        }
    }
}

/// Whether any sheet or alert is on screen, from whichever view it came.
@MainActor
enum PresentedSheet {
    static var isOpen: Bool {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }
            .contains { $0.presentedViewController != nil }
    }
}

@MainActor @ViewBuilder
private func tabScreen(_ tab: AppTab) -> some View {
    switch tab {
    case .home: HomeView()
    case .library: LibraryView()
    case .sources: SourcesView()
    case .settings: SettingsView()
    case .search: SearchView()
    }
}

private struct TabVisibleKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// False on the tabs that are kept alive behind the current one.
    var tabVisible: Bool {
        get { self[TabVisibleKey.self] }
        set { self[TabVisibleKey.self] = newValue }
    }
}

/// The bar would fill the symbols in; these are drawn in lines, like everything else.
private struct TabLabel: View {
    let tab: AppTab

    var body: some View {
        Label { Text(tab.title) } icon: { Image(systemName: tab.systemImage).environment(\.symbolVariants, .none) }
    }
}

/// Native TabView: the system Liquid Glass bar, correct safe areas and keyboard handling,
/// and the Search tab rendered as its own glass button.
private struct TabShell: View {
    @EnvironmentObject private var router: TabRouter
    @EnvironmentObject private var signedApps: SignedAppsStore
    @ObservedObject private var updates = UpdateService.shared

    var body: some View {
        TabView(selection: $router.tab) {
            Tab(value: AppTab.home) {
                tabScreen(.home).environment(\.tabVisible, router.tab == .home)
            } label: {
                TabLabel(tab: .home)
            }
            Tab(value: AppTab.library) {
                tabScreen(.library).environment(\.tabVisible, router.tab == .library)
            } label: {
                TabLabel(tab: .library)
            }
            .badge(signedApps.attentionCount)
            Tab(value: AppTab.sources) {
                tabScreen(.sources).environment(\.tabVisible, router.tab == .sources)
            } label: {
                TabLabel(tab: .sources)
            }
            Tab(value: AppTab.settings) {
                tabScreen(.settings).environment(\.tabVisible, router.tab == .settings)
            } label: {
                TabLabel(tab: .settings)
            }
            // The system tab bar (iOS 26+) can't take a custom view, and an empty badge isn't
            // guaranteed to be drawn (build 102: no dot seen). A count badge is the one form every
            // iOS version draws — the same API as the Library tab's count.
            .badge(updates.showsDot ? 1 : 0)
            Tab(value: AppTab.search, role: .search) {
                tabScreen(.search).environment(\.tabVisible, router.tab == .search)
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
    }
}
