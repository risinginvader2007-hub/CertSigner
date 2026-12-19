import SwiftUI

// MARK: - Model

/// Storage report shared across Settings and the category screens. Calculated off the main thread,
/// cached (shown instantly next time), refreshed on demand.
@MainActor
final class StorageModel: ObservableObject {
    static let shared = StorageModel()

    @Published private(set) var report: StorageReport?
    @Published private(set) var calculating = false
    private var generation = 0

    func refresh(signedApps: SignedAppsStore, library: LibraryStore, certificates: CertificateStore) {
        let signed = signedApps.apps.map {
            StorageEntry(category: .signed, key: $0.id.uuidString, name: $0.name, detail: "Version \($0.version)",
                         date: $0.signedAt, urls: [signedApps.folder(for: $0.id)])
        }
        let imports = library.apps.map {
            StorageEntry(category: .imports, key: $0.id.uuidString, name: $0.name, detail: "Version \($0.version)",
                         date: $0.dateAdded, urls: [library.folder(for: $0.id)])
        }
        var certs = certificates.certificates.map {
            StorageEntry(category: .certificates, key: $0.id.uuidString, name: $0.displayName, detail: $0.typeAndExpiry,
                         date: $0.record.dateAdded, urls: [certificates.folder(for: $0.id)])
        }
        let server = StorageService.documents.appendingPathComponent("Server", isDirectory: true)
        if FileManager.default.fileExists(atPath: server.path) {
            certs.append(StorageEntry(category: .certificates, key: "server", name: "Install server certificate",
                                      detail: "Used for local HTTPS installs", date: nil, urls: [server],
                                      deletable: false))
        }
        generation += 1
        let current = generation
        calculating = true
        Task { @MainActor [weak self] in
            let result = await Task.detached(priority: .utility) { () -> StorageReport in
                let capacity = StorageService.deviceCapacity()
                return StorageReport(
                    entries: [
                        .signed: StorageService.measure(signed),
                        .imports: StorageService.measure(imports),
                        .certificates: StorageService.measure(certs),
                        .logs: StorageService.measure(StorageService.logEntries()),
                        .cache: StorageService.measure(StorageService.cacheEntries())
                    ],
                    calculatedAt: Date(),
                    deviceAvailable: capacity.available,
                    deviceTotal: capacity.total
                )
            }.value
            guard let self, current == self.generation else { return }
            withAnimation(PrismMotion.animation(.appearance)) {
                self.report = result
                self.calculating = false
            }
        }
    }
}

// MARK: - Storage

/// What CertSigner keeps on this iPhone, by kind, and what can go without losing anything.
struct StorageView: View {
    @EnvironmentObject private var signedApps: SignedAppsStore
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var certificates: CertificateStore
    @EnvironmentObject private var queue: SigningQueue
    @EnvironmentObject private var toasts: ToastCenter
    /// Half the height of a capital letter in a row's title.
    @ScaledMetric(relativeTo: .body) private var capMiddle: CGFloat = 6
    @ObservedObject private var model = StorageModel.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Largest first in meaning, not size: the order never jumps while things are deleted.
    private static let order: [StorageCategory] = [.signed, .imports, .cache, .logs, .certificates]

    /// Imported IPAs no signing job still needs.
    private var unusedImports: [LibraryApp] {
        let pending = Set(queue.tasks.compactMap { task -> UUID? in
            if case .library(let id) = task.source { return id }
            return nil
        })
        return library.apps.filter { !pending.contains($0.id) }
    }

    private var cacheBytes: Int64 { model.report?.bytes(.cache) ?? 0 }
    private var unusedBytes: Int64 {
        let keys = Set(unusedImports.map(\.id.uuidString))
        return model.report?.entries(.imports).filter { keys.contains($0.key) }.reduce(0) { $0 + $1.bytes } ?? 0
    }

    var body: some View {
        PrismScreen("Storage", style: .inline) {
            VStack(alignment: .leading, spacing: 0) {
                readout.padding(.top, Space.x7)
                StorageBar(report: model.report, order: Self.order).padding(.top, Space.x5)
                VStack(spacing: 0) {
                    ForEach(Self.order) { category in
                        NavigationLink { StorageCategoryView(category: category) } label: { row(category) }
                            .buttonStyle(RowPressStyle())
                        if category != Self.order.last { PrismHairline() }
                    }
                }
                .padding(.top, Space.x3)
                .disabled(model.report == nil)
                KeyPair(weights: (1, 1)) {
                    Button("Clear Cache", action: clearCache).buttonStyle(.app(.secondary)).disabled(cacheBytes == 0)
                } other: {
                    Button("Remove Unused", action: removeUnused).buttonStyle(.app(.secondary)).disabled(unusedBytes == 0)
                }
                .prismEdge()
                .padding(.top, Space.x5)
                Text(advice)
                    .prismText(.detail)
                    .foregroundStyle(Prism.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, Space.x4)
                if let report = model.report, report.largestItem != nil {
                    PrismGroup("Worth a look") {
                        if let largest = report.largestItem {
                            PrismRow(largest.name, detail: "Takes the most space", value: StorageService.format(largest.bytes))
                        }
                        if let oldest = report.oldestSignedApp, let date = oldest.date {
                            PrismRow(oldest.name, detail: "The oldest signed app", value: date.shortDate)
                        }
                    }
                    .padding(.top, 30)
                }
            }
        }
        .onAppear(perform: refresh)
        .refreshable { refresh() }
    }

    private var readout: some View {
        let parts = model.report.map { StorageFigure($0.total) }
        let free = model.report?.deviceAvailable.map { "\(StorageService.format($0)) free on this iPhone" }
        return PrismReadout(figure: parts?.number ?? "\u{2013}", title: parts.map { "\($0.unit) used" } ?? "Measuring", detail: free)
    }

    private var advice: String {
        let unused = unusedBytes > 0 ? " Unused means IPAs you imported but no longer need for a signature: \(StorageService.format(unusedBytes))." : ""
        let logs = (model.report?.bytes(.logs) ?? 0) > 10_000_000 ? " Logs take more than 10 MB; Settings can export and clear them." : ""
        return "Clearing the cache is safe, it\u{2019}s made again when needed.\(unused)\(logs)"
    }

    private func row(_ category: StorageCategory) -> some View {
        let report = model.report
        let count = report.map { category.countText($0.entries(category).count) } ?? " "
        return HStack(alignment: .firstTextBaseline, spacing: Space.x3) {
            // Level with the title, whatever the text size.
            Circle().fill(category.color).frame(width: 10, height: 10).accessibilityHidden(true)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] + capMiddle - 5 }
            PrismRow(category.title, detail: count) {
                PrismValue(text: report.map { StorageService.format($0.bytes(category)) } ?? "", opens: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func clearCache() {
        let freed = cacheBytes
        CacheService.clear()
        finish(freed)
    }

    private func removeUnused() {
        let freed = unusedBytes
        withAnimation(PrismMotion.animation(.listEdit, reduceMotion: reduceMotion)) { for app in unusedImports { library.delete(app) } }
        finish(freed)
    }

    private func finish(_ freed: Int64) {
        Haptics.impact(.light)
        toasts.show("Freed \(StorageService.format(freed))", kind: .success)
        refresh()
    }

    private func refresh() {
        model.refresh(signedApps: signedApps, library: library, certificates: certificates)
    }
}

/// A size split into the figure and its unit: "142" and "MB".
struct StorageFigure: Equatable {
    let number: String
    let unit: String

    init(_ bytes: Int64) {
        let value = Double(max(0, bytes))
        let (scaled, unit) = value >= 1_000_000_000 ? (value / 1_000_000_000, "GB") : value >= 1_000_000 ? (value / 1_000_000, "MB") : (value / 1_000, "KB")
        number = scaled.formatted(.number.precision(.fractionLength(unit == "GB" || (unit == "MB" && scaled < 10) ? 1 : 0)))
        self.unit = unit
    }
}

/// One bar, cut by kind. Small kinds keep a sliver you can see; the rows below carry the numbers.
private struct StorageBar: View {
    let report: StorageReport?
    let order: [StorageCategory]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let present = order.filter { (report?.bytes($0) ?? 0) > 0 }
        GeometryReader { proxy in
            let room = max(0, proxy.size.width - CGFloat(max(0, present.count - 1)) * 2)
            let shares = present.map { max(0.018, report?.share($0) ?? 0) }
            let sum = max(shares.reduce(0, +), 0.001)
            HStack(spacing: 2) {
                ForEach(Array(present.enumerated()), id: \.element) { index, category in
                    category.color.frame(width: room * shares[index] / sum)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: 12)
        .background(Prism.track)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .animation(PrismMotion.animation(.listEdit, reduceMotion: reduceMotion), value: report?.total)
        .accessibilityHidden(true)
    }
}

// MARK: - One kind

/// Everything of one kind, by size, name or date. Swipe to delete one; deletions go through the same
/// stores as everywhere else.
struct StorageCategoryView: View {
    let category: StorageCategory

    @EnvironmentObject private var signedApps: SignedAppsStore
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var certificates: CertificateStore
    @EnvironmentObject private var toasts: ToastCenter
    @ObservedObject private var model = StorageModel.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Sort: Hashable { case size, name, date }
    @State private var sort: Sort = .size
    @State private var deletePhases: [String: DeletePhase] = [:]
    @State private var confirmDeleteAll = false

    private var entries: [StorageEntry] {
        let list = model.report?.entries(category) ?? []
        switch sort {
        case .size: return list.sorted { $0.bytes > $1.bytes }
        case .name: return list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .date: return list.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
        }
    }

    private var deletableEntries: [StorageEntry] { entries.filter(\.deletable) }
    private var needsConfirmation: Bool { [.signed, .imports, .certificates].contains(category) }

    private var deletableBytes: Int64 { deletableEntries.reduce(0) { $0 + $1.bytes } }

    var body: some View {
        let figure = StorageFigure(model.report?.bytes(category) ?? 0)
        List {
            Group {
                PrismReadout(figure: figure.number, title: figure.unit, detail: category.countText(entries.count), size: 92)
                    .prismPlainRow(top: Space.x7)
                if !entries.isEmpty {
                    SlidingSegmentedControl(selection: $sort,
                                            options: [.init(value: Sort.size, title: "Size"), .init(value: Sort.name, title: "Name"),
                                                      .init(value: Sort.date, title: "Date")],
                                            accessibilityTitle: "Sort by")
                        .prismPlainRow(top: Space.x5, bottom: Space.x2, edge: Prism.Metrics.edge)
                }
                if model.report != nil && entries.isEmpty {
                    PrismStatement("Nothing here", message: "\(category.title) take no space right now.")
                        .prismPlainRow(top: Space.x7)
                        .emptyStateEntrance()
                }
                ForEach(entries) { entry in
                    row(entry)
                        .deleteExit(deletePhases[entry.id])
                        .prismPlainRow()
                        .swipeActions(edge: .trailing) {
                            if entry.deletable {
                                Button { animatedDelete(entry) } label: { Label("Delete", systemImage: "trash") }.tint(Prism.rgb(0xC43A2E))
                            }
                        }
                }
                if let note {
                    Text(note).prismText(.detail).foregroundStyle(Prism.ink2).prismPlainRow(top: Space.x4)
                }
                if !deletableEntries.isEmpty {
                    Button("Delete All, \(StorageService.format(deletableBytes))") {
                        if needsConfirmation { confirmDeleteAll = true } else { deleteAll() }
                    }
                    .buttonStyle(.app(.destructive))
                    .prismPlainRow(top: Space.x5, edge: Prism.Metrics.edge)
                }
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .environment(\.defaultMinListRowHeight, 0)
        .scrollContentBackground(.hidden)
        .modifier(PrismChrome(title: category.title))
        .animation(PrismMotion.animation(.listEdit, reduceMotion: reduceMotion), value: entries.map(\.id))
        .refreshable { refresh() }
        .onAppear { refresh() }
        .confirmationDialog("Delete all \(category.title.lowercased())?", isPresented: $confirmDeleteAll, titleVisibility: .visible) {
            Button("Delete \(category.countText(deletableEntries.count))", role: .destructive) { deleteAll() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This frees \(StorageService.format(deletableBytes)). It can\u{2019}t be undone.")
        }
    }

    private var note: String? {
        guard !entries.isEmpty else { return nil }
        switch category {
        case .cache: return "Temporary files. They\u{2019}re made again when needed."
        case .signed: return "Deleting one shows Undo for a few seconds."
        default: return nil
        }
    }

    private func row(_ entry: StorageEntry) -> some View {
        PrismRow(entry.name, detail: [entry.detail, entry.date?.shortDate].compactMap { $0 }.joined(separator: ", "),
                 value: StorageService.format(entry.bytes))
            .accessibilityElement(children: .combine)
            .accessibilityAction(named: "Delete") { if entry.deletable { animatedDelete(entry) } }
    }

    private func refresh() {
        model.refresh(signedApps: signedApps, library: library, certificates: certificates)
    }

    private func animatedDelete(_ entry: StorageEntry) {
        guard deletePhases[entry.id] == nil else { return }
        DeleteMotion.run(reduceMotion: reduceMotion, setPhase: { deletePhases[entry.id] = $0 }) {
            let freed = entry.bytes
            remove(entry)
            if entry.category != .signed && entry.category != .certificates && entry.category != .imports {
                toasts.show("Freed \(StorageService.format(freed))", kind: .success)
            }
            refresh()
        }
    }

    private func deleteAll() {
        let items = deletableEntries
        let freed = items.reduce(0) { $0 + $1.bytes }
        withAnimation(DeleteMotion.collapse) {
            for entry in items { remove(entry, quiet: true) }
        }
        guard StorageReports.shared.messages.isEmpty else { return refresh() } // it says what couldn't be deleted
        Haptics.impact(.light)
        toasts.show("Freed \(StorageService.format(freed))", kind: .success)
        refresh()
    }

    /// The same removal each store already uses elsewhere in the app.
    private func remove(_ entry: StorageEntry, quiet: Bool = false) {
        switch entry.category {
        case .signed:
            guard let app = signedApps.apps.first(where: { $0.id.uuidString == entry.key }) else { return }
            if quiet {
                signedApps.delete(app)
            } else {
                LibraryView.deleteWithUndo(app, signedApps: signedApps, toasts: toasts)
            }
        case .imports:
            guard let app = library.apps.first(where: { $0.id.uuidString == entry.key }) else { return }
            if library.delete(app), !quiet { toasts.show("Deleted \(app.name)", kind: .success) }
        case .certificates:
            guard let id = UUID(uuidString: entry.key) else { return }
            let name = certificates.certificates.first { $0.id == id }?.displayName ?? entry.name
            if certificates.delete(id), !quiet { toasts.show("Deleted \(name)", kind: .success) }
        case .logs:
            if entry.urls.first?.standardizedFileURL == AppLog.fileURL.standardizedFileURL {
                AppLog.clear()
            } else {
                entry.urls.forEach { try? FileManager.default.removeItem(at: $0) }
            }
        case .cache:
            entry.urls.forEach { try? FileManager.default.removeItem(at: $0) }
        }
    }
}
