import Foundation
import ZIPFoundation

enum SigningError: LocalizedError {
    case unzip(String)
    case extensionMismatch([String], String)
    case sign(String)
    case package(String)

    var errorDescription: String? {
        switch self {
        case .unzip(let reason): return "Couldn't unpack the IPA: \(reason)"
        case .extensionMismatch(let ids, let pattern):
            return "\(ids.count) nested bundle\(ids.count == 1 ? "" : "s") (e.g. \(ids.first ?? "")) don't match App ID \(pattern). Enable “Remove app extensions” or use a wildcard profile."
        case .sign(let reason): return reason
        case .package(let reason): return "Couldn't create the signed IPA: \(reason)"
        }
    }
}

enum SigningEvent: Sendable {
    case step(SigningStep)
    case progress(Double)
    case signerLog(String, isError: Bool)
    case log(String, isError: Bool)

    var logEntry: (text: String, isError: Bool)? {
        switch self {
        case .log(let text, let isError), .signerLog(let text, let isError): return (text, isError)
        default: return nil
        }
    }
}

struct SigningInput: Sendable {
    let ipaURL: URL
    let p12URL: URL
    let profileURL: URL
    let password: String
    let options: SigningOptions
    let appIDPattern: String
    let outputURL: URL
    /// For the signing log.
    var certificateName: String = ""
    var certificateExpiry: Date? = nil
}

extension SigningInput {
    /// The one way to build a signing input from a stored certificate: normal jobs and the in-app
    /// updater both use it, so their certificate, profile, App ID and log details can't diverge.
    static func make(certificate: Certificate, p12URL: URL, profileURL: URL, password: String,
                     ipa: URL, options: SigningOptions, output: URL) -> SigningInput {
        SigningInput(
            ipaURL: ipa,
            p12URL: p12URL,
            profileURL: profileURL,
            password: password,
            options: options,
            appIDPattern: certificate.profile?.bundleIDPattern ?? "*",
            outputURL: output,
            certificateName: certificate.record.signingCertificate?.commonName.map { "\($0) (\(certificate.nickname))" } ?? certificate.nickname,
            certificateExpiry: certificate.record.signingCertificate?.notAfter ?? certificate.expirationDate
        )
    }
}

/// Persisted signing logs live in Documents/Logs/Signing and are named by app or failed attempt.
enum SigningLogStore {
    static var folder: URL {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs", isDirectory: true)
            .appendingPathComponent("Signing", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func url(forSignedApp id: UUID) -> URL {
        folder.appendingPathComponent("\(id.uuidString).log")
    }

    /// A shareable copy with a readable name, e.g. "Husk-signing-log.txt".
    static func shareableCopy(of url: URL, appName: String) -> URL? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let safe = appName.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined()
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CertSigner-LogShares", isDirectory: true)
            .appendingPathComponent(url.deletingPathExtension().lastPathComponent, isDirectory: true)
        let destination = directory.appendingPathComponent("\(safe.isEmpty ? "App" : safe)-signing-log.txt")
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.copyItem(at: url, to: destination)
            }
            return destination
        } catch {
            return nil
        }
    }
}

struct SigningOutput: Sendable {
    let bundleID: String
    let displayName: String
    let version: String
    let size: Int64
}

typealias SigningWorkerRun = @Sendable (SigningInput, @escaping (SigningEvent) -> Void) throws -> SigningOutput

/// Thread-safe "only report meaningful changes" helper for progress callbacks.
final class ProgressThrottle: @unchecked Sendable {
    private var last: (step: SigningStep, share: Double)?
    private let lock = NSLock()
    private let emit: (Double) -> Void

    init(_ emit: @escaping (Double) -> Void) { self.emit = emit }

    /// How much of `step` is done. Told once for each percent of the step, which is what the screen says: packaging
    /// is 15% of the run, so a percent of the run was seven of its own.
    func report(_ step: SigningStep, _ share: Double) {
        lock.lock()
        defer { lock.unlock() }
        guard share.isFinite else { return }
        if let last, last.step == step {
            guard share > last.share, share - last.share >= 0.01 - 1e-9 || share >= 1 else { return }
        }
        last = (step, share)
        emit(step.progress(share))
    }
}

/// The blocking pipeline. Runs on a background thread; reports via `emit`.
enum SigningWorker {
    static func run(_ input: SigningInput, emit: @escaping (SigningEvent) -> Void) throws -> SigningOutput {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("Signing-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: work) }
        let throttle = ProgressThrottle { emit(.progress($0)) }
        func log(_ text: String, error: Bool = false) { emit(.log(text, isError: error)) }

        // 1. Unpacking (0 – 30%)
        emit(.step(.unpacking))
        log("Unpacking \(input.ipaURL.lastPathComponent)…")
        do {
            try fm.createDirectory(at: work, withIntermediateDirectories: true)
            let progress = Progress()
            let observation = progress.observe(\.fractionCompleted) { p, _ in throttle.report(.unpacking, p.fractionCompleted) }
            defer { observation.invalidate() }
            try fm.unzipItem(at: input.ipaURL, to: work, progress: progress)
        } catch {
            throw SigningError.unzip(error.localizedDescription)
        }
        let appURL = try AppBundlePatcher.findApp(in: work)
        log("Found Payload/\(appURL.lastPathComponent)")
        // zsign writes each signature into the file itself, so it must be able to open every file
        // for writing. IPAs can carry read-only binaries (CertSigner's own OpenSSL.framework is
        // 0555); zsign then skips them as "non-Mach-O" and fails the whole app.
        let unlocked = AppBundlePatcher.makeWritable(work)
        if unlocked > 0 { log("Made \(unlocked) read-only item\(unlocked == 1 ? "" : "s") writable for signing") }
        throttle.report(.unpacking, 1)

        // 2. Patching (30 – 40%)
        emit(.step(.patching))
        let mode = input.options.effectiveMode
        var options = input.options
        if mode == .compatibility {
            // Compatibility: original bundle ID (no override reaches zsign or Info.plist), keep every extension.
            options.bundleID = ""
            options.removeExtensions = false
        }
        log("Signing mode: \(mode.title)")
        let originalID = (try? AppBundlePatcher.readPlist(appURL.appendingPathComponent("Info.plist")))?.0["CFBundleIdentifier"] as? String ?? ""
        let ownID = Bundle.main.bundleIdentifier ?? ""
        if SigningValidator.wouldReplaceCertSigner(bundleID: options.trimmedBundleID, originalBundleID: originalID, ownBundleID: ownID) {
            throw SigningError.sign("\(options.trimmedBundleID) is CertSigner's own bundle ID: installing this app would replace CertSigner. Use Compatibility mode, or give the app a bundle ID of its own.")
        }
        let summary = try AppBundlePatcher.apply(options, to: appURL) { log($0) }
        if mode == .strict {
            let nested = AppBundlePatcher.nestedBundleIDs(in: appURL)
            let mismatched = nested.filter { !SigningValidator.bundleID($0, matches: input.appIDPattern) }
            if !mismatched.isEmpty {
                throw SigningError.extensionMismatch(mismatched, input.appIDPattern)
            }
        }
        let embedded = appURL.appendingPathComponent("embedded.mobileprovision")
        try? fm.removeItem(at: embedded)
        try? fm.copyItem(at: input.profileURL, to: embedded)
        log("Replaced embedded.mobileprovision")
        log("Entitlements: taken from the provisioning profile")

        // Signing summary for the log.
        func dateText(_ date: Date?) -> String { date.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "unknown" }
        log("— Signing summary —")
        log("Certificate: \(input.certificateName.isEmpty ? "unknown" : input.certificateName), expires \(dateText(input.certificateExpiry))")
        if let profile = try? ProfileParser.parse(url: input.profileURL) {
            log("Profile: \(profile.name), expires \(dateText(profile.expirationDate))")
            if profile.provisionsAllDevices {
                log("Devices: not device-limited (all devices)")
            } else {
                log("Devices: device-limited, \(profile.devices.count) UDID\(profile.devices.count == 1 ? "" : "s") listed")
            }
            log("Profile App ID: \(profile.applicationIdentifier.isEmpty ? "(missing)" : profile.applicationIdentifier)")
            if let value = profile.entitlements["get-task-allow"] {
                log("get-task-allow: present (\(ProfileParser.describe(value)))")
            } else {
                log("get-task-allow: not present")
            }
        } else {
            log("Profile: couldn't be read for the summary", error: true)
        }
        log("Bundle ID used: \(summary.bundleID)")
        let items = AppBundlePatcher.signableItems(in: appURL)
        log("Items to sign (\(items.count)):")
        for item in items { log("  \(item.description)") }
        throttle.report(.patching, 1)

        // 3. Signing (40 – 85%): zsign signs nested frameworks/dylibs/appex first, main binary last.
        emit(.step(.signing))
        log("Signing \(summary.bundleID) with zsign…")
        var lines = 0.0
        let counterLock = NSLock()
        do {
            try ZSignService.sign(
                appURL: appURL,
                p12URL: input.p12URL,
                password: input.password,
                profileURL: input.profileURL
            ) { line, isError in
                let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { return }
                emit(.signerLog(text, isError: isError))
                counterLock.lock()
                lines += 1
                let share = min(1 - exp(-lines / 25), SigningStep.signing.share(of: 0.84))
                counterLock.unlock()
                throttle.report(.signing, share)
            }
        } catch {
            throw SigningError.sign(error.localizedDescription)
        }
        log("Signed \(items.count) item\(items.count == 1 ? "" : "s"):")
        for item in items { log("  ✓ \(item.description)") }
        // What each bundle was actually signed as, read back from its executable's signature.
        log("Signed identity per bundle:")
        for line in SignedIdentity.summaryLines(appURL: appURL) { log("  \(line)") }
        // 4. Packaging (85 – 100%)
        emit(.step(.packaging))
        throttle.report(.packaging, 0)
        log("Compressing Payload…")
        do {
            try? fm.removeItem(at: input.outputURL)
            let progress = Progress()
            let observation = progress.observe(\.fractionCompleted) { p, _ in throttle.report(.packaging, p.fractionCompleted) }
            defer { observation.invalidate() }
            try fm.zipItem(
                at: work.appendingPathComponent("Payload", isDirectory: true),
                to: input.outputURL,
                shouldKeepParent: true,
                compressionMethod: .deflate,
                progress: progress
            )
        } catch {
            throw SigningError.package(error.localizedDescription)
        }
        let size = (try? fm.attributesOfItem(atPath: input.outputURL.path)[.size] as? NSNumber)?.int64Value ?? 0
        log("Wrote \(input.outputURL.lastPathComponent) (\(size.byteString))")
        throttle.report(.packaging, 1)

        return SigningOutput(bundleID: summary.bundleID, displayName: summary.displayName, version: summary.version, size: size)
    }
}

/// Observable state for one signing run, driven by `SigningWorker`.
@MainActor
final class SigningJob: ObservableObject {
    /// One job object per signing attempt; a retry creates a new job and a new attempt ID.
    let attemptID = UUID()
    enum Outcome: Equatable { case success, failure }
    @Published private(set) var step: SigningStep?
    /// Attempt-wide progress. Stays below 1 until the signed app is committed to the store, so a
    /// full bar always means a real result (CODEX-REVIEW P1).
    @Published private(set) var progress: Double = 0
    @Published private(set) var log: [LogLine] = []
    @Published private(set) var result: Outcome?
    @Published private(set) var errorMessage: String?
    @Published private(set) var signedApp: SignedApp?
    @Published private(set) var isRunning = false
    /// The saved signing log once the job finished (success or failure).
    @Published private(set) var logFileURL: URL?
    /// Monotonic time of the last real zsign line, or of entry into the signer phase.
    private(set) var lastSignerActivity: TimeInterval?

    /// The highest progress the worker can report before the result is committed.
    nonisolated static let uncommittedCeiling = 0.99

    /// Preparing and signing can't be measured, so screens show that they are working, never a percentage.
    var isProgressEstimated: Bool { isRunning && step.map { !$0.isMeasured } ?? false }

    func reset() {
        step = nil
        progress = 0
        log = []
        result = nil
        errorMessage = nil
        signedApp = nil
        logFileURL = nil
        lastSignerActivity = nil
    }

    func run(
        app: LibraryApp,
        ipaURL: URL,
        iconURL: URL?,
        certificate: Certificate,
        p12URL: URL,
        profileURL: URL,
        password: String,
        options: SigningOptions,
        store: SignedAppsStore,
        runWorker: @escaping SigningWorkerRun = { try SigningWorker.run($0, emit: $1) },
        logFolder: URL? = nil,
        taskID: UUID? = nil
    ) async {
        guard !isRunning, result == nil else { return }
        reset()
        isRunning = true
        defer { isRunning = false }

        let (signedID, folder) = store.reserve()
        let safeName = app.name.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined()
        let fileName = "\(safeName.isEmpty ? "App" : safeName)-signed.ipa"
        let input = SigningInput.make(certificate: certificate, p12URL: p12URL, profileURL: profileURL, password: password,
                                      ipa: ipaURL, options: options, output: folder.appendingPathComponent(fileName))

        var continuation: AsyncStream<SigningEvent>.Continuation?
        let events = AsyncStream<SigningEvent> { continuation = $0 }
        let sink = continuation

        let worker = Task.detached(priority: .userInitiated) { () throws -> SigningOutput in
            defer { sink?.finish() }
            return try runWorker(input) { event in _ = sink?.yield(event) }
        }

        for await event in events {
            switch event {
            case .step(let newStep):
                if newStep == .signing { lastSignerActivity = ProcessInfo.processInfo.systemUptime }
                step = newStep
            case .progress(let value):
                // Monotonic within the attempt, and never complete before the commit below.
                if step != .signing, value.isFinite {
                    let next = max(progress, min(value, Self.uncommittedCeiling))
                    if next != progress { progress = next }
                }
            case .signerLog(let text, isError: let isError):
                lastSignerActivity = ProcessInfo.processInfo.systemUptime
                log.append(LogLine(text: text, isError: isError))
            case .log(let text, isError: let isError): log.append(LogLine(text: text, isError: isError))
            }
        }

        do {
            let output = try await worker.value
            let record = SignedApp(
                id: signedID,
                name: output.displayName,
                bundleID: output.bundleID,
                version: output.version.isEmpty ? app.version : output.version,
                signedAt: Date(),
                certificateID: certificate.id,
                certificateName: certificate.nickname,
                expiresAt: certificate.expirationDate,
                fileName: fileName,
                iconFileName: nil,
                size: output.size,
                sourceAppID: app.id,
                signingTaskID: taskID
            )
            try store.add(record, iconSource: iconURL)
            signedApp = record
            progress = 1
            result = .success
            saveLog(app: app, to: (logFolder ?? SigningLogStore.folder).appendingPathComponent("\(signedID.uuidString).log"))
        } catch {
            store.discard(signedID)
            let message = error.localizedDescription
            log.append(LogLine(text: "error: \(message)", isError: true))
            errorMessage = message
            result = .failure
            let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
            saveLog(app: app, to: (logFolder ?? SigningLogStore.folder).appendingPathComponent("failed-\(stamp)-\(attemptID.uuidString).log"))
        }
    }

    private func saveLog(app: LibraryApp, to url: URL) {
        var text = "CertSigner signing log\nApp: \(app.name) (\(app.bundleID)) v\(app.version)\n"
        text += "Date: \(Date().formatted(date: .abbreviated, time: .standard))\n"
        text += "Result: \(result == .success ? "success" : "failed")\n\n"
        text += log.map { ($0.isError ? "[error] " : "") + $0.text }.joined(separator: "\n") + "\n"
        if (try? Data(text.utf8).write(to: url, options: .atomic)) != nil {
            logFileURL = url
        }
    }
}
