import SwiftUI

/// One app of a source: its cover with Get, three facts, what it is and what changed, and every
/// version that can still be had.
struct SourceAppDetailView: View {
    let repoID: UUID
    let appID: String

    @EnvironmentObject private var store: RepositoryStore
    @EnvironmentObject private var importer: ImportCoordinator
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var toasts: ToastCenter
    @EnvironmentObject private var certificates: CertificateStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var expanded = false
    @State private var showsAllVersions = false
    private static let collapsedVersions = 4

    private var repo: Repository? { store.repository(repoID) }
    private var app: RepoApp? { repo?.apps.first { $0.id == appID } }

    var body: some View {
        if let repo, let app {
            PrismScreen(app.name, style: .cover) {
                cover(app, repo: repo)
            } content: {
                content(app, repo: repo)
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) { moreMenu(app, version: app.latest, repo: repo, shares: true) }
            }
        } else {
            PrismScreen("App", style: .inline) {
                PrismStatement("This app isn\u{2019}t listed any more", message: "Its source took it down.").padding(.top, Space.x6)
            }
        }
    }

    // MARK: Cover

    private func cover(_ app: RepoApp, repo: Repository) -> some View {
        RemoteCover(url: app.iconURL, name: app.name, layout: .page) {
            AdaptiveRow {
                VStack(alignment: .leading, spacing: 14) {
                    RemoteIcon(url: app.iconURL, name: app.name, size: 72)
                    CoverText(title: app.name, detail: [repo.name, app.category].compactMap { $0 }.joined(separator: ", "),
                              role: app.name.count > 18 ? .name : .title)
                }
                if store.anyDownload(repoID: repo.id, app: app) == nil {
                    GetButton(repo: repo, app: app, kind: .cover, size: .medium).transition(.opacity)
                }
            }
        }
    }

    // MARK: Content

    private func content(_ app: RepoApp, repo: Repository) -> some View {
        let running = store.anyDownload(repoID: repo.id, app: app)
        let failure = store.downloadFailure(repoID: repo.id, app: app)
        return VStack(alignment: .leading, spacing: 0) {
            Group {
                if let running {
                    downloading(running.version, running.state, app: app, repo: repo)
                } else if let failure {
                    failed(failure, app: app, repo: repo)
                } else {
                    facts(app)
                }
            }
            .transition(.opacity)
            .padding(.top, Space.x6)
            about(app).padding(.top, Space.x6)
            if !app.screenshotURLs.isEmpty { screenshots(app).padding(.top, Space.x6) }
            versions(app, repo: repo).padding(.top, 30)
            information(app, repo: repo).padding(.top, 30)
        }
        // A download starting, importing or ending; never its byte count.
        .animation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion), value: running?.state.attempt)
        .animation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion), value: running?.state.importing)
        .animation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion), value: failure)
    }

    /// Version, size and the iOS it needs: what decides whether to get it.
    private func facts(_ app: RepoApp) -> some View {
        let build = app.latest
        var items = [(build.version, "version")]
        if let size = build.size, size > 0 {
            items.append(((Double(size) / 1_000_000).formatted(.number.precision(.fractionLength(size < 100_000_000 ? 1 : 0))), "megabytes"))
        }
        if let system = build.minOSVersion { items.append((system, "iOS or later")) }
        return VStack(alignment: .leading, spacing: Space.x4) {
            AdaptiveRow(spacing: Space.x5, alignment: .top) {
                ForEach(items, id: \.1) { item in
                    VStack(alignment: .leading, spacing: 0) {
                        Text(item.0).prismFigure(34).foregroundStyle(Prism.ink).lineLimit(1).minimumScaleFactor(0.6)
                        Text(item.1).prismText(.detail).foregroundStyle(Prism.ink2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }
            }
            if let reason = store.unavailableReason(build) {
                PrismNote(text: "\(reason)\(app.versions.count > 1 ? " Try an earlier version below." : "")", tone: .warn)
            }
        }
    }

    private func downloading(_ version: RepoVersion, _ download: RepoDownload, app: RepoApp, repo: Repository) -> some View {
        VStack(alignment: .leading, spacing: Space.x3) {
            HStack(alignment: .firstTextBaseline) {
                Text(download.importing ? "Adding to your library" : "Downloading").prismText(.say).foregroundStyle(Prism.ink)
                Spacer(minLength: Space.x3)
                if !download.importing, let progress = download.progress {
                    Text("\(Int(progress * 100))%").prismFigure(34).foregroundStyle(Prism.ink).numericTransition()
                }
            }
            if download.progress != nil && !download.importing {
                PrismProgressFrames(curve: download.curve) { fraction, _ in ProgressBar(progress: fraction, interpolated: true) }
            } else {
                PrismWaitingBar()
            }
            if !download.importing {
                Text(downloadLine(download, repo: repo))
                    .prismText(.detail)
                    .monospacedDigit()
                    .foregroundStyle(Prism.ink2)
                    .transaction { $0.animation = nil }
                Button("Cancel") {
                    store.cancelDownload(repoID: repo.id, app: app, version: version, attempt: download.attempt)
                }
                .buttonStyle(.app(.secondary))
                .prismEdge()
                .padding(.top, Space.x2)
            }
        }
        .id(download.attempt)
    }

    private func failed(_ failure: RepoDownloadFailure, app: RepoApp, repo: Repository) -> some View {
        PrismStatement(failure.received > 0 ? "The download stopped at \(failure.received.byteString)." : "The download didn\u{2019}t start.",
                       message: "\(failure.reason) Nothing was added to your library.") {
            KeyPair {
                Button { get(app, version: failure.version, repo: repo, signAndInstall: failure.signAndInstall) } label: {
                    Label("Try Again", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.app(.primary))
            } other: {
                if let link = failure.version.downloadURL {
                    ShareLink(item: link) { Text("Share Link") }.buttonStyle(.app(.secondary))
                }
            }
            .prismEdge()
        }
    }

    @ViewBuilder
    private func about(_ app: RepoApp) -> some View {
        VStack(alignment: .leading, spacing: Space.x3) {
            if let text = app.appDescription ?? app.subtitle {
                Text(text)
                    .prismText(.body)
                    .foregroundStyle(Prism.ink)
                    .lineLimit(expanded ? nil : 4)
                    .textSelection(.enabled)
                if text.count > 190 || text.filter(\.isNewline).count > 3 {
                    Button(expanded ? "Less" : "More") {
                        withAnimation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion)) { expanded.toggle() }
                    }
                    .buttonStyle(.app(.text))
                }
            }
            if let notes = app.latest.notes, !notes.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("New in \(app.latest.version)").prismText(.detail).fontWeight(.semibold).foregroundStyle(Prism.ink)
                    Text(notes).prismText(.detail).foregroundStyle(Prism.ink2).lineLimit(expanded ? nil : 8)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func screenshots(_ app: RepoApp) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 10) {
                ForEach(app.screenshotURLs, id: \.self) { RemoteScreenshot(url: $0) }
            }
            .scrollTargetLayout()
        }
        .frame(height: RemoteScreenshot.height)
        .contentMargins(.horizontal, Prism.Metrics.margin, for: .scrollContent)
        .scrollTargetBehavior(.viewAligned)
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
        .padding(.horizontal, -Prism.Metrics.margin)
        .accessibilityLabel("Screenshots")
    }

    /// Every version, newest first, each with its own Get and menu.
    private func versions(_ app: RepoApp, repo: Repository) -> some View {
        let visible = showsAllVersions ? app.versions : Array(app.versions.prefix(Self.collapsedVersions))
        return VStack(alignment: .leading, spacing: 0) {
            PrismSectionHeader(app.versions.count > 1 ? "Versions" : "Version") {
                if app.versions.count > Self.collapsedVersions {
                    Button(showsAllVersions ? "Show fewer" : "All \(app.versions.count)") {
                        withAnimation(PrismMotion.animation(.listEdit, reduceMotion: reduceMotion)) { showsAllVersions.toggle() }
                    }
                    .buttonStyle(.app(.text))
                }
            }
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(visible) { version in
                    versionRow(version, app: app, repo: repo)
                    if version.id != visible.last?.id { PrismHairline() }
                }
            }
        }
    }

    private func versionRow(_ version: RepoVersion, app: RepoApp, repo: Repository) -> some View {
        let reason = store.unavailableReason(version)
        return HStack(spacing: Space.x2) {
            VStack(alignment: .leading, spacing: Space.hair) {
                Text(version.id == app.latest.id && app.versions.count > 1 ? "\(version.version), latest" : version.version)
                    .prismText(.row)
                    .foregroundStyle(Prism.ink)
                    .lineLimit(1)
                Text(reason ?? versionDetail(version))
                    .prismText(.rowDetail)
                    .foregroundStyle(reason == nil ? Prism.ink2 : Prism.warn)
            }
            Spacer(minLength: Space.x2)
            moreMenu(app, version: version, repo: repo, shares: false)
                .frame(width: 44, height: 44)
                .foregroundStyle(Prism.ink2)
            GetButton(repo: repo, app: app, version: version)
        }
        .frame(minHeight: 58)
        .accessibilityElement(children: .contain)
    }

    private func information(_ app: RepoApp, repo: Repository) -> some View {
        PrismGroup("Information") {
            if !app.bundleID.isEmpty { DetailRow("Bundle ID", app.bundleID, identifier: true) }
            if let developer = app.developer { PrismRow("Developer", value: developer) }
            if let category = app.category { PrismRow("Category", value: category) }
            PrismRow("Source", value: repo.name)
        }
    }

    private func moreMenu(_ app: RepoApp, version: RepoVersion, repo: Repository, shares: Bool) -> some View {
        let reason = store.unavailableReason(version)
        return Menu {
            Button { get(app, version: version, repo: repo, signAndInstall: true) } label: { Label("Sign and Install", systemImage: "arrow.down.app") }
                .disabled(reason != nil)
            Button { get(app, version: version, repo: repo, signAndInstall: false) } label: { Label("Download and Review", systemImage: "slider.horizontal.3") }
                .disabled(reason != nil)
            if let link = version.downloadURL {
                Button { UIPasteboard.general.string = link.absoluteString } label: { Label("Copy Download Link", systemImage: "doc.on.doc") }
                if shares { ShareLink(item: link) { Label("Share Link", systemImage: "square.and.arrow.up") } }
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        .accessibilityLabel(shares ? "More" : "More for version \(version.version)")
    }

    // MARK: Helpers

    private func get(_ app: RepoApp, version: RepoVersion?, repo: Repository, signAndInstall: Bool) {
        SourceActions.get(app, version: version, from: repo, signAndInstall: signAndInstall, store: store,
                          importer: importer, library: library, toasts: toasts, certificates: certificates)
    }

    private func versionDetail(_ version: RepoVersion) -> String {
        var parts: [String] = []
        if let date = version.date { parts.append(date.shortDate) }
        if let size = version.size { parts.append(size.byteString) }
        if let system = version.minOSVersion { parts.append("iOS \(system) or later") }
        if parts.isEmpty, let build = version.buildVersion { parts.append("Build \(build)") }
        return parts.isEmpty ? "No details" : parts.joined(separator: ", ")
    }

    /// "45 of 86.4 MB from Harbor Apps, 12 seconds left"
    private func downloadLine(_ download: RepoDownload, repo: Repository) -> String {
        guard let expected = download.expected, expected > 0 else { return "\(download.received.byteString) from \(repo.name)" }
        var line = "\(download.received.byteString) of \(expected.byteString) from \(repo.name)"
        if let speed = download.bytesPerSecond, speed > 0, expected > download.received {
            let seconds = max(1, Int(Double(expected - download.received) / speed))
            line += seconds < 60 ? ", \(seconds) s left" : ", \(seconds / 60) min left"
        }
        return line
    }
}

/// One screenshot at its own proportions.
private struct RemoteScreenshot: View {
    static let height: CGFloat = 340
    let url: URL
    @State private var image: UIImage?
    @State private var missing = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit().transition(.opacity)
            } else {
                shape.fill(Prism.fill)
                    .frame(width: 158)
                    .overlay { if missing { Image(systemName: "photo").foregroundStyle(Prism.ink2) } }
            }
        }
        .frame(height: Self.height)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Prism.line, lineWidth: 0.5))
        .task(id: url) {
            let loaded = await RemoteImageCache.fetch(url, maxPixels: 1100)
            guard !Task.isCancelled else { return }
            withAnimation(PrismMotion.animation(.appearance)) { (image, missing) = (loaded, loaded == nil) }
        }
        .accessibilityHidden(true)
    }
}
