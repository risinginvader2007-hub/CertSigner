import Foundation

/// A file the user picked or shared into the app, already read into memory.
struct PickedFile: Equatable {
    let name: String
    let data: Data

    var pathExtension: String { (name as NSString).pathExtension.lowercased() }
}

/// An imported IPA waiting in the review / sign sheet.
struct ReviewRequest: Identifiable {
    let id = UUID()
    let app: LibraryApp
    /// Quick Sign: start signing with defaults as soon as the sheet opens.
    let quickSign: Bool
    /// Show the install prompt after signing even if "Install when done" is off (Sources → Sign & Install).
    var installWhenDone: Bool = false
    /// Sign with this one instead of the active certificate.
    var certificateID: UUID? = nil
}

/// What someone was about to sign when no certificate could do it. It is kept while one is chosen or
/// imported, and carried on with afterwards.
enum SigningIntent: Equatable {
    /// Quick Sign: the IPA is chosen next.
    case quickSign
    case resign(UUID)
    /// A stopped run.
    case retry(UUID)
}

/// Choosing a certificate for one app. The default stays what it is.
struct CertificateChoice: Identifiable {
    let id = UUID()
    let intent: SigningIntent
    let reason: String
}

/// Choosing an IPA in Files.
struct IPAPick: Identifiable {
    let id = UUID()
    let quickSign: Bool
    /// Sign with this one instead of the default.
    var certificateID: UUID?
}

/// Routes files arriving via "Open in" / Share → CertSigner to the right screen, and what was started
/// without a usable certificate through getting one.
@MainActor
final class ImportCoordinator: ObservableObject {
    @Published var showCertificateImport = false
    @Published var review: ReviewRequest? {
        didSet { if let old = oldValue, old.id != review?.id, old.app.id != signing { unsigned.append(old.app) } }
    }
    @Published var choice: CertificateChoice?
    @Published var picking: IPAPick?

    /// Whether something still covers the app. A test answers for itself.
    var isCovered: @MainActor () -> Bool = { PresentedSheet.isOpen }

    // MARK: What was reviewed

    private var signing: UUID?
    private var unsigned: [LibraryApp] = []

    /// The app under review is being signed: its IPA stays.
    func started(_ app: LibraryApp) { signing = app.id }

    /// IPAs whose review was closed without signing them, once. They are asked for when the sheet has
    /// closed. The sheet's own content can't say it: it also goes away when iOS swaps sheets, and
    /// deleting the IPA then left a review that could only fail.
    func takeUnsigned() -> [LibraryApp] {
        defer { unsigned = [] }
        return unsigned
    }

    // MARK: Signing without a usable certificate

    /// What is carried on with after the import that is open.
    private(set) var waiting: SigningIntent?
    private var ready: (intent: SigningIntent, certificateID: UUID)?
    private var importsNext = false

    /// Something is to be signed and the default can't do it (`reason`): another one that can is chosen,
    /// or, when there is none, one is imported.
    func needCertificate(for intent: SigningIntent, reason: String?, hasAnother: Bool) {
        ready = nil
        if hasAnother {
            choice = CertificateChoice(intent: intent, reason: [reason.map { $0 + "." }, "Choose one for this app. The default doesn\u{2019}t change."].compactMap { $0 }.joined(separator: " "))
        } else {
            waiting = intent
            showCertificateImport = true
        }
    }

    /// A certificate was chosen for what is waiting.
    func chose(_ certificateID: UUID) {
        guard let intent = choice?.intent else { return }
        ready = (intent, certificateID)
        choice = nil
    }

    /// None of them will do: import another one for it.
    func importInstead() {
        waiting = choice?.intent
        importsNext = waiting != nil
        choice = nil
    }

    /// A certificate was imported. One that can't sign carries nothing on.
    func imported(_ certificate: Certificate) {
        if let waiting, certificate.canSign() { ready = (waiting, certificate.id) }
        waiting = nil
    }

    /// The sheet a certificate was chosen or imported in has closed: what to carry on with, once. Closing
    /// it without a certificate forgets it.
    func carryOn() -> (intent: SigningIntent, certificateID: UUID)? {
        if importsNext {
            importsNext = false
            showCertificateImport = true
            return nil
        }
        defer {
            ready = nil
            waiting = nil
        }
        return ready
    }

    // MARK: Files

    /// Reads an IPA into the staging library, then opens the review sheet.
    func importIPA(from url: URL, name: String, moveSource: Bool, quickSign: Bool, installWhenDone: Bool = false,
                   certificateID: UUID? = nil, library: LibraryStore, toasts: ToastCenter) async {
        guard url.pathExtension.lowercased() == "ipa" else {
            if moveSource { try? FileManager.default.removeItem(at: url) }
            toasts.show("\(name) isn't an .ipa file.", kind: .error)
            return
        }
        do {
            let app = try await library.importIPA(from: url, originalName: name, moveSource: moveSource)
            Haptics.success()
            // A small IPA is read before Files has closed, and iOS drops a sheet asked for in the middle of that.
            while isCovered(), (try? await Task.sleep(nanoseconds: 50_000_000)) != nil { }
            review = ReviewRequest(app: app, quickSign: quickSign, installWhenDone: installWhenDone, certificateID: certificateID)
        } catch {
            if moveSource { try? FileManager.default.removeItem(at: url) }
            toasts.show("Couldn't import \(name): \(error.localizedDescription)", kind: .error)
        }
    }

    @Published private(set) var pendingCertificateFiles: [PickedFile] = []

    nonisolated static let certificateExtensions: Set<String> = ["p12", "pfx", "mobileprovision"]

    enum IncomingResult {
        case certificateFile(String)
        /// A temp copy of the IPA, ready to be moved into the library.
        case ipa(URL, String)
        case unsupported(String)
        case unreadable(String, String)
    }

    func handleIncoming(_ url: URL) -> IncomingResult {
        let name = url.lastPathComponent
        let ext = url.pathExtension.lowercased()
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
            // With LSSupportsOpeningDocumentsInPlace = NO, iOS copies into Documents/Inbox.
            if url.path.contains("/Inbox/") { try? FileManager.default.removeItem(at: url) }
        }

        if ext == "ipa" {
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent("incoming-\(UUID().uuidString).ipa")
            do {
                try FileManager.default.copyItem(at: url, to: temp)
                return .ipa(temp, name)
            } catch {
                return .unreadable(name, error.localizedDescription)
            }
        }
        guard ImportCoordinator.certificateExtensions.contains(ext) else { return .unsupported(name) }

        do {
            let data = try Data(contentsOf: url)
            pendingCertificateFiles.append(PickedFile(name: name, data: data))
            showCertificateImport = true
            return .certificateFile(name)
        } catch {
            return .unreadable(name, error.localizedDescription)
        }
    }

    func takePendingCertificateFiles() -> [PickedFile] {
        let files = pendingCertificateFiles
        pendingCertificateFiles = []
        return files
    }
}
