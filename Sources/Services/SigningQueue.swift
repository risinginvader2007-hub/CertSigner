import Foundation
import SwiftUI

/// A queued / running / failed sign job, persisted to Documents/Signing/queue.json.
struct SigningTask: Identifiable, Codable, Equatable {
    enum Source: Codable, Equatable {
        /// A staged IPA imported from Files.
        case library(UUID)
        /// Re-sign an existing signed IPA.
        case signed(UUID)
    }

    enum Status: String, Codable {
        case queued, running, failed
    }

    var id: UUID
    var name: String
    var bundleID: String
    var version: String
    var source: Source
    var certificateID: UUID
    var options: SigningOptions
    var replacingSignedID: UUID?
    var status: Status
    var errorMessage: String?
    var createdAt: Date
    /// nil = follow the "Install when done" setting.
    var installWhenDone: Bool? = nil
}

/// The committed outcome of one signing attempt. It outlives the queue entry and the live job,
/// so a signing screen that is reopened (or was closed) still presents Install / Share actions.
/// Contains no credential material.
struct SigningAttemptResult: Equatable {
    enum Outcome: Equatable {
        /// The signed IPA is committed to `SignedAppsStore` under this ID.
        case succeeded(signedAppID: UUID)
        case failed(message: String)
    }

    let taskID: UUID
    let attemptID: UUID
    let appName: String
    let outcome: Outcome
    let logURL: URL?
    let finishedAt: Date
    /// Where a failed attempt stopped, and how far into that step.
    var stoppedAt: SigningStep? = nil
    var stoppedShare: Double = 0

    var signedAppID: UUID? {
        if case .succeeded(let id) = outcome { return id }
        return nil
    }
}

/// Runs sign jobs one at a time in the background and feeds results into SignedAppsStore.
@MainActor
final class SigningQueue: ObservableObject {
    @Published private(set) var tasks: [SigningTask] = []
    /// Live state (step, progress, log) for tasks that ran this session.
    @Published private(set) var jobs: [UUID: SigningJob] = [:]
    /// Signed and to be installed, in the order they finished. Each is shown once, one after the other.
    @Published private(set) var installOffers: [SignedApp] = []
    /// The last committed result per task, kept for this app session after the task and its live
    /// job leave the queue. Cleared on retry (a new attempt) and on remove.
    @Published private(set) var results: [UUID: SigningAttemptResult] = [:]

    private let certificates: CertificateStore
    private let library: LibraryStore
    private let signedApps: SignedAppsStore
    private let toasts: ToastCenter
    private let index: IndexFile<SigningTask>
    private let logFolder: URL?
    private let runWorker: SigningWorkerRun
    private let automaticallyProcesses: Bool
    private var isProcessing = false
    /// Tasks whose own sheet is open. It shows how they end, so no banner covers it.
    private var watched: Set<UUID> = []
    /// Signed while their own sheet was open, and to be installed: that sheet offers it once its ring has closed.
    private var awaitingInstall: [UUID: SignedApp] = [:]
    /// Jobs that had signed their app when CertSigner was closed. What was left to do is done once the library is read.
    private var leftovers: [SigningTask] = []

    init(certificates: CertificateStore, library: LibraryStore, signedApps: SignedAppsStore, toasts: ToastCenter,
         documents: URL? = nil, automaticallyProcesses: Bool = true,
         runWorker: @escaping SigningWorkerRun = { try SigningWorker.run($0, emit: $1) }) {
        self.certificates = certificates
        self.library = library
        self.signedApps = signedApps
        self.toasts = toasts
        self.automaticallyProcesses = automaticallyProcesses
        self.runWorker = runWorker
        let folder = (documents ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0])
            .appendingPathComponent("Signing", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        index = IndexFile(url: folder.appendingPathComponent("queue.json"))
        logFolder = documents == nil ? nil : folder

        let saved = index.load() ?? []
        StorageReports.shared.loaded("signing queue", index)
        let finished = Set(signedApps.apps.compactMap(\.signingTaskID))
        leftovers = saved.filter { finished.contains($0.id) }
        tasks = saved.filter { !finished.contains($0.id) }.map { task in
            var task = task
            if task.status == .running {
                task.status = .failed
                task.errorMessage = "Interrupted because CertSigner was closed. Tap Retry."
            }
            return task
        }
        if tasks != saved { save() }
        scheduleProcessing()
    }

    var hasWork: Bool { !tasks.isEmpty }

    /// Another app is signed first. A run that only just joined and starts at once doesn't wait for anything.
    func waits(_ id: UUID) -> Bool {
        guard let index = tasks.firstIndex(where: { $0.id == id }), tasks[index].status == .queued else { return false }
        return tasks.contains { $0.status == .running } || tasks[..<index].contains { $0.status == .queued }
    }

    func watch(_ id: UUID) { watched.insert(id) }
    func unwatch(_ id: UUID) {
        watched.remove(id)
        // Closed before it was offered there.
        if let app = claimInstall(id) { offerInstall(app) }
    }

    private func offerInstall(_ app: SignedApp) {
        if !installOffers.contains(where: { $0.id == app.id }) { installOffers.append(app) }
    }

    /// The next app to offer, handed out once. One that was deleted meanwhile is skipped.
    func takeInstallOffer() -> SignedApp? {
        let next = installOffers.first { offer in signedApps.apps.contains { $0.id == offer.id } }
        installOffers = next.flatMap { next in installOffers.firstIndex { $0.id == next.id } }.map { Array(installOffers[($0 + 1)...]) } ?? []
        return next
    }

    /// Installing was asked for and hasn't been offered yet.
    func installFollows(_ id: UUID) -> Bool { awaitingInstall[id] != nil }

    /// The app to install after this run, handed out once.
    func claimInstall(_ id: UUID) -> SignedApp? { awaitingInstall.removeValue(forKey: id) }

    private func report(_ id: UUID, _ message: String, kind: Toast.Kind) {
        if watched.contains(id) { toasts.signal(message, kind: kind) } else { toasts.show(message, kind: kind) }
    }

    // MARK: Enqueue

    /// One app is one job. While it waits or runs, asking again gives that job back.
    @discardableResult
    func enqueue(app: LibraryApp, certificateID: UUID, options: SigningOptions, installWhenDone: Bool? = nil) -> SigningTask {
        let task = SigningTask(
            id: UUID(), name: options.trimmedDisplayName.isEmpty ? app.name : options.trimmedDisplayName,
            bundleID: options.trimmedBundleID.isEmpty ? app.bundleID : options.trimmedBundleID,
            version: options.trimmedVersion.isEmpty ? app.version : options.trimmedVersion,
            source: .library(app.id), certificateID: certificateID, options: options,
            replacingSignedID: nil, status: .queued, errorMessage: nil, createdAt: Date(),
            installWhenDone: installWhenDone
        )
        return add(task)
    }

    /// Re-signs a signed IPA with the given certificate and replaces the old entry on success.
    @discardableResult
    func enqueueResign(_ signed: SignedApp, certificateID: UUID) -> SigningTask {
        let task = SigningTask(
            id: UUID(), name: signed.name, bundleID: signed.bundleID, version: signed.version,
            source: .signed(signed.id), certificateID: certificateID, options: SigningOptions(mode: SigningMode.defaultMode),
            replacingSignedID: signed.id, status: .queued, errorMessage: nil, createdAt: Date()
        )
        return add(task)
    }

    /// A job for the same file is never added twice: signing it replaces or removes the file, so the
    /// second one could only fail. One that failed starts again with what was asked for now.
    private func add(_ task: SigningTask) -> SigningTask {
        var task = task
        if let index = tasks.firstIndex(where: { $0.source == task.source }) {
            guard tasks[index].status == .failed else { return tasks[index] }
            task.id = tasks[index].id
            jobs[task.id] = nil
            results[task.id] = nil
            tasks[index] = task
        } else {
            tasks.append(task)
        }
        save()
        AppLog.info("Queued signing: \(task.name) (\(task.bundleID))")
        scheduleProcessing()
        return task
    }

    func retry(_ id: UUID, playsHaptic: Bool = true) {
        guard let index = tasks.firstIndex(where: { $0.id == id }), tasks[index].status == .failed,
              !needsCertificate(tasks[index]) else { return }
        withAnimation(PrismMotion.animation(.sheetContent)) {
            tasks[index].status = .queued
            tasks[index].errorMessage = nil
        }
        jobs[id] = nil
        results[id] = nil
        save()
        if playsHaptic { Haptics.impact(.medium) }
        scheduleProcessing()
    }

    /// Removes a failed / queued task. Staged IPAs it owned are deleted too.
    func remove(_ id: UUID) {
        guard let task = tasks.first(where: { $0.id == id }), task.status != .running else { return }
        if case .library(let appID) = task.source, let app = library.apps.first(where: { $0.id == appID }) {
            library.delete(app)
        }
        tasks.removeAll { $0.id == id }
        jobs[id] = nil
        results[id] = nil
        save()
    }

    // MARK: Certificate reselection

    /// True when the job's own certificate is gone. The queue never substitutes another identity:
    /// the user must choose one explicitly (`retry(_:with:)`).
    func needsCertificate(_ task: SigningTask) -> Bool {
        !certificates.certificates.contains { $0.id == task.certificateID }
    }

    /// The pre-sign checks for running `task` with `certificate`, using the job's own options.
    func issues(for task: SigningTask, certificate: Certificate) -> [SigningIssue] {
        let udid = UserDefaults.standard.string(forKey: SettingsKeys.deviceUDID) ?? ""
        switch task.source {
        case .library(let appID):
            guard let app = library.apps.first(where: { $0.id == appID }) else {
                return [SigningIssue(severity: .error, message: "The imported IPA is gone. Import it again.")]
            }
            let compatibility = task.options.effectiveMode == .compatibility
            let bundleID = compatibility || task.options.trimmedBundleID.isEmpty ? app.bundleID : task.options.trimmedBundleID
            return SigningValidator.validate(
                certificate: certificate, bundleID: bundleID, originalBundleID: app.bundleID,
                extensionIDs: app.extensions, removeExtensions: compatibility ? false : task.options.removeExtensions,
                udid: udid, mode: task.options.effectiveMode
            )
        case .signed:
            return SigningValidator.validate(
                certificate: certificate, bundleID: task.bundleID, originalBundleID: task.bundleID,
                extensionIDs: [], removeExtensions: false, udid: udid, mode: task.options.effectiveMode
            )
        }
    }

    /// Retries a failed job with an explicitly chosen certificate after re-running the checks.
    /// Returns the blocking issues instead of queuing when the certificate doesn't fit.
    @discardableResult
    func retry(_ id: UUID, with certificateID: UUID) -> [SigningIssue] {
        guard let index = tasks.firstIndex(where: { $0.id == id }), tasks[index].status == .failed else {
            return [SigningIssue(severity: .error, message: "This signing attempt is no longer available for retry.")]
        }
        guard let certificate = certificates.certificates.first(where: { $0.id == certificateID }) else {
            return [SigningIssue(severity: .error, message: "That certificate is no longer available. Choose another certificate.")]
        }
        let errors = issues(for: tasks[index], certificate: certificate).filter { $0.severity == .error }
        guard errors.isEmpty else { return errors }
        tasks[index].certificateID = certificateID
        retry(id, playsHaptic: false)
        return []
    }

    // MARK: Processing

    private func scheduleProcessing() {
        guard automaticallyProcesses else { return }
        Task { await process() }
    }

    /// Drains queued work. Tests can drive this directly with automatic scheduling disabled.
    func process() async {
        guard !isProcessing else { return }
        isProcessing = true
        defer { isProcessing = false }

        // Staged IPAs load asynchronously at launch.
        while library.isLoading {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        for task in leftovers {
            AppLog.info("\(task.name) was signed before CertSigner was closed")
            clearUp(after: task)
        }
        if !leftovers.isEmpty {
            leftovers = []
            save()
        }
        while let next = tasks.first(where: { $0.status == .queued }) {
            await run(next.id)
        }
    }

    private func run(_ id: UUID) async {
        guard let task = tasks.first(where: { $0.id == id }) else { return }
        setStatus(id, .running, error: nil)

        // Never fall back to the active certificate: signing with an identity the user didn't
        // choose for this job is a silent substitution (CODEX-REVIEW P1).
        guard let certificate = certificates.certificates.first(where: { $0.id == task.certificateID }) else {
            fail(id, "The certificate for this job was removed. Choose a certificate, then retry.")
            return
        }

        let meta: LibraryApp
        let ipaURL: URL
        let iconURL: URL?
        switch task.source {
        case .library(let appID):
            guard let app = library.apps.first(where: { $0.id == appID }) else {
                fail(id, "The imported IPA is gone. Import it again.")
                return
            }
            meta = app
            ipaURL = library.ipaURL(for: app)
            iconURL = library.iconURL(for: app)
        case .signed(let signedID):
            guard let signed = signedApps.apps.first(where: { $0.id == signedID }) else {
                fail(id, "The signed app to re-sign was deleted.")
                return
            }
            meta = LibraryApp(
                id: signed.sourceAppID ?? UUID(), name: signed.name, bundleID: signed.bundleID,
                version: signed.version, build: "", size: signed.size, dateAdded: signed.signedAt,
                minimumOS: nil, fileName: signed.fileName, iconFileName: nil, originalFileName: nil,
                extensionBundleIDs: nil, hasWatchApp: nil
            )
            ipaURL = signedApps.ipaURL(for: signed)
            iconURL = signed.iconFileName.map { signedApps.folder(for: signed.id).appendingPathComponent($0) }
        }

        let job = SigningJob()
        jobs[id] = job
        AppLog.info("Signing \(task.name) with \(certificate.nickname)")
        await job.run(
            app: meta,
            ipaURL: ipaURL,
            iconURL: iconURL,
            certificate: certificate,
            p12URL: certificates.p12URL(for: certificate.id),
            profileURL: certificates.profileURL(for: certificate.id),
            password: certificates.password(for: certificate.id) ?? "",
            options: task.options,
            store: signedApps,
            runWorker: runWorker,
            logFolder: logFolder,
            taskID: id
        )

        guard job.result == .success, let signed = job.signedApp else {
            let reason = job.errorMessage ?? "Signing failed."
            AppLog.error("Signing failed for \(task.name): \(reason)")
            results[id] = SigningAttemptResult(taskID: id, attemptID: job.attemptID, appName: task.name,
                                               outcome: .failed(message: reason), logURL: job.logFileURL, finishedAt: Date(),
                                               stoppedAt: job.step, stoppedShare: (job.step ?? .unpacking).share(of: job.progress))
            fail(id, reason)
            return
        }

        AppLog.info("Signed \(signed.name) → \(signed.fileName)")
        clearUp(after: task)
        if task.installWhenDone ?? SettingsKeys.bool(SettingsKeys.autoInstall, default: false) {
            if watched.contains(id) { awaitingInstall[id] = signed } else { offerInstall(signed) }
        }
        // Commit the result before the live job leaves, so observers never see neither.
        results[id] = SigningAttemptResult(taskID: id, attemptID: job.attemptID, appName: signed.name,
                                           outcome: .succeeded(signedAppID: signed.id), logURL: job.logFileURL,
                                           finishedAt: Date())
        tasks.removeAll { $0.id == id }
        jobs[id] = nil
        save()
        report(id, "Signed \(signed.name)", kind: .success)
    }

    /// What a signed app makes redundant: the one it replaces, and the imported IPA.
    private func clearUp(after task: SigningTask) {
        if let replaced = task.replacingSignedID, let old = signedApps.apps.first(where: { $0.id == replaced }) {
            signedApps.delete(old)
        }
        if case .library(let appID) = task.source,
           SettingsKeys.bool(SettingsKeys.deleteOriginal, default: true),
           let app = library.apps.first(where: { $0.id == appID }) {
            library.delete(app)
        }
    }

    private func setStatus(_ id: UUID, _ status: SigningTask.Status, error: String?) {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        withAnimation(PrismMotion.animation(.sheetContent)) {
            tasks[index].status = status
            tasks[index].errorMessage = error
        }
        save()
    }

    private func fail(_ id: UUID, _ message: String) {
        setStatus(id, .failed, error: message)
        report(id, message, kind: .error)
    }

    // MARK: Persistence

    /// A job still runs when the list can't be written: it only won't survive a restart, which is reported.
    private func save() {
        do { try index.save(tasks) } catch { StorageReports.shared.couldNotSave("signing queue", error) }
    }
}
