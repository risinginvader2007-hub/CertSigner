import SwiftUI

/// Sources: the newest app as a cover, the sources themselves, and what else is new.
struct SourcesView: View {
    @EnvironmentObject private var store: RepositoryStore
    @ObservedObject private var connectivity = Connectivity.shared
    @State private var showAdd = false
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
            .sheet(isPresented: $showAdd) { AddSourceSheet().sheetChrome() }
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
            VStack(alignment: .leading, spacing: 0) {
                PrismStatement("Add your first source",
                               message: "A source is a web address that lists apps. Once it\u{2019}s added, its apps appear here and updates are checked for you.",
                               large: true)
                AddSourceForm(focusesOnAppear: false).padding(.top, Space.x6)
                Text("Nothing is downloaded until you choose an app.")
                    .prismText(.detail)
                    .foregroundStyle(Prism.ink2)
                    .padding(.top, Space.x5)
            }
            .padding(.top, 40)
            .emptyStateEntrance()
        }
    }

    private var filled: some View {
        let order = store.repositories.map(\.id)
        return List {
            Group {
                cover
                    .listRowInsets(EdgeInsets())
                    .padding(.bottom, Space.x2)
                ForEach(store.repositories) { repo in
                    sourceRow(repo)
                }
                .onMove { offsets, destination in
                    store.move(from: offsets, to: destination, snapshot: order, deleting: !deletePhases.isEmpty)
                }
                if !latest.isEmpty {
                    PrismSectionHeader(SourceNews.isThisWeek(latest) ? "This week" : "Latest") {
                        NavigationLink { AllSourceAppsView() } label: { PrismMoreLabel(title: "All \(count)") }
                            .buttonStyle(.plain)
                            .accessibilityLabel("All \(count) apps")
                    }
                    .prismPlainRow(top: Space.x5)
                    ForEach(latest.dropFirst()) { entry in
                        SourceAppRow(repo: entry.repo, app: entry.app).prismPlainRow()
                    }
                }
                if offline {
                    Text("Apps already in your library can still be signed and installed.")
                        .prismText(.detail)
                        .foregroundStyle(Prism.ink2)
                        .prismPlainRow(top: Space.x4)
                }
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .navigationLinkIndicatorVisibility(.hidden)
        .environment(\.defaultMinListRowHeight, 0)
        .environment(\.editMode, $editMode)
        .scrollContentBackground(.hidden)
        .ignoresSafeArea(edges: .top)
        .modifier(PrismChrome(title: "Sources", shown: 200, hasCover: true))
        .animation(PrismMotion.animation(.listEdit, reduceMotion: reduceMotion), value: offline)
        .refreshable { await store.refreshAll() }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if editMode.isEditing {
                    Button("Done") { withAnimation { editMode = .inactive } }
                } else {
                    Menu {
                        Button { Task { await store.refreshAll() } } label: { Label("Refresh All", systemImage: "arrow.clockwise") }
                        if store.repositories.count > 1 {
                            Button { withAnimation { editMode = .active } } label: { Label("Edit List", systemImage: "arrow.up.arrow.down") }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .accessibilityLabel("More")
                    Button { showAdd = true } label: { Image(systemName: "plus") }.accessibilityLabel("Add Source")
                }
            }
        }
    }

    private var count: Int { store.repositories.reduce(0) { $0 + $1.apps.count } }

    /// The newest app, or what is going on when there is none to show.
    @ViewBuilder
    private var cover: some View {
        if offline {
            let first = latest.first
            RemoteCover(url: first?.app.iconURL, name: first?.app.name ?? "Sources", heading: "Sources", faded: true) {
                AdaptiveRow(spacing: Space.x4) {
                    CoverText(eyebrow: saved, title: "You\u{2019}re offline",
                              detail: "Browse as usual. Get works again once you\u{2019}re connected.")
                    Button("Retry") { Task { await store.refreshAll() } }
                        .buttonStyle(.app(.cover, size: .compact))
                        .fixedSize()
                        .accessibilityHint("Tries to refresh every source")
                }
            }
        } else if let first = latest.first {
            RemoteCover(url: first.app.iconURL, name: first.app.name, heading: "Sources") {
                AdaptiveRow(spacing: Space.x4) {
                    NavigationLink {
                        SourceAppDetailView(repoID: first.repo.id, appID: first.app.id)
                    } label: {
                        CoverText(eyebrow: "New from \(first.repo.name)", title: first.app.name,
                                  detail: first.app.subtitle ?? first.app.latest.notes?.firstLine ?? "Version \(first.app.latest.version)")
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    GetButton(repo: first.repo, app: first.app, kind: .cover, size: .medium)
                }
            }
        } else {
            let repo = store.repositories.first { store.refreshing.contains($0.id) } ?? store.repositories[0]
            RemoteCover(url: repo.iconURL, name: repo.name, heading: "Sources") {
                VStack(alignment: .leading, spacing: 14) {
                    CoverText(title: repo.name, detail: store.refreshing.contains(repo.id) ? "Loading its apps" : "No apps yet")
                    if store.refreshing.contains(repo.id) { PrismWaitingBar(onCover: true) }
                }
            }
        }
    }

    private var saved: String? {
        store.repositories.compactMap(\.lastUpdated).max().map { "Saved \($0.recentText().lowercasedFirst)" }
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
        .prismPlainRow()
        .deleteExit(deletePhases[repo.id])
        .swipeActions(edge: .trailing) {
            // Not `role: .destructive`: that makes List remove the row before the exit plays.
            Button { animatedRemove(repo.id) } label: { Label("Remove", systemImage: "trash") }.tint(Prism.rgb(0xC43A2E))
        }
        .swipeActions(edge: .leading) {
            Button { store.startRefresh(repo.id) } label: { Label("Refresh", systemImage: "arrow.clockwise") }.tint(Prism.rgb(0x2C2A29))
        }
        .contextMenu {
            Button { store.startRefresh(repo.id) } label: { Label("Refresh", systemImage: "arrow.clockwise") }
            Button { UIPasteboard.general.string = repo.url.absoluteString } label: { Label("Copy Source URL", systemImage: "doc.on.doc") }
            Button(role: .destructive) { animatedRemove(repo.id) } label: { Label("Remove Source", systemImage: "trash") }
        }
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

private extension String {
    var firstLine: String? { split(whereSeparator: \.isNewline).first.map { $0.trimmingCharacters(in: .whitespaces) } }
    /// "Yesterday" after "Saved", but "9:30" and "Dec 2" stay as they are.
    var lowercasedFirst: String { self == "Yesterday" ? "yesterday" : self }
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
               detailInk: showsError ? Prism.bad : Prism.ink2, faded: offline && neverLoaded) { side in
            RemoteIcon(url: repo.iconURL, name: repo.name, size: side)
        } trailing: {
            if refreshing {
                StageCheck(state: .now).accessibilityLabel("Refreshing").transition(.opacity)
            } else if showsError, let onRetry {
                Button("Retry", action: onRetry).buttonStyle(.app(.secondary, size: .compact)).transition(.opacity)
            } else {
                PrismChevron()
            }
        }
        .animation(PrismMotion.animation(.selection, reduceMotion: reduceMotion), value: refreshing)
    }

    private var detail: String {
        if refreshing { return "Checking for updates" }
        if let error = repo.lastError, !offline { return "Couldn\u{2019}t refresh. \(error)" }
        if neverLoaded { return offline ? "Never loaded" : "Not loaded yet" }
        var parts = [repo.apps.count == 1 ? "1 app" : "\(repo.apps.count) apps"]
        if let updated = repo.lastUpdated { parts.append("\(offline ? "saved" : "updated") \(updated.recentText().lowercasedFirst)") }
        return parts.joined(separator: ", ")
    }

    static func updatedText(_ date: Date) -> String { "updated \(date.recentText().lowercasedFirst)" }
}

// MARK: - Add a source

struct AddSourceSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.x5) {
                    AddSourceForm { dismiss() }
                    Text("Works with the common source formats, including older ones. Apps are signed with your own certificate, like any IPA you import.")
                        .prismText(.detail)
                        .foregroundStyle(Prism.ink2)
                }
                .padding(.horizontal, Space.x6)
                .padding(.vertical, Space.x4)
            }
            .navigationTitle("Add a source")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("Cancel")
                }
            }
        }
        .prismBars()
        .prismSheetSurface()
    }
}

/// The address, Paste and Add Source. On the empty page and in the sheet.
private struct AddSourceForm: View {
    var focusesOnAppear = true
    var onAdded: () -> Void = {}

    @EnvironmentObject private var store: RepositoryStore
    @EnvironmentObject private var toasts: ToastCenter
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var text = ""
    @State private var adding = false
    @State private var addTask: Task<Void, Never>?
    @State private var error: String?
    @State private var refusals = 0
    @FocusState private var focused: Bool

    init(focusesOnAppear: Bool = true, onAdded: @escaping () -> Void = {}) {
        self.focusesOnAppear = focusesOnAppear
        self.onAdded = onAdded
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.x3) {
            HStack(spacing: Space.x3) {
                Image(systemName: "link").fontWeight(.medium).foregroundStyle(Prism.ink2).accessibilityHidden(true)
                TextField("https://", text: $text)
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .focused($focused)
                    .onSubmit(add)
                    .accessibilityLabel("Source address")
                if text.isEmpty {
                    Button("Paste") {
                        guard let pasted = UIPasteboard.general.string else { return }
                        text = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
                        Haptics.selection()
                    }
                    .buttonStyle(.app(.text))
                }
            }
            .prismField(focused: focused, invalid: error != nil)
            .refusal(refusals)
            if let error { PrismNote(text: error).transition(.opacity) }
            PrimaryButton(title: adding ? "Checking" : "Add Source", isLoading: adding) { add() }
                .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .prismEdge()
        .animation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion), value: error)
        .onChange(of: text) { error = nil }
        .onAppear { focused = focusesOnAppear }
        .onDisappear { addTask?.cancel() }
    }

    private func add() {
        guard !adding, !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        focused = false
        adding = true
        error = nil
        addTask = Task { @MainActor in
            do {
                let repo = try await store.add(text, animation: PrismMotion.animation(.listEdit, reduceMotion: reduceMotion))
                adding = false
                toasts.show("\(repo.name) added, \(repo.apps.count) app\(repo.apps.count == 1 ? "" : "s")", kind: .success)
                onAdded()
            } catch {
                adding = false
                guard !Task.isCancelled else { return }
                self.error = error.localizedDescription
                Haptics.error()
                refusals += 1
            }
        }
    }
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
            PrismScreen(repo.name, style: .cover) {
                RemoteCover(url: repo.iconURL, name: repo.name, layout: .app) {
                    CoverText(title: repo.name, detail: subtitle(repo))
                }
            } content: {
                content(repo)
            }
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

    private func subtitle(_ repo: Repository) -> String {
        [repo.url.host ?? repo.url.absoluteString, repo.lastUpdated.map(RepositoryRow.updatedText)].compactMap { $0 }.joined(separator: ", ")
    }

    private func content(_ repo: Repository) -> some View {
        let refreshing = store.refreshing.contains(repo.id)
        return VStack(alignment: .leading, spacing: 0) {
            if let text = repo.subtitle, search.trimmedQuery.isEmpty {
                Text(text).prismText(.detail).foregroundStyle(Prism.ink2).lineLimit(4).padding(.top, Space.x4)
            }
            if let error = repo.lastError, !refreshing {
                ErrorState(title: "Couldn\u{2019}t refresh this source",
                           message: "\(error) The apps below are from the last time it worked.",
                           details: repo.lastErrorDetail, onRetry: { store.startRefresh(repo.id) })
                    .padding(.top, Space.x5)
            }
            PrismSearchField(prompt: repo.apps.count == 1 ? "Search" : "Search \(repo.apps.count) apps", text: $search.query)
                .prismEdge()
                .padding(.vertical, Space.x4)
            if repo.apps.isEmpty && refreshing || search.isLoading && !repo.apps.isEmpty {
                SourceRowsPlaceholder()
            } else if repo.apps.isEmpty {
                PrismStatement("No apps yet", message: "This source doesn\u{2019}t list any.").padding(.top, Space.x4)
            } else if search.results.isEmpty {
                PrismStatement("Nothing found", message: "No app in \(repo.name) matches \u{201C}\(search.trimmedQuery)\u{201D}.").padding(.top, Space.x4)
            }
            SourceAppRows(entries: search.results, highlight: search.trimmedQuery)
        }
    }
}

// MARK: - All apps

struct AllSourceAppsView: View {
    @EnvironmentObject private var store: RepositoryStore
    /// Debounced search and sort off the main thread; one row per app and source.
    @StateObject private var search = SourceSearch(sortByName: true)

    var body: some View {
        PrismScreen("All apps", style: .inline) {
            VStack(alignment: .leading, spacing: 0) {
                PrismSearchField(prompt: "Search all sources", text: $search.query)
                    .prismEdge()
                    .padding(.vertical, Space.x3)
                if search.isLoading && !store.repositories.isEmpty {
                    SourceRowsPlaceholder()
                } else if search.results.isEmpty {
                    PrismStatement(search.trimmedQuery.isEmpty ? "No apps yet" : "Nothing found",
                                   message: search.trimmedQuery.isEmpty ? "Your sources don\u{2019}t list any."
                                       : "No app matches \u{201C}\(search.trimmedQuery)\u{201D}.")
                        .padding(.top, Space.x4)
                }
                SourceAppRows(entries: search.results, showsSource: true, highlight: search.trimmedQuery)
            }
        }
        .scrollDismissesKeyboard(.immediately)
        .refreshable { await store.refreshAll() }
        .onReceive(store.$repositories) { repositories in
            search.update(repositories.flatMap { repo in repo.apps.map { SourceEntry(repo: repo, app: $0) } })
        }
    }
}
