import ImageIO
import SwiftUI

// What every screen about sources shares: an app's row and its Get key, remote pictures, the cover.

// MARK: - App row

/// One app of a source. The row opens its page; the key on the right gets it.
struct SourceAppRow: View {
    let repo: Repository
    let app: RepoApp
    var showsSource = false
    /// Searched text, underlined where it matches.
    var highlight = ""

    @EnvironmentObject private var store: RepositoryStore

    var body: some View {
        HStack(spacing: Space.x3) {
            NavigationLink {
                SourceAppDetailView(repoID: repo.id, appID: app.id)
            } label: {
                AppRow(app.name, detail: Text(details[0]), shorter: Array(details.dropFirst()), highlight: highlight) { side in
                    RemoteIcon(url: app.iconURL, name: app.name, size: side)
                }
            }
            .buttonStyle(RowPressStyle())
            GetButton(repo: repo, app: app)
        }
    }

    private var details: [String] {
        if let reason = store.unavailableReason(app.latest) { return [reason] }
        return Self.details(lead: showsSource ? repo.name : (app.subtitle ?? app.developer), version: app.latest.version,
                            size: app.latest.size?.byteString, versions: app.versions.count)
    }

    /// What a row says about an app, longest first. What is said last is what goes first when there is
    /// no room: the number of versions, then the size.
    static func details(lead: String?, version: String, size: String?, versions: Int) -> [String] {
        let count = versions > 1 ? "\(versions) versions" : nil
        func said(_ parts: String?...) -> String { parts.compactMap { $0 }.joined(separator: ", ") }
        let all = if let lead, !lead.isEmpty {
            [said(lead, size, count), said(lead, size), lead]
        } else {
            [said("Version \(version)", size, count), said(version, size, count), said(version, size), version]
        }
        return all.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }
}

/// App rows with a hairline between them, built as they scroll into view.
struct SourceAppRows: View {
    let entries: [SourceEntry]
    var showsSource = false
    var highlight = ""

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(entries) { entry in
                SourceAppRow(repo: entry.repo, app: entry.app, showsSource: showsSource, highlight: highlight)
                if entry.id != entries.last?.id { PrismHairline().padding(.leading, 57) }
            }
        }
    }
}

// MARK: - Get

/// Get: download, sign with the defaults, show the install prompt. While it downloads the same key
/// shows how far it is and stops it. `version` nil = the latest.
struct GetButton: View {
    let repo: Repository
    let app: RepoApp
    var version: RepoVersion? = nil
    var kind: AppButtonStyle.Kind = .secondary
    var size: AppButtonStyle.Size = .compact

    @EnvironmentObject private var store: RepositoryStore
    @EnvironmentObject private var importer: ImportCoordinator
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var toasts: ToastCenter
    @EnvironmentObject private var certificates: CertificateStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var connectivity = Connectivity.shared

    private var build: RepoVersion { version ?? app.latest }

    var body: some View {
        let download = store.download(repoID: repo.id, app: app, version: build)
        let reason = connectivity.isOffline ? "You\u{2019}re offline" : store.unavailableReason(build)
        Button {
            if let download {
                guard !download.importing else { return }
                store.cancelDownload(repoID: repo.id, app: app, version: build, attempt: download.attempt)
            } else {
                SourceActions.get(app, version: version, from: repo, signAndInstall: true, store: store,
                                  importer: importer, library: library, toasts: toasts, certificates: certificates)
            }
        } label: {
            label(download)
                .monospacedDigit()
                .fixedSize()
                .frame(minWidth: 36)
                .contentTransition(.opacity)
        }
        .buttonStyle(.app(kind, size: size))
        .fixedSize()
        .disabled(download.map(\.importing) ?? (reason != nil))
        .accessibilityLabel(spoken(download))
        .accessibilityHint(download == nil ? (reason ?? "") : "")
        // A download starting, importing or ending; never its byte count.
        .animation(PrismMotion.animation(.selection, reduceMotion: reduceMotion), value: download?.attempt)
        .animation(PrismMotion.animation(.selection, reduceMotion: reduceMotion), value: download?.importing)
    }

    @ViewBuilder
    private func label(_ download: RepoDownload?) -> some View {
        if let download {
            if download.importing {
                Text("Adding")
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "stop.fill").imageScale(.small)
                    if let progress = download.progress { Text("\(Int(progress * 100))%").transaction { $0.animation = nil } }
                }
            }
        } else {
            Text("Get")
        }
    }

    private func spoken(_ download: RepoDownload?) -> String {
        guard let download else { return version == nil ? "Get \(app.name)" : "Get \(app.name) \(build.version)" }
        if download.importing { return "Adding \(app.name)" }
        return "Stop downloading \(app.name)" + (download.progress.map { ", \(Int($0 * 100)) percent" } ?? "")
    }
}

enum SourceActions {
    /// Starts a download. Sign & Install needs a certificate; without one it asks for it first.
    @MainActor
    static func get(_ app: RepoApp, version: RepoVersion? = nil, from repo: Repository, signAndInstall: Bool,
                    store: RepositoryStore, importer: ImportCoordinator, library: LibraryStore,
                    toasts: ToastCenter, certificates: CertificateStore) {
        if signAndInstall && certificates.certificates.isEmpty {
            toasts.show("Add a certificate first.", kind: .warning)
            importer.showCertificateImport = true
            return
        }
        guard store.download(repoID: repo.id, app: app, version: version) == nil else { return }
        if store.unavailableReason(version ?? app.latest) == nil { Haptics.impact(.medium) }
        store.get(app, version: version, from: repo, signAndInstall: signAndInstall,
                  importer: importer, library: library, toasts: toasts)
    }
}

// MARK: - What is new

enum SourceNews {
    /// The newest apps first, one entry per app. Entries dated in the future count as undated, so a
    /// source with a wrong clock can't hold the top forever.
    static func latest(_ repositories: [Repository], limit: Int, now: Date = Date()) -> [SourceEntry] {
        var dated: [(date: Date, entry: SourceEntry)] = [], undated: [SourceEntry] = []
        var seen: Set<String> = []
        for repo in repositories {
            for app in repo.apps where seen.insert(app.id).inserted {
                let entry = SourceEntry(repo: repo, app: app)
                if let date = app.latest.date, date <= now { dated.append((date, entry)) } else { undated.append(entry) }
            }
        }
        dated.sort { $0.date == $1.date ? $0.entry.app.name < $1.entry.app.name : $0.date > $1.date }
        return Array((dated.map(\.entry) + undated).prefix(limit))
    }

    static func isThisWeek(_ entries: [SourceEntry], now: Date = Date()) -> Bool {
        !entries.isEmpty && entries.allSatisfy { entry in
            guard let date = entry.app.latest.date else { return false }
            return now.timeIntervalSince(date) < 7 * 86_400
        }
    }
}

// MARK: - Remote pictures

/// Pictures from sources: memory backed by Caches/SourceIcons, so icons are there on the next launch
/// before any request. Sources are other people's servers: the size of what they send is limited, and
/// pictures are decoded straight to the size they are shown at, never in full.
final class RemoteImageCache: @unchecked Sendable {
    static let shared = RemoteImageCache()
    static let maxBytes = 12_000_000

    private let cache = NSCache<NSURL, UIImage>()
    private let loads = SharedLoads()
    private let folder: URL = {
        let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SourceIcons", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    func image(for url: URL) -> UIImage? { cache.object(forKey: url as NSURL) }

    /// An icon, from memory, disk or the network. `nil` when there is none to be had. Rows asking for
    /// the same one share a request, and it stops when the last of them has scrolled away.
    func icon(_ url: URL) async -> UIImage? {
        if let image = image(for: url) { return image }
        return await loads.value(url) { [self] in
            if let data = try? Data(contentsOf: fileURL(for: url)), let image = UIImage(data: data) {
                cache.setObject(image, forKey: url as NSURL)
                return image
            }
            guard let image = await Self.fetch(url, maxPixels: 256) else { return nil }
            cache.setObject(image, forKey: url as NSURL)
            if let data = image.pngData() { try? data.write(to: fileURL(for: url), options: .atomic) }
            return image
        }
    }

    /// Downloads a picture and decodes it at most `maxPixels` large.
    static func fetch(_ url: URL, maxPixels: Int) async -> UIImage? {
        guard let data = await download(url, limit: maxBytes) else { return nil }
        return decode(data, maxPixels: maxPixels)
    }

    /// Stops as soon as more than `limit` bytes are announced or have arrived, whatever the server said.
    static func download(_ url: URL, limit: Int, session: URLSession = .shared) async -> Data? {
        guard let (bytes, response) = try? await session.bytes(from: url) else { return nil }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { bytes.task.cancel(); return nil }
        guard response.expectedContentLength <= Int64(limit) else { bytes.task.cancel(); return nil }
        var data = Data()
        data.reserveCapacity(max(0, Int(response.expectedContentLength)))
        do {
            for try await byte in bytes {
                guard data.count < limit else { bytes.task.cancel(); return nil }
                data.append(byte)
            }
        } catch { return nil }
        return data.isEmpty ? nil : data
    }

    static func decode(_ data: Data, maxPixels: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceShouldCacheImmediately: true,
                  kCGImageSourceThumbnailMaxPixelSize: maxPixels
              ] as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }

    private func fileURL(for url: URL) -> URL {
        // Stable FNV-1a hash of the URL (String.hashValue changes every launch).
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in url.absoluteString.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
        return folder.appendingPathComponent(String(hash, radix: 16) + ".png")
    }
}

/// One load per picture, however many rows wait for it. The last one to leave stops it.
actor SharedLoads {
    private struct Load {
        let id: UUID
        let task: Task<UIImage?, Never>
        var waiting: Int
    }

    private var loads: [URL: Load] = [:]

    func value(_ url: URL, load: @escaping @Sendable () async -> UIImage?) async -> UIImage? {
        guard !Task.isCancelled else { return nil }
        var current = loads[url] ?? Load(id: UUID(), task: Task.detached(priority: .userInitiated) { await load() }, waiting: 0)
        current.waiting += 1
        loads[url] = current
        let id = current.id, task = current.task
        let image = await withTaskCancellationHandler { await task.value } onCancel: {
            Task { await self.leave(url, id: id) }
        }
        if loads[url]?.id == id { loads[url] = nil }
        return image
    }

    /// Rows waiting for a picture right now.
    func waiting(_ url: URL) -> Int { loads[url]?.waiting ?? 0 }

    private func leave(_ url: URL, id: UUID) {
        guard var current = loads[url], current.id == id else { return }
        current.waiting -= 1
        loads[url] = current.waiting > 0 ? current : nil
        if current.waiting <= 0 { current.task.cancel() }
    }
}

/// An app's icon from its source, or its initial until that is there.
struct RemoteIcon: View {
    let url: URL?
    let name: String
    var size: CGFloat

    @State private var image: UIImage?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(url: URL?, name: String, size: CGFloat = 44) {
        self.url = url
        self.name = name
        self.size = size
        _image = State(initialValue: url.flatMap { RemoteImageCache.shared.image(for: $0) })
    }

    var body: some View {
        AppIconView(image: image, name: name, size: size)
            .task(id: url) {
                guard let url else { image = nil; return }
                let loaded = await RemoteImageCache.shared.icon(url)
                guard !Task.isCancelled, loaded !== image else { return }
                withAnimation(PrismMotion.animation(.appearance, reduceMotion: reduceMotion)) { image = loaded }
            }
    }
}

/// A cover made from an icon that has to be fetched first.
struct RemoteCover<Content: View>: View {
    let url: URL?
    let name: String
    var layout: CoverArt.Layout = .source
    let heading: String?
    var faded = false
    private let content: Content
    @State private var image: UIImage?

    init(url: URL?, name: String, layout: CoverArt.Layout = .source, heading: String? = nil, faded: Bool = false, @ViewBuilder content: () -> Content) {
        self.url = url
        self.heading = heading
        self.name = name
        self.layout = layout
        self.faded = faded
        self.content = content()
        _image = State(initialValue: url.flatMap { RemoteImageCache.shared.image(for: $0) })
    }

    var body: some View {
        CoverView(name: name, icon: image, layout: layout, heading: heading, faded: faded) { content }
            .task(id: url) { image = if let url { await RemoteImageCache.shared.icon(url) } else { nil } }
    }
}

// MARK: - Search field

/// The search field inside a page, under its cover.
struct PrismSearchField: View {
    let prompt: String
    @Binding var text: String
    @FocusState private var focused: Bool
    @Environment(\.prismAccent) private var accent

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").fontWeight(.medium).foregroundStyle(Prism.ink2).accessibilityHidden(true)
            TextField(prompt, text: $text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($focused)
                .foregroundStyle(Prism.ink)
                .tint(accent.fill)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Prism.ink2).frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .padding(.trailing, -14)
                .accessibilityLabel("Clear")
            }
        }
        .prismText(.body)
        .padding(.horizontal, 14)
        .frame(minHeight: 44)
        .background(Capsule().fill(Prism.fill))
        .contentShape(Capsule())
        .onTapGesture { focused = true }
    }
}

/// Grey rows while a list is on its way. They don't move: the cover or the bar above says it's loading.
struct SourceRowsPlaceholder: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(0..<4, id: \.self) { index in
                HStack(spacing: 13) {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Prism.fill).frame(width: 44, height: 44)
                    VStack(alignment: .leading, spacing: 8) {
                        Capsule().fill(Prism.fill).frame(width: [150, 118, 172, 134][index], height: 11)
                        Capsule().fill(Prism.fill).frame(width: [98, 130, 84, 112][index], height: 9)
                    }
                }
                .frame(minHeight: 58)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading")
    }
}
