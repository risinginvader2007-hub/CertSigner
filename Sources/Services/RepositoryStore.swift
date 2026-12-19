import Foundation
import SwiftUI

/// Live state of an IPA being downloaded from a source.
struct RepoDownload: Equatable {
    let attempt = UUID()
    private(set) var curve = ProgressCurve(fraction: 0, at: 0)

    init(expected: Int64?) { self.expected = expected }
    var received: Int64 = 0
    var expected: Int64?
    /// True once the file is on disk and being imported into the library.
    var importing = false
    var startedAt = Date()

    /// Average speed since the start, in bytes per second (steady, unlike an instantaneous rate).
    var bytesPerSecond: Double? {
        let elapsed = Date().timeIntervalSince(startedAt)
        guard elapsed > 0.5, received > 0 else { return nil }
        return Double(received) / elapsed
    }

    var progress: Double? {
        guard let expected, expected > 0 else { return nil }
        return min(0.99, max(0, Double(received) / Double(expected)))
    }

    mutating func receive(_ bytes: Int64, expected total: Int64?, for id: UUID, at time: TimeInterval) {
        guard id == attempt, !importing, bytes >= received else { return }
        received = bytes
        if let total, total > 0 { expected = total }
        if let progress {
            // A corrected response length supersedes a source's advertised size.
            if progress < curve.target { curve = ProgressCurve(fraction: progress, at: time) }
            curve.retarget(to: progress, at: time)
        }
    }
}

/// Why the last download of an app stopped, until it is tried again.
struct RepoDownloadFailure: Equatable {
    let version: RepoVersion
    let received: Int64
    let reason: String
    let signAndInstall: Bool
}

/// An app together with the source that lists it.
struct SourceEntry: Identifiable {
    let repo: Repository
    let app: RepoApp
    var id: String { "\(repo.id.uuidString)|\(app.id)" }
}

/// Sources (repositories) the user added, persisted to Documents/Sources/sources.json,
/// plus downloads of their apps into the import → review → sign → install flow.
@MainActor
final class RepositoryStore: ObservableObject {
    @Published private(set) var repositories: [Repository] = []
    @Published private(set) var refreshing: Set<UUID> = []
    /// Keyed by `downloadKey(repoID:app:)`.
    @Published private(set) var downloads: [String: RepoDownload] = [:]

    /// Keyed like `downloads`. Not saved: a new launch starts clean.
    @Published private(set) var failures: [String: RepoDownloadFailure] = [:]

    private var downloadTasks: [String: Task<Void, Never>] = [:]
    /// One running refresh per source, owned by the store (app lifetime) so leaving or redrawing
    /// a screen can never cancel it. A second request for the same source reuses the running one.
    private var refreshTasks: [UUID: Task<Void, Never>] = [:]
    private var lastAutoRefresh: Date?
    private let index: IndexFile<Repository>
    private let fetcher: SourceFetcher

    init(documents: URL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0], refreshesOnLaunch: Bool = true,
         fetcher: SourceFetcher = SourceFetcher()) {
        self.fetcher = fetcher
        let folder = documents.appendingPathComponent("Sources", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        index = IndexFile(url: folder.appendingPathComponent("sources.json"))
        let saved = index.load() ?? []
        StorageReports.shared.loaded("sources", index)
        repositories = saved.map { repo in
            // Older builds stored a cancelled fetch as an error; that was never a real failure.
            var repo = repo
            if let error = repo.lastError, Self.looksLikeCancellation(error) { repo.lastError = nil }
            // ... and the full address of a failed request, which can hold a token.
            if repo.lastErrorDetail?.contains("://") == true { repo.lastErrorDetail = nil }
            // Older builds saved one app per version entry (shown as identical rows). Merge them now,
            // so it is right even when the next refresh answers "not modified".
            let merged = RepositoryParser.merge(repo.apps)
            if merged.apps.count != repo.apps.count {
                AppLog.info("Source \(repo.name): \(repo.apps.count) saved entries → \(merged.apps.count) apps")
            }
            repo.apps = merged.apps
            return repo
        }
        guard refreshesOnLaunch else { return }
        // Refresh on launch, independent of any screen.
        Task { @MainActor [weak self] in self?.refreshIfStale() }
    }

    var allApps: [SourceEntry] {
        repositories.flatMap { repo in repo.apps.map { SourceEntry(repo: repo, app: $0) } }
    }

    func repository(_ id: UUID) -> Repository? {
        repositories.first { $0.id == id }
    }

    // MARK: Add / remove

    /// The saved source this address belongs to.
    func existing(_ url: URL) -> Repository? {
        let key = SourceAddress.key(url)
        return repositories.first { $0.keys.contains(key) }
    }

    /// Adds one source by its address.
    @discardableResult
    func add(_ input: String, animation: Animation? = nil) async throws -> Repository {
        let url = try SourceAddress.url(input)
        if let existing = existing(url) { throw RepositoryError.duplicate(existing.name) }
        let checked = try await check(url)
        try Task.checkCancellation()
        // Added meanwhile (e.g. tapped twice while the first fetch was running), or it led to one that is here: never twice.
        guard let repo = try add([checked], animation: animation).first else {
            throw RepositoryError.duplicate((existing(url) ?? existing(checked.final))?.name ?? checked.parsed.name)
        }
        return repo
    }

    /// Asks an address for its list of apps. Saves nothing.
    func check(_ url: URL) async throws -> CheckedSource {
        guard case .fresh(let parsed, _, _, let final) = try await fetch(url, etag: nil, lastModified: nil) else {
            throw RepositoryError.http(304)
        }
        AppLog.info("Source \(parsed.name): \(parsed.rawEntries) raw entries → \(parsed.apps.count) apps "
                    + "(\(parsed.duplicatesRemoved) exact duplicate versions removed)")
        guard !parsed.apps.isEmpty else { throw RepositoryError.noApps }
        return CheckedSource(url: url, final: final, parsed: parsed)
    }

    /// Saves checked sources with one write: all of them, or, when it fails, none. Returns the ones that
    /// were really added; one that is here already is left out.
    @discardableResult
    func add(_ checked: [CheckedSource], animation: Animation? = nil) throws -> [Repository] {
        var keys = repositories.reduce(into: Set<String>()) { $0.formUnion($1.keys) }, new: [Repository] = []
        for source in checked {
            let repo = Repository(
                id: UUID(), url: source.url, name: source.parsed.name, subtitle: source.parsed.subtitle, iconURL: source.parsed.iconURL,
                website: source.parsed.website, apps: source.parsed.apps, lastUpdated: Date(), lastError: nil, dateAdded: Date(),
                finalURL: Self.other(source.final, than: source.url)
            )
            guard keys.isDisjoint(with: repo.keys) else { continue }
            keys.formUnion(repo.keys)
            new.append(repo)
        }
        guard !new.isEmpty else { return [] }
        // "Added" only once it is written.
        try index.save(repositories + new)
        withAnimation(animation) { repositories += new }
        for repo in new { AppLog.info("Added source \(repo.name) (\(SourceAddress.logged(repo.url))), \(repo.apps.count) apps") }
        return new
    }

    /// An import of one or many addresses that checks with this store's limits and saves into it.
    func newImport(animation: Animation? = nil) -> SourceImport {
        SourceImport(.init(
            check: { [weak self] url in
                guard let self else { throw CancellationError() }
                return try await self.check(url)
            },
            saved: { [weak self] in
                (self?.repositories ?? []).reduce(into: [:]) { names, repo in for key in repo.keys { names[key] = repo.name } }
            },
            save: { [weak self] sources in
                Set(try self?.add(sources, animation: animation).flatMap(\.keys) ?? [])
            }
        ))
    }

    private static func other(_ final: URL, than url: URL) -> URL? { SourceAddress.key(final) == SourceAddress.key(url) ? nil : final }

    func remove(_ id: UUID) {
        guard let index = repositories.firstIndex(where: { $0.id == id }) else { return }
        let repo = repositories[index]
        guard save(repositories.filter { $0.id != id }) else { return }
        for (key, task) in downloadTasks where key.hasPrefix(id.uuidString) { task.cancel() }
        repositories.remove(at: index)
        AppLog.info("Removed source \(repo.name)")
    }

    /// A drag's List offsets are only meaningful for the order that supplied them.
    nonisolated static func canMove(from offsets: IndexSet, to destination: Int,
                                    snapshot: [UUID], current: [UUID], deleting: Bool) -> Bool {
        !deleting && !offsets.isEmpty && snapshot == current && (0...current.count).contains(destination)
            && offsets.allSatisfy { current.indices.contains($0) }
    }

    func move(from offsets: IndexSet, to destination: Int, snapshot: [UUID], deleting: Bool) {
        guard Self.canMove(from: offsets, to: destination, snapshot: snapshot,
                           current: repositories.map(\.id), deleting: deleting) else { return }
        repositories.move(fromOffsets: offsets, toOffset: destination)
        save(repositories)
    }

    // MARK: Refresh

    /// Starts (or reuses) the store-owned refresh for one source and returns its task.
    @discardableResult
    func startRefresh(_ id: UUID) -> Task<Void, Never> {
        if let running = refreshTasks[id] { return running }
        refreshing.insert(id)
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.performRefresh(id)
            self.refreshTasks[id] = nil
            self.refreshing.remove(id)
        }
        refreshTasks[id] = task
        return task
    }

    /// Waits for the source's refresh. Cancelling the caller (pull-to-refresh ending, view going
    /// away) only stops the waiting, never the refresh itself.
    func refresh(_ id: UUID) async {
        await startRefresh(id).value
    }

    /// Refreshes every source in parallel, each with its own status.
    func refreshAll() async {
        lastAutoRefresh = Date()
        let tasks = repositories.map { startRefresh($0.id) }
        await withTaskGroup(of: Void.self) { group in
            for task in tasks {
                group.addTask { await task.value }
            }
        }
    }

    /// Refreshes on launch / first appearance and then at most every 30 minutes. Never blocks the caller.
    func refreshIfStale() {
        if let last = lastAutoRefresh, Date().timeIntervalSince(last) < 30 * 60 { return }
        lastAutoRefresh = Date()
        for repo in repositories { startRefresh(repo.id) }
    }

    private func performRefresh(_ id: UUID) async {
        guard let repo = repository(id) else { return }
        var outcome: FetchOutcome?
        var failure: Error?
        // One try plus one retry after a short pause; a cancelled or failed first attempt retries.
        for attempt in 0..<2 {
            if attempt > 0 { try? await Task.sleep(nanoseconds: 1_500_000_000) }
            do {
                outcome = try await fetch(repo.url, etag: repo.etag, lastModified: repo.lastModified)
                failure = nil
                break
            } catch {
                failure = error
                AppLog.info("Refreshing source \(repo.name): attempt \(attempt + 1) failed: \(Self.reason(for: error))")
                if (error as? RepositoryError)?.isFinal == true { break }
            }
        }
        guard let index = repositories.firstIndex(where: { $0.id == id }) else { return }
        switch outcome {
        case .notModified:
            repositories[index].lastUpdated = Date()
            repositories[index].lastError = nil
            AppLog.info("Source \(repo.name) unchanged (304)")
        case .fresh(let parsed, let etag, let lastModified, let final):
            AppLog.info("Source \(parsed.name): \(parsed.rawEntries) raw entries → \(parsed.apps.count) apps, "
                        + "\(parsed.apps.reduce(0) { $0 + $1.versions.count }) versions "
                        + "(\(parsed.duplicatesRemoved) exact duplicate versions removed)")
            var updated = repositories[index]
            updated.name = parsed.name
            updated.subtitle = parsed.subtitle
            updated.iconURL = parsed.iconURL
            updated.website = parsed.website
            updated.finalURL = Self.other(final, than: repo.url)
            if !parsed.apps.isEmpty { updated.apps = parsed.apps }
            updated.lastUpdated = Date()
            updated.lastError = parsed.apps.isEmpty ? RepositoryError.noApps.localizedDescription : nil
            updated.etag = parsed.apps.isEmpty ? nil : etag
            updated.lastModified = parsed.apps.isEmpty ? nil : lastModified
            repositories[index] = updated
        case nil:
            if let failure, !Self.isCancellation(failure) {
                // Real failure: keep the last good apps, show the reason.
                repositories[index].lastError = Self.reason(for: failure)
                repositories[index].lastErrorDetail = Self.technicalDetail(for: failure)
                AppLog.error("Refreshing source \(repo.name) failed: \(Self.reason(for: failure))")
            }
            // Cancelled twice: no result. Keep the last good data and say nothing.
        }
        save(repositories)
    }

    private enum FetchOutcome {
        case notModified
        case fresh(RepositoryParser.Parsed, etag: String?, lastModified: String?, final: URL)
    }

    private func fetch(_ url: URL, etag: String?, lastModified: String?) async throws -> FetchOutcome {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: SourceLimits.timeout)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        if let lastModified { request.setValue(lastModified, forHTTPHeaderField: "If-Modified-Since") }
        let (data, http) = try await fetcher.load(request)
        if http.statusCode == 304 { return .notModified }
        guard (200..<300).contains(http.statusCode) else { throw RepositoryError.http(http.statusCode) }
        let base = http.url ?? url
        let parsed = try await Task.detached(priority: .userInitiated) {
            try RepositoryParser.parse(data, sourceURL: base)
        }.value
        return .fresh(parsed, etag: http.value(forHTTPHeaderField: "ETag"),
                      lastModified: http.value(forHTTPHeaderField: "Last-Modified"), final: base)
    }

    nonisolated static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let url = error as? URLError, url.code == .cancelled { return true }
        return (error as NSError).domain == NSURLErrorDomain && (error as NSError).code == NSURLErrorCancelled
    }

    nonisolated static func looksLikeCancellation(_ message: String) -> Bool {
        let text = message.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        return text == "cancelled" || text == "canceled" || text.contains("cancellationerror")
    }

    /// Error domain, code, system message and server, for the "Details" disclosure. Never the whole address.
    nonisolated static func technicalDetail(for error: Error) -> String {
        let nsError = error as NSError
        var parts = ["\(nsError.domain) \(nsError.code)", nsError.localizedDescription]
        if let url = (error as? URLError)?.failingURL { parts.append(SourceAddress.logged(url)) }
        return parts.joined(separator: "\n")
    }

    /// The real reason, in plain words.
    nonisolated static func reason(for error: Error) -> String {
        if let url = error as? URLError {
            switch url.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff:
                return "You're offline. Check Wi-Fi or mobile data."
            case .timedOut:
                return "The source didn't respond within 20 seconds."
            case .cannotFindHost, .dnsLookupFailed:
                return "Couldn't find the source's server."
            case .cannotConnectToHost:
                return "Couldn't connect to the source's server."
            case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
                 .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot:
                return "The source's secure connection failed."
            case .badServerResponse, .cannotParseResponse:
                return "The server sent a broken response."
            case .cancelled:
                return "Cancelled"
            default:
                break
            }
        }
        if let repo = error as? RepositoryError {
            if case .notJSON = repo { return "The source didn't return valid JSON." }
            return repo.localizedDescription
        }
        return error.localizedDescription
    }

    // MARK: Downloads

    /// One download per version (nil = the latest).
    nonisolated static func downloadKey(repoID: UUID, app: RepoApp, version: RepoVersion? = nil) -> String {
        "\(repoID.uuidString)|\(app.id)|\((version ?? app.latest).id)"
    }

    func download(repoID: UUID, app: RepoApp, version: RepoVersion? = nil) -> RepoDownload? {
        downloads[Self.downloadKey(repoID: repoID, app: app, version: version)]
    }

    /// Any download of this app running (the detail page's progress card).
    func anyDownload(repoID: UUID, app: RepoApp) -> (version: RepoVersion, state: RepoDownload)? {
        for version in app.versions {
            if let state = download(repoID: repoID, app: app, version: version) { return (version, state) }
        }
        return nil
    }

    func downloadFailure(repoID: UUID, app: RepoApp) -> RepoDownloadFailure? {
        app.versions.lazy.compactMap { self.failures[Self.downloadKey(repoID: repoID, app: app, version: $0)] }.first
    }

    /// Download links the server answered 404 / 410 for in this session.
    @Published private(set) var unavailableLinks: Set<URL> = []

    /// Why a version can't be downloaded, or nil when it can.
    func unavailableReason(_ version: RepoVersion) -> String? {
        guard let url = version.downloadURL else { return "The source lists no download for this version." }
        if url.scheme?.lowercased() != "https" { return "Insecure (http) download link." }
        if unavailableLinks.contains(url) { return "No longer available on the server." }
        return nil
    }

    /// Downloads the IPA, imports it into the library and opens Review & Sign.
    /// `signAndInstall` = queue signing straight away with the defaults, then show the install prompt.
    func get(_ app: RepoApp, version: RepoVersion? = nil, from repo: Repository, signAndInstall: Bool,
             importer: ImportCoordinator, library: LibraryStore, toasts: ToastCenter) {
        let build = version ?? app.latest
        let key = Self.downloadKey(repoID: repo.id, app: app, version: build)
        guard downloads[key] == nil else { return }
        if let reason = unavailableReason(build) {
            toasts.show("\(app.name) \(build.version): \(reason)", kind: .warning)
            return
        }
        guard let link = build.downloadURL else { return }

        let download = RepoDownload(expected: build.size)
        let attempt = download.attempt
        downloads[key] = download
        for version in app.versions { failures[Self.downloadKey(repoID: repo.id, app: app, version: version)] = nil }
        AppLog.info("Downloading \(app.name) \(build.version) from \(repo.name): \(SourceAddress.logged(link))")

        downloadTasks[key] = Task { [weak self] in
            let downloader = FileDownloader(log: { AppLog.info($0) }) { received, expected in
                Task { @MainActor [weak self] in
                    guard let self, self.downloads[key]?.attempt == attempt else { return }
                    self.downloads[key]?.receive(received, expected: expected, for: attempt,
                                                 at: ProcessInfo.processInfo.systemUptime)
                }
            }
            do {
                let file = try await downloader.start(link)
                guard let self, !Task.isCancelled, self.downloads[key]?.attempt == attempt else {
                    try? FileManager.default.removeItem(at: file)
                    self?.finishDownload(key, attempt: attempt)
                    return
                }
                self.downloads[key]?.importing = true
                let safeName = app.name.replacingOccurrences(of: "/", with: "-")
                await importer.importIPA(from: file, name: "\(safeName) \(build.version).ipa", moveSource: true,
                                         quickSign: signAndInstall, installWhenDone: signAndInstall,
                                         library: library, toasts: toasts)
                self.finishDownload(key, attempt: attempt)
            } catch {
                guard let self, self.downloads[key]?.attempt == attempt else { return }
                let received = self.downloads[key]?.received ?? 0
                self.finishDownload(key, attempt: attempt)
                if Task.isCancelled || (error as? URLError)?.code == .cancelled {
                    toasts.show("Download of \(app.name) cancelled.", kind: .info)
                } else if case RepositoryError.http(let code)? = error as? RepositoryError, code == 404 || code == 410 {
                    // The source still lists it, but the file is gone: disable this version's GET.
                    self.unavailableLinks.insert(link)
                    AppLog.error("Download of \(app.name) \(build.version) failed: HTTP \(code), marked unavailable")
                    toasts.show("\(app.name) \(build.version) is no longer available on the server.", kind: .warning)
                } else {
                    AppLog.error("Download of \(app.name) failed: \(error.localizedDescription)")
                    self.failures[key] = RepoDownloadFailure(version: build, received: received,
                                                             reason: RepositoryStore.reason(for: error), signAndInstall: signAndInstall)
                    toasts.show("Couldn\'t download \(app.name). \(RepositoryStore.reason(for: error))", kind: .error)
                }
            }
        }
    }

    func cancelDownload(repoID: UUID, app: RepoApp, version: RepoVersion? = nil, attempt: UUID) {
        let key = Self.downloadKey(repoID: repoID, app: app, version: version)
        guard let download = downloads[key], download.attempt == attempt, !download.importing else { return }
        downloadTasks[key]?.cancel()
        finishDownload(key, attempt: attempt)
        Haptics.impact(.light)
    }

    private func finishDownload(_ key: String, attempt: UUID) {
        guard downloads[key]?.attempt == attempt else { return }
        downloads[key] = nil
        downloadTasks[key] = nil
    }

    // MARK: Persistence

    /// False, and reported, when it couldn't be written.
    @discardableResult
    private func save(_ list: [Repository]) -> Bool {
        do {
            try index.save(list)
            return true
        } catch {
            StorageReports.shared.couldNotSave("sources", error)
            return false
        }
    }
}
