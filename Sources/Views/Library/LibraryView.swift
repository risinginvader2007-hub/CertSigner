import SwiftUI

enum SignedSort: String, CaseIterable, Identifiable {
    case date, name, expiry

    var id: String { rawValue }

    var title: String {
        switch self {
        case .date: return "Signed"
        case .name: return "Name"
        case .expiry: return "Stop date"
        }
    }
}

enum StatusFilter: String, CaseIterable, Identifiable {
    case all, valid, expiring, expired

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "All"
        case .valid: return "Valid"
        case .expiring: return "Soon"
        case .expired: return "Ended"
        }
    }

    /// When no app is in it.
    var nothing: String {
        switch self {
        case .all: return "No signed app matches."
        case .valid: return "No app has more than a week left."
        case .expiring: return "Nothing stops in the next 7 days."
        case .expired: return "Every app still opens."
        }
    }

    func matches(_ status: CertificateStatus) -> Bool {
        switch (self, status) {
        case (.all, _): return true
        case (.valid, .valid): return true
        case (.expiring, .expiringSoon): return true
        case (.expired, .expired): return true
        default: return false
        }
    }
}

/// The queue and the signed store use different ids. One list identity per successful handoff, while
/// the signed app keeps its own navigation and storage id.
enum LibraryMotionRow: Identifiable {
    enum ID: Hashable { case task(UUID), app(UUID) }
    case signing(SigningTask)
    case signed(SignedApp, taskID: UUID?)

    var id: ID {
        switch self {
        case .signing(let task): return .task(task.id)
        case .signed(let app, let taskID): return taskID.map(ID.task) ?? .app(app.id)
        }
    }

    static func rows(tasks: [SigningTask], apps: [SignedApp], results: [UUID: SigningAttemptResult], reduceMotion: Bool) -> [Self] {
        let pending = Set(tasks.map(\.id))
        var origins: [UUID: UUID] = [:]
        for result in results.values {
            if let appID = result.signedAppID { origins[appID] = result.taskID }
        }
        return tasks.map(Self.signing) + apps.compactMap { app in
            let origin = origins[app.id]
            if let origin, pending.contains(origin) { return nil }
            return .signed(app, taskID: reduceMotion ? nil : origin)
        }
    }
}

/// The rows under one heading.
struct LibrarySection: Identifiable {
    enum ID: Hashable { case signing, stop(LibraryTimeline.Group.ID), undated, all }
    let id: ID
    var title: String?
    var note: String?
    var isSoon = false
    var rows: [LibraryMotionRow]

    /// What is being signed first, then the apps: under the day they stop, or in one list in another order.
    /// No app is ever in two of them, or in none.
    static func sections(_ rows: [LibraryMotionRow], sort: SignedSort, timeline: LibraryTimeline) -> [Self] {
        var signing: [LibraryMotionRow] = [], signed: [(app: SignedApp, row: LibraryMotionRow)] = []
        for row in rows {
            if case .signed(let app, _) = row { signed.append((app, row)) } else { signing.append(row) }
        }
        var sections = signing.isEmpty ? [] : [Self(id: .signing, rows: signing)]
        guard !signed.isEmpty else { return sections }
        guard sort == .expiry else {
            return sections + [Self(id: .all, title: sort == .name ? "By name" : "Last signed first", note: LibraryTimeline.apps(signed.count), rows: signed.map(\.row))]
        }
        var byID = Dictionary(signed.map { ($0.app.id, $0.row) }, uniquingKeysWith: { first, _ in first })
        for group in timeline.groups {
            // What stopped last is the likeliest to be wanted back.
            let apps = group.isEnded ? Array(group.apps.reversed()) : group.apps
            let rows = apps.compactMap { byID.removeValue(forKey: $0.id) }
            guard !rows.isEmpty else { continue }
            let note = !group.isEnded ? LibraryTimeline.days(group.day) : rows.count > 1 ? LibraryTimeline.apps(rows.count) : "Stopped \(timeline.short(group.date))"
            sections.append(Self(id: .stop(group.id), title: group.isEnded ? "No longer opens" : timeline.weekday(group.date), note: note,
                                 isSoon: group.isSoon(now: timeline.now), rows: rows))
        }
        let undated = signed.filter { byID[$0.app.id] != nil }.map(\.row)
        if !undated.isEmpty { sections.append(Self(id: .undated, title: "No stop date", rows: undated)) }
        return sections
    }
}

/// Everything signed on this iPhone and when it stops opening: the chart, then the apps under the day
/// they stop. The chart, the filter and the rows always speak of the same apps.
struct LibraryView: View {
    @EnvironmentObject private var signedApps: SignedAppsStore
    @EnvironmentObject private var queue: SigningQueue
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var certificates: CertificateStore
    @EnvironmentObject private var toasts: ToastCenter
    @EnvironmentObject private var router: TabRouter
    @EnvironmentObject private var importer: ImportCoordinator
    @AppStorage("library.signedSort") private var sort: SignedSort = .expiry
    @State private var statusFilter: StatusFilter = .all
    @State private var certificateFilter: UUID?
    @State private var showFilters = false
    @State private var path: [UUID] = []
    @State private var installTarget: SignedApp?
    /// Rows currently playing the shared delete animation.
    @State private var deletePhases: [UUID: DeletePhase] = [:]
    @State private var deleteTokens: [UUID: UUID] = [:]
    @State private var showPicker = false
    @State private var dates: DatesRequest?
    /// A day chosen in the list of dates: scrolled to once that has gone.
    @State private var chosenDay: LibraryTimeline.Group.ID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Namespace private var zoom

    private struct DatesRequest: Identifiable {
        let id = UUID()
        let start: LibraryTimeline.Group.ID?
    }

    /// What the chart shows: everything but the status filter, which steps lanes back instead.
    private var charted: [SignedApp] {
        signedApps.apps.filter { app in
            (certificateFilter == nil || app.certificateID == certificateFilter) && (!router.attentionOnly || app.needsAttention())
        }
    }

    private func listed(_ apps: [SignedApp]) -> [SignedApp] {
        let filtered = apps.filter { statusFilter.matches($0.status()) }
        switch sort {
        case .date: return filtered.sorted { $0.signedAt > $1.signedAt }
        case .name, .expiry: return filtered.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
    }

    private var isFiltering: Bool {
        router.attentionOnly || statusFilter != .all || certificateFilter != nil
    }

    private struct CertificateName: Identifiable {
        let id: UUID
        let name: String
    }

    /// Certificates that appear on signed apps (they may have been deleted since).
    private var certificateNames: [CertificateName] {
        var seen: [UUID: String] = [:]
        for app in signedApps.apps where seen[app.certificateID] == nil {
            seen[app.certificateID] = certificates.certificates.first { $0.id == app.certificateID }?.displayName
                ?? Certificate.friendlyName(app.certificateName)
        }
        return seen.map { CertificateName(id: $0.key, name: $0.value) }.sorted { $0.name < $1.name }
    }

    var body: some View {
        let charted = charted, apps = listed(charted), timeline = LibraryTimeline(charted)
        let sections = LibrarySection.sections(LibraryMotionRow.rows(tasks: queue.tasks, apps: apps, results: queue.results, reduceMotion: reduceMotion),
                                               sort: sort, timeline: timeline)
        NavigationStack(path: $path) {
            ScrollViewReader { reader in
                list(sections, apps: apps, charted: charted, timeline: timeline)
                    .sheet(item: $dates, onDismiss: {
                        defer { chosenDay = nil }
                        guard let chosenDay, let first = sections.first(where: { $0.id == .stop(chosenDay) })?.rows.first else { return }
                        withAnimation(PrismMotion.animation(.navigation, reduceMotion: reduceMotion)) { reader.scrollTo(first.id, anchor: UnitPoint(x: 0.5, y: 0.2)) }
                    }) { request in
                        StopDatesSheet(timeline: timeline, filter: statusFilter, start: request.start) { day in
                            sort = .expiry
                            chosenDay = day
                        }
                        .sheetChrome()
                    }
            }
            // Deletions and Undo supply their own transaction. One queue change owns the row move and
            // the content swap, even when a filter hides the result.
            .animation(PrismMotion.animation(.listEdit, reduceMotion: reduceMotion), value: queue.tasks.map(\.id))
            .animation(PrismMotion.animation(.listEdit, reduceMotion: reduceMotion), value: statusFilter)
            .animation(PrismMotion.animation(.listEdit, reduceMotion: reduceMotion), value: sort)
            .refreshable { signedApps.load() }
            .toolbar { toolbar }
            .navigationDestination(for: UUID.self) { id in
                SignedAppDetailView(appID: id)
                    .prismZoomDestination(.appIcon(id), namespace: zoom, enabled: !reduceMotion)
            }
            .sheet(item: $installTarget) { InstallSheet(app: $0).sheetChrome() }
            .sheet(isPresented: $showFilters) {
                LibraryFilterSheet(
                    sort: $sort,
                    statusFilter: $statusFilter,
                    certificateFilter: $certificateFilter,
                    certificates: certificateNames.map { ($0.id, $0.name) },
                    isFiltering: isFiltering,
                    shown: "Showing \(apps.count) of \(LibraryTimeline.apps(signedApps.apps.count)).",
                    onClear: clearFilters
                )
                .sheetChrome()
            }
            .sheet(isPresented: $showPicker) {
                DocumentPicker(
                    contentTypes: [.item],
                    onPick: { url in
                        showPicker = false
                        Task {
                            await importer.importIPA(from: url, name: url.lastPathComponent, moveSource: true, quickSign: false,
                                                     library: library, toasts: toasts)
                        }
                    },
                    onCancel: { showPicker = false }
                )
                .ignoresSafeArea()
            }
            // Delete from the app's page: it closes first, then the row leaves here.
            .onReceive(RowDeleteRequests.shared.$requested) { ids in
                for id in ids where signedApps.apps.contains(where: { $0.id == id }) {
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: DeleteMotion.popNanoseconds)
                        guard let app = signedApps.apps.first(where: { $0.id == id }),
                              RowDeleteRequests.shared.claim(id) else { return }
                        animatedDelete(app)
                    }
                }
            }
        }
        .prismBars()
    }

    private func list(_ sections: [LibrarySection], apps: [SignedApp], charted: [SignedApp], timeline: LibraryTimeline) -> some View {
        List {
            // The title shares the first row: it has no height of its own (it stands beside the bar's
            // buttons), and a list gives an empty row some.
            Section {
                VStack(alignment: .leading, spacing: 0) {
                    PrismScreenTitle(title: "Library")
                    if signedApps.apps.isEmpty {
                        if queue.tasks.isEmpty { empty } else { Color.clear.frame(height: Space.x2) }
                    } else {
                        if router.attentionOnly { attentionLine }
                        LibraryTimelineTile(timeline: timeline, icons: signedApps.icons, filter: $statusFilter, counts: counts(charted)) { dates = DatesRequest(start: $0) }
                            .padding(.top, 14)
                    }
                }
                .prismClearRow()
            }
            ForEach(sections) { section in
                Section {
                    ForEach(section.rows) { libraryRow($0) }
                } header: {
                    if let title = section.title {
                        PrismGroupTitle(title, note: section.note, tone: section.isSoon ? .signal : .neutral)
                            .textCase(nil)
                            .listRowInsets(EdgeInsets())
                    }
                }
            }
            if apps.isEmpty && !signedApps.apps.isEmpty {
                Section { nothing(charted) }
            }
        }
        .prismList()
        .modifier(PrismChrome(title: "Library", shown: 34))
    }

    private func counts(_ apps: [SignedApp]) -> [StatusFilter: Int] {
        Dictionary(uniqueKeysWithValues: StatusFilter.allCases.map { filter in (filter, apps.count { filter.matches($0.status()) }) })
    }

    private func nothing(_ charted: [SignedApp]) -> some View {
        VStack(spacing: Space.x3) {
            Text(charted.isEmpty ? StatusFilter.all.nothing : statusFilter.nothing)
                .prismText(.detail)
                .foregroundStyle(Prism.ink2)
                .multilineTextAlignment(.center)
            if isFiltering { Button("Clear Filters") { clearFilters() }.buttonStyle(.app(.secondary, size: .compact)) }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Space.x5)
        .prismClearRow()
    }

    private var attentionLine: some View {
        HStack(spacing: 10) {
            PrismDot()
            Text("Only what needs attention").prismText(.detail).fontWeight(.medium).foregroundStyle(Prism.ink)
            Spacer(minLength: Space.x3)
            Button("Show All") {
                withAnimation(PrismMotion.animation(.listEdit, reduceMotion: reduceMotion)) { router.attentionOnly = false }
            }
            .buttonStyle(.app(.secondary, size: .compact))
        }
        .onGround()
        .padding(.top, Space.x3)
    }

    private var empty: some View {
        PrismStatement("Your library is empty", message: "Signed apps appear here with the day each one stops opening.", large: true) {
            VStack(spacing: Space.x3) {
                Button { showPicker = true } label: { Label("Import an IPA", systemImage: "square.and.arrow.down") }.buttonStyle(.app(.primary))
                Button("Browse Sources") { router.tab = .sources }.buttonStyle(.app(.text))
            }
        }
        .padding(.top, 80)
        .emptyStateEntrance()
    }

    /// Removes the app from the list (inside the collapse animation) and shows "Deleted <app>" with Undo.
    static func deleteWithUndo(_ app: SignedApp, signedApps: SignedAppsStore, toasts: ToastCenter,
                               reduceMotion: Bool = false, onRestore: @escaping () -> Void = {}) {
        guard let pending = signedApps.removeForUndo(app) else { return }
        toasts.show(
            "Deleted \(app.name)", kind: .success, actionTitle: "Undo", duration: 5,
            action: {
                withAnimation(reduceMotion ? PrismMotion.animation(.listEdit, reduceMotion: true) : DeleteMotion.collapse) {
                    onRestore()
                    signedApps.restore(pending)
                }
                Haptics.impact(.light)
            },
            onExpire: {
                signedApps.finalizeDeletion(pending)
            }
        )
    }

    /// No confirmation: the shared delete animation plays, then the app leaves the list.
    private func animatedDelete(_ app: SignedApp) {
        guard deleteTokens[app.id] == nil else { return }
        let token = UUID()
        deleteTokens[app.id] = token
        DeleteMotion.run(reduceMotion: reduceMotion, setPhase: { phase in
            guard deleteTokens[app.id] == token else { return }
            deletePhases[app.id] = phase
            if phase == nil { deleteTokens[app.id] = nil }
        }) {
            Self.deleteWithUndo(app, signedApps: signedApps, toasts: toasts, reduceMotion: reduceMotion) {
                // An immediate Undo can precede DeleteMotion's delayed cleanup.
                deleteTokens[app.id] = nil
                deletePhases[app.id] = nil
            }
        }
    }

    // MARK: Rows

    @ViewBuilder
    private func libraryRow(_ row: LibraryMotionRow) -> some View {
        switch row {
        case .signing(let task):
            SigningTaskRow(task: task)
                .prismTileRow()
                .swipeActions(edge: .trailing) {
                    if task.status != .running {
                        Button(role: .destructive) { queue.remove(task.id) } label: { Label("Remove", systemImage: "trash") }
                    }
                }
                .transition(.opacity)
        case .signed(let app, _):
            let run = queue.tasks.first { $0.source == .signed(app.id) }
            SignedAppListRow(
                app: app,
                icon: signedApps.icons[app.id],
                fileURL: signedApps.ipaURL(for: app),
                saysLife: sort != .expiry,
                run: run,
                onOpen: { path.append(app.id) },
                onInstall: { installTarget = app },
                onResign: { resign(app) },
                onShowRun: { if let run { router.signing = SigningRun(id: run.id) } },
                zoom: reduceMotion ? nil : zoom
            )
            .deleteExit(deletePhases[app.id])
            .prismTileRow()
            .swipeActions(edge: .trailing) {
                // Not `role: .destructive`: that makes List remove the row itself before the exit plays.
                Button { animatedDelete(app) } label: { Label("Delete", systemImage: "trash") }.tint(Prism.rgb(0xC43A2E))
            }
            .swipeActions(edge: .leading) {
                Button { resign(app) } label: { Label("Re-sign", systemImage: "arrow.trianglehead.2.clockwise") }.tint(Prism.rgb(0x2C2E31))
                Button { installTarget = app } label: { Label("Install", systemImage: "arrow.down.to.line") }.tint(Prism.rgb(0x5C6066))
            }
            .transition(.opacity)
        }
    }

    private func resign(_ app: SignedApp) {
        guard let active = certificates.active, active.canSign() else {
            return importer.needCertificate(for: .resign(app.id), reason: certificates.active?.problemLine, hasAnother: !certificates.signable.isEmpty)
        }
        router.follow(queue.enqueueResign(app, certificateID: active.id), in: queue)
    }

    private func clearFilters() {
        withAnimation(PrismMotion.animation(.listEdit, reduceMotion: reduceMotion)) {
            router.attentionOnly = false
            statusFilter = .all
            certificateFilter = nil
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            if !signedApps.apps.isEmpty {
                Button {
                    showFilters = true
                } label: {
                    Image(systemName: isFiltering ? "line.3.horizontal.decrease.circle.fill" : "arrow.up.arrow.down")
                        .contentTransition(.symbolEffect(.replace))
                }
                .accessibilityLabel(isFiltering ? "Sort and filter, filters on" : "Sort and filter")
            }
            Button {
                showPicker = true
            } label: {
                Image(systemName: "plus")
            }
            .accessibilityLabel("Import an IPA")
        }
    }
}
