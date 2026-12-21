import ImageIO
import SwiftUI

// What every screen about sources shares: an app's row and its Get key, and remote pictures.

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
        return Self.details(lead: showsSource ? repo.name : nil, version: app.latest.version,
                            size: app.latest.size?.byteString, versions: app.versions.count)
    }

    /// What a row says about an app, longest first. What is said last is what goes first when there is
    /// no room: the number of versions, then the size.
    static func details(lead: String?, version: String, size: String?, versions: Int) -> [String] {
        let count = versions > 1 ? "\(versions) versions" : nil
        func said(_ parts: String?...) -> String { parts.compactMap { $0 }.joined(separator: " \u{00B7} ") }
        let all = if let lead, !lead.isEmpty {
            [said(lead, size, count), said(lead, size), lead]
        } else {
            [said(version, size, count), said(version, size), version]
        }
        return all.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }
}

/// App rows on one tile, built as they scroll into view.
struct SourceAppRows: View {
    let entries: [SourceEntry]
    var showsSource = false
    var highlight = ""

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(entries) { entry in
                SourceAppRow(repo: entry.repo, app: entry.app, showsSource: showsSource, highlight: highlight)
                    .padding(.horizontal, Prism.Metrics.inset)
                    .overlay(alignment: .top) { if entry.id != entries.first?.id { PrismHairline() } }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Prism.Radius.tile, style: .continuous))
        .prismTile()
    }
}

// MARK: - Get

/// Get: download, sign with the defaults, show the install prompt. While it downloads the same key
/// shows how far it is and stops it; once it is being signed the key leads there. `version` nil = the latest.
struct GetButton: View {
    let repo: Repository
    let app: RepoApp
    var version: RepoVersion? = nil
    var kind: AppButtonStyle.Kind = .secondary
    var size: AppButtonStyle.Size = .compact
    /// Says the version: "Get 1.4".
    var saysVersion = false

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
        }
        .buttonStyle(.app(kind, size: size))
        .fixedSize(horizontal: size != .regular, vertical: true)
        .disabled(download.map(\.importing) ?? (reason != nil))
        .accessibilityLabel(spoken(download))
        .accessibilityHint(download == nil ? (reason ?? "") : "")
        // A download starting, importing or ending; never its byte count.
        .animation(PrismMotion.animation(.selection, reduceMotion: reduceMotion), value: download?.attempt)
        .animation(PrismMotion.animation(.selection, reduceMotion: reduceMotion), value: download?.importing)
    }

    private func label(_ download: RepoDownload?) -> some View {
        Group {
            if let download {
                if download.importing {
                    Text("Adding")
                } else {
                    HStack(spacing: 6) {
                        Image(systemName: "stop.fill").imageScale(.small).foregroundStyle(Prism.ink2)
                        if let progress = download.progress { Text("\(Int(progress * 100))%").transaction { $0.animation = nil } }
                    }
                }
            } else {
                if saysVersion { Label("Get \(build.version)", systemImage: "arrow.down.to.line") } else { Text("Get") }
            }
        }
        .transition(.handover)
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
        if signAndInstall, certificates.signable.isEmpty {
            toasts.show(certificates.active.map { "\($0.problemLine ?? "The default certificate can\u{2019}t sign"). Add another one first." } ?? "Add a certificate first.", kind: .warning)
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

/// A source: its own icon, or its initial in a well with a rim in its hue. Without a name: an address.
struct SourceGlyph: View {
    let url: URL?
    let name: String?
    var size: CGFloat = 40
    @State private var image: UIImage?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(url: URL?, name: String?, size: CGFloat = 40) {
        self.url = url
        self.name = name
        self.size = size
        _image = State(initialValue: url.flatMap { RemoteImageCache.shared.image(for: $0) })
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
        ZStack {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else if let name {
                Text(name.first.map { String($0).uppercased() } ?? "?")
                    .font(.system(size: size * 0.44, weight: .semibold).width(Prism.Typeface.title))
                    .foregroundStyle(Prism.ink)
            } else {
                Image(systemName: "link").font(.system(size: size * 0.42, weight: .semibold)).foregroundStyle(Prism.ink3)
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .prismRecess(shape)
        .overlay { if image == nil, let name { shape.strokeBorder(Color(hue: NameHue.hue(name), saturation: 0.55, brightness: 0.62).opacity(0.6), lineWidth: 1) } }
        .task(id: url) {
            guard let url else { image = nil; return }
            let loaded = await RemoteImageCache.shared.icon(url)
            guard !Task.isCancelled, loaded !== image else { return }
            withAnimation(PrismMotion.animation(.appearance, reduceMotion: reduceMotion)) { image = loaded }
        }
        .accessibilityHidden(true)
    }
}

/// The newest app: its icon over a field of its own colours, and its Get.
struct NewestAppTile: View {
    let entry: SourceEntry
    @State private var image: UIImage?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(_ entry: SourceEntry) {
        self.entry = entry
        _image = State(initialValue: entry.app.iconURL.flatMap { RemoteImageCache.shared.image(for: $0) })
    }

    var body: some View {
        VStack(spacing: 0) {
            NavigationLink { page } label: { field }.buttonStyle(.plain).accessibilityHidden(true)
            AdaptiveRow(spacing: 14, alignment: .center) {
                NavigationLink { page } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("New from \(entry.repo.name)\(date)").prismText(.rowDetail).foregroundStyle(Prism.ink2).lineLimit(2)
                        Text("\(entry.app.name) \(entry.app.latest.version)").prismText(.heading).foregroundStyle(Prism.ink).lineLimit(2)
                        if let line = entry.app.subtitle ?? entry.app.latest.notes?.firstLine {
                            Text(line).prismText(.rowDetail).foregroundStyle(Prism.ink2).lineLimit(2)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                GetButton(repo: entry.repo, app: entry.app, kind: .primary, size: .medium)
            }
            .padding(.horizontal, Prism.Metrics.inset)
            .padding(.vertical, 14)
            .frame(minHeight: 84)
        }
        .clipShape(RoundedRectangle(cornerRadius: Prism.Radius.tile, style: .continuous))
        .prismTile()
        .task(id: entry.app.iconURL) {
            guard let url = entry.app.iconURL else { image = nil; return }
            let loaded = await RemoteImageCache.shared.icon(url)
            guard !Task.isCancelled, loaded !== image else { return }
            withAnimation(PrismMotion.animation(.appearance, reduceMotion: reduceMotion)) { image = loaded }
        }
    }

    private var page: some View { SourceAppDetailView(repoID: entry.repo.id, appID: entry.app.id) }
    private var date: String { entry.app.latest.date.map { " \u{00B7} \($0.formatted(.dateTime.month(.abbreviated).day()))" } ?? "" }

    private var field: some View {
        ZStack {
            Group {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    LinearGradient(colors: NameHue.tile(entry.app.name), startPoint: .top, endPoint: .bottom)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 230)
            .blur(radius: 34)
            .saturation(1.15)
            .opacity(0.9)
            LinearGradient(colors: [.black.opacity(0.05), .black.opacity(0.22)], startPoint: .top, endPoint: .bottom)
            AppIconView(image: image, name: entry.app.name, size: 92).shadow(color: .black.opacity(0.35), radius: 12, y: 10)
        }
        .frame(height: 150)
        .clipped()
        .contentShape(Rectangle())
    }
}

/// Side by side, or stacked at accessibility sizes.
struct AdaptiveRow<Content: View>: View {
    var spacing: CGFloat = Space.x4
    var alignment: VerticalAlignment = .bottom
    @ViewBuilder var content: Content
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: spacing))
                                                  : AnyLayout(HStackLayout(alignment: alignment, spacing: spacing))
        layout { content }
    }
}

extension String {
    var firstLine: String? { split(whereSeparator: \.isNewline).first.map { $0.trimmingCharacters(in: .whitespaces) } }
}

// MARK: - Search field

/// The search field inside a page.
struct PrismSearchField: View {
    let prompt: String
    @Binding var text: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").fontWeight(.medium).foregroundStyle(Prism.ink2).accessibilityHidden(true)
            TextField(prompt, text: $text, prompt: .prismPrompt(prompt))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($focused)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Prism.ink2).frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .padding(.trailing, -14)
                .accessibilityLabel("Clear")
            }
        }
        .prismField(focused: focused, isSearch: true)
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
    }
}

/// Empty rows while a list is on its way. They don't move: the bar above says it's loading.
struct SourceRowsPlaceholder: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(0..<4, id: \.self) { index in
                HStack(spacing: 14) {
                    RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Prism.recess).frame(width: 48, height: 48)
                    VStack(alignment: .leading, spacing: 8) {
                        Capsule().fill(Prism.recess).frame(width: [150, 118, 172, 134][index], height: 11)
                        Capsule().fill(Prism.recess).frame(width: [98, 130, 84, 112][index], height: 9)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, Prism.Metrics.inset)
                .frame(minHeight: 68)
                .overlay(alignment: .top) { if index > 0 { PrismHairline() } }
            }
        }
        .prismTile()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading")
    }
}
