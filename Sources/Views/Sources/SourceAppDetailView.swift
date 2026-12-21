import SwiftUI

/// One app of a source: Get and Download and Review, three facts, what it is and what changed, and the
/// versions that can still be had.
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
    private static let shownVersions = 3
    @EnvironmentObject private var signedApps: SignedAppsStore
    @EnvironmentObject private var queue: SigningQueue
    @EnvironmentObject private var router: TabRouter

    private var repo: Repository? { store.repository(repoID) }
    private var app: RepoApp? { repo?.apps.first { $0.id == appID } }

    var body: some View {
        if let repo, let app {
            PrismScreen(app.name, style: .named) { content(app, repo: repo) }
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    if let link = app.latest.downloadURL {
                        ShareLink(item: link) { Image(systemName: "square.and.arrow.up") }.accessibilityLabel("Share Link")
                    }
                    moreMenu(app, version: app.latest, repo: repo).accessibilityIdentifier("sourceApp.more")
                }
            }
        } else {
            PrismScreen("App", style: .inline) {
                PrismStatement("This app isn\u{2019}t listed any more", message: "Its source took it down.").padding(.top, Space.x6)
            }
        }
    }

    // MARK: Content

    private func heading(_ app: RepoApp, repo: Repository) -> some View {
        AdaptiveRow(spacing: Space.x4, alignment: .center) {
            RemoteIcon(url: app.iconURL, name: app.name, size: 72)
            VStack(alignment: .leading, spacing: Space.x1) {
                Text(app.name).prismText(app.name.count > 18 ? .name : .title).foregroundStyle(Prism.ink).lineLimit(3).minimumScaleFactor(0.8)
                    .accessibilityAddTraits(.isHeader)
                Text([repo.name, app.category].compactMap { $0 }.joined(separator: " \u{00B7} ")).prismText(.detail).foregroundStyle(Prism.ink2).lineLimit(2)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .onGround()
        .accessibilityElement(children: .combine)
    }

    private func content(_ app: RepoApp, repo: Repository) -> some View {
        let running = store.anyDownload(repoID: repo.id, app: app)
        let failure = store.downloadFailure(repoID: repo.id, app: app)
        return VStack(alignment: .leading, spacing: 0) {
            heading(app, repo: repo).padding(.top, Space.x1)
            facts(app).padding(.top, 18)
            Group {
                if let running {
                    downloading(running.version, running.state, app: app, repo: repo)
                } else if let failure {
                    failed(failure, app: app, repo: repo)
                } else {
                    keys(app, repo: repo)
                }
            }
            .transition(.handover)
            .padding(.top, 14)
            if let mine = signedApps.apps.filter({ !app.bundleID.isEmpty && $0.bundleID == app.bundleID }).max(by: { $0.signedAt < $1.signedAt }) {
                have(mine, of: app).padding(.top, 18)
            }
            about(app)
            if !app.screenshotURLs.isEmpty { screenshots(app).padding(.top, 26) }
            versions(app, repo: repo).padding(.top, 26)
            information(app, repo: repo).padding(.top, 26)
        }
        // A download starting, importing or ending; never its byte count.
        .animation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion), value: running?.state.attempt)
        .animation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion), value: running?.state.importing)
        .animation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion), value: failure)
    }

    /// Version, size and the iOS it needs: what decides whether to get it.
    private func facts(_ app: RepoApp) -> some View {
        let build = app.latest
        var items = [PrismFact(label: "Version", value: build.version)]
        if let size = build.size, size > 0 { items.append(PrismFact(label: "Size", value: size.byteString)) }
        if let system = build.minOSVersion {
            items.append(PrismFact(label: "Needs", value: "iOS \(system)", tone: store.unavailableReason(build) == nil ? nil : .signal))
        }
        return PrismFacts(facts: items)
    }

    private func keys(_ app: RepoApp, repo: Repository) -> some View {
        let reason = store.unavailableReason(app.latest)
        return VStack(alignment: .leading, spacing: 10) {
            KeyPair(weights: (1, 1.4)) {
                GetButton(repo: repo, app: app, kind: .primary, size: .regular, saysVersion: true)
            } other: {
                Button("Download and Review") { get(app, version: nil, repo: repo, signAndInstall: false) }
                    .buttonStyle(.app(.secondary))
                    .disabled(reason != nil)
            }
            if let reason {
                PrismNote(text: "\(reason)\(app.versions.count > 1 ? " Try an earlier version below." : "")").onGround()
            } else {
                let signer = Text(certificates.active.flatMap { $0.canSign() ? $0.displayName : nil } ?? "your default certificate").fontWeight(.semibold).foregroundStyle(Prism.ink)
                Text("Get signs with \(signer) and installs. Download and Review lets you choose the certificate and options first.")
                    .prismText(.caption)
                    .foregroundStyle(Prism.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                    .onGround()
            }
        }
    }

    /// The copy that is already here. Another version of it, never the one that is offered.
    private func have(_ mine: SignedApp, of app: RepoApp) -> some View {
        let newer = app.latest.version.compare(mine.version, options: .numeric) == .orderedDescending
        return HStack(spacing: Space.x3) {
            NavigationLink { SignedAppDetailView(appID: mine.id) } label: {
                AppRow("You have \(mine.version)" + (newer ? " \u{00B7} \(app.latest.version) is newer" : ""),
                       detail: Text(mine.stopLine() + (mine.certificateName.isEmpty ? "" : " \u{00B7} \(mine.certificateName)")), shorter: [mine.stopLine()],
                       detailInk: mine.isExpired() || mine.needsAttention() ? Prism.signal : Prism.ink2, size: .dense) { side in
                    AppIconView(image: signedApps.icons[mine.id], name: mine.name, size: side)
                }
            }
            .buttonStyle(RowPressStyle())
            .accessibilityHint("Opens the signed app")
            Button("Re-sign") { resign(mine) }
                .buttonStyle(.app(.secondary, size: .compact))
                .fixedSize()
                .accessibilityLabel("Re-sign \(mine.name) \(mine.version)")
        }
        .padding(.horizontal, Prism.Metrics.inset)
        .clipShape(RoundedRectangle(cornerRadius: Prism.Radius.tile, style: .continuous))
        .prismTile()
    }

    private func downloading(_ version: RepoVersion, _ download: RepoDownload, app: RepoApp, repo: Repository) -> some View {
        VStack(alignment: .leading, spacing: Space.x3) {
            HStack(alignment: .firstTextBaseline) {
                Text(download.importing ? "Adding to your library" : "Downloading").prismText(.row).foregroundStyle(Prism.ink)
                Spacer(minLength: Space.x3)
                if !download.importing, let progress = download.progress {
                    Text("\(Int(progress * 100))%").prismText(.row).monospacedDigit().foregroundStyle(Prism.ink).numericTransition()
                }
            }
            if download.progress != nil && !download.importing {
                PrismProgressFrames(curve: download.curve) { fraction, _ in ProgressBar(progress: fraction, interpolated: true) }
            } else {
                PrismWaitingBar()
            }
            if !download.importing {
                AdaptiveRow(spacing: Space.x3, alignment: .center) {
                    Text(downloadLine(download, repo: repo))
                        .prismText(.rowDetail)
                        .monospacedDigit()
                        .foregroundStyle(Prism.ink2)
                        .transaction { $0.animation = nil }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Cancel") {
                        store.cancelDownload(repoID: repo.id, app: app, version: version, attempt: download.attempt)
                    }
                    .buttonStyle(.app(.secondary, size: .compact))
                    .fixedSize()
                }
            }
        }
        .padding(Prism.Metrics.inset)
        .prismTile()
        .id(download.attempt)
    }

    private func failed(_ failure: RepoDownloadFailure, app: RepoApp, repo: Repository) -> some View {
        PrismNotice(failure.received > 0 ? "The download stopped at \(failure.received.byteString)" : "The download didn\u{2019}t start",
                    message: "\(failure.reason) Nothing was added to your library.") {
            KeyPair {
                Button { get(app, version: failure.version, repo: repo, signAndInstall: failure.signAndInstall) } label: {
                    Label("Try Again", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.app(.primary, size: .medium))
            } other: {
                if let link = failure.version.downloadURL {
                    ShareLink(item: link) { Text("Share Link") }.buttonStyle(.app(.secondary, size: .medium))
                }
            }
        }
    }

    @ViewBuilder
    private func about(_ app: RepoApp) -> some View {
        if let notes = app.latest.notes, !notes.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                PrismGroupTitle("What\u{2019}s new", note: [app.latest.version, app.latest.date?.formatted(.dateTime.month(.abbreviated).day())].compactMap { $0 }.joined(separator: " \u{00B7} "))
                Text(notes).prismText(.body).foregroundStyle(Prism.ink2).lineLimit(expanded ? nil : 8).fixedSize(horizontal: false, vertical: true).textSelection(.enabled).onGround()
            }
            .padding(.top, 26)
        }
        if let text = app.appDescription ?? app.subtitle {
            VStack(alignment: .leading, spacing: 0) {
                PrismGroupTitle("About")
                Text(text)
                    .prismText(.body)
                    .foregroundStyle(Prism.ink2)
                    .lineLimit(expanded ? nil : 4)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .onGround()
                if text.count > 190 || text.filter(\.isNewline).count > 3 {
                    Button(expanded ? "Less" : "More") {
                        withAnimation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion)) { expanded.toggle() }
                    }
                    .buttonStyle(.app(.text, size: .compact))
                }
            }
            .padding(.top, 26)
        }
    }

    private func screenshots(_ app: RepoApp) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            PrismGroupTitle("Screenshots")
            ScrollView(.horizontal) {
                LazyHStack(spacing: Space.x3) {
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
    }

    /// The last few, newest first, each with its own Get; all of them on a page of their own.
    private func versions(_ app: RepoApp, repo: Repository) -> some View {
        PrismGroup(app.versions.count > 1 ? "Versions" : "Version", note: app.versions.count > 1 ? "\(app.versions.count)" : nil,
                   footer: "Hold a version to sign it, review it first, or copy its download link.") {
            ForEach(app.versions.prefix(Self.shownVersions)) { versionRow($0, app: app, repo: repo) }
            if app.versions.count > Self.shownVersions {
                NavigationLink {
                    PrismScreen("Versions", style: .inline) {
                        LazyVStack(spacing: 0) {
                            ForEach(app.versions) { version in
                                versionRow(version, app: app, repo: repo)
                                    .padding(.horizontal, Prism.Metrics.inset)
                                    .overlay(alignment: .top) { if version.id != app.versions.first?.id { PrismHairline() } }
                            }
                        }
                        .prismTile()
                        .padding(.top, Space.x2)
                    }
                } label: {
                    PrismRow("All Versions", value: "\(app.versions.count)", opens: true)
                }
                .buttonStyle(RowPressStyle())
            }
        }
    }

    private func versionRow(_ version: RepoVersion, app: RepoApp, repo: Repository) -> some View {
        let reason = store.unavailableReason(version)
        return HStack(spacing: Space.x3) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: Space.x2) {
                    Text(version.version).prismText(.row).monospacedDigit().foregroundStyle(Prism.ink).lineLimit(1)
                    if version.id == app.latest.id, app.versions.count > 1 { PrismTag("Latest") }
                }
                Text(reason ?? versionDetail(version)).prismText(.rowDetail).monospacedDigit().foregroundStyle(reason == nil ? Prism.ink2 : Prism.signal)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            GetButton(repo: repo, app: app, version: version)
        }
        .padding(.vertical, 10)
        .frame(minHeight: 66)
        .contentShape(Rectangle())
        .contextMenu { actions(app, version: version, repo: repo) }
        .accessibilityElement(children: .contain)
        .accessibilityActions { actions(app, version: version, repo: repo) }
    }

    private func information(_ app: RepoApp, repo: Repository) -> some View {
        PrismGroup("Information") {
            if !app.bundleID.isEmpty { DetailRow("Bundle ID", app.bundleID, identifier: true) }
            if let developer = app.developer { DetailRow("Developer", developer) }
            if let category = app.category { DetailRow("Category", category) }
            DetailRow("Source", repo.url.host ?? repo.name)
        }
    }

    private func moreMenu(_ app: RepoApp, version: RepoVersion, repo: Repository) -> some View {
        Menu { actions(app, version: version, repo: repo) } label: { Image(systemName: "ellipsis") }
            .accessibilityLabel("More")
    }

    @ViewBuilder
    private func actions(_ app: RepoApp, version: RepoVersion, repo: Repository) -> some View {
        let reason = store.unavailableReason(version)
        Button { get(app, version: version, repo: repo, signAndInstall: true) } label: { Label("Sign and Install", systemImage: "arrow.down.app") }
            .disabled(reason != nil)
        Button { get(app, version: version, repo: repo, signAndInstall: false) } label: { Label("Download and Review", systemImage: "slider.horizontal.3") }
            .disabled(reason != nil)
        if let link = version.downloadURL {
            Button { UIPasteboard.general.string = link.absoluteString } label: { Label("Copy Download Link", systemImage: "doc.on.doc") }
        }
    }

    // MARK: Helpers

    private func resign(_ app: SignedApp) {
        guard let active = certificates.active, active.canSign() else {
            return importer.needCertificate(for: .resign(app.id), reason: certificates.active?.problemLine, hasAnother: !certificates.signable.isEmpty)
        }
        router.follow(queue.enqueueResign(app, certificateID: active.id), in: queue)
    }

    private func get(_ app: RepoApp, version: RepoVersion?, repo: Repository, signAndInstall: Bool) {
        SourceActions.get(app, version: version, from: repo, signAndInstall: signAndInstall, store: store,
                          importer: importer, library: library, toasts: toasts, certificates: certificates)
    }

    private func versionDetail(_ version: RepoVersion) -> String {
        var parts: [String] = []
        if let date = version.date { parts.append(date.shortDate) }
        if let size = version.size { parts.append(size.byteString) }
        if let system = version.minOSVersion { parts.append("iOS \(system)") }
        if parts.isEmpty, let build = version.buildVersion { parts.append("Build \(build)") }
        return parts.isEmpty ? "No details" : parts.joined(separator: " \u{00B7} ")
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
    static let height: CGFloat = 300
    let url: URL
    @State private var image: UIImage?
    @State private var missing = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit().transition(.opacity)
            } else {
                Color.clear
                    .frame(width: 150)
                    .prismRecess(shape)
                    .overlay {
                        if missing {
                            VStack(spacing: Space.x2) {
                                Image(systemName: "photo").font(.system(size: 24))
                                Text("No image").prismText(.caption)
                            }
                            .foregroundStyle(Prism.ink3)
                        }
                    }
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
