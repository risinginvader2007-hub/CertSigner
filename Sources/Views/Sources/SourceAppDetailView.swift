import SwiftUI

/// A source app: description, screenshots, versions, and Get (sign & install) / Download & Review.
struct SourceAppDetailView: View {
    let repoID: UUID
    let appID: String

    @EnvironmentObject private var store: RepositoryStore
    @EnvironmentObject private var importer: ImportCoordinator
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var toasts: ToastCenter
    @EnvironmentObject private var certificates: CertificateStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var expandedDescription = false
    @State private var showAllVersions = false

    private var repo: Repository? { store.repository(repoID) }
    private var app: RepoApp? { repo?.apps.first { $0.id == appID } }

    var body: some View {
        Group {
            if let repo, let app {
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.x5) {
                        header(app, repo: repo)
                        statStrip(app)
                        actions(app, repo: repo)
                        if let notes = app.latest.notes {
                            VStack(alignment: .leading, spacing: Space.x2) {
                                SectionHeader("What\u{2019}s New") {
                                    if let date = app.latest.date {
                                        Text(RepositoryRow.relative(date)).font(Prism.Typeface.footnote).foregroundStyle(Prism.ink3)
                                    }
                                }
                                Text(notes)
                                    .font(.body)
                                    .foregroundStyle(Prism.ink)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .padding(.horizontal, Space.x1)
                            }
                        }
                        if !app.screenshotURLs.isEmpty {
                            screenshots(app.screenshotURLs)
                        }
                        if let description = app.appDescription {
                            descriptionSection(description)
                        }
                        versionsSection(app, repo: repo)
                        infoSection(app, repo: repo)
                    }
                    .padding(.horizontal, Prism.Metrics.margin)
                    .padding(.vertical, Space.x3)
                    // Animate only when a download starts / starts importing / ends — never on byte counts.
                    .animation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion),
                               value: store.anyDownload(repoID: repo.id, app: app)?.state.importing)
                    .animation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion),
                               value: store.anyDownload(repoID: repo.id, app: app)?.state.attempt)
                }
                .background(PrismGround())
                .navigationTitle(app.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    if let link = app.latest.downloadURL {
                        ToolbarItem(placement: .navigationBarTrailing) {
                            ShareLink(item: link) { Image(systemName: "square.and.arrow.up").glassIconButton() }
                                .accessibilityLabel("Share download link")
                        }
                    }
                }
            } else {
                EmptyStateView(systemImage: "shippingbox", title: "App unavailable",
                               message: "This app is no longer listed by the source.")
                    .frame(maxHeight: .infinity)
                    .background(PrismGround())
            }
        }
    }

    // MARK: Sections

    /// PrismF-SourceApp: 96 pt icon left, name, "Source · Category", then Get (or the download ring)
    /// and the More menu.
    private func header(_ app: RepoApp, repo: Repository) -> some View {
        HStack(alignment: .top, spacing: Space.x4) {
            RemoteIcon(url: app.iconURL, name: app.name, size: 96)
                .shadow(color: Prism.rgb(0x1E2860).opacity(0.22), radius: 14, x: 0, y: 10)
            VStack(alignment: .leading, spacing: Space.x1) {
                Text(app.name)
                    .font(Prism.Typeface.title2.weight(.bold))
                    .tracking(-0.5)
                    .foregroundStyle(Prism.ink)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                Text([repo.name, app.category].compactMap { $0 }.joined(separator: " · "))
                    .font(.subheadline)
                    .foregroundStyle(Prism.ink2)
                    .lineLimit(1)
                HStack(spacing: Space.x3) {
                    headerAction(app, repo: repo)
                    Spacer(minLength: 0)
                    moreMenu(app, version: app.latest, repo: repo)
                }
                .padding(.top, Space.x2)
            }
        }
    }

    @ViewBuilder
    private func headerAction(_ app: RepoApp, repo: Repository) -> some View {
        if let running = store.anyDownload(repoID: repo.id, app: app) {
            let download = running.state
            HStack(spacing: Space.x2) {
                Button {
                    store.cancelDownload(repoID: repo.id, app: app, version: running.version, attempt: download.attempt)
                } label: {
                    ZStack {
                        if download.progress != nil && !download.importing {
                            PrismProgressFrames(curve: download.curve) { fraction, _ in
                                ProgressRing(progress: fraction, lineWidth: 4, showsPercentage: false, interpolated: true)
                            }
                            Image(systemName: "stop.fill").font(.system(size: 10, weight: .bold)).foregroundStyle(Prism.ink)
                        } else {
                            StageCheck(state: .now, size: 40)
                        }
                    }
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressableButtonStyle(scale: 0.9))
                .disabled(download.importing)
                .accessibilityLabel(download.importing ? "Importing" : "Cancel download")
                Text(download.importing ? "Importing" : download.progress.map { "\(Int($0 * 100)) %" } ?? "Starting")
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(Prism.ink2)
                    .transaction { $0.animation = nil }
            }
            .id(download.attempt)
            .transition(reduceMotion ? .opacity : .scale(scale: 0.9).combined(with: .opacity))
        } else {
            Button {
                get(app, version: nil, repo: repo, signAndInstall: true)
            } label: {
                Text("Get").frame(minWidth: 64)
            }
            .buttonStyle(.app(.primary, size: .medium))
            .disabled(store.unavailableReason(app.latest) != nil)
            .accessibilityLabel("Get \(app.name)")
            .accessibilityHint("Downloads, signs with your active certificate and shows the install prompt.")
            .transition(reduceMotion ? .opacity : .scale(scale: 0.9).combined(with: .opacity))
        }
    }

    private func moreMenu(_ app: RepoApp, version: RepoVersion, repo: Repository) -> some View {
        let reason = store.unavailableReason(version)
        return Menu {
            Button {
                get(app, version: version, repo: repo, signAndInstall: true)
            } label: {
                Label("Sign & Install", systemImage: "arrow.down.app")
            }
            .disabled(reason != nil)
            Button {
                get(app, version: version, repo: repo, signAndInstall: false)
            } label: {
                Label("Download & Review", systemImage: "slider.horizontal.3")
            }
            .disabled(reason != nil)
            if let link = version.downloadURL {
                Button {
                    UIPasteboard.general.string = link.absoluteString
                } label: {
                    Label("Copy Download Link", systemImage: "doc.on.doc")
                }
            }
        } label: {
            Image(systemName: "ellipsis").glassIconButton()
        }
        .accessibilityLabel("More for version \(version.version)")
    }

    /// Version · Size · iOS · Versions (light readouts, hairline dividers).
    private func statStrip(_ app: RepoApp) -> some View {
        let items: [(String, String)] = [
            (app.latest.version, "Version"),
            (app.latest.size?.byteString ?? "–", "Size"),
            (app.latest.minOSVersion.map { "\($0)+" } ?? "–", "iOS"),
            ("\(app.versions.count)", app.versions.count == 1 ? "Version" : "Versions")
        ]
        return HStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                if index > 0 {
                    Rectangle().fill(Prism.line).frame(width: 0.5, height: 38)
                }
                VStack(spacing: 2) {
                    Text(item.0)
                        .font(.title3.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(Prism.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text(item.1)
                        .font(Prism.Typeface.footnote)
                        .foregroundStyle(Prism.ink2)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.vertical, Space.x4)
        .padding(.horizontal, Space.x2)
        .prismContent(cornerRadius: 24)
    }

    @ViewBuilder
    private func actions(_ app: RepoApp, repo: Repository) -> some View {
        if let running = store.anyDownload(repoID: repo.id, app: app) {
            let download = running.state
            VStack(alignment: .leading, spacing: Space.x3) {
                HStack {
                    Text("\(download.importing ? "Importing" : "Downloading") \(running.version.version)")
                        .font(Prism.Typeface.headline)
                        .foregroundStyle(Prism.ink)
                    Spacer()
                    if !download.importing {
                        Button("Cancel") {
                            store.cancelDownload(repoID: repo.id, app: app, version: running.version, attempt: download.attempt)
                        }
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Prism.bad)
                        .frame(minHeight: 44)
                    }
                }
                if download.progress != nil && !download.importing {
                    PrismProgressFrames(curve: download.curve) { fraction, _ in
                        ProgressBar(progress: fraction, interpolated: true)
                    }
                } else {
                    PrismWaitingBar()
                }
                if !download.importing {
                    HStack {
                        Text(sizeText(download))
                        Spacer()
                        Text(speedText(download))
                    }
                    .font(Prism.Typeface.footnote)
                    .monospacedDigit()
                    .foregroundStyle(Prism.ink2)
                    .lineLimit(1)
                    .transaction { $0.animation = nil }
                }
            }
            .padding(Space.x4)
            .prismContent(cornerRadius: 24)
            .id(download.attempt)
            .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
        } else {
            let reason = store.unavailableReason(app.latest)
            VStack(spacing: Space.x2) {
                PrimaryButton(title: "Download & Review", systemImage: "slider.horizontal.3", style: .tinted, playsActivationHaptic: false) {
                    get(app, version: nil, repo: repo, signAndInstall: false)
                }
                .disabled(reason != nil)
                Text(reason.map { "Version \(app.latest.version): \($0) Pick another version below." }
                     ?? "Get signs with your active certificate and defaults, then shows the install prompt. Download & Review lets you change the options first.")
                    .font(Prism.Typeface.footnote)
                    .foregroundStyle(Prism.ink2)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }
            .transition(.opacity)
        }
    }

    private func descriptionSection(_ text: String) -> some View {
        CardSection("About", systemImage: "text.alignleft") {
            Text(text)
                .font(.subheadline)
                .foregroundStyle(Prism.ink)
                .lineLimit(expandedDescription ? nil : 5)
                .fixedSize(horizontal: false, vertical: true)
            if text.count > 220 {
                Button(expandedDescription ? "Less" : "More") {
                    withAnimation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion)) { expandedDescription.toggle() }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Prism.ink)
            }
        }
    }

    private func screenshots(_ urls: [URL]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Space.x3) {
                ForEach(urls, id: \.self) { url in
                    AsyncImage(url: url) { phase in
                        if let image = phase.image {
                            image.resizable().scaledToFit()
                        } else {
                            Rectangle().fill(Prism.well)
                                .frame(width: 166)
                                .overlay(PrismCheck(state: .now))
                        }
                    }
                    .frame(height: 340)
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Prism.line, lineWidth: 0.75))
                    .shadow(color: Prism.rgb(0x1E2860).opacity(0.16), radius: 12, x: 0, y: 8)
                }
            }
            .padding(.horizontal, Prism.Metrics.margin)
            .padding(.vertical, Space.x3)
        }
        .padding(.horizontal, -Prism.Metrics.margin)
        .accessibilityLabel("Screenshots")
    }

    /// Every version, newest first: version, size, date, minimum iOS, "Latest" on the top one, its
    /// own GET (that exact version) and a menu with Download & Review / Copy Download Link.
    private func versionsSection(_ app: RepoApp, repo: Repository) -> some View {
        let visible = showAllVersions ? app.versions : Array(app.versions.prefix(Self.collapsedVersions))
        return CardSection(app.versions.count > 1 ? "Versions (\(app.versions.count))" : "Version",
                           systemImage: "clock.arrow.circlepath") {
            LazyVStack(alignment: .leading, spacing: Space.x2) {
                ForEach(visible) { version in
                    versionRow(version, app: app, repo: repo)
                    if version.id != visible.last?.id { PrismHairline(inset: 0) }
                }
            }
            if app.versions.count > Self.collapsedVersions {
                Button(showAllVersions ? "Show fewer" : "Show all \(app.versions.count) versions") {
                    withAnimation(PrismMotion.animation(.listEdit, reduceMotion: reduceMotion)) { showAllVersions.toggle() }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Prism.ink)
            }
        }
    }

    private static let collapsedVersions = 5

    private func versionRow(_ version: RepoVersion, app: RepoApp, repo: Repository) -> some View {
        let reason = store.unavailableReason(version)
        return HStack(spacing: Space.x3) {
            VStack(alignment: .leading, spacing: Space.hair) {
                HStack(spacing: Space.x2) {
                    Text(version.version).font(.body.weight(.medium)).foregroundStyle(Prism.ink).lineLimit(1)
                    if version.id == app.latest.id {
                        StatusBadge(text: "Latest", kind: .success)
                    }
                }
                Text(versionDetail(version)).font(Prism.Typeface.footnote).foregroundStyle(Prism.ink2)
                if let reason {
                    Text(reason).font(Prism.Typeface.footnote).foregroundStyle(Prism.warn)
                }
            }
            Spacer(minLength: Space.x2)
            moreMenu(app, version: version, repo: repo)
            GetButton(repo: repo, app: app, version: version)
        }
        .accessibilityElement(children: .contain)
    }


    private func infoSection(_ app: RepoApp, repo: Repository) -> some View {
        CardSection("Information", systemImage: "info.circle") {
            if !app.bundleID.isEmpty {
                InfoRow(label: "Bundle ID", value: app.bundleID, copyable: true)
                SoftDivider()
            }
            if let developer = app.developer {
                InfoRow(label: "Developer", value: developer)
                SoftDivider()
            }
            if let category = app.category {
                InfoRow(label: "Category", value: category)
                SoftDivider()
            }
            InfoRow(label: "Source", value: repo.name)
        }
    }

    // MARK: Helpers

    private func get(_ app: RepoApp, version: RepoVersion?, repo: Repository, signAndInstall: Bool) {
        SourceActions.get(app, version: version, from: repo, signAndInstall: signAndInstall, store: store,
                          importer: importer, library: library, toasts: toasts, certificates: certificates)
    }

    private func versionDetail(_ version: RepoVersion) -> String {
        var parts: [String] = []
        if let build = version.buildVersion, build != version.version { parts.append("build \(build)") }
        if let date = version.date { parts.append(date.shortDate) }
        if let size = version.size { parts.append(size.byteString) }
        if let minOS = version.minOSVersion { parts.append("iOS \(minOS)+") }
        return parts.isEmpty ? "—" : parts.joined(separator: " · ")
    }

    private func sizeText(_ download: RepoDownload) -> String {
        if let expected = download.expected, expected > 0 {
            return "\(download.received.byteString) of \(expected.byteString)"
        }
        return download.received.byteString
    }

    private func speedText(_ download: RepoDownload) -> String {
        guard let speed = download.bytesPerSecond, speed > 0 else { return "" }
        var text = "\(Int64(speed).byteString)/s"
        if let expected = download.expected, expected > download.received {
            let seconds = Int(Double(expected - download.received) / speed)
            text += seconds < 60 ? " · \(max(seconds, 1)) s left" : " · \(seconds / 60) min left"
        }
        return text
    }
}
