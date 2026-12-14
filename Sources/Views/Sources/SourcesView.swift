import SwiftUI

/// Sources tab (PrismF-Sources): the All Apps card, then "Your sources" as one Prism group whose
/// rows show apps · freshness, a spectral refresh ring, or the error with Retry. Offline, a banner
/// replaces All Apps and the rows read "saved … ago" (PrismF-SourcesOffline).
struct SourcesView: View {
    @EnvironmentObject private var store: RepositoryStore
    @ObservedObject private var connectivity = Connectivity.shared
    @State private var showAdd = false
    /// Rows currently playing the shared delete animation.
    @State private var deletePhases: [UUID: DeletePhase] = [:]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// No confirmation: the shared delete animation plays, then the unchanged removal runs.
    private func animatedRemove(_ id: UUID) {
        guard deletePhases[id] == nil, store.repository(id) != nil else { return }
        DeleteMotion.run(reduceMotion: reduceMotion, setPhase: { deletePhases[id] = $0 }) {
            store.remove(id)
        }
    }

    private var offline: Bool { connectivity.isOffline && !store.repositories.isEmpty }

    var body: some View {
        let order = store.repositories.map(\.id)
        NavigationStack {
            List {
                Group {
                if store.repositories.isEmpty {
                    Section {
                        EmptyStateView(
                            systemImage: "shippingbox",
                            title: "No sources yet",
                            message: "Add a source URL to browse its apps, then sign and install them in one tap.",
                            actionTitle: "Add Source",
                            action: { showAdd = true }
                        )
                        .emptyStateEntrance()
                        .padding(.top, Space.x8)
                        .prismPlainRow()
                    }
                } else {
                    Section {
                        if offline {
                            offlineBanner
                                .prismPlainRow(top: Space.x2, bottom: Space.x2)
                                .transition(.opacity.combined(with: .move(edge: .top)))
                        } else {
                            NavigationLink {
                                AllSourceAppsView()
                            } label: {
                                allAppsCard
                            }
                            .buttonStyle(PressableButtonStyle(scale: 0.985))
                            .prismPlainRow(top: Space.x2, bottom: Space.x2)
                        }
                    }
                    Section {
                        ForEach(store.repositories) { repo in
                            NavigationLink {
                                RepositoryView(repoID: repo.id)
                            } label: {
                                RepositoryRow(repo: repo, refreshing: store.refreshing.contains(repo.id), offline: offline) {
                                    store.startRefresh(repo.id)
                                }
                            }
                            .deleteExit(deletePhases[repo.id])
                            .listRowBackground(RowSurface().deleteExit(deletePhases[repo.id]))
                            .listRowSeparatorTint(Prism.line)
                            .alignmentGuide(.listRowSeparatorLeading) { _ in 60 }
                            .swipeActions(edge: .trailing) {
                                // Not `role: .destructive`: that makes List remove the row before the animation plays.
                                Button {
                                    animatedRemove(repo.id)
                                } label: {
                                    Label("Remove", systemImage: "trash")
                                }
                                .tint(Theme.danger)
                            }
                            .swipeActions(edge: .leading) {
                                Button {
                                    Task { await store.refresh(repo.id) }
                                } label: {
                                    Label("Refresh", systemImage: "arrow.clockwise")
                                }
                                .tint(Prism.rgb(0x1B2134))
                            }
                            .contextMenu {
                                Button {
                                    Task { await store.refresh(repo.id) }
                                } label: {
                                    Label("Refresh", systemImage: "arrow.clockwise")
                                }
                                Button {
                                    UIPasteboard.general.string = repo.url.absoluteString
                                } label: {
                                    Label("Copy Source URL", systemImage: "doc.on.doc")
                                }
                                Button(role: .destructive) {
                                    animatedRemove(repo.id)
                                } label: {
                                    Label("Remove Source", systemImage: "trash")
                                }
                            }
                        }
                        .onMove { offsets, destination in
                            store.move(from: offsets, to: destination, snapshot: order, deleting: !deletePhases.isEmpty)
                        }
                    } header: {
                        SectionHeader("Your sources")
                    } footer: {
                        if offline {
                            Text("Downloads and refreshing need a connection. Signing and installing apps already in your library still work.")
                                .font(Prism.Typeface.footnote)
                                .foregroundStyle(Prism.ink2)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: .infinity)
                                .padding(.top, Space.x3)
                        }
                    }
                }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(PrismGround())
            .animation(PrismMotion.animation(.listEdit, reduceMotion: reduceMotion), value: offline)
            .refreshable { await store.refreshAll() }
            .navigationTitle("Sources")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showAdd = true
                    } label: {
                        Image(systemName: "plus").glassIconButton()
                    }
                    .accessibilityLabel("Add Source")
                }
                ToolbarItem(placement: .navigationBarLeading) {
                    if store.repositories.count > 1 { EditButton() }
                }
            }
            .sheet(isPresented: $showAdd) {
                AddSourceSheet()
                    .sheetChrome()
            }
            // Starts store-owned refreshes; nothing here can cancel them.
            .onAppear { store.refreshIfStale() }
        }
    }

    /// All Apps: a fanned stack of the first three icons, the total and the source count.
    private var allAppsCard: some View {
        let icons = Array(store.allApps.prefix(3))
        return HStack(spacing: Space.x4) {
            ZStack(alignment: .leading) {
                if icons.isEmpty {
                    IconTile(systemImage: "square.grid.2x2", color: Prism.ink, size: 44)
                }
                ForEach(Array(icons.enumerated()), id: \.offset) { index, entry in
                    RemoteIcon(url: entry.app.iconURL, name: entry.app.name, size: 44)
                        .rotationEffect(.degrees(Double(index - 1) * -6))
                        .offset(x: CGFloat(index) * 14)
                        .zIndex(Double(index))
                }
            }
            .frame(width: 44 + CGFloat(max(icons.count - 1, 0)) * 14, height: 52, alignment: .leading)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("All Apps")
                    .font(Prism.Typeface.headline)
                    .foregroundStyle(Prism.ink)
                Text("\(store.allApps.count) app\(store.allApps.count == 1 ? "" : "s") from \(store.repositories.count) source\(store.repositories.count == 1 ? "" : "s")")
                    .font(.subheadline)
                    .foregroundStyle(Prism.ink2)
                    .numericTransition()
                    .lineLimit(1)
            }
            Spacer(minLength: Space.x2)
            PrismChevron()
        }
        .padding(.horizontal, Space.x4)
        .frame(minHeight: 72)
        .prismContent(cornerRadius: 24)
        .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    /// Offline (PrismF-SourcesOffline): the saved lists stay browsable; Retry refreshes everything.
    private var offlineBanner: some View {
        HStack(spacing: Space.x3) {
            Image(systemName: "wifi.slash")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Prism.warn)
                .frame(width: 34, height: 34)
                .background(Circle().fill(Prism.warn.opacity(0.11)))
                .overlay(Circle().strokeBorder(Prism.warn.opacity(0.35), lineWidth: 0.75))
            VStack(alignment: .leading, spacing: 2) {
                Text("You\u{2019}re offline")
                    .font(Prism.Typeface.headline)
                    .foregroundStyle(Prism.ink)
                Text(savedText)
                    .font(.subheadline)
                    .foregroundStyle(Prism.ink2)
                    .lineLimit(2)
            }
            Spacer(minLength: Space.x2)
            Button {
                Task { await store.refreshAll() }
            } label: {
                Label("Retry", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.app(.tinted, size: .compact))
        }
        .padding(.horizontal, Space.x4)
        .padding(.vertical, Space.x3)
        .prismContent(cornerRadius: 24)
        .accessibilityElement(children: .combine)
    }

    private var savedText: String {
        guard let newest = store.repositories.compactMap(\.lastUpdated).max() else { return "Showing saved lists." }
        return "Showing lists saved \(RepositoryRow.relative(newest))."
    }
}

/// One source row: initial tile or icon, name, "112 apps · updated 5 min ago" (offline: "saved …"),
/// then the spectral refresh ring, Retry or a chevron (the List's).
struct RepositoryRow: View {
    let repo: Repository
    var refreshing = false
    var offline = false
    var onRetry: (() -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var neverLoaded: Bool { repo.apps.isEmpty && repo.lastUpdated == nil }

    var body: some View {
        HStack(spacing: Space.x3) {
            RemoteIcon(url: repo.iconURL, name: repo.name, size: 34)
                .opacity(offline && neverLoaded ? 0.5 : 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(repo.name)
                    .font(.body.weight(.medium))
                    .foregroundStyle(offline && neverLoaded ? Prism.ink3 : Prism.ink)
                    .lineLimit(1)
                Text(detail)
                    .font(Prism.Typeface.footnote)
                    .foregroundStyle(showsError ? Prism.bad : (offline && neverLoaded ? Prism.ink3 : Prism.ink2))
                    .lineLimit(1)
                    .contentTransition(.opacity)
            }
            Spacer(minLength: Space.x2)
            if refreshing {
                StageCheck(state: .now)
                    .accessibilityLabel("Refreshing")
                    .transition(reduceMotion ? .opacity : .scale.combined(with: .opacity))
            } else if showsError, let onRetry {
                Button("Retry", action: onRetry)
                    .buttonStyle(.app(.tinted, size: .compact))
                    .transition(reduceMotion ? .opacity : .scale.combined(with: .opacity))
            }
        }
        .frame(minHeight: 52)
        .animation(PrismMotion.animation(.selection, reduceMotion: reduceMotion), value: refreshing)
    }

    private var showsError: Bool { repo.lastError != nil && !refreshing && !offline }

    private var detail: String {
        if refreshing { return "Refreshing\u{2026}" }
        if let error = repo.lastError, !offline { return "Couldn\u{2019}t refresh. \(error)" }
        if neverLoaded { return offline ? "Never loaded" : "Not loaded yet" }
        var parts = ["\(repo.apps.count) app\(repo.apps.count == 1 ? "" : "s")"]
        if let updated = repo.lastUpdated {
            parts.append((offline ? "saved " : "updated ") + Self.relative(updated))
        }
        return parts.joined(separator: " · ")
    }

    static func relative(_ date: Date) -> String {
        if Date().timeIntervalSince(date) < 60 { return "just now" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    static func lastUpdatedText(_ date: Date) -> String {
        if Date().timeIntervalSince(date) < 60 { return "Updated just now" }
        return "Last updated \(relative(date))"
    }
}

// MARK: - Add source

struct AddSourceSheet: View {
    @EnvironmentObject private var store: RepositoryStore
    @EnvironmentObject private var toasts: ToastCenter
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var text = ""
    @State private var adding = false
    @State private var addTask: Task<Void, Never>?
    @State private var error: String?
    @State private var shakes = 0
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.x4) {
                    VStack(alignment: .leading, spacing: Space.x2) {
                        SectionHeader("Source URL")
                        HStack(spacing: Space.x3) {
                            Image(systemName: "link")
                                .font(.body.weight(.medium))
                                .foregroundStyle(Prism.ink2)
                            TextField("https://example.com/source.json", text: $text)
                                .keyboardType(.URL)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .submitLabel(.go)
                                .focused($focused)
                                .onSubmit { add() }
                                .font(.body)
                                .foregroundStyle(Prism.ink)
                            if text.isEmpty {
                                Button("Paste") {
                                    if let pasted = UIPasteboard.general.string {
                                        text = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
                                        Haptics.selection()
                                    }
                                }
                                .buttonStyle(.app(.tinted, size: .compact))
                                .accessibilityLabel("Paste from Clipboard")
                            }
                        }
                        .focusGlow(focused, invalid: error != nil)
                        .shake(shakes)
                    }

                    if let error {
                        HStack(alignment: .top, spacing: Space.x3) {
                            PrismCheck(state: .bad, size: 22)
                            Text(error)
                                .font(.footnote)
                                .foregroundStyle(Prism.ink)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        .padding(Space.x4)
                        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Prism.bad.opacity(0.08)))
                        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Prism.bad.opacity(0.25), lineWidth: 0.75))
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }

                    PrimaryButton(title: adding ? "Checking source\u{2026}" : "Add Source", systemImage: "plus", isLoading: adding) {
                        add()
                    }
                    .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                    .padding(.top, Space.x2)

                    Text("Works with the common source formats, including older layouts. Apps install through your own certificate, like any IPA you import.")
                        .font(Prism.Typeface.footnote)
                        .foregroundStyle(Prism.ink2)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal)
                }
                .padding(.horizontal, Prism.Metrics.margin)
                .padding(.vertical, Space.x4)
                .animation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion), value: error)
            }
            .navigationTitle("Add Source")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        addTask?.cancel()
                        dismiss()
                    }
                }
            }
            .onAppear { focused = true }
            .onDisappear { addTask?.cancel() }
        }
    }

    private func add() {
        guard !adding else { return }
        focused = false
        adding = true
        error = nil
        addTask = Task { @MainActor in
            do {
                let repo = try await store.add(text, animation: PrismMotion.animation(.listEdit, reduceMotion: reduceMotion))
                adding = false
                toasts.show("Added \(repo.name) · \(repo.apps.count) app\(repo.apps.count == 1 ? "" : "s")", kind: .success)
                dismiss()
            } catch {
                guard !Task.isCancelled else { return }
                adding = false
                self.error = error.localizedDescription
                Haptics.error()
                if !reduceMotion { withAnimation(.linear(duration: 0.45)) { shakes += 1 } }
            }
        }
    }
}

// MARK: - One source

struct RepositoryView: View {
    let repoID: UUID

    @EnvironmentObject private var store: RepositoryStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Debounced, off-main search; one row per app (apps are merged per bundle ID when parsed).
    @StateObject private var search = SourceSearch(sortByName: false)

    private var repo: Repository? { store.repository(repoID) }

    var body: some View {
        Group {
            if let repo {
                List {
                    if search.trimmedQuery.isEmpty {
                        Section {
                            header(repo)
                                .prismPlainRow(top: Space.x2, bottom: Space.x2)
                        }
                    }
                    Section {
                        let apps = search.results
                        if repo.apps.isEmpty && store.refreshing.contains(repo.id) || (search.isLoading && !repo.apps.isEmpty) {
                            LoadingSkeleton(rows: 4)
                                .padding(.vertical, Space.x1)
                                .listRowBackground(RowSurface())
                        } else if repo.apps.isEmpty {
                            SourceListNote(text: "This source doesn\u{2019}t list any apps yet.")
                        } else if apps.isEmpty {
                            SourceListNote(text: "No apps match \u{201C}\(search.trimmedQuery)\u{201D}.")
                        }
                        ForEach(apps) { entry in
                            SourceAppLink(repo: entry.repo, app: entry.app)
                                .prismSourceRow()
                        }
                    } header: {
                        SectionHeader(search.trimmedQuery.isEmpty ? "Apps" : "Results")
                    }
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
                .background(PrismGround())
                .animation(PrismMotion.animation(.listEdit, reduceMotion: reduceMotion), value: search.results.map(\.id))
                .refreshable { await store.refresh(repoID) }
                .searchable(text: $search.query, prompt: "Search \(repo.name)")
                .navigationTitle(repo.name)
                .navigationBarTitleDisplayMode(.inline)
            } else {
                EmptyStateView(systemImage: "shippingbox", title: "Source removed", message: "This source is no longer in your list.")
                    .frame(maxHeight: .infinity)
                    .background(PrismGround())
            }
        }
        .onReceive(store.$repositories) { repositories in
            let current = repositories.first { $0.id == repoID }
            search.update(current.map { repo in repo.apps.map { SourceEntry(repo: repo, app: $0) } } ?? [])
        }
    }

    private func header(_ repo: Repository) -> some View {
        VStack(alignment: .leading, spacing: Space.x3) {
            HStack(spacing: Space.x4) {
                RemoteIcon(url: repo.iconURL, name: repo.name, size: 60)
                VStack(alignment: .leading, spacing: 2) {
                    Text(repo.name)
                        .font(Prism.Typeface.title2)
                        .tracking(-0.4)
                        .foregroundStyle(Prism.ink)
                        .lineLimit(2)
                    Text(repo.url.host ?? repo.url.absoluteString)
                        .font(Prism.Typeface.footnote)
                        .foregroundStyle(Prism.ink2)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if store.refreshing.contains(repo.id) { PrismCheck(state: .now) }
            }
            if let subtitle = repo.subtitle {
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(Prism.ink2)
                    .lineLimit(4)
            }
            if let error = repo.lastError, !store.refreshing.contains(repo.id) {
                ErrorState(title: "Couldn\u{2019}t refresh this source",
                           message: "\(error) The apps below are from the last successful refresh.",
                           details: repo.lastErrorDetail, onRetry: { store.startRefresh(repo.id) },
                           compact: true)
            }
            HStack(spacing: Space.x2) {
                StatusBadge(text: "\(repo.apps.count) apps", systemImage: "square.grid.2x2", kind: .info)
                let versions = repo.apps.reduce(0) { $0 + $1.versions.count }
                if versions > repo.apps.count {
                    StatusBadge(text: "\(versions) versions", systemImage: "clock.arrow.circlepath", kind: .neutral)
                }
                if let website = repo.website {
                    Link(destination: website) {
                        StatusBadge(text: "Website", systemImage: "safari", kind: .neutral)
                    }
                }
            }
            if let updated = repo.lastUpdated {
                Text(RepositoryRow.lastUpdatedText(updated))
                    .font(Prism.Typeface.caption)
                    .foregroundStyle(Prism.ink3)
            }
        }
        .padding(Space.x4)
        .prismContent(cornerRadius: 24)
    }
}

/// A one-line note inside a source list (empty, no match).
private struct SourceListNote: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(Prism.ink2)
            .frame(maxWidth: .infinity, minHeight: 52)
            .listRowBackground(RowSurface())
    }
}

extension View {
    /// A source app row inside an inset-grouped Prism list: M1 row surface, hairline from the text.
    func prismSourceRow() -> some View {
        listRowBackground(RowSurface())
            .listRowSeparatorTint(Prism.line)
            .alignmentGuide(.listRowSeparatorLeading) { _ in 64 }
    }
}

// MARK: - All apps

struct AllSourceAppsView: View {
    @EnvironmentObject private var store: RepositoryStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Debounced, off-main search and sort; one row per app per source.
    @StateObject private var search = SourceSearch(sortByName: true)

    var body: some View {
        List {
            Section {
                let items = search.results
                if search.isLoading && !store.repositories.isEmpty {
                    LoadingSkeleton(rows: 4)
                        .padding(.vertical, Space.x1)
                        .listRowBackground(RowSurface())
                } else if items.isEmpty {
                    SourceListNote(text: search.trimmedQuery.isEmpty ? "Your sources have no apps." : "No apps match \u{201C}\(search.trimmedQuery)\u{201D}.")
                }
                ForEach(items) { entry in
                    SourceAppLink(repo: entry.repo, app: entry.app, showsSource: true)
                        .prismSourceRow()
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(PrismGround())
        .animation(PrismMotion.animation(.listEdit, reduceMotion: reduceMotion), value: search.results.map(\.id))
        .refreshable { await store.refreshAll() }
        .searchable(text: $search.query, prompt: "Search all sources")
        .navigationTitle("All Apps")
        .navigationBarTitleDisplayMode(.inline)
        .onReceive(store.$repositories) { repositories in
            search.update(repositories.flatMap { repo in repo.apps.map { SourceEntry(repo: repo, app: $0) } })
        }
    }
}

// MARK: - Rows

/// A source app row that opens the detail page, with a GET button.
struct SourceAppLink: View {
    let repo: Repository
    let app: RepoApp
    var showsSource = false

    var body: some View {
        NavigationLink {
            SourceAppDetailView(repoID: repo.id, appID: app.id)
        } label: {
            SourceAppRow(repo: repo, app: app, showsSource: showsSource)
        }
    }
}

/// Prism source app row: lit icon, name (16 medium), subtitle and "v4.2 · 38 MB · Category".
struct SourceAppRow: View {
    let repo: Repository
    let app: RepoApp
    var showsSource = false

    @EnvironmentObject private var store: RepositoryStore

    var body: some View {
        HStack(spacing: Space.x3) {
            RemoteIcon(url: app.iconURL, name: app.name, size: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.name)
                    .font(.body.weight(.medium))
                    .foregroundStyle(Prism.ink)
                    .lineLimit(1)
                Text(secondLine)
                    .font(Prism.Typeface.footnote)
                    .foregroundStyle(Prism.ink2)
                    .lineLimit(1)
                HStack(spacing: Space.x1) {
                    Text(thirdLine)
                        .font(Prism.Typeface.caption)
                        .foregroundStyle(Prism.ink3)
                        .lineLimit(1)
                    if app.versions.count > 1 {
                        Text("\(app.versions.count) versions")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Prism.ink2)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Prism.ink.opacity(0.065)))
                            .fixedSize()
                            .accessibilityLabel("\(app.versions.count) versions available")
                    }
                }
            }
            Spacer(minLength: 8)
            GetButton(repo: repo, app: app)
        }
        .padding(.vertical, 6)
    }

    private var secondLine: String {
        if showsSource { return repo.name }
        return app.subtitle ?? app.developer ?? app.bundleID
    }

    private var thirdLine: String {
        var parts = ["v\(app.latest.version)"]
        if let size = app.latest.size { parts.append(size.byteString) }
        if let reason = store.unavailableReason(app.latest) {
            parts.append(reason)
        } else if let category = app.category {
            parts.append(category)
        }
        return parts.joined(separator: " · ")
    }
}

/// Prism GET pill (tinted capsule, ink label). Tap = download, sign with your defaults and show
/// the install prompt. While downloading: the spectral ring with a stop glyph (tap to cancel).
/// `version` nil = the latest; a version without a usable download link shows a disabled pill.
struct GetButton: View {
    let repo: Repository
    let app: RepoApp
    var version: RepoVersion? = nil

    @EnvironmentObject private var store: RepositoryStore
    @EnvironmentObject private var importer: ImportCoordinator
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var toasts: ToastCenter
    @EnvironmentObject private var certificates: CertificateStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var build: RepoVersion { version ?? app.latest }

    var body: some View {
        Group {
            if let download = store.download(repoID: repo.id, app: app, version: build) {
                Button {
                    if !download.importing { store.cancelDownload(repoID: repo.id, app: app, version: build, attempt: download.attempt) }
                } label: {
                    ZStack {
                        if download.importing || download.progress == nil {
                            StageCheck(state: .now, size: 28)
                        } else {
                            PrismProgressFrames(curve: download.curve) { fraction, _ in
                                ProgressRing(progress: fraction, lineWidth: 3, showsPercentage: false, interpolated: true)
                            }
                            Image(systemName: "stop.fill")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(Prism.ink)
                        }
                    }
                    .frame(width: 30, height: 30)
                    .frame(width: 72, height: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressableButtonStyle(scale: 0.9))
                .id(download.attempt)
                .disabled(download.importing)
                .accessibilityLabel(download.importing ? "Importing" : "Cancel download")
                .transition(reduceMotion ? .opacity : .scale(scale: 0.8).combined(with: .opacity))
            } else {
                let reason = store.unavailableReason(build)
                Button {
                    SourceActions.get(app, version: version, from: repo, signAndInstall: true, store: store,
                                      importer: importer, library: library, toasts: toasts, certificates: certificates)
                } label: {
                    Text("Get")
                        .frame(minWidth: 40)
                }
                .buttonStyle(.app(.tinted, size: .compact))
                .disabled(reason != nil)
                .accessibilityLabel(version == nil ? "Get \(app.name)" : "Get \(app.name) \(build.version)")
                .accessibilityHint(reason ?? "")
                .transition(reduceMotion ? .opacity : .scale(scale: 0.8).combined(with: .opacity))
            }
        }
        .animation(PrismMotion.animation(.selection, reduceMotion: reduceMotion),
                   value: store.download(repoID: repo.id, app: app, version: build)?.attempt)
        .animation(PrismMotion.animation(.selection, reduceMotion: reduceMotion),
                   value: store.download(repoID: repo.id, app: app, version: build)?.importing)
    }
}

enum SourceActions {
    /// Starts a download. Sign & Install needs a certificate; without one it falls back to review.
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

// MARK: - Remote images

/// Source icon cache: memory (NSCache, thread-safe) backed by Caches/SourceIcons on disk,
/// so icons show instantly on the next launch, before any network request.
final class RemoteImageCache: @unchecked Sendable {
    static let shared = RemoteImageCache()
    private let cache = NSCache<NSURL, UIImage>()
    private let folder: URL = {
        let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SourceIcons", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    func image(for url: URL) -> UIImage? { cache.object(forKey: url as NSURL) }

    func store(_ image: UIImage, for url: URL) {
        cache.setObject(image, forKey: url as NSURL)
        if let data = image.pngData() { try? data.write(to: fileURL(for: url), options: .atomic) }
    }

    /// Reads the on-disk copy (call off the main thread).
    func diskImage(for url: URL) -> UIImage? {
        guard let data = try? Data(contentsOf: fileURL(for: url)), let image = UIImage(data: data) else { return nil }
        cache.setObject(image, forKey: url as NSURL)
        return image
    }

    private func fileURL(for url: URL) -> URL {
        // Stable FNV-1a hash of the URL (String.hashValue changes every launch).
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in url.absoluteString.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
        return folder.appendingPathComponent(String(hash, radix: 16) + ".png")
    }
}

/// App icon loaded from a URL, falling back to the gradient initial tile.
struct RemoteIcon: View {
    let url: URL?
    let name: String
    var size: CGFloat = 52

    @State private var image: UIImage?

    init(url: URL?, name: String, size: CGFloat = 52) {
        self.url = url
        self.name = name
        self.size = size
        _image = State(initialValue: url.flatMap { RemoteImageCache.shared.image(for: $0) })
    }

    var body: some View {
        AppIconView(image: image, name: name, size: size)
            .task(id: url) { await load() }
    }

    private func load() async {
        guard let url else { image = nil; return }
        if let cached = RemoteImageCache.shared.image(for: url) {
            image = cached
            return
        }
        if let onDisk = await Task.detached(priority: .userInitiated, operation: { RemoteImageCache.shared.diskImage(for: url) }).value {
            image = onDisk
            return
        }
        guard let result = try? await URLSession.shared.data(from: url),
              let decoded = UIImage(data: result.0) else { return }
        let small = LibraryStore.downsampled(decoded, to: 180)
        RemoteImageCache.shared.store(small, for: url)
        withAnimation(.easeInOut(duration: 0.2)) { image = small }
    }
}
