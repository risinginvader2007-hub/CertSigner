import SwiftUI

enum SignedSort: String, CaseIterable, Identifiable {
    case date, name, expiry

    var id: String { rawValue }

    var shortTitle: String {
        switch self {
        case .date: return "Date"
        case .name: return "Name"
        case .expiry: return "Expiry"
        }
    }

    var systemImage: String {
        switch self {
        case .date: return "calendar"
        case .name: return "textformat"
        case .expiry: return "hourglass"
        }
    }

    var title: String {
        switch self {
        case .date: return "Date Signed"
        case .name: return "Name"
        case .expiry: return "Expiry"
        }
    }
}

enum StatusFilter: String, CaseIterable, Identifiable {
    case all, valid, expiring, expired

    var id: String { rawValue }

    /// Fits a 4-segment control.
    var shortTitle: String {
        switch self {
        case .all: return "All"
        case .valid: return "Valid"
        case .expiring: return "Expiring"
        case .expired: return "Expired"
        }
    }

    var title: String {
        switch self {
        case .all: return "All Statuses"
        case .valid: return "Valid"
        case .expiring: return "Expiring Soon"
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

/// The queue and signed store use different UUIDs. Keep one List identity for each
/// successful handoff while the signed app keeps its own navigation and storage ID.
enum LibraryMotionRow: Identifiable {
    enum ID: Hashable { case signingHeader, signedHeader, attention, empty, task(UUID), app(UUID) }
    case signingHeader, signedHeader, attention, empty
    case signing(SigningTask)
    case signed(SignedApp, taskID: UUID?)

    var id: ID {
        switch self {
        case .signingHeader: return .signingHeader
        case .signedHeader: return .signedHeader
        case .attention: return .attention
        case .empty: return .empty
        case .signing(let task): return .task(task.id)
        case .signed(let app, let taskID): return taskID.map(ID.task) ?? .app(app.id)
        }
    }

    static func rows(tasks: [SigningTask], apps: [SignedApp], results: [UUID: SigningAttemptResult],
                     hasSignedApps: Bool, attentionOnly: Bool, reduceMotion: Bool) -> [Self] {
        var rows: [Self] = []
        if !tasks.isEmpty {
            rows.append(.signingHeader)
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
}

struct LibraryView: View {
    @EnvironmentObject private var signedApps: SignedAppsStore
    @EnvironmentObject private var queue: SigningQueue
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var certificates: CertificateStore
    @EnvironmentObject private var toasts: ToastCenter
    @EnvironmentObject private var router: TabRouter
    @EnvironmentObject private var importer: ImportCoordinator
    @AppStorage("library.signedSort") private var sort: SignedSort = .date
    @State private var statusFilter: StatusFilter = .all
    @State private var certificateFilter: UUID?
    @State private var search = ""
    @State private var showFilters = false
    @State private var path: [UUID] = []
    @State private var installTarget: SignedApp?
    @State private var logTarget: LogTarget?
    /// Rows currently playing the shared delete animation.
    @State private var deletePhases: [UUID: DeletePhase] = [:]
    @State private var deleteTokens: [UUID: UUID] = [:]
    @State private var showPicker = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var zoom

    private var visibleApps: [SignedApp] {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        let filtered = signedApps.apps.filter { app in
            if router.attentionOnly && !app.needsAttention() { return false }
            if !statusFilter.matches(app.status()) { return false }
            if let certificateFilter, app.certificateID != certificateFilter { return false }
            if !query.isEmpty && !app.name.lowercased().contains(query) && !app.bundleID.lowercased().contains(query) { return false }
            return true
        }
        switch sort {
        case .date: return filtered.sorted { $0.signedAt > $1.signedAt }
        case .name: return filtered.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .expiry: return filtered.sorted { ($0.expiresAt ?? .distantFuture) < ($1.expiresAt ?? .distantFuture) }
        }
    }

    private var isFiltering: Bool {
        router.attentionOnly || statusFilter != .all || certificateFilter != nil || !search.isEmpty
    }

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
        let rows = LibraryMotionRow.rows(tasks: queue.tasks, apps: apps, results: queue.results,
                                         hasSignedApps: !signedApps.apps.isEmpty,
                                         attentionOnly: router.attentionOnly, reduceMotion: reduceMotion)
        NavigationStack(path: $path) {
            List {
                Group {
                if queue.tasks.isEmpty && signedApps.apps.isEmpty {
                    EmptyStateView(
                        systemImage: "square.and.arrow.down",
                        title: "Your library is empty",
                        message: "Import an IPA or get one from a source. Signed apps show up here with the days they have left.",
                        actionTitle: "Import an IPA",
                        actionSystemImage: "square.and.arrow.down",
                        action: { showPicker = true },
                        secondaryTitle: "Browse Sources",
                        secondaryAction: { withAnimation(Theme.spring) { router.tab = .sources } }
                    )
                    .emptyStateEntrance()
                    .padding(.top, Space.x8)
                    .prismPlainRow()
                } else {
                    filterRow
                        .prismPlainRow(top: Space.x2, bottom: Space.x2)
                    Section {
                        ForEach(rows) { row in
                            libraryRow(row, count: apps.count)
                        }
                    }
                }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(PrismGround())
            // Deletions and Undo supply their own transaction. One queue change owns the
            // section headers, row move and content swap, even when a filter hides the result.
            .animation(PrismMotion.animation(.listEdit, reduceMotion: reduceMotion), value: queue.tasks.map(\.id))
            .animation(PrismMotion.animation(.listEdit, reduceMotion: reduceMotion), value: statusFilter)
            .animation(PrismMotion.animation(.listEdit, reduceMotion: reduceMotion), value: sort)
            .librarySearchable(text: $search)
            .refreshable { await reload() }
            .navigationTitle("Library")
            .toolbar { toolbar }
            .navigationDestination(for: UUID.self) { id in
                SignedAppDetailView(appID: id)
                    .prismZoomDestination(.appIcon(id), namespace: zoom, enabled: !reduceMotion)
            }
            .sheet(item: $installTarget) { app in
                InstallSheet(app: app).sheetChrome()
            }
            .sheet(item: $logTarget) { target in
                SigningLogSheet(taskID: target.id).sheetChrome()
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
            // Delete from the detail screen: it pops first, then the row leaves here.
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
    }

    /// Status segments with live counts (PrismF-Library): All · Expiring · Expired, plus Valid.
    private var filterRow: some View {
        let all = signedApps.apps
        let count: (StatusFilter) -> Int = { filter in all.filter { filter.matches($0.status()) }.count }
        return SlidingSegmentedControl(
            selection: $statusFilter,
            options: StatusFilter.allCases.map { filter in
                let n = count(filter)
                let title = filter == .valid || n == 0 && filter != .all ? filter.shortTitle : "\(filter.shortTitle) \(n)"
                return .init(value: filter, title: title)
            },
            accessibilityTitle: "Status"
        )
    }

    private func reload() async {
        try? await Task.sleep(nanoseconds: 300_000_000)
        signedApps.load()
    }

    /// Removes the app from the list (inside the collapse animation) and shows "Deleted <app>" with Undo.
    static func deleteWithUndo(_ app: SignedApp, signedApps: SignedAppsStore, toasts: ToastCenter,
                               reduceMotion: Bool = false, onRestore: @escaping () -> Void = {}) {
        guard let pending = signedApps.removeForUndo(app) else { return }
        toasts.show(
            "Deleted \(app.name)", kind: .success, actionTitle: "Undo", duration: 5,
            action: {
                withAnimation(reduceMotion ? Motion.fade : DeleteMotion.collapse) {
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

    /// The last signed app is leaving: the "Signed Apps" header fades out with it.
    private var lastSignedAppLeaving: Bool {
        !deletePhases.isEmpty && !queue.tasks.isEmpty
            && signedApps.apps.allSatisfy { deletePhases[$0.id] == .leaving }
    }

    // MARK: Library rows

    private func icon(for task: SigningTask) -> UIImage? {
        switch task.source {
        case .library(let id): return library.icons[id]
        case .signed(let id): return signedApps.icons[id]
        }
    }

    @ViewBuilder
    private func libraryRow(_ row: LibraryMotionRow, count: Int) -> some View {
        switch row {
        case .signingHeader:
            SectionHeader("Signing")
                .prismPlainRow(top: Space.x3, bottom: Space.x1)
        case .signing(let task):
            SigningTaskRow(task: task, job: queue.jobs[task.id], icon: icon(for: task))
                .contentShape(Rectangle())
                .onTapGesture {
                    if queue.jobs[task.id] != nil { logTarget = LogTarget(id: task.id) }
                }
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
                .transition(.opacity)
        case .signedHeader:
            SectionHeader("Signed apps") {
                Text("\(count)").monospacedDigit().numericTransition().foregroundStyle(Prism.ink2)
            }
            .opacity(lastSignedAppLeaving ? 0 : 1)
            .prismPlainRow(top: Space.x4, bottom: Space.x1)
        case .attention:
            Button {
                withAnimation(Theme.spring) { router.attentionOnly = false }
            } label: {
                HStack(spacing: Space.x2) {
                    Image(systemName: "clock")
                    Text("Showing apps that need attention")
                    Spacer(minLength: Space.x2)
                    Text("Show All").foregroundStyle(Prism.ink)
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Prism.warn)
                .padding(.horizontal, Space.x4)
                .frame(minHeight: 44)
                .prismContent(cornerRadius: Prism.Radius.row, shadowed: false)
            }
            .buttonStyle(PressableButtonStyle(scale: 0.98))
            .prismPlainRow()
        case .empty:
            if signedApps.apps.isEmpty {
                Text("Nothing signed yet. Finished jobs appear here.")
                    .font(.subheadline)
                    .foregroundStyle(Prism.ink2)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Space.x4)
                    .emptyStateEntrance()
                    .prismPlainRow()
            } else {
                VStack(spacing: Space.x3) {
                    Image(systemName: "magnifyingglass").font(.title2.weight(.light)).foregroundStyle(Prism.ink3)
                    Text("No signed apps match.")
                        .font(.subheadline)
                        .foregroundStyle(Prism.ink2)
                    Button("Clear Filters") { clearFilters() }
                        .buttonStyle(.app(.secondary, size: .compact))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, Space.x8)
                .prismPlainRow()
            }
        case .signed(let app, _):
            SignedAppListRow(
                app: app,
                icon: signedApps.icons[app.id],
                fileURL: signedApps.ipaURL(for: app),
                onOpen: { path.append(app.id) },
                onInstall: { installTarget = app },
                onResign: { resign(app) },
                zoom: reduceMotion ? nil : zoom
            )
            .deleteExit(deletePhases[app.id])
            .prismPlainRow()
            .swipeActions(edge: .trailing) {
                // Not `role: .destructive`: that makes List remove the row itself before the dissolve plays.
                Button {
                    animatedDelete(app)
                } label: {
                    Label("Delete", systemImage: "trash")
                }
                .tint(Theme.danger)
            }
            .swipeActions(edge: .leading) {
                Button {
                    resign(app)
                } label: {
                    Label("Re-sign", systemImage: "checkmark.seal")
                }
                .tint(Prism.rgb(0x1B2134))
                Button {
                    installTarget = app
                } label: {
                    Label("Install", systemImage: "arrow.down.to.line")
                }
                .tint(Prism.rgb(0x4A5163))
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
        withAnimation(Theme.spring) {
            router.attentionOnly = false
            statusFilter = .all
            certificateFilter = nil
            search = ""
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .navigationBarTrailing) {
            // Sort & filter sheet (sliding segmented controls) instead of a system menu.
            Button {
                showFilters = true
            } label: {
                Image(systemName: "arrow.up.arrow.down")
                    .glassIconButton()
                    .overlay(alignment: .topTrailing) {
                        if isFiltering {
                            Circle().fill(Prism.ink).frame(width: 7, height: 7).offset(x: 2, y: -2)
                                .accessibilityHidden(true)
                        }
                    }
            }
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
            .accessibilityLabel(isFiltering ? "Sort and filter, filters on" : "Sort and filter")
        }
        ToolbarItem(placement: .navigationBarTrailing) {
            Button {
                showPicker = true
            } label: {
                Image(systemName: "plus").glassIconButton()
            }
            .accessibilityLabel("Import an IPA")
        }
    }
}

// MARK: - Rows

struct SigningTaskRow: View {
    let task: SigningTask
    let job: SigningJob?
    let icon: UIImage?

    var body: some View {
        if let job {
            LiveSigningRow(task: task, job: job, icon: icon)
        } else {
            StaticSigningRow(task: task, icon: icon)
        }
    }
}

private struct LiveSigningRow: View {
    let task: SigningTask
    @ObservedObject var job: SigningJob
    let icon: UIImage?

    var body: some View {
        SigningRowContent(task: task, icon: icon, step: job.step,
                          progress: job.isProgressEstimated ? nil : job.progress, failed: task.status == .failed)
    }
}

private struct StaticSigningRow: View {
    let task: SigningTask
    let icon: UIImage?

    var body: some View {
        SigningRowContent(task: task, icon: icon, step: nil, progress: nil, failed: task.status == .failed)
    }
}

private struct SigningRowContent: View {
    let task: SigningTask
    let icon: UIImage?
    let step: SigningStep?
    let progress: Double?
    let failed: Bool

    @EnvironmentObject private var queue: SigningQueue
    @EnvironmentObject private var toasts: ToastCenter
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var choosingCertificate = false

    private var statusText: String {
        if failed { return task.errorMessage ?? "Failed" }
        switch task.status {
        case .queued: return "Waiting…"
        case .running: return step.map { "\($0.title)…" } ?? "Starting…"
        case .failed: return task.errorMessage ?? "Failed"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.x3) {
            HStack(spacing: Space.x3) {
                AppIconView(image: icon, name: task.name, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(task.name)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Prism.ink)
                        .lineLimit(1)
                    Text(statusText)
                        .font(Prism.Typeface.footnote)
                        .foregroundStyle(failed ? Prism.bad : Prism.ink2)
                        .lineLimit(failed ? 3 : 1)
                }
                Spacer(minLength: 8)
                if failed {
                    PrismCheck(state: .bad)
                        .transition(reduceMotion ? .opacity : .scale)
                } else if task.status == .running, let progress {
                    ProgressRing(progress: progress, lineWidth: 3.5, showsPercentage: false)
                        .frame(width: 30, height: 30)
                        .overlay(
                            Text("\(Int(progress * 100))")
                                .font(.system(size: 10, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(Prism.ink)
                        )
                } else if task.status == .running {
                    StageCheck(state: .now)
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: "clock")
                        .font(.body.weight(.medium))
                        .foregroundStyle(Prism.ink3)
                }
            }
            if task.status == .running, let progress {
                ProgressBar(progress: progress)
                    .accessibilityHidden(true)
            }
            if failed {
                HStack(spacing: Space.x2) {
                    // A job whose certificate is gone never retries with another identity on its
                    // own: the user picks one and the pre-sign checks run again.
                    let needsCertificate = queue.needsCertificate(task)
                    Button {
                        if needsCertificate { choosingCertificate = true } else { queue.retry(task.id) }
                    } label: {
                        Label(needsCertificate ? "Choose Certificate" : "Retry",
                              systemImage: needsCertificate ? "person.text.rectangle" : "arrow.clockwise")
                    }
                    .buttonStyle(.app(.tinted, size: .compact))
                    Button {
                        queue.remove(task.id)
                    } label: {
                        Label("Remove", systemImage: "trash")
                    }
                    .buttonStyle(.app(.tinted, size: .compact))
                    .environment(\.themeAccent, Theme.danger)
                    Spacer(minLength: 0)
                    Text("Tap for log")
                        .font(Prism.Typeface.caption)
                        .foregroundStyle(Prism.ink3)
                }
                .padding(.leading, 56)
            }
        }
        .padding(.leading, Space.x3)
        .padding(.trailing, 14)
        .padding(.vertical, Space.x3 - 2)
        .frame(minHeight: Prism.Metrics.appRowHeight)
        .prismContent(cornerRadius: Prism.Radius.row)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(task.name), \(statusText)")
        .sheet(isPresented: $choosingCertificate) {
            CertificatePickerSheet(title: "Certificate for \(task.name)", selectedID: nil) { id in
                let blocking = queue.retry(task.id, with: id)
                if let first = blocking.first { toasts.show(first.message, kind: .error) }
            }
            .sheetChrome()
        }
    }

}

/// Prism app row (PrismF-Library): its own glass card, the icon lit by its colour, name, version ·
/// certificate, and the days left (neutral when healthy, glyph + colour when it needs attention).
/// Install / Re-sign / Share stay one gesture away: swipe and the context menu.
struct SignedAppListRow: View {
    let app: SignedApp
    let icon: UIImage?
    let fileURL: URL
    let onOpen: () -> Void
    let onInstall: () -> Void
    let onResign: () -> Void
    /// The shared-element namespace: the icon zooms into the detail screen (iOS 18+).
    var zoom: Namespace.ID? = nil

    /// Same count and threshold as the app's status everywhere else (Home, detail pill), so a row never
    /// says "7 days" while Home says "Expires in 6 days".
    private var daysLeft: Int? {
        switch app.status() {
        case .valid(let days), .expiringSoon(let days): return max(0, days)
        case .expired: return -1
        case .unknown: return nil
        }
    }

    private var meta: String {
        "\(app.version) · \(app.size.byteString)"
    }

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: Space.x3) {
                Group {
                    if let zoom {
                        PrismLitIcon(id: app.id, image: icon, name: app.name, size: 44)
                            .prismZoomSource(.appIcon(app.id), namespace: zoom, enabled: true)
                    } else {
                        PrismLitIcon(id: app.id, image: icon, name: app.name, size: 44)
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(app.name)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Prism.ink)
                        .lineLimit(1)
                    Text(meta)
                        .font(Prism.Typeface.footnote)
                        .foregroundStyle(Prism.ink2)
                        .lineLimit(1)
                }
                Spacer(minLength: Space.x2)
                PrismValidity(days: daysLeft, warnBelow: CertificateStatus.warningThresholdDays)
                PrismChevron()
            }
            .padding(.leading, Space.x3)
            .padding(.trailing, 14)
            .frame(minHeight: Prism.Metrics.appRowHeight)
            .background(alignment: .topLeading) { PrismRowGlow(id: app.id, image: icon) }
            .prismContent(cornerRadius: Prism.Radius.row)
            .clipShape(RoundedRectangle(cornerRadius: Prism.Radius.row, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: Prism.Radius.row, style: .continuous))
        }
        .buttonStyle(PressableButtonStyle(scale: 0.985))
        .contextMenu {
            Button(action: onInstall) { Label("Install", systemImage: "arrow.down.to.line") }
            Button(action: onResign) { Label("Re-sign", systemImage: "checkmark.seal") }
            ShareLink(item: fileURL) { Label("Share IPA", systemImage: "square.and.arrow.up") }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Shows details. Swipe for Install, Re-sign and Delete.")
        .accessibilityAction(named: "Install", onInstall)
        .accessibilityAction(named: "Re-sign", onResign)
    }
}

/// The tinted light an app row's icon casts on its glass: one soft blurred ellipse, clamped so any
/// icon colour stays calm.
struct PrismRowGlow: View {
    let id: UUID
    let image: UIImage?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        if !reduceTransparency, let color = IconLight.color(for: id, image: image) {
            Ellipse()
                .fill(color)
                .frame(width: 140, height: 110)
                .offset(x: -36, y: -26)
                .blur(radius: 24)
                .opacity(scheme == .dark ? 0.20 : 0.13)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

extension View {
    /// A row of a plain Prism list: no system background or separator, 16 pt side margins.
    func prismPlainRow(top: CGFloat = 4, bottom: CGFloat = 4) -> some View {
        listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: top, leading: Prism.Metrics.margin, bottom: bottom, trailing: Prism.Metrics.margin))
    }
}

/// Live log + step progress for one signing task.
struct SigningLogSheet: View {
    let taskID: UUID

    @EnvironmentObject private var queue: SigningQueue
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var signedApps: SignedAppsStore
    @EnvironmentObject private var toasts: ToastCenter
    @EnvironmentObject private var certificates: CertificateStore
    @Environment(\.dismiss) private var dismiss
    @State private var appName = "App"
    @State private var choosingCertificate = false
    /// Captured on open: a staged IPA (and its icon) may be deleted once signing succeeds.
    @State private var icon: UIImage?
    /// The last live job seen for this task. The queue drops a finished job at once, so holding it
    /// lets the instrument finish its completion (closed ring, sweep, badge) with the result's
    /// actions below it.
    @State private var heldJob: SigningJob?

    private var task: SigningTask? { queue.tasks.first { $0.id == taskID } }
    private var result: SigningAttemptResult? { queue.results[taskID] }

    private var displayedJob: SigningJob? {
        if let current = queue.jobs[taskID] { return current }
        // Keep the old instrument mounted for a queued retry so the next attempt can
        // cross-fade. A failed preflight or removal has no live instrument to present.
        if task?.status == .queued || result?.attemptID == heldJob?.attemptID { return heldJob }
        return nil
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Space.x5) {
                    if let job = displayedJob {
                        ObservedSigningProgress(job: job, appName: appName, icon: icon, isQueued: task?.status == .queued)
                        if let result, result.attemptID == job.attemptID, result.signedAppID != nil {
                            SigningResultActions(result: result, showsSummary: false)
                                .transition(.opacity.combined(with: .move(edge: .bottom)))
                        }
                    } else if let result {
                        SigningResultActions(result: result)
                    } else if let task {
                        if task.status == .failed {
                            EmptyStateView(systemImage: "xmark.octagon", title: "Signing failed",
                                           message: task.errorMessage ?? "Try signing again.")
                        } else {
                            ProgressView(task.status == .queued ? "Waiting to sign…" : "Starting…")
                        }
                    } else {
                        EmptyStateView(systemImage: "clock", title: "Signing attempt unavailable",
                                       message: "Check the Library for the app or start a new signing attempt.")
                    }
                    if let logURL = result?.logURL ?? queue.jobs[taskID]?.logFileURL {
                        SigningLogShareLink(logURL: logURL, appName: task?.name ?? result?.appName ?? appName).id(logURL)
                    }
                    if let task, task.status == .failed {
                        let missing = queue.needsCertificate(task)
                        PrimaryButton(title: missing ? "Choose Certificate" : "Retry",
                                      systemImage: missing ? "person.text.rectangle" : "arrow.clockwise",
                                      playsActivationHaptic: false) {
                            if missing { choosingCertificate = true } else { queue.retry(taskID) }
                        }
                    }
                    if let footer {
                        Text(footer)
                            .font(Prism.Typeface.footnote)
                            .foregroundStyle(Prism.ink2)
                            .multilineTextAlignment(.center)
                    }
                }
                .padding(.horizontal, Prism.Metrics.margin)
                .padding(.top, Space.x2)
                .padding(.bottom, Space.x6)
            }
            .background(PrismGround())
            .onReceive(queue.$jobs) { jobs in
                if let job = jobs[taskID] { heldJob = job }
            }
            .navigationTitle("Signing")
            .onAppear {
                appName = task?.name ?? result?.appName ?? appName
                switch task?.source {
                case .library(let id)?: icon = library.icons[id]
                case .signed(let id)?: icon = signedApps.icons[id]
                case nil: break
                }
            }
            .sheet(isPresented: $choosingCertificate) {
                CertificatePickerSheet(title: "Certificate for \(appName)", selectedID: nil) { id in
                    if let first = queue.retry(taskID, with: id).first { toasts.show(first.message, kind: .error) }
                }
                .sheetChrome()
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // Signing keeps running in the queue: "Hide" while it works, "Done" once settled.
                if isSettled {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }.fontWeight(.semibold)
                    }
                } else {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Hide") { dismiss() }
                    }
                }
            }
        }
    }

    private var isSettled: Bool {
        if let result, task == nil || result.attemptID == displayedJob?.attemptID || displayedJob == nil { return true }
        return task?.status == .failed || (task == nil && displayedJob == nil)
    }

    /// "With Personal Development · 212 days left" (fictional example): which identity signs.
    private var footer: String? {
        guard let task, !isSettled, let certificate = certificates.certificates.first(where: { $0.id == task.certificateID })
        else { return nil }
        switch certificate.status() {
        case .valid(let days), .expiringSoon(let days): return "With \(certificate.displayName) · \(days) days left"
        case .expired: return "With \(certificate.displayName) · expired"
        case .unknown: return "With \(certificate.displayName)"
        }
    }
}

private struct SigningLogShareLink: View {
    let logURL: URL
    let appName: String
    @State private var shareURL: URL?

    var body: some View {
        Group {
            if let shareURL {
                ShareLink(item: shareURL) {
                    Label("Share signing log", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.app(.secondary))
                .transition(.opacity)
            }
        }
        .task(id: logURL) {
            shareURL = SigningLogStore.shareableCopy(of: logURL, appName: appName)
        }
    }
}

/// The committed result of a finished attempt: Install and Share IPA stay available after the
/// job has left the queue (CODEX-REVIEW P1).
private struct SigningResultActions: View {
    let result: SigningAttemptResult
    /// False below the signing instrument, which already says the app is signed.
    var showsSummary = true

    @EnvironmentObject private var signedApps: SignedAppsStore
    @State private var installTarget: SignedApp?

    var body: some View {
        VStack(spacing: Space.x4) {
            switch result.outcome {
            case .succeeded(let id):
                if let app = signedApps.apps.first(where: { $0.id == id }) {
                    if showsSummary {
                        EmptyStateView(systemImage: "checkmark.circle", title: "Signed", message: "\(app.name) is in Signed Apps.")
                    }
                    PrimaryButton(title: "Install \(app.name)", systemImage: "arrow.down.to.line") { installTarget = app }
                    ShareLink(item: signedApps.ipaURL(for: app)) {
                        Label("Share IPA", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.app(.plain, size: .medium))
                } else {
                    EmptyStateView(systemImage: "checkmark.circle", title: "Finished", message: "The signed app was deleted.")
                }
            case .failed(let message):
                EmptyStateView(systemImage: "xmark.octagon", title: "Signing failed", message: message)
            }
        }
        .sheet(item: $installTarget) { app in
            InstallSheet(app: app).sheetChrome()
        }
    }
}

@MainActor
private struct ObservedSigningProgress: View {
    @ObservedObject var job: SigningJob
    let appName: String
    let icon: UIImage?
    let isQueued: Bool

    @StateObject private var motion: SigningJobMotion
    @ObservedObject private var power = PowerMonitor.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var visible = false
    @State private var ringOnscreen = true
    @Environment(\.auroraActive) private var activeTab

    init(job: SigningJob, appName: String, icon: UIImage?, isQueued: Bool) {
        _job = ObservedObject(wrappedValue: job)
        _motion = StateObject(wrappedValue: SigningJobMotion(job: job))
        self.appName = appName
        self.icon = icon
        self.isQueued = isQueued
    }

    private var context: MotionContext {
        MotionContext(isVisible: visible && ringOnscreen && activeTab, isSceneActive: scenePhase == .active, reduceMotion: reduceMotion,
                      isLowPower: power.lowPower)
    }

    private var title: String {
        job.result == .success ? "\(appName) is signed" : appName
    }

    private var status: String {
        if isQueued { return "Waiting to retry…" }
        if job.result == .success { return "Saved to Signed Apps" }
        if job.result == .failure { return "Signing failed" }
        guard let step = job.step else { return "Starting…" }
        // zsign reports no measurable progress: say what is happening instead of a number.
        if job.isProgressEstimated { return "Signing with your certificate…" }
        return "\(step.title)…"
    }

    private var instrument: some View {
        PrismSigningRing(session: motion.session, context: context, title: title, status: status, queuedRetry: isQueued) {
            AppIconView(image: icon, name: appName, size: 96)
        }
    }

    var body: some View {
        VStack(spacing: Space.x6) {
            if #available(iOS 18.0, *) {
                instrument.onScrollVisibilityChange(threshold: 0.1) { ringOnscreen = $0 }
            } else {
                instrument
            }
            if !isQueued {
                SigningProgressView(
                    currentStep: job.step,
                    progress: job.progress,
                    log: job.log,
                    result: job.result,
                    failureMessage: job.errorMessage,
                    showsRing: false
                )
            }
        }
        .onAppear {
            // Silent first sync: an attempt that finished while hidden appears settled, no replay.
            motion.sync(job, context: MotionContext(isVisible: false, isSceneActive: true, reduceMotion: reduceMotion))
            visible = true
        }
        .onDisappear {
            visible = false
            motion.session.settlePresentation(at: ProcessInfo.processInfo.systemUptime)
        }
        .onChange(of: job.progress) { _ in motion.sync(job, context: context) }
        .onChange(of: job.step) { _ in motion.sync(job, context: context) }
        .onChange(of: job.result) { _ in motion.sync(job, context: context) }
        .onChange(of: job.log.count) { _ in
            if job.isProgressEstimated { motion.sync(job, context: context) }
        }
        .onChange(of: job.attemptID) { _ in motion.replaceAttempt(with: job, context: context) }
        .onChange(of: context) { newContext in
            if !newContext.allowsDecorativeMotion {
                motion.session.settlePresentation(at: ProcessInfo.processInfo.systemUptime)
            }
        }
        .task(id: context.canPresent && job.isProgressEstimated ? job.attemptID : nil) {
            guard context.canPresent else { return }
            while job.isProgressEstimated, !Task.isCancelled, let last = job.lastSignerActivity {
                let now = ProcessInfo.processInfo.systemUptime
                let remaining = SigningJobMotion.stallInterval - (now - last)
                if remaining <= 0 { motion.sync(job, context: context, now: now) }
                let delay = remaining > 0 ? remaining : SigningJobMotion.stallInterval
                do { try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
                catch { return }
            }
        }
    }
}


/// Library "Sort & Filter": sliding segmented controls for sort and status, a certificate list
/// whose checkmark springs in, and Clear Filters. Same bindings and stored settings as before.
struct LibraryFilterSheet: View {
    @Binding var sort: SignedSort
    @Binding var statusFilter: StatusFilter
    @Binding var certificateFilter: UUID?
    let certificates: [(id: UUID, name: String)]
    let isFiltering: Bool
    let onClear: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.x5) {
                    VStack(alignment: .leading, spacing: Space.x2) {
                        SectionHeader("Sort by")
                        SlidingSegmentedControl(
                            selection: $sort,
                            options: SignedSort.allCases.map { .init(value: $0, title: $0.shortTitle, systemImage: $0.systemImage) },
                            accessibilityTitle: "Sort by"
                        )
                    }
                    VStack(alignment: .leading, spacing: Space.x2) {
                        SectionHeader("Status")
                        SlidingSegmentedControl(
                            selection: $statusFilter,
                            options: StatusFilter.allCases.map { .init(value: $0, title: $0.shortTitle) },
                            accessibilityTitle: "Status"
                        )
                    }
                    if !certificates.isEmpty {
                        VStack(alignment: .leading, spacing: Space.x2) {
                            SectionHeader("Certificate")
                            VStack(spacing: 0) {
                                certificateRow(id: nil, name: "All Certificates")
                                ForEach(certificates, id: \.id) { item in
                                    PrismHairline(inset: 0)
                                    certificateRow(id: item.id, name: item.name)
                                }
                            }
                            .padding(.horizontal, Space.x4)
                            .prismContent()
                        }
                    }
                    if isFiltering {
                        PrimaryButton(title: "Clear Filters", systemImage: "xmark.circle", style: .tinted) {
                            onClear()
                            dismiss()
                        }
                    }
                }
                .padding(Theme.padding)
            }
            .navigationTitle("Sort & Filter")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func certificateRow(id: UUID?, name: String) -> some View {
        let selected = certificateFilter == id
        return Button {
            Haptics.selection()
            withAnimation(Motion.smooth) { certificateFilter = id }
        } label: {
            HStack {
                Text(name)
                    .foregroundColor(SemanticColor.textPrimary)
                    .identifierText(minimumScale: 0.85)
                Spacer(minLength: Space.x2)
                Image(systemName: "checkmark")
                    .font(.body.weight(.bold))
                    .foregroundStyle(Prism.ink)
                    .scaleEffect(selected ? 1 : 0.3)
                    .opacity(selected ? 1 : 0)
                    .animation(reduceMotion ? Motion.fade : Motion.bouncy, value: selected)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableButtonStyle(scale: 0.98))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
