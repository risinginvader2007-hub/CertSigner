import Combine
import Foundation
import CryptoKit
import SwiftUI

// MARK: - Release metadata

/// `update.json`, published by CI next to `CertSigner.ipa` on the `latest` release.
struct ReleaseManifest: Codable, Equatable {
    struct Asset: Codable, Equatable {
        let name: String
        let size: Int64
        let sha256: String
    }

    let schema: Int
    let build: Int
    let version: String
    let commit: String
    let bundleID: String
    let minimumOS: String
    let ipa: Asset
    let published: String
    let notes: [String]

    var publishedDate: Date? { ISO8601DateFormatter().date(from: published) }
}

/// The parts of GitHub's "latest release" answer the updater reads.
struct GitHubRelease: Decodable, Equatable {
    struct Asset: Decodable, Equatable {
        let name: String
        let size: Int64
        let downloadURL: URL

        enum CodingKeys: String, CodingKey {
            case name, size
            case downloadURL = "browser_download_url"
        }
    }

    let name: String?
    let pageURL: URL?
    let draft: Bool
    let prerelease: Bool
    let assets: [Asset]

    enum CodingKeys: String, CodingKey {
        case name, draft, prerelease, assets
        case pageURL = "html_url"
    }
}

/// A newer CertSigner build, checked and ready to offer.
struct AvailableUpdate: Equatable {
    let manifest: ReleaseManifest
    let ipaURL: URL
    let pageURL: URL?
    var build: Int { manifest.build }
}

/// The last successful update check, kept on disk so the red dot can show at launch before any
/// network call. A failed check never changes it.
struct UpdateCheckCache: Codable, Equatable {
    var latestBuild: Int
    var version: String
    var checked: Date
}

/// When the "update available" dot shows (Settings tab, Updates row). Pure, so it is unit-tested.
enum UpdateDotRules {
    static func showsDot(cache: UpdateCheckCache?, installedBuild: Int, skippedBuild: Int, installing: Bool) -> Bool {
        guard let cache, cache.latestBuild > installedBuild else { return false }
        return cache.latestBuild != skippedBuild && !installing
    }

    /// The cache after a check: a result replaces it, anything else (failed, in progress) keeps it.
    static func cache(after state: UpdateService.CheckState, previous: UpdateCheckCache?,
                      installedBuild: Int, installedVersion: String, now: Date) -> UpdateCheckCache? {
        switch state {
        case .available(let update):
            return UpdateCheckCache(latestBuild: update.build, version: update.manifest.version, checked: now)
        case .upToDate:
            return UpdateCheckCache(latestBuild: installedBuild, version: installedVersion, checked: now)
        case .idle, .checking, .failed:
            return previous
        }
    }

    /// "update dot: show=true installed=102 savedLatest=104 skipped=none installing=false source=cache"
    static func logLine(show: Bool, installedBuild: Int, savedLatest: Int?, skippedBuild: Int, installing: Bool, source: String) -> String {
        "update dot: show=\(show) installed=\(installedBuild) savedLatest=\(savedLatest.map { String($0) } ?? "none") "
            + "skipped=\(skippedBuild > 0 ? String(skippedBuild) : "none") installing=\(installing) source=\(source)"
    }

    static func load(from defaults: UserDefaults) -> UpdateCheckCache? {
        guard let data = defaults.data(forKey: UpdateService.Keys.cache) else { return nil }
        return try? JSONDecoder().decode(UpdateCheckCache.self, from: data)
    }

    static func save(_ cache: UpdateCheckCache?, to defaults: UserDefaults) {
        if let cache, let data = try? JSONEncoder().encode(cache) {
            defaults.set(data, forKey: UpdateService.Keys.cache)
        } else {
            defaults.removeObject(forKey: UpdateService.Keys.cache)
        }
    }
}

enum UpdateError: LocalizedError, Equatable {
    case network(String)
    case invalidRelease(String)
    case download(String)
    case verification(String)
    case signing(String)
    case notReady(String)

    var errorDescription: String? {
        switch self {
        case .network(let reason): return "Couldn't check for updates. \(reason)"
        case .invalidRelease(let reason): return "The latest release doesn't look like a CertSigner update (\(reason))."
        case .download(let reason): return "The download didn't finish. \(reason)"
        case .verification(let reason): return "The download didn't match the release (\(reason)). Nothing was installed."
        case .signing(let reason): return "Signing the update failed: \(reason)"
        case .notReady(let reason): return reason
        }
    }
}

// MARK: - Rules (pure, tested)

enum UpdateRules {
    /// The only repository updates come from.
    static let repository = "risinginvader2007-hub/CertSigner"
    static let releaseAPI = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
    /// The bundle ID CI builds with (the installed copy may use another one; that one is kept).
    static let bundleID = "com.certsigner.app"
    static let assetName = "CertSigner.ipa"
    static let manifestName = "update.json"
    static let maxIPASize: Int64 = 200 * 1024 * 1024
    /// Background checks run on launch and on every return to the foreground, at most this often.
    static let checkInterval: TimeInterval = 60

    /// This copy's build number (CFBundleVersion). Builds before the updater all say "1".
    static var installedBuild: Int { build(from: Bundle.main.infoDictionary?["CFBundleVersion"] as? String) }

    static func build(from text: String?) -> Int { Int((text ?? "").trimmingCharacters(in: .whitespaces)) ?? 0 }

    /// Downloads must come from this repository's releases on github.com, over HTTPS.
    static func isTrustedDownload(_ url: URL) -> Bool {
        url.scheme == "https" && url.host == "github.com"
            && url.path.hasPrefix("/\(repository)/releases/download/")
    }

    static func isSHA256(_ text: String) -> Bool {
        text.count == 64 && text.allSatisfy { $0.isHexDigit && !$0.isUppercase }
    }

    /// iOS version check: "16.0" ≤ "17.4.1".
    static func osSatisfies(_ minimum: String, current: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> Bool {
        let parts = minimum.split(separator: ".").compactMap { Int($0) }
        guard !parts.isEmpty else { return true }
        let wanted = [parts[0], parts.count > 1 ? parts[1] : 0, parts.count > 2 ? parts[2] : 0]
        let have = [current.majorVersion, current.minorVersion, current.patchVersion]
        return have.lexicographicallyPrecedes(wanted) == false
    }

    /// Checks the release and its update.json against each other; returns the update if it is newer.
    static func update(release: GitHubRelease, manifest: ReleaseManifest, installedBuild: Int) throws -> AvailableUpdate? {
        guard !release.draft, !release.prerelease else { throw UpdateError.invalidRelease("not a published release") }
        guard manifest.schema == 1 else { throw UpdateError.invalidRelease("unknown update.json format \(manifest.schema)") }
        guard manifest.bundleID == bundleID else { throw UpdateError.invalidRelease("bundle ID \(manifest.bundleID)") }
        guard manifest.build > 0 else { throw UpdateError.invalidRelease("no build number") }
        guard manifest.ipa.name == assetName else { throw UpdateError.invalidRelease("asset \(manifest.ipa.name)") }
        guard isSHA256(manifest.ipa.sha256) else { throw UpdateError.invalidRelease("no checksum") }
        guard manifest.ipa.size > 0, manifest.ipa.size <= maxIPASize else { throw UpdateError.invalidRelease("size \(manifest.ipa.size)") }
        guard let asset = release.assets.first(where: { $0.name == assetName }) else {
            throw UpdateError.invalidRelease("no \(assetName)")
        }
        guard asset.size == manifest.ipa.size else { throw UpdateError.invalidRelease("asset size differs from update.json") }
        guard isTrustedDownload(asset.downloadURL) else { throw UpdateError.invalidRelease("unexpected download address") }
        guard manifest.build > installedBuild else { return nil }
        return AvailableUpdate(manifest: manifest, ipaURL: asset.downloadURL, pageURL: release.pageURL)
    }

    static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 1 << 20) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// The downloaded IPA is exactly the release's: size, SHA-256, CertSigner's bundle ID and the build number.
    static func verify(ipa url: URL, against manifest: ReleaseManifest) throws {
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? -1
        guard size == manifest.ipa.size else { throw UpdateError.verification("size \(size) instead of \(manifest.ipa.size)") }
        guard try sha256(of: url) == manifest.ipa.sha256 else { throw UpdateError.verification("checksum") }
        let meta: IPAMetadata
        do { meta = try IPAInspector.inspect(url) } catch { throw UpdateError.verification("unreadable IPA") }
        guard meta.bundleID == bundleID else { throw UpdateError.verification("bundle ID \(meta.bundleID)") }
        guard build(from: meta.build) == manifest.build else { throw UpdateError.verification("build \(meta.build)") }
    }

    /// `verify` on a background thread: it reads and hashes the whole IPA, which must not block the
    /// main actor (progress UI, Cancel).
    static func verifyInBackground(ipa url: URL, against manifest: ReleaseManifest) async throws {
        try await Task.detached(priority: .userInitiated) { try verify(ipa: url, against: manifest) }.value
    }
}

// MARK: - Which certificate signs the update

/// How this installed copy was signed (its own embedded profile).
struct RunningSignature: Equatable {
    var bundleID: String
    var displayName: String
    var teamID: String?
    var teamName: String?
    var certificates: [Data]

    static func current(bundle: Bundle = .main) -> RunningSignature {
        let info = bundle.infoDictionary ?? [:]
        let name = (info["CFBundleDisplayName"] as? String) ?? (info["CFBundleName"] as? String) ?? "CertSigner"
        let profile = bundle.url(forResource: "embedded", withExtension: "mobileprovision")
            .flatMap { try? ProfileParser.parse(url: $0) }
        return RunningSignature(bundleID: bundle.bundleIdentifier ?? UpdateRules.bundleID, displayName: name,
                                teamID: profile?.teamID, teamName: profile?.teamName,
                                certificates: profile?.developerCertificates ?? [])
    }
}

enum UpdateCertificateMatcher {
    struct Candidate: Equatable {
        let id: UUID
        let teamID: String?
        /// Its .p12 is one of the certificates in the installed copy's profile.
        let signedThisCopy: Bool
        let usable: Bool
        let isActive: Bool
        let expires: Date?
    }

    /// The certificate to sign the update with: same team as the installed copy (iOS refuses an
    /// update from another team, and the saved passwords in the Keychain belong to that team).
    /// Prefers the certificate that signed this copy, then one that passes every check, then the
    /// active one, then the latest expiry.
    static func pick(_ candidates: [Candidate], runningTeam: String?) -> Candidate? {
        candidates
            .filter { runningTeam == nil || $0.teamID == runningTeam }
            .sorted { a, b in
                if a.signedThisCopy != b.signedThisCopy { return a.signedThisCopy }
                if a.usable != b.usable { return a.usable }
                if a.isActive != b.isActive { return a.isActive }
                return (a.expires ?? .distantPast) > (b.expires ?? .distantPast)
            }
            .first
    }
}

/// What the update will do, and whether it can.
struct UpdatePlan {
    struct Check: Identifiable {
        let id: String
        let title: String
        let detail: String
        /// nil = couldn't be checked.
        let passed: Bool?
    }

    let certificate: Certificate?
    let running: RunningSignature
    let checks: [Check]

    var blockingIssue: String? { checks.first { $0.passed == false }?.detail }
    var canUpdate: Bool { certificate != nil && blockingIssue == nil }
}

/// Log lines from the signing thread, kept in order (for explaining a failure).
final class LineCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [(text: String, isError: Bool)] = []

    func add(_ text: String, isError: Bool) {
        lock.lock(); lines.append((text, isError)); lock.unlock()
    }

    var items: [(text: String, isError: Bool)] {
        lock.lock(); defer { lock.unlock() }
        return lines
    }
}

/// Per-stage presentation. SigningWorker's zsign line counts are estimates, never measurements.
struct UpdateStageProgress: Equatable {
    private(set) var curve = ProgressCurve(fraction: 0, at: 0)
    private(set) var step: SigningStep?
    var indeterminate: Bool { step == .signing }

    mutating func receive(_ event: SigningEvent, at time: TimeInterval) {
        switch event {
        case .step(let next):
            if let step, next.rawValue < step.rawValue { return }
            step = next
        case .progress(let value):
            guard !indeterminate, value.isFinite else { return }
            curve.retarget(to: min(0.99, value), at: time)
        case .log, .signerLog: break
        }
    }
}

// MARK: - Service

/// Checks GitHub for a newer CertSigner, then downloads it, verifies it, signs it with the
/// user's own certificate (the same SigningWorker as every other app) and installs it through
/// the same InstallSession. iOS asks the user to confirm and closes CertSigner while it installs;
/// the next launch confirms the update. Files live in Caches/Updates only.
@MainActor
final class UpdateService: ObservableObject {
    static let shared = UpdateService()

    enum CheckState: Equatable {
        case idle, checking
        case upToDate(Date)
        case available(AvailableUpdate)
        case failed(String)
    }

    enum Stage: Int, CaseIterable, Identifiable {
        case download, verify, sign, install
        var id: Int { rawValue }
        var title: String {
            switch self {
            case .download: return "Download"
            case .verify: return "Verify"
            case .sign: return "Sign with your certificate"
            case .install: return "Install"
            }
        }
    }

    enum RunState: Equatable {
        case idle
        case running(Stage, Double)
        /// Signed and handed to InstallSession (its phase shows the rest).
        case installing
        case failed(Stage, String)
    }

    enum Keys {
        static let autoCheck = "updates.autoCheck"
        static let lastCheck = "updates.lastCheck"
        static let skippedBuild = "updates.skippedBuild"
        static let pendingBuild = "updates.pendingBuild"
        static let etag = "updates.etag"
        static let cache = "updates.cache"
    }

    @Published private(set) var checkState: CheckState = .idle
    @Published private(set) var runState: RunState = .idle {
        didSet {
            if runState == .idle { runUpdate = nil }
            if runState != .installing { installingBuild = nil; trackedInstallAppID = nil }
            if (oldValue == .installing) != (runState == .installing) { logDot(source: "install") }
        }
    }
    /// The build handed to the install session, while `runState` is `.installing`.
    @Published private(set) var installingBuild: Int?
    @Published private(set) var log: [LogLine] = []
    @Published private(set) var skippedBuild: Int
    /// The update sheet (RootView presents it; Home and Settings open it).
    @Published var sheetShown = false

    /// The last successful check (on disk). Drives the red dot from the first frame after launch.
    @Published private(set) var cache: UpdateCheckCache?

    private let defaults: UserDefaults
    private let installedBuild: Int
    private let steps: RunSteps
    /// The latest update run. Kept after Cancel so the next run waits for it to really end:
    /// zsign can't be interrupted, and both runs use the same files.
    private var runTask: Task<Void, Never>?
    /// The only run allowed to change state, publish a signed IPA or start the install
    /// (nil after Cancel). A cancelled run that is still finishing changes nothing.
    private(set) var runAttempt: UUID?
    private(set) var runUpdate: AvailableUpdate?
    @Published private(set) var stageProgress = UpdateStageProgress()
    private var cancelledRunPending = false
    /// The check in progress (nil when none).
    private var checkTask: Task<Void, Never>?

    init(defaults: UserDefaults = .standard, installedBuild: Int = UpdateRules.installedBuild, steps: RunSteps = .live) {
        self.defaults = defaults
        self.installedBuild = installedBuild
        self.steps = steps
        skippedBuild = defaults.integer(forKey: Keys.skippedBuild)
        cache = UpdateDotRules.load(from: defaults)
        installObservation = steps.observeInstalls { [weak self] appID, phase in
            self?.installSessionChanged(appID: appID, phase: phase)
        }
    }

    // MARK: The hand-off to the install session

    /// The signed app handed to the install session, while `runState` is `.installing`.
    private(set) var trackedInstallAppID: UUID?
    /// iOS got the whole app for that session (it then closes CertSigner to install it).
    @Published private(set) var trackedInstallReachedIOS = false
    private var trackedInstallSeen = false
    private var installObservation: AnyCancellable?

    /// Every install-session change (ordinary app installs share the session). Only the update's
    /// own session counts: a terminal failure, a cancel, or another install replacing it ends the
    /// update at the Install stage, so Settings stops saying "Installing" and the indicator returns.
    /// A stalled session stays installing (Reopen Prompt can still recover it).
    private func installSessionChanged(appID: UUID?, phase: InstallPhase) {
        guard runState == .installing, let tracked = trackedInstallAppID, !trackedInstallReachedIOS else { return }
        guard appID == tracked else {
            // Another app's install can't fail the update. Only another session *starting* after
            // the update's own one appeared means it was replaced (the session is shared). Earlier
            // changes from another app are late events from a previous install.
            if trackedInstallSeen, phase == .preparing {
                failInstall("Another install started and replaced the update. Tap Try Again.")
            }
            return
        }
        trackedInstallSeen = true
        switch phase {
        case .failed(let message): failInstall(message)
        case .idle: failInstall("The install was cancelled before iOS received the update.")
        case .installing, .installed:
            trackedInstallReachedIOS = true
            waitForReplacement(of: tracked)
        case .preparing, .waitingForPrompt, .manifestSent, .stalled, .downloading: break
        }
    }

    /// iOS closes CertSigner to replace it. Still running this long after iOS took the whole app means
    /// it didn't: say so and offer Try Again, instead of "Installing" until the next launch.
    var replacementLimit: Duration = .seconds(120)
    private var replacementWatch: Task<Void, Never>?

    private func waitForReplacement(of appID: UUID) {
        replacementWatch?.cancel()
        replacementWatch = Task { [weak self, replacementLimit] in
            try? await Task.sleep(for: replacementLimit)
            guard !Task.isCancelled, let self, self.trackedInstallAppID == appID else { return }
            self.endInstall("iOS took the update but didn't replace CertSigner.")
        }
    }

    /// Ends a hand-off that iOS never finished, so a new attempt can start.
    func endInstall(_ message: String) {
        guard runState == .installing else { return }
        failInstall(message)
    }

    private func failInstall(_ message: String) {
        replacementWatch?.cancel()
        trackedInstallAppID = nil
        defaults.removeObject(forKey: Keys.pendingBuild) // not installed: no "Updated to build N" later
        note("Install didn't finish: \(message)", error: true)
        runState = .failed(.install, message)
        if let build = lastRunBuild { saveLog(build: build) }
    }
    /// The build of the latest run, for its saved log.
    private var lastRunBuild: Int?

    /// The red "update available" dot (Settings tab and Updates row): a newer build in the cache,
    /// not skipped, and not being installed right now.
    /// The build the dot (and the Home card) point at, from the saved check; nil = no dot.
    var dotBuild: Int? { showsDot ? cache?.latestBuild : nil }

    /// The Settings → Updates row text.
    /// - An install in progress names the build actually being installed (even a skipped one, or
    ///   while a newer build is found meanwhile).
    /// - Otherwise a build is promoted only when the indicator shows one (`dotBuild`), so the row
    ///   never says "available" after Skip This Build and never says "Couldn't check" next to a
    ///   valid saved indicator. The row always opens the sheet.
    static func settingsStatus(checkState: CheckState, dotBuild: Int?, skippedBuild: Int, installingBuild: Int?) -> String {
        if let installingBuild { return "Installing build \(installingBuild)" }
        if let dotBuild { return "Build \(dotBuild) available" }
        switch checkState {
        case .idle: return "Check Now"
        case .checking: return "Checking…"
        case .upToDate: return "Up to date"
        case .available(let update):
            return update.build == skippedBuild ? "Build \(update.build) skipped" : "Build \(update.build) available"
        case .failed: return "Couldn't check"
        }
    }

    /// Logs the dot state and its inputs. Called whenever one of them changes: at launch (saved
    /// check), after each check, on skip, and when an install starts or ends.
    func logDot(source: String) {
        AppLog.info(UpdateDotRules.logLine(show: showsDot, installedBuild: installedBuild, savedLatest: cache?.latestBuild,
                                           skippedBuild: skippedBuild, installing: runState == .installing, source: source))
    }

    var showsDot: Bool {
        UpdateDotRules.showsDot(cache: cache, installedBuild: installedBuild, skippedBuild: skippedBuild,
                                installing: runState == .installing)
    }

    /// What the update sheet shows. Every state has visible content, so the sheet is never blank.
    enum SheetContent: Equatable {
        /// A check is running or about to (the sheet starts one when it opens without details).
        /// `savedBuild`: a newer build from the saved check, shown while its details load.
        case loading(savedBuild: Int?)
        case update(AvailableUpdate)
        case failed(String)
        case upToDate

        var logName: String {
            switch self {
            case .loading(let saved): return "loading" + (saved.map { " build \($0)" } ?? "")
            case .update(let update): return "build \(update.build) details"
            case .failed(let message): return "failed: \(message)"
            case .upToDate: return "up to date"
            }
        }
    }

    static func sheetContent(checkState: CheckState, cache: UpdateCheckCache?, installedBuild: Int) -> SheetContent {
        switch checkState {
        case .available(let update): return .update(update)
        case .failed(let message): return .failed(message)
        case .upToDate: return .upToDate
        case .idle, .checking:
            let saved = cache.flatMap { $0.latestBuild > installedBuild ? $0.latestBuild : nil }
            return .loading(savedBuild: saved)
        }
    }

    var sheetContent: SheetContent {
        if let runUpdate { return .update(runUpdate) }
        return Self.sheetContent(checkState: checkState, cache: cache, installedBuild: installedBuild)
    }

    var available: AvailableUpdate? {
        if case .available(let update) = checkState { return update }
        return nil
    }

    /// An update to point out (Home card, Settings badge): available and not skipped.
    var highlighted: AvailableUpdate? {
        guard let update = available, update.build != skippedBuild else { return nil }
        return update
    }

    var isRunning: Bool {
        if case .running = runState { return true }
        return false
    }

    static var folder: URL {
        let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Updates", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // MARK: Launch

    /// On launch: confirm a finished update once, clean up, and check if due.
    /// Returns true when it showed "Updated to build N".
    @discardableResult
    func launch(toasts: ToastCenter) -> Bool {
        logDot(source: "cache")
        let pending = defaults.integer(forKey: Keys.pendingBuild)
        let installed = UpdateRules.installedBuild
        var updated = false
        if pending > 0, installed >= pending {
            defaults.removeObject(forKey: Keys.pendingBuild)
            try? FileManager.default.removeItem(at: Self.folder)
            toasts.show("Updated to build \(installed)", kind: .success)
            AppLog.info("update: now running build \(installed)")
            updated = true
        }
        Task { await checkIfDue() }
        return updated
    }

    /// Quiet background check on launch and on every return to the foreground, at most once per
    /// `UpdateRules.checkInterval`, unless automatic checks are turned off in Settings.
    func checkIfDue(now: Date = Date()) async {
        guard SettingsKeys.bool(Keys.autoCheck, default: true), checkTask == nil else { return }
        let last = defaults.double(forKey: Keys.lastCheck)
        guard now.timeIntervalSince1970 - last >= UpdateRules.checkInterval else { return }
        defaults.set(now.timeIntervalSince1970, forKey: Keys.lastCheck)
        await check(quiet: true)
    }

    // MARK: Check

    /// `quiet` (background) keeps the current result on screen while it runs, so the Home card and
    /// Settings row don't flicker; a failed quiet check keeps a previous result.
    ///
    /// Only one check runs at a time, in its own task (closing the sheet doesn't cancel it). A
    /// second caller — e.g. the update sheet opening during a background check — waits for that
    /// check's result instead of returning early.
    func check(quiet: Bool = false) async {
        if let running = checkTask {
            if !quiet, !Self.hasResult(checkState) { checkState = .checking }
            AppLog.info("update: check already running\(quiet ? "" : "; the sheet waits for it")")
            await running.value
            return
        }
        let task = Task { await self.performCheck(quiet: quiet) }
        checkTask = task
        await task.value
        checkTask = nil
    }

    private static func hasResult(_ state: CheckState) -> Bool {
        switch state {
        case .available, .upToDate: return true
        default: return false
        }
    }

    private func performCheck(quiet: Bool) async {
        let hasResult = Self.hasResult(checkState)
        AppLog.info("update: check started (\(quiet ? "background" : "manual"), installed \(installedBuild), saved latest \(cache.map { String($0.latestBuild) } ?? "none"))")
        if !quiet || !hasResult { checkState = .checking }
        let keepOnFailure = quiet && hasResult ? checkState : nil
        do {
            let release = try await fetchRelease()
            guard let manifestAsset = release.assets.first(where: { $0.name == UpdateRules.manifestName }),
                  UpdateRules.isTrustedDownload(manifestAsset.downloadURL) else {
                // Releases from before the updater have no update.json: nothing to offer.
                finishCheck(.upToDate(Date()))
                return
            }
            let manifest = try await fetchManifest(manifestAsset.downloadURL)
            if let update = try UpdateRules.update(release: release, manifest: manifest, installedBuild: installedBuild) {
                guard UpdateRules.osSatisfies(manifest.minimumOS) else {
                    finishCheck(.failed("Build \(update.build) needs iOS \(manifest.minimumOS) or later."))
                    return
                }
                finishCheck(.available(update))
                AppLog.info("update: build \(update.build) available (installed \(installedBuild))")
            } else {
                finishCheck(.upToDate(Date()))
                AppLog.info("update: up to date (installed \(installedBuild), latest \(manifest.build))")
            }
        } catch {
            let message = (error as? UpdateError)?.localizedDescription ?? UpdateError.network(error.localizedDescription).localizedDescription
            AppLog.error("update: check failed\(quiet ? " (background)" : ""): \(message)")
            if let keepOnFailure {
                checkState = keepOnFailure
            } else {
                finishCheck(.failed(message))
            }
            logDot(source: "check failed (saved check kept)")
        }
    }

    private func finishCheck(_ state: CheckState) {
        checkState = state
        defaults.set(Date().timeIntervalSince1970, forKey: Keys.lastCheck)
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        let updated = UpdateDotRules.cache(after: state, previous: cache, installedBuild: installedBuild,
                                           installedVersion: version, now: Date())
        if updated != cache {
            cache = updated
            UpdateDotRules.save(updated, to: defaults)
        }
        if case .failed = state {} else { logDot(source: "check") }
    }

    private var cachedReleaseURL: URL { Self.folder.appendingPathComponent("latest-release.json") }

    private func fetchRelease() async throws -> GitHubRelease {
        var request = URLRequest(url: UpdateRules.releaseAPI, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("CertSigner-Updater", forHTTPHeaderField: "User-Agent")
        let cached = try? Data(contentsOf: cachedReleaseURL)
        if cached != nil, let etag = defaults.string(forKey: Keys.etag) {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let body: Data
        switch status {
        case 200:
            body = data
            try? data.write(to: cachedReleaseURL, options: .atomic)
            if let etag = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "ETag") { defaults.set(etag, forKey: Keys.etag) }
        case 304:
            guard let cached else { throw UpdateError.network("GitHub sent no data.") }
            body = cached
        case 403, 429:
            throw UpdateError.network("GitHub is limiting requests right now. Try again later.")
        case 404:
            throw UpdateError.network("No release is published yet.")
        default:
            throw UpdateError.network("GitHub answered \(status).")
        }
        do {
            return try JSONDecoder().decode(GitHubRelease.self, from: body)
        } catch {
            throw UpdateError.invalidRelease("unreadable release information")
        }
    }

    private func fetchManifest(_ url: URL) async throws -> ReleaseManifest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("CertSigner-Updater", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count < 256 * 1024 else {
            throw UpdateError.invalidRelease("update.json couldn't be downloaded")
        }
        do {
            return try JSONDecoder().decode(ReleaseManifest.self, from: data)
        } catch {
            throw UpdateError.invalidRelease("unreadable update.json")
        }
    }

    // MARK: Skip

    func skip(_ update: AvailableUpdate) {
        skippedBuild = update.build
        defaults.set(update.build, forKey: Keys.skippedBuild)
        logDot(source: "skip")
    }

    // MARK: Plan

    /// Picks the certificate and runs the pre-update checks.
    func plan(certificates: CertificateStore, udid: String, preferredID: UUID? = nil) async -> UpdatePlan {
        let running = RunningSignature.current()
        var candidates: [UpdateCertificateMatcher.Candidate] = []
        for certificate in certificates.certificates {
            let der = await certificateDER(certificate, store: certificates)
            let signedThisCopy = der.map { running.certificates.contains($0) } ?? false
            candidates.append(.init(id: certificate.id, teamID: certificate.profile?.teamID,
                                    signedThisCopy: signedThisCopy,
                                    usable: Self.checks(for: certificate, running: running, udid: udid).allSatisfy { $0.passed != false },
                                    isActive: certificate.id == certificates.activeID,
                                    expires: certificate.expirationDate))
        }
        // The user's pick on the sheet wins (its checks still apply); otherwise the best match.
        let chosen = preferredID.flatMap { id in certificates.certificates.first { $0.id == id } }
        let picked = chosen ?? UpdateCertificateMatcher.pick(candidates, runningTeam: running.teamID)
            .flatMap { pick in certificates.certificates.first { $0.id == pick.id } }

        guard let picked else {
            let team = running.teamName.map { "\($0) (\(running.teamID ?? ""))" } ?? running.teamID
            let detail = certificates.certificates.isEmpty
                ? "Add your certificate in Settings → Certificates first."
                : "None of your certificates is from \(team ?? "the team that signed CertSigner"). iOS only updates an app with a certificate from the same team. Import that certificate in Settings → Certificates."
            return UpdatePlan(certificate: nil, running: running,
                              checks: [.init(id: "certificate", title: "Certificate from the same team", detail: detail, passed: false)])
        }
        var checks = Self.checks(for: picked, running: running, udid: udid)
        if running.teamID == nil {
            checks.insert(.init(id: "team", title: "Same team as this copy",
                                detail: "Couldn't read how this copy of CertSigner was signed.", passed: nil), at: 0)
        }
        return UpdatePlan(certificate: picked, running: running, checks: checks)
    }

    private func certificateDER(_ certificate: Certificate, store: CertificateStore) async -> Data? {
        guard let data = try? Data(contentsOf: store.p12URL(for: certificate.id)),
              let password = store.password(for: certificate.id) else { return nil }
        let outcome = await Task.detached(priority: .userInitiated) { P12Inspector.inspect(data: data, password: password) }.value
        if case .valid(let der, _) = outcome { return der }
        return nil
    }

    static func checks(for certificate: Certificate, running: RunningSignature, udid: String, now: Date = Date()) -> [UpdatePlan.Check] {
        var checks: [UpdatePlan.Check] = []
        let profile = certificate.profile
        if let team = running.teamID {
            let same = profile?.teamID == team
            checks.append(.init(id: "team", title: "Same team as this copy",
                                detail: same ? "Team \(team): iOS updates CertSigner in place and keeps its data."
                                             : "This copy is from team \(team); the certificate is from \(profile?.teamID ?? "an unknown team"). iOS would refuse the update.",
                                passed: same))
        }
        let certificateExpiry = certificate.record.signingCertificate?.notAfter
        let certificateOK = certificateExpiry.map { $0 > now }
        checks.append(.init(id: "certificate", title: "Certificate valid",
                            detail: certificateExpiry.map { certificateOK == true ? "Expires \($0.formatted(date: .abbreviated, time: .omitted))." : "Expired on \($0.formatted(date: .abbreviated, time: .omitted)). Import a renewed certificate." }
                                ?? "Its expiry couldn't be read.",
                            passed: certificateOK))
        let profileExpired = profile?.isExpired(now: now)
        checks.append(.init(id: "profile", title: "Provisioning profile valid",
                            detail: profile?.expirationDate.map { profileExpired == true ? "Expired on \($0.formatted(date: .abbreviated, time: .omitted)). Import a renewed profile." : "Expires \($0.formatted(date: .abbreviated, time: .omitted))." }
                                ?? "The profile couldn't be read.",
                            passed: profile == nil ? Optional(false) : profileExpired.map { !$0 }))
        checks.append(.init(id: "pair", title: "Certificate is in the profile",
                            detail: certificate.record.matchesProfile == false ? "This .p12 isn't listed in its profile, so iOS would reject the update." : "The .p12 and profile belong together.",
                            passed: certificate.record.matchesProfile.map { $0 }))
        let pattern = profile?.bundleIDPattern ?? "*"
        let allowed = SigningValidator.bundleID(running.bundleID, matches: pattern)
        checks.append(.init(id: "bundle", title: "Keeps bundle ID \(running.bundleID)",
                            detail: allowed ? "The profile's App ID (\(pattern)) allows it, so iOS treats this as an update."
                                            : "The profile's App ID is \(pattern), which doesn't allow \(running.bundleID). Use the profile CertSigner was installed with.",
                            passed: allowed))
        checks.append(.init(id: "password", title: "Password saved",
                            detail: certificate.hasPassword ? "Stored in the Keychain." : "No .p12 password is saved in the Keychain for this certificate. Open it in Settings → Certificates and enter the password.",
                            passed: certificate.hasPassword))
        if !udid.isEmpty, let profile {
            let listed = profile.containsDevice(udid)
            checks.append(.init(id: "device", title: "This iPhone is in the profile",
                                detail: listed == false ? "Your UDID isn't in this profile, so iOS would refuse to install." : "Your UDID is listed (or the profile covers all devices).",
                                passed: listed))
        }
        return checks
    }

    // MARK: Run

    func start(_ update: AvailableUpdate, plan: UpdatePlan, certificates: CertificateStore,
               serverCertificates: ServerCertificateStore, method: InstallMethod, paleraFallback: Bool) {
        guard !isRunning, runState != .installing, plan.canUpdate, let certificate = plan.certificate else { return }
        // Reserve the run now, so a second tap can't start another one.
        let attempt = UUID()
        runAttempt = attempt
        runUpdate = update
        stageProgress = UpdateStageProgress()
        logFileURL = nil
        log = []
        runState = .running(.download, 0)
        let previous = runTask
        let previousWasCancelled = cancelledRunPending
        cancelledRunPending = false
        runTask = Task { [weak self] in
            if let previous {
                if previousWasCancelled { self?.note("Waiting for the cancelled attempt to stop…") }
                await previous.value
            }
            guard let self, self.owns(attempt), !Task.isCancelled else { return }
            await self.run(update, plan: plan, certificate: certificate, certificates: certificates,
                           serverCertificates: serverCertificates, method: method, paleraFallback: paleraFallback,
                           attempt: attempt)
        }
    }

    func cancel() {
        runTask?.cancel()
        if runTask != nil { cancelledRunPending = true }
        runAttempt = nil
        if isRunning { runState = .idle }
    }

    private func owns(_ attempt: UUID) -> Bool { runAttempt == attempt }

    /// Thrown inside a run that was cancelled or replaced: it stops without changing anything.
    private struct Superseded: Error {}

    private func checkStillOwned(_ attempt: UUID) throws {
        guard owns(attempt), !Task.isCancelled else { throw Superseded() }
    }

    /// What a run needs from outside, so tests can drive it step by step (the app uses `.live`).
    struct InstallRequest {
        let serverCertificates: ServerCertificateStore
        let method: InstallMethod
        let paleraFallback: Bool
        let signingTeamID: String?
    }

    struct RunSteps {
        /// Downloads the IPA to a temporary file (progress: received, expected bytes).
        var download: (URL, @escaping (String) -> Void, @escaping FileDownloader.ProgressHandler) async throws -> URL
        /// Size, SHA-256, bundle ID and build of the IPA, off the main actor.
        var verify: (URL, ReleaseManifest) async throws -> Void
        var password: @MainActor (CertificateStore, UUID) -> String?
        /// Signs off the main actor; `emit` may be called on any thread.
        var sign: (SigningInput, @escaping @Sendable (SigningEvent) -> Void) async throws -> SigningOutput
        var install: @MainActor (SignedApp, URL, InstallRequest) async -> Void
        /// Reports every install-session change as (the session's app id, its phase).
        var observeInstalls: @MainActor (@escaping @MainActor (UUID?, InstallPhase) -> Void) -> AnyCancellable?

        static let live = RunSteps(
            download: { url, log, progress in
                let downloader = FileDownloader(log: log, onProgress: progress)
                return try await withTaskCancellationHandler {
                    try await downloader.start(url)
                } onCancel: {
                    downloader.cancel()
                }
            },
            verify: { ipa, manifest in try await UpdateRules.verifyInBackground(ipa: ipa, against: manifest) },
            password: { certificates, id in certificates.password(for: id) },
            sign: { input, emit in
                try await Task.detached(priority: .userInitiated) { try SigningWorker.run(input, emit: emit) }.value
            },
            install: { app, ipa, request in
                await InstallSession.shared.start(app: app, ipaURL: ipa, iconURL: nil, method: request.method,
                                                  certificates: request.serverCertificates,
                                                  signingTeamID: request.signingTeamID, paleraFallback: request.paleraFallback)
            },
            observeInstalls: { handler in
                // The pair is captured at the change; the handler runs on the main actor after it.
                InstallSession.shared.changes.sink { change in
                    Task { @MainActor in handler(change.appID, change.phase) }
                }
            }
        )
    }

    /// Back to the start after a failure or a finished hand-off (not while running).
    func resetRun() {
        guard !isRunning else { return }
        runState = .idle
    }

    private func note(_ text: String, error: Bool = false) {
        log.append(LogLine(text: text, isError: error))
        if error { AppLog.error("update: \(text)") } else { AppLog.info("update: \(text)") }
    }

    /// One update run. Every state change happens on the main actor between awaits, and after
    /// every await the run checks it still owns the update (`owns(attempt)`), so a cancelled run
    /// that is still finishing can't touch the UI, the signed file or the install.
    private func run(_ update: AvailableUpdate, plan: UpdatePlan, certificate: Certificate, certificates: CertificateStore,
                     serverCertificates: ServerCertificateStore, method: InstallMethod, paleraFallback: Bool,
                     attempt: UUID) async {
        let folder = Self.folder.appendingPathComponent("\(update.build)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let downloaded = folder.appendingPathComponent(UpdateRules.assetName)
        let signedName = "CertSigner-\(update.build)-\(certificate.id.uuidString.prefix(8)).ipa"
        let signed = folder.appendingPathComponent(signedName)
        var stage = Stage.download
        note("Updating build \(UpdateRules.installedBuild) → \(update.build) with \(certificate.nickname)")

        do {
            // 1. Download (reused when an earlier attempt already verified it). Verification
            //    reads and hashes the whole IPA, so it runs off the main actor.
            var cached = false
            if FileManager.default.fileExists(atPath: downloaded.path) {
                runState = .running(.verify, 0)
                cached = (try? await steps.verify(downloaded, update.manifest)) != nil
            }
            try checkStillOwned(attempt)
            if cached {
                note("Using the build \(update.build) download from the last attempt")
            } else {
                runState = .running(.download, 0)
                note("Downloading \(update.ipaURL.absoluteString)")
                let total = Double(update.manifest.ipa.size)
                let temp: URL
                do {
                    temp = try await steps.download(update.ipaURL, { [weak self] line in
                        Task { @MainActor in
                            guard let self, self.owns(attempt) else { return }
                            self.note(line)
                        }
                    }, { [weak self] received, expected in
                        let whole = expected.flatMap { $0 > 0 ? Double($0) : nil } ?? total
                        let fraction = whole > 0 ? min(1, Double(received) / whole) : 0
                        Task { @MainActor in
                            guard let self, self.owns(attempt), case .running(.download, _) = self.runState else { return }
                            self.advanceProgress(.progress(fraction), stage: .download)
                        }
                    })
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    try checkStillOwned(attempt)
                    throw UpdateError.download(error.localizedDescription)
                }
                // The downloader hands over a temporary file this run owns until it's in the
                // update cache: delete it on every way out before that (e.g. Cancel won the race).
                do {
                    try checkStillOwned(attempt)
                    try? FileManager.default.removeItem(at: downloaded)
                    try FileManager.default.moveItem(at: temp, to: downloaded)
                } catch {
                    try? FileManager.default.removeItem(at: temp)
                    throw error
                }

                // 2. Verify.
                stage = .verify
                runState = .running(.verify, 0)
                do {
                    try await steps.verify(downloaded, update.manifest)
                } catch {
                    try checkStillOwned(attempt)
                    throw error
                }
                try checkStillOwned(attempt)
                note("Verified: \(update.manifest.ipa.size) bytes, SHA-256 \(update.manifest.ipa.sha256.prefix(12))…, build \(update.build)")
            }

            // 3. Sign with the same function, inputs and settings as a normal signing job
            //    (SigningInput.make + SigningWorker.run), keeping this copy's bundle ID.
            //    Every attempt starts clean: no signed copy or partial file from an earlier try.
            stage = .sign
            stageProgress = UpdateStageProgress()
            runState = .running(.sign, 0)
            let partial = signed.appendingPathExtension("partial")
            try? FileManager.default.removeItem(at: signed)
            try? FileManager.default.removeItem(at: partial)
            Self.removeStaleSigningFolders()

            let password = steps.password(certificates, certificate.id)
            let ipaMeta = await Task.detached(priority: .userInitiated) { try? IPAInspector.inspect(downloaded) }.value
            try checkStillOwned(attempt)
            let options = Self.signingOptions(for: plan.running, ipaBundleID: ipaMeta?.bundleID ?? UpdateRules.bundleID)
            logSigningSetup(update: update, plan: plan, certificate: certificate, certificates: certificates,
                            ipaMeta: ipaMeta, options: options, password: password, ipa: downloaded, output: partial)
            guard let password, !password.isEmpty else {
                throw UpdateError.notReady("No .p12 password is saved in the Keychain for \(certificate.nickname). Open it in Settings → Certificates, enter the password, then try again.")
            }
            let input = SigningInput.make(certificate: certificate, p12URL: certificates.p12URL(for: certificate.id),
                                          profileURL: certificates.profileURL(for: certificate.id), password: password,
                                          ipa: downloaded, options: options, output: partial)
            let zsignLines = LineCollector()
            let output: SigningOutput
            do {
                // Consume in emission order. A separate Task for every callback could deliver
                // estimated samples before their step or append old lines after the handoff.
                var continuation: AsyncStream<SigningEvent>.Continuation?
                let stream = AsyncStream<SigningEvent> { continuation = $0 }
                let sink = continuation
                let consumer = Task { @MainActor in
                    for await event in stream {
                        guard self.owns(attempt) else { return }
                        self.handle(event)
                    }
                }
                do {
                    output = try await steps.sign(input) { event in
                        if let entry = event.logEntry { zsignLines.add(entry.text, isError: entry.isError) }
                        _ = sink?.yield(event)
                    }
                } catch {
                    sink?.finish()
                    await consumer.value
                    throw error
                }
                sink?.finish()
                await consumer.value
            } catch {
                // A cancelled attempt's partial file may already belong to the next attempt.
                guard owns(attempt) else { throw Superseded() }
                try? FileManager.default.removeItem(at: partial)
                let explained = Self.explainSigningFailure(error, lines: zsignLines.items)
                throw UpdateError.signing("\(explained.cause) \(explained.fix)")
            }
            // Cancelled while zsign was running: never publish this attempt's output.
            try checkStillOwned(attempt)
            guard output.bundleID == plan.running.bundleID else {
                try? FileManager.default.removeItem(at: partial)
                throw UpdateError.signing("The bundle ID came out as \(output.bundleID) instead of \(plan.running.bundleID), so iOS would install a second app instead of updating this one.")
            }
            try FileManager.default.moveItem(at: partial, to: signed)
            note("Signed as \(output.bundleID)")

            // 4. Install through the shared install session (the user confirms the iOS prompt).
            stage = .install
            defaults.set(update.build, forKey: Keys.pendingBuild)
            let size = (try? FileManager.default.attributesOfItem(atPath: signed.path)[.size] as? NSNumber)?.int64Value ?? 0
            let installID = UUID()
            // Tracked before the hand-off: the install session can fail while setting up.
            runState = .installing
            installingBuild = update.build
            trackedInstallAppID = installID
            trackedInstallReachedIOS = false
            trackedInstallSeen = false
            lastRunBuild = update.build
            let app = SignedApp(id: installID, name: plan.running.displayName, bundleID: plan.running.bundleID,
                                version: "\(update.manifest.version) (\(update.build))", signedAt: Date(),
                                certificateID: certificate.id, certificateName: certificate.nickname,
                                expiresAt: certificate.expirationDate, fileName: signed.lastPathComponent,
                                iconFileName: nil, size: size, sourceAppID: nil)
            await steps.install(app, signed, InstallRequest(serverCertificates: serverCertificates, method: method,
                                                            paleraFallback: paleraFallback,
                                                            signingTeamID: certificate.profile?.teamID))
        } catch is CancellationError, is Superseded {
            // Cancelled (or replaced by a newer attempt): leave no half-signed file behind and,
            // unless a newer attempt owns the update now, show the idle state.
            try? FileManager.default.removeItem(at: signed.appendingPathExtension("partial"))
            guard owns(attempt) else { return }
            runState = .idle
        } catch {
            guard owns(attempt) else { return }
            let message = (error as? UpdateError)?.localizedDescription ?? error.localizedDescription
            note(message, error: true)
            if stage == .verify { try? FileManager.default.removeItem(at: downloaded) }
            runState = .failed(stage, message)
            Haptics.error()
        }
        if owns(attempt) { saveLog(build: update.build) }
    }

    // MARK: Signing helpers

    /// The options the update is signed with (tests sign the release IPA with exactly these):
    /// Compatibility (the IPA's own bundle ID, nothing rewritten) when this copy uses the IPA's
    /// bundle ID; otherwise Strict with this copy's bundle ID, so iOS replaces the installed app.
    nonisolated static func signingOptions(for running: RunningSignature, ipaBundleID: String = UpdateRules.bundleID) -> SigningOptions {
        if running.bundleID == ipaBundleID {
            return SigningOptions(mode: .compatibility)
        }
        return SigningOptions(bundleID: running.bundleID, mode: .strict)
    }

    /// Signing folders from attempts that never finished (the app was closed mid-signing).
    private static func removeStaleSigningFolders() {
        let fm = FileManager.default
        let temp = fm.temporaryDirectory
        let cutoff = Date().addingTimeInterval(-15 * 60)
        for url in (try? fm.contentsOfDirectory(at: temp, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        where url.lastPathComponent.hasPrefix("Signing-") {
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            if modified < cutoff { try? fm.removeItem(at: url) }
        }
    }

    /// Everything that decides the signing result, written to the update log before zsign runs.
    private func logSigningSetup(update: AvailableUpdate, plan: UpdatePlan, certificate: Certificate,
                                 certificates: CertificateStore, ipaMeta: IPAMetadata?, options: SigningOptions,
                                 password: String?, ipa: URL, output: URL) {
        func day(_ date: Date?) -> String { date.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? "unknown" }
        let summary = certificate.record.signingCertificate
        let profile = certificate.profile
        note("— Update signing setup —")
        note("Certificate: \(certificate.nickname) [\(certificate.id.uuidString.prefix(8))], \(summary?.commonName ?? "name unknown"), expires \(day(summary?.notAfter))")
        if let profile {
            note("Profile: \(profile.name) (\(profile.uuid)), team \(profile.teamID), App ID \(profile.applicationIdentifier), expires \(day(profile.expirationDate)), get-task-allow \(profile.getTaskAllow ? "yes" : "no")")
        } else {
            note("Profile: couldn't be read", error: true)
        }
        note(".p12 listed in the profile: \(certificate.record.matchesProfile.map { $0 ? "yes" : "no" } ?? "unknown")")
        note("New IPA: \(ipaMeta?.bundleID ?? "unreadable") build \(ipaMeta?.build ?? "?") (release build \(update.build))")
        note("Installed app: \(plan.running.bundleID), team \(plan.running.teamID ?? "unknown")")
        note("Signing mode: \(options.effectiveMode.title); bundle ID \(options.trimmedBundleID.isEmpty ? "kept from the IPA" : "→ " + options.trimmedBundleID)")
        if let password {
            note(password.isEmpty ? "Password: found in the Keychain but empty" : "Password: found in the Keychain (\(password.count) characters)",
                 error: password.isEmpty)
        } else {
            note("Password: not found in the Keychain", error: true)
        }
        note("Paths: IPA \(ipa.path)")
        note("       .p12 \(certificates.p12URL(for: certificate.id).path) (\(FileManager.default.fileExists(atPath: certificates.p12URL(for: certificate.id).path) ? "present" : "missing"))")
        note("       profile \(certificates.profileURL(for: certificate.id).path)")
        note("       output \(output.path); work folder \(FileManager.default.temporaryDirectory.path)Signing-…")
    }

    /// Plain-words cause and fix for a failed signing, from the error and zsign's own lines.
    nonisolated static func explainSigningFailure(_ error: Error, lines: [(text: String, isError: Bool)]) -> (cause: String, fix: String) {
        let message = error.localizedDescription
        let zsign = lines.map(\.text).filter { $0.contains(">>>") || $0.lowercased().contains("error") || $0.lowercased().contains("failed") }
        let first = zsign.first.map { $0.replacingOccurrences(of: ">>>", with: "").trimmingCharacters(in: .whitespaces) }
        let detail = zsign.joined(separator: " ").lowercased()
        if message.contains("Couldn't load the certificate") || detail.contains("p12") && detail.contains("password") {
            return ("zsign couldn't open the .p12 with the saved password.",
                    "Re-enter the password in the certificate's details (Settings → Certificates), then try again.")
        }
        if detail.contains("free space of loadcommands") || detail.contains("enough codesignature space") || detail.contains("codesignature segment") {
            return ("The new build's program has no room for a signature (\(first ?? "zsign")).",
                    "This is a CertSigner build problem, not your certificate. Share the log with the developer; the web installer or another signer can update meanwhile.")
        }
        if detail.contains("bundleexecute") || detail.contains("non-mach-o") {
            return ("zsign couldn't open one of the app's program files for signing (\(first ?? "zsign")).",
                    "Try again. If it keeps failing, share the log: the file may be read-only or damaged in this build.")
        }
        if detail.contains("app folder") || detail.contains("info.plist") {
            return ("The downloaded app couldn't be read (\(first ?? "zsign")).", "Try again; the update is downloaded again from the start.")
        }
        if case SigningError.unzip = error {
            return ("The downloaded IPA couldn't be unpacked.", "Try again; the update is downloaded again from the start.")
        }
        if case SigningError.package = error {
            return ("The signed app couldn't be saved (\(message)).", "Free some storage, then try again.")
        }
        if let first {
            return ("zsign stopped: \(first).", "Share the log below if Try Again doesn't help.")
        }
        return ("\(message).", "Share the log below if Try Again doesn't help.")
    }

    /// The last update's log, for Share Log.
    @Published private(set) var logFileURL: URL?

    private func saveLog(build: Int) {
        let url = SigningLogStore.folder.appendingPathComponent("update-build-\(build).log")
        var text = "CertSigner update log (build \(UpdateRules.installedBuild) → \(build))\n"
        text += "Date: \(Date().formatted(date: .abbreviated, time: .standard))\n\n"
        text += log.map { ($0.isError ? "[error] " : "") + $0.text }.joined(separator: "\n") + "\n"
        if (try? Data(text.utf8).write(to: url, options: .atomic)) != nil { logFileURL = url }
    }

    private func advanceProgress(_ event: SigningEvent, stage: Stage) {
        guard case .running(let current, let value) = runState, current == stage else { return }
        var next = stageProgress
        next.receive(event, at: ProcessInfo.processInfo.systemUptime)
        guard next != stageProgress else { return }
        stageProgress = next
        if next.curve.target != value { runState = .running(stage, next.curve.target) }
    }

    private func handle(_ event: SigningEvent) {
        switch event {
        case .step, .progress: advanceProgress(event, stage: .sign)
        case .log(let text, let isError), .signerLog(let text, let isError):
            log.append(LogLine(text: text, isError: isError))
        }
    }
}
