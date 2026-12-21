import SwiftUI

/// Sources: the newest app, the sources themselves, and what else is new.
struct SourcesView: View {
    @EnvironmentObject private var store: RepositoryStore
    @ObservedObject private var connectivity = Connectivity.shared
    @State private var showAdd = false
    /// Kept while the sheet is closed: checks take a while, and nothing written there is lost.
    @State private var draft = SourceDraft()
    @State private var editMode: EditMode = .inactive
    /// The newest apps of all sources. Sources can list thousands, so this is worked out when they
    /// change, not every time the page is drawn.
    @State private var latest: [SourceEntry] = []
    /// Rows currently playing the shared delete animation.
    @State private var deletePhases: [UUID: DeletePhase] = [:]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// No confirmation: the shared delete animation plays, then the source is removed.
    private func animatedRemove(_ id: UUID) {
        guard deletePhases[id] == nil, store.repository(id) != nil else { return }
        DeleteMotion.run(reduceMotion: reduceMotion, setPhase: { deletePhases[id] = $0 }) {
            store.remove(id)
        }
    }

    private var offline: Bool { connectivity.isOffline && !store.repositories.isEmpty }

    var body: some View {
        NavigationStack {
            Group {
                if store.repositories.isEmpty { empty } else { filled }
            }
            .sheet(isPresented: $showAdd) { AddSourceSheet(draft: draft).sheetChrome() }
            // Refreshes belong to the store; nothing here can cancel them.
            .onAppear { store.refreshIfStale() }
            .onReceive(store.$repositories) { list in
                latest = SourceNews.latest(list, limit: 7)
                if list.count < 2 { editMode = .inactive }
            }
        }
        .prismBars()
    }

    private var empty: some View {
        PrismScreen("Sources") {
            PrismStatement("Add your first source",
                           message: "A source is a web address that lists apps. Once it\u{2019}s added, its apps appear here and updates are checked for you. Nothing is downloaded until you choose an app.",
                           large: true, marked: true) {
                Button { showAdd = true } label: { Label("Add Source", systemImage: "plus") }
                    .buttonStyle(.app(.primary)).fixedSize(horizontal: true, vertical: false)
            }
            .padding(.top, 80)
            .emptyStateEntrance()
        }
    }

    private var filled: some View {
        let order = store.repositories.map(\.id)
        return List {
            Section {
                VStack(alignment: .leading, spacing: 14) {
                    PrismListTop(title: "Sources").padding(.bottom, -14)
                    if offline { offlineTile }
                    if let first = latest.first {
                        NewestAppTile(first)
                    } else if !offline {
                        PrismStatement(store.refreshing.isEmpty ? "No apps yet" : "Loading the apps",
                                       message: store.refreshing.isEmpty ? "Your sources don\u{2019}t list any." : nil)
                            .padding(.vertical, Space.x5)
                    }
                }
                .padding(.horizontal, Prism.Metrics.margin)
                .padding(.bottom, 14)
                .prismClearRow()
            }
            .prismListLead()
            Section {
                NavigationLink { AllSourceAppsView() } label: {
                    AppRow("All Apps", detail: Text("From every source")) { _ in
                        Image(systemName: "square.stack.3d.up").font(.system(size: 17, weight: .semibold)).foregroundStyle(Prism.ink)
                            .frame(width: 40, height: 40).prismRecess(radius: 10.4)
                    } trailing: {
                        PrismMoreLabelValue(value: count.formatted())
                    }
                }
                .buttonStyle(RowPressStyle())
                .prismTileRow()
                .accessibilityLabel("All Apps, \(count)")
                ForEach(store.repositories) { repo in
                    sourceRow(repo)
                }
                .onMove { offsets, destination in
                    store.move(from: offsets, to: destination, snapshot: order, deleting: !deletePhases.isEmpty)
                }
            } header: {
                header("Your sources", note: "\(store.repositories.count)")
            }
            if latest.count > 1 {
                Section {
                    ForEach(latest.dropFirst()) { entry in
                        SourceAppRow(repo: entry.repo, app: entry.app).prismTileRow()
                    }
                } header: {
                    header(SourceNews.isThisWeek(latest) ? "This week" : "Latest", note: nil)
                } footer: {
                    if offline {
                        PrismFootnote("Apps already in your library can still be signed and installed.").listRowInsets(EdgeInsets())
                    }
                }
            }
        }
        .prismList()
        .navigationLinkIndicatorVisibility(.hidden)
        .environment(\.editMode, $editMode)
        .modifier(PrismChrome(title: "Sources", shown: 34, overList: true))
        .animation(PrismMotion.animation(.listEdit, reduceMotion: reduceMotion), value: offline)
        .refreshable { await store.refreshAll() }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if editMode.isEditing {
                    Button("Done") { withAnimation { editMode = .inactive } }
                } else {
                    Button { showAdd = true } label: { Image(systemName: "plus") }.accessibilityLabel("Add Source")
                    Menu {
                        Button { Task { await store.refreshAll() } } label: { Label("Refresh All", systemImage: "arrow.clockwise") }
                        if store.repositories.count > 1 {
                            Button { withAnimation { editMode = .active } } label: { Label("Edit List", systemImage: "arrow.up.arrow.down") }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .accessibilityLabel("More")
                }
            }
        }
    }

    private func header(_ title: String, note: String?) -> some View {
        PrismGroupTitle(title, note: note).textCase(nil).listRowInsets(EdgeInsets())
    }

    private var count: Int { store.repositories.reduce(0) { $0 + $1.apps.count } }

    private var offlineTile: some View {
        AdaptiveRow(spacing: 14, alignment: .center) {
            PrismWell(systemImage: "wifi.slash")
            VStack(alignment: .leading, spacing: 3) {
                Text("You\u{2019}re offline").prismText(.row).foregroundStyle(Prism.ink)
                Text(saved ?? "Get works again once you\u{2019}re connected").prismText(.rowDetail).foregroundStyle(Prism.ink2)
            }
            Spacer(minLength: 0)
            Button("Retry") { Task { await store.refreshAll() } }
                .buttonStyle(.app(.secondary, size: .compact))
                .fixedSize()
                .accessibilityHint("Tries to refresh every source")
        }
        .padding(.horizontal, Prism.Metrics.inset)
        .padding(.vertical, 14)
        .frame(minHeight: 70)
        .prismTile()
    }

    private var saved: String? {
        store.repositories.compactMap(\.lastUpdated).max().map { "Saved copy from \($0.recentText().lowercasedDay)" }
    }

    private func sourceRow(_ repo: Repository) -> some View {
        NavigationLink {
            RepositoryView(repoID: repo.id)
        } label: {
            RepositoryRow(repo: repo, refreshing: store.refreshing.contains(repo.id), offline: offline) {
                store.startRefresh(repo.id)
            }
        }
        .buttonStyle(RowPressStyle())
        .deleteExit(deletePhases[repo.id])
        .prismTileRow()
        .swipeActions(edge: .trailing) {
            // Not `role: .destructive`: that makes List remove the row before the exit plays.
            Button { animatedRemove(repo.id) } label: { Label("Remove", systemImage: "trash") }.tint(Prism.rgb(0xC43A2E))
        }
        .swipeActions(edge: .leading) {
            Button { store.startRefresh(repo.id) } label: { Label("Refresh", systemImage: "arrow.clockwise") }.tint(Prism.rgb(0x2C2E31))
        }
        .contextMenu {
            Button { store.startRefresh(repo.id) } label: { Label("Refresh", systemImage: "arrow.clockwise") }
            Button { UIPasteboard.general.string = repo.url.absoluteString } label: { Label("Copy Source URL", systemImage: "doc.on.doc") }
            Button(role: .destructive) { animatedRemove(repo.id) } label: { Label("Remove Source", systemImage: "trash") }
        }
    }
}

/// A count and the way on, at the end of a row.
private struct PrismMoreLabelValue: View {
    let value: String

    var body: some View {
        HStack(spacing: Space.x2) {
            Text(value).prismText(.detail).monospacedDigit().foregroundStyle(Prism.ink2)
            PrismChevron()
        }
    }
}

private extension String {
    /// "yesterday" in a sentence; "9:30" and "Dec 2" stay as they are.
    var lowercasedDay: String { self == "Yesterday" ? "yesterday" : self }
}

/// One source: icon, name, how much it lists and how fresh that is.
struct RepositoryRow: View {
    let repo: Repository
    var refreshing = false
    var offline = false
    var onRetry: (() -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var neverLoaded: Bool { repo.apps.isEmpty && repo.lastUpdated == nil }
    private var showsError: Bool { repo.lastError != nil && !refreshing && !offline }

    var body: some View {
        AppRow(repo.name, detail: Text(detail), shorter: showsError ? ["Couldn\u{2019}t refresh"] : [],
               detailInk: showsError ? Prism.signal : Prism.ink2, faded: offline && neverLoaded) { _ in
            SourceGlyph(url: repo.iconURL, name: repo.name)
        } trailing: {
            if refreshing {
                PrismSpinner().accessibilityLabel("Refreshing").transition(.handover)
            } else if showsError, let onRetry {
                Button("Retry", action: onRetry).buttonStyle(.app(.secondary, size: .compact)).transition(.handover)
            } else {
                PrismChevron().transition(.handover)
            }
        }
        .animation(PrismMotion.animation(.selection, reduceMotion: reduceMotion), value: refreshing)
    }

    private var detail: String {
        if refreshing { return repo.apps.isEmpty ? "Loading its apps" : "\(LibraryTimeline.apps(repo.apps.count)) \u{00B7} refreshing" }
        if let error = repo.lastError, !offline { return "Couldn\u{2019}t refresh. \(error)" }
        if neverLoaded { return offline ? "Never loaded" : "Not loaded yet" }
        var parts = [LibraryTimeline.apps(repo.apps.count)]
        if let updated = repo.lastUpdated { parts.append("\(offline ? "saved" : "updated") \(updated.recentText().lowercasedDay)") }
        return parts.joined(separator: " \u{00B7} ")
    }

    static func updatedText(_ date: Date) -> String { "updated \(date.recentText().lowercasedDay)" }
}

// MARK: - One source

struct RepositoryView: View {
    let repoID: UUID

    @EnvironmentObject private var store: RepositoryStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Debounced search off the main thread; one row per app.
    @StateObject private var search = SourceSearch(sortByName: false)

    private var repo: Repository? { store.repository(repoID) }

    var body: some View {
        if let repo {
            PrismScreen(repo.name, style: .named) { content(repo) }
            .scrollDismissesKeyboard(.immediately)
            .refreshable { await store.refresh(repoID) }
            .onReceive(store.$repositories) { list in
                guard let repo = list.first(where: { $0.id == repoID }) else { return }
                search.update(repo.apps.map { SourceEntry(repo: repo, app: $0) })
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button { store.startRefresh(repoID) } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                        Button { UIPasteboard.general.string = repo.url.absoluteString } label: { Label("Copy Source URL", systemImage: "doc.on.doc") }
                        if let website = repo.website { Link(destination: website) { Label("Website", systemImage: "safari") } }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .accessibilityLabel("More")
                }
            }
        } else {
            PrismScreen("Source", style: .inline) {
                PrismStatement("This source isn\u{2019}t here any more", message: "It was removed from your list.").padding(.top, Space.x6)
            }
        }
    }

    private func heading(_ repo: Repository) -> some View {
        AdaptiveRow(spacing: Space.x4, alignment: .center) {
            SourceGlyph(url: repo.iconURL, name: repo.name, size: 72)
            VStack(alignment: .leading, spacing: Space.x1) {
                Text(repo.name).prismText(repo.name.count > 18 ? .name : .title).foregroundStyle(Prism.ink).lineLimit(3).minimumScaleFactor(0.8).accessibilityAddTraits(.isHeader)
                if let host = repo.url.host { Text(host).prismText(.detail).foregroundStyle(Prism.ink2).lineLimit(1).truncationMode(.middle) }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .onGround()
        .accessibilityElement(children: .combine)
    }

    private func content(_ repo: Repository) -> some View {
        let refreshing = store.refreshing.contains(repo.id)
        return VStack(alignment: .leading, spacing: 0) {
            heading(repo).padding(.top, Space.x1)
            Text([repo.subtitle.map { $0.hasSuffix(".") ? $0 : $0 + "." }, refreshing ? "Refreshing." : repo.lastUpdated.map { "\(RepositoryRow.updatedText($0).capitalizedFirst)." }].compactMap { $0 }.joined(separator: " "))
                .prismText(.detail)
                .foregroundStyle(Prism.ink2)
                .lineLimit(5)
                .onGround()
                .padding(.top, Space.x3)
            if let website = repo.website {
                Link(destination: website) { Label("Website", systemImage: "safari") }
                    .buttonStyle(.app(.quiet, size: .medium))
                    .fixedSize()
                    .padding(.top, Space.x1)
            }
            if let error = repo.lastError, !refreshing {
                ErrorState(title: "Couldn\u{2019}t refresh this source",
                           message: "\(error) The apps below are from the last time it worked.",
                           details: repo.lastErrorDetail, onRetry: { store.startRefresh(repo.id) })
                    .padding(.top, Space.x5)
            }
            PrismSearchField(prompt: repo.apps.count == 1 ? "Search" : "Search \(repo.apps.count) apps", text: $search.query)
                .padding(.vertical, Space.x4)
            if repo.apps.isEmpty && refreshing || search.isLoading && !repo.apps.isEmpty {
                SourceRowsPlaceholder()
            } else if repo.apps.isEmpty {
                PrismStatement("No apps yet", message: "This source doesn\u{2019}t list any.").padding(.top, Space.x4)
            } else if search.results.isEmpty {
                PrismStatement("Nothing found", message: "No app in \(repo.name) matches \u{201C}\(search.trimmedQuery)\u{201D}.").padding(.top, Space.x4)
            }
            if !search.results.isEmpty { SourceAppRows(entries: search.results, highlight: search.trimmedQuery) }
        }
    }
}

// MARK: - All apps

struct AllSourceAppsView: View {
    @EnvironmentObject private var store: RepositoryStore
    /// Debounced search and sort off the main thread; one row per app and source.
    @StateObject private var search = SourceSearch(sortByName: true)

    var body: some View {
        PrismScreen("All Apps", style: .inline) {
            VStack(alignment: .leading, spacing: 0) {
                PrismSearchField(prompt: "Search all sources", text: $search.query)
                    .padding(.vertical, Space.x3)
                if search.isLoading && !store.repositories.isEmpty {
                    SourceRowsPlaceholder()
                } else if search.results.isEmpty {
                    PrismStatement(search.trimmedQuery.isEmpty ? "No apps yet" : "Nothing found",
                                   message: search.trimmedQuery.isEmpty ? "Your sources don\u{2019}t list any."
                                       : "No app matches \u{201C}\(search.trimmedQuery)\u{201D}.")
                        .padding(.top, Space.x4)
                }
                if !search.results.isEmpty { SourceAppRows(entries: search.results, showsSource: true, highlight: search.trimmedQuery) }
            }
        }
        .scrollDismissesKeyboard(.immediately)
        .refreshable { await store.refreshAll() }
        .onReceive(store.$repositories) { repositories in
            search.update(repositories.flatMap { repo in repo.apps.map { SourceEntry(repo: repo, app: $0) } })
        }
    }
}
