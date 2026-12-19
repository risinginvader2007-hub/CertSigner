import SwiftUI

@main
struct CertSignerApp: App {
    @StateObject private var certificates: CertificateStore
    @StateObject private var library: LibraryStore
    @StateObject private var signedApps: SignedAppsStore
    @StateObject private var signingQueue: SigningQueue
    @StateObject private var serverCertificates = ServerCertificateStore()
    @StateObject private var toasts: ToastCenter
    @StateObject private var router = TabRouter()
    @StateObject private var importer = ImportCoordinator()
    @StateObject private var repositories: RepositoryStore

    init() {
        #if DEBUG
        if let demo = DemoWorld.current {
            self.init(certificates: CertificateStore(documents: demo.documents, defaults: demo.defaults), library: LibraryStore(documents: demo.documents),
                      signedApps: SignedAppsStore(documents: demo.documents, defaults: demo.defaults),
                      repositories: RepositoryStore(documents: demo.documents, refreshesOnLaunch: false, fetcher: SourceFetcher(configuration: DemoServer.configuration)), documents: demo.documents, worker: demo.worker)
            return
        }
        #endif
        self.init(certificates: CertificateStore(), library: LibraryStore(), signedApps: SignedAppsStore(), repositories: RepositoryStore())
    }

    private init(certificates: CertificateStore, library: LibraryStore, signedApps: SignedAppsStore, repositories: RepositoryStore, documents: URL? = nil,
                 worker: @escaping SigningWorkerRun = { try SigningWorker.run($0, emit: $1) }) {
        let toasts = ToastCenter()
        _certificates = StateObject(wrappedValue: certificates)
        _library = StateObject(wrappedValue: library)
        _signedApps = StateObject(wrappedValue: signedApps)
        _toasts = StateObject(wrappedValue: toasts)
        _repositories = StateObject(wrappedValue: repositories)
        _signingQueue = StateObject(wrappedValue: SigningQueue(
            certificates: certificates, library: library, signedApps: signedApps, toasts: toasts, documents: documents, runWorker: worker
        ))
        AppLog.info("CertSigner launched")
        IconChangeDiagnostics.reportPreviousRun()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(certificates)
                .environmentObject(library)
                .environmentObject(signedApps)
                .environmentObject(signingQueue)
                .environmentObject(serverCertificates)
                .environmentObject(toasts)
                .environmentObject(router)
                .environmentObject(importer)
                .environmentObject(repositories)
        }
    }
}
