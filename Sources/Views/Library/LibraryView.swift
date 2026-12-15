import SwiftUI

enum SignedSort: String, CaseIterable, Identifiable {
    case date, name, expiry

    var id: String { rawValue }

    var title: String {
        switch self {
        case .date: return "Date signed"
        case .name: return "Name"
        case .expiry: return "Expiry"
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
        case .expiring: return "Expiring"
        case .expired: return "Expired"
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

private struct LogTarget: Identifiable { let id: UUID }

/// The queue and the signed store use different ids. One list identity per successful handoff, while
/// the signed app keeps its own navigation and storage id.
enum LibraryMotionRow: Identifiable {
    enum ID: Hashable { case signedHeader, attention, empty, task(UUID), app(UUID), more(Date) }
    case signedHeader, attention, empty
    case signing(SigningTask)
    case signed(SignedApp, taskID: UUID?)
    /// The rest of a crowded day, folded.
    case more(Date, Int)

    var id: ID {
        switch self {
        case .signedHeader: return .signedHeader
        case .attention: return .attention
        case .empty: return .empty
        case .signing(let task): return .task(task.id)
        case .signed(let app, let taskID): return taskID.map(ID.task) ?? .app(app.id)
        case .more(let day, _): return .more(day)
        }
    }

    var app: SignedApp? {
        if case .signed(let app, _) = self { return app }
        return nil
    }

    static func rows(tasks: [SigningTask], apps: [SignedApp], results: [UUID: SigningAttemptResult],
                     hasSignedApps: Bool, attentionOnly: Bool, reduceMotion: Bool) -> [Self] {
        var rows: [Self] = []
        if !tasks.isEmpty {
            rows.append(contentsOf: tasks.map(Self.signing))
            if hasSignedApps { rows.append(.signedHeader) }
        }
        if attentionOnly { rows.append(.attention) }
        if apps.isEmpty { rows.append(.empty) }
        let pending = Set(tasks.map(\.id))
        var origins: [UUID: UUID] = [:]
        for result in results.values {
            if let appID = result.signedAppID { origins[appID] = result.taskID }
        }
        for app in apps {
            let origin = origins[app.id]
            if let origin, pending.contains(origin) { continue }
            rows.append(.signed(app, taskID: reduceMotion ? nil : origin))
        }
        return rows
    }

    /// A day with many apps shows three and folds the rest.
    static func folding(_ rows: [Self], expanded: Set<Date>, calendar: Calendar = .current) -> [Self] {
        var counts: [Date: Int] = [:]
        for day in rows.compactMap({ $0.app?.expiresAt.map(calendar.startOfDay) }) { counts[day, default: 0] += 1 }
        var seen: [Date: Int] = [:]
        return rows.flatMap { row -> [Self] in
            guard let day = row.app?.expiresAt.map(calendar.startOfDay), let total = counts[day], total > 5, !expanded.contains(day) else { return [row] }
            seen[day, default: 0] += 1
            if seen[day] == total { return [.more(day, total - 3)] }
            return seen[day]! <= 3 ? [row] : []
        }
    }

    /// What stands beside each row: dates, the notch, and amber up to the last day that needs attention.
    static func marks(_ rows: [Self], calendar: Calendar = .current, now: Date = Date()) -> [ID: TimelineMark] {
        let timed = rows.filter { $0.isOnTimeline }
        var marks: [ID: TimelineMark] = [:]
        let lastUrgentDay = timed.last { $0.app.map { $0.status(now: now).isExpiring } ?? false }?.app?.expiresAt.map(calendar.startOfDay)
        var previous: Date?
        for (index, row) in timed.enumerated() {
            var mark = TimelineMark()
            if case .signedHeader = row { (mark.isToday, mark.isFirst) = (true, true) }
            if let app = row.app {
                let day = app.expiresAt.map(calendar.startOfDay)
                if day != previous { mark.day = day }
                previous = day
                mark.tone = app.needsAttention(now: now) && !app.isExpired(now: now) ? .warn : .neutral
            }
            // Live apps come first, so the amber never has to cross an expired one.
            if let lastUrgentDay, !(row.app?.isExpired(now: now) ?? false) {
                let day = row.app?.expiresAt.map(calendar.startOfDay) ?? (row.app == nil ? now : .distantFuture)
                if day < lastUrgentDay || row.app == nil && mark.isToday {
                    mark.amber = .through
                } else if day == lastUrgentDay, mark.day != nil {
                    mark.amber = .untilNotch
                }
            }
            mark.isLast = index == timed.count - 1
            marks[row.id] = mark
        }
        return marks
    }

    private var isOnTimeline: Bool {
        switch self {
        case .signedHeader, .signed, .more: return true
        case .signing, .attention, .empty: return false
        }
    }
}

private extension CertificateStatus {
    var isExpiring: Bool {
        if case .expiringSoon = self { return true }
        return false
    }
}

/// Everything signed on this iPhone, in the order it stops opening. One channel, one notch per day:
/// the order is the information, distance is not to scale.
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
    @State private var logTarget: LogTarget?
    /// Rows currently playing the shared delete animation.
    @State private var deletePhases: [UUID: DeletePhase] = [:]
    @State private var deleteTokens: [UUID: UUID] = [:]
    @State private var showPicker = false
    @State private var unfolded: Set<Date> = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Namespace private var zoom

    /// Past this many apps every row gets smaller.
    private static let denseCount = 20

    private var visibleApps: [SignedApp] {
        let filtered = signedApps.apps.filter { app in
            if router.attentionOnly && !app.needsAttention() { return false }
            if !statusFilter.matches(app.status()) { return false }
            if let certificateFilter, app.certificateID != certificateFilter { return false }
            return true
        }
        switch sort {
        case .date: return filtered.sorted { $0.signedAt > $1.signedAt }
        case .name: return filtered.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .expiry:
            return filtered.sorted {
                // Live apps by the day they stop, then what has already stopped, latest first.
                let gone = ($0.isExpired(), $1.isExpired())
                if gone.0 != gone.1 { return gone.1 }
                var (a, b) = ($0.expiresAt ?? .distantFuture, $1.expiresAt ?? .distantFuture)
                if gone.0 { swap(&a, &b) }
                return a == b ? $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending : a < b
            }
        }
    }

    private var isFiltering: Bool {
        router.attentionOnly || statusFilter != .all || certificateFilter != nil
    }

    /// The channel needs room beside the rows; at accessibility sizes the rows say their dates instead.
    private var showsTimeline: Bool { sort == .expiry && !typeSize.isAccessibilitySize }

    private struct CertificateChoice: Identifiable {
        let id: UUID
        let name: String
    }

    /// Certificates that appear on signed apps (they may have been deleted since).
    private var certificateChoices: [CertificateChoice] {
        var seen: [UUID: String] = [:]
        for app in signedApps.apps where seen[app.certificateID] == nil {
            seen[app.certificateID] = certificates.certificates.first { $0.id == app.certificateID }?.displayName
                ?? Certificate.friendlyName(app.certificateName)
        }
        return seen.map { CertificateChoice(id: $0.key, name: $0.value) }.sorted { $0.name < $1.name }
    }

    var body: some View {
        let apps = visibleApps
        let dense = apps.count > Self.denseCount
        let all = LibraryMotionRow.rows(tasks: queue.tasks, apps: apps, results: queue.results,
                                        hasSignedApps: !signedApps.apps.isEmpty,
                                        attentionOnly: router.attentionOnly, reduceMotion: reduceMotion)
        let rows = showsTimeline && dense ? LibraryMotionRow.folding(all, expanded: unfolded) : all
        let marks = showsTimeline ? LibraryMotionRow.marks(rows) : [:]
        NavigationStack(path: $path) {
            List {
                Group {
                    // The title shares the first row: it has no height of its own (it stands beside the
                    // bar's buttons), and a list gives an empty row some.
                    if queue.tasks.isEmpty && signedApps.apps.isEmpty {
                        VStack(alignment: .leading, spacing: 0) {
                            PrismScreenTitle(title: "Library").padding(.horizontal, Prism.Metrics.margin)
                            empty
                        }
                        .listRowInsets(EdgeInsets())
                    } else {
                        VStack(alignment: .leading, spacing: Space.x5) {
                            PrismScreenTitle(title: "Library")
                            filterRow.prismEdge()
                        }
                        .prismPlainRow(bottom: Space.x4)
                        if queue.tasks.isEmpty && !apps.isEmpty { today(apps) }
                        ForEach(rows) { row in
                            libraryRow(row, mark: marks[row.id], isLead: isLead(row, in: rows), dense: dense)
                        }
                        if statusFilter == .expired && !apps.isEmpty {
                            Text("These apps no longer open. Re-sign one to use it again.")
                                .prismText(.detail)
                                .foregroundStyle(Prism.ink2)
                                .padding(.leading, showsTimeline ? TimelineRail.inset - Prism.Metrics.margin : 0)
                                .prismPlainRow(top: Space.x3)
                        }
                    }
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
            .listStyle(.plain)
            .environment(\.defaultMinListRowHeight, 0)
            // A list starts 16 lower than a scroll view; the title has to stand level with the other tabs'.
            .contentMargins(.top, 0, for: .scrollContent)
            .scrollContentBackground(.hidden)
            .modifier(PrismChrome(title: "Library", shown: 34))
            // Deletions and Undo supply their own transaction. One queue change owns the row move and
            // the content swap, even when a filter hides the result.
            .animation(PrismMotion.animation(.listEdit, reduceMotion: reduceMotion), value: queue.tasks.map(\.id))
            .animation(PrismMotion.animation(.listEdit, reduceMotion: reduceMotion), value: statusFilter)
            .animation(PrismMotion.animation(.listEdit, reduceMotion: reduceMotion), value: sort)
            .animation(PrismMotion.animation(.listEdit, reduceMotion: reduceMotion), value: unfolded)
            .refreshable { signedApps.load() }
            .toolbar { toolbar }
            .navigationDestination(for: UUID.self) { id in
                SignedAppDetailView(appID: id)
                    .prismZoomDestination(.appIcon(id), namespace: zoom, enabled: !reduceMotion)
            }
            .sheet(item: $installTarget) { InstallSheet(app: $0).sheetChrome() }
            .sheet(item: $logTarget) { SigningLogSheet(taskID: $0.id).sheetChrome() }
            .sheet(isPresented: $showFilters) {
                LibraryFilterSheet(
                    sort: $sort,
                    statusFilter: $statusFilter,
                    certificateFilter: $certificateFilter,
                    certificates: certificateChoices.map { ($0.id, $0.name) },
                    isFiltering: isFiltering,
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

    /// The line the timeline starts from.
    @ViewBuilder
    private func today(_ apps: [SignedApp]) -> some View {
        if showsTimeline {
            let urgent = apps.contains { $0.needsAttention() && !$0.isExpired() }
            todayLine(TimelineMark(isToday: true, isFirst: true, amber: urgent && !(apps.first?.isExpired() ?? false) ? .through : .none))
        } else if sort != .expiry {
            PrismSectionHeader(sort == .name ? "By name" : "Last signed first") {
                if sort == .name { Text("days left").prismText(.detail).foregroundStyle(Prism.ink2) }
            }
            .prismPlainRow()
        }
    }

    private func todayLine(_ mark: TimelineMark) -> some View {
        Text("Today")
            .prismText(.group)
            .foregroundStyle(Prism.ink)
            .frame(height: 34, alignment: .top)
            .padding(.leading, TimelineRail.inset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(alignment: .leading) { TimelineRail(mark: mark) }
            .listRowInsets(EdgeInsets())
            .accessibilityAddTraits(.isHeader)
    }

    private func isLead(_ row: LibraryMotionRow, in rows: [LibraryMotionRow]) -> Bool {
        guard queue.tasks.isEmpty, sort == .expiry, let app = row.app, rows.first(where: { $0.app != nil })?.id == row.id else { return false }
        return !app.isExpired() && (app.needsAttention() || signedApps.apps.count == 1)
    }

    /// All, Valid, Expiring, Expired, with how many of each.
    private var filterRow: some View {
        let all = signedApps.apps
        return SlidingSegmentedControl(
            selection: $statusFilter,
            options: StatusFilter.allCases.map { filter in
                let count = all.filter { filter.matches($0.status()) }.count
                return .init(value: filter, title: count == 0 ? filter.title : "\(filter.title) \(count)")
            },
            accessibilityTitle: "Show"
        )
    }

    private var empty: some View {
        PrismStatement("No signed apps", message: "Apps you sign line up here by the day they stop opening, soonest first.", large: true) {
            VStack(alignment: .leading, spacing: Space.x4) {
                Button { showPicker = true } label: { Label("Import IPA", systemImage: "square.and.arrow.down") }.buttonStyle(.app(.primary))
                Button("Browse Sources") { router.tab = .sources }.buttonStyle(.app(.text))
            }
        }
        .padding(.leading, typeSize.isAccessibilitySize ? Prism.Metrics.margin : TimelineRail.inset)
        .padding(.trailing, Prism.Metrics.margin)
        .padding(.vertical, 38)
        .background(alignment: .leading) {
            if !typeSize.isAccessibilitySize { TimelineRail(mark: TimelineMark(isFirst: true, isLast: true)) }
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

    private func icon(for task: SigningTask) -> UIImage? {
        switch task.source {
        case .library(let id): return library.icons[id]
        case .signed(let id): return signedApps.icons[id]
        }
    }

    @ViewBuilder
    private func libraryRow(_ row: LibraryMotionRow, mark: TimelineMark?, isLead: Bool, dense: Bool) -> some View {
        switch row {
        case .signing(let task):
            Button {
                logTarget = LogTarget(id: task.id)
            } label: {
                SigningTaskRow(task: task, job: queue.jobs[task.id], icon: icon(for: task)) { logTarget = LogTarget(id: task.id) }
            }
            .buttonStyle(RowPressStyle())
            .accessibilityHint("Shows this run")
            .prismPlainRow()
            .swipeActions(edge: .trailing) {
                if task.status != .running {
                    Button(role: .destructive) {
                        queue.remove(task.id)
                    } label: {
                        Label("Remove", systemImage: "trash")
                    }
                }
            }
            .contextMenu {
                if task.status != .running {
                    Button(role: .destructive) { queue.remove(task.id) } label: { Label("Remove", systemImage: "trash") }
                }
            }
            .transition(.opacity)
        case .signedHeader:
            if let mark {
                todayLine(mark).padding(.top, Space.x4)
            } else {
                PrismSectionHeader("Signed").prismPlainRow(top: Space.x4)
            }
        case .attention:
            HStack {
                Text("Only what needs attention").prismText(.detail).foregroundStyle(Prism.warn)
                Spacer(minLength: Space.x3)
                Button("Show All") {
                    withAnimation(PrismMotion.animation(.listEdit, reduceMotion: reduceMotion)) { router.attentionOnly = false }
                }
                .buttonStyle(.app(.text))
            }
            .prismPlainRow()
        case .empty:
            if signedApps.apps.isEmpty {
                Text("Finished apps line up here.")
                    .prismText(.detail)
                    .foregroundStyle(Prism.ink2)
                    .prismPlainRow(top: Space.x4)
            } else {
                PrismStatement("Nothing here right now", message: "No signed app matches what you\u{2019}re filtering by.") {
                    Button("Clear Filters") { clearFilters() }.buttonStyle(.app(.secondary, size: .medium))
                }
                .prismPlainRow(top: Space.x6)
            }
        case .more(let day, let count):
            Button {
                unfolded.insert(day)
            } label: {
                PrismMoreLabel(title: "\(count) more on this day").frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .modifier(OnTimeline(mark: mark))
        case .signed(let app, _):
            SignedAppListRow(
                app: app,
                icon: signedApps.icons[app.id],
                fileURL: signedApps.ipaURL(for: app),
                style: isLead ? .lead : (dense ? .dense : .regular),
                value: sort == .name ? .daysLeft : (sort == .date ? .dateSigned : .none),
                onOpen: { path.append(app.id) },
                onInstall: { installTarget = app },
                onResign: { resign(app) },
                zoom: reduceMotion ? nil : zoom
            )
            .deleteExit(deletePhases[app.id])
            .modifier(OnTimeline(mark: mark))
            .swipeActions(edge: .trailing) {
                // Not `role: .destructive`: that makes List remove the row itself before the exit plays.
                Button {
                    animatedDelete(app)
                } label: {
                    Label("Delete", systemImage: "trash")
                }
                .tint(Prism.rgb(0xC43A2E))
            }
            .swipeActions(edge: .leading) {
                Button { resign(app) } label: { Label("Re-sign", systemImage: "arrow.clockwise") }.tint(Prism.rgb(0x2C2A29))
                Button { installTarget = app } label: { Label("Install", systemImage: "arrow.down.to.line") }.tint(Prism.rgb(0x5F5B57))
            }
            .transition(.opacity)
        }
    }

    private func resign(_ app: SignedApp) {
        guard let active = certificates.active else {
            toasts.show("Add a certificate first.", kind: .warning)
            importer.showCertificateImport = true
            return
        }
        queue.enqueueResign(app, certificateID: active.id)
        toasts.show("Re-signing \(app.name) with \(active.displayName)", kind: .info)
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

/// Puts a list row beside the channel, or at the page's margin when there is none.
private struct OnTimeline: ViewModifier {
    let mark: TimelineMark?

    func body(content: Content) -> some View {
        content
            .padding(.leading, mark == nil ? Prism.Metrics.margin : TimelineRail.inset)
            .padding(.trailing, Prism.Metrics.margin)
            .padding(.bottom, mark?.isLast == true ? Space.x2 : 0)
            .background(alignment: .leading) { if let mark { TimelineRail(mark: mark) } }
            .listRowInsets(EdgeInsets())
    }
}

extension View {
    /// A row of a plain list at the page's margin: no system background, separator or insets.
    func prismPlainRow(top: CGFloat = 0, bottom: CGFloat = 0, edge: CGFloat = Prism.Metrics.margin) -> some View {
        listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: top, leading: edge, bottom: bottom, trailing: edge))
    }
}
