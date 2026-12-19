import Foundation
import UIKit

/// Signed IPAs live in Documents/Signed/<uuid>/ with an index.json.
@MainActor
final class SignedAppsStore: ObservableObject {
    @Published private(set) var apps: [SignedApp] = []
    @Published private(set) var icons: [UUID: UIImage] = [:]

    private let fm = FileManager.default
    private let root: URL
    private let defaults: UserDefaults
    private let index: IndexFile<SignedApp>

    init(documents: URL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0],
         defaults: UserDefaults = .standard) {
        self.defaults = defaults
        root = documents.appendingPathComponent("Signed", isDirectory: true)
        index = IndexFile(url: root.appendingPathComponent("index.json"), pretty: true)
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        // Deletions whose Undo window was still open when the app quit: finish them now.
        for id in pendingDeleteIDs { try? fm.removeItem(at: folder(for: id)) }
        pendingDeleteIDs = []
        load()
    }

    /// Signed apps that are expiring soon or expired.
    var attentionCount: Int {
        apps.filter { $0.needsAttention() }.count
    }

    func folder(for id: UUID) -> URL { root.appendingPathComponent(id.uuidString, isDirectory: true) }
    func ipaURL(for app: SignedApp) -> URL { folder(for: app.id).appendingPathComponent(app.fileName) }

    func load() {
        let found = index.load()
        StorageReports.shared.loaded("signed apps", index)
        // Can't be opened right now: what is on screen stays.
        guard let records = found?.filter({ fm.fileExists(atPath: ipaURL(for: $0).path) }) else { return }
        var loaded: [UUID: UIImage] = [:]
        for app in records {
            if let icon = app.iconFileName,
               let image = UIImage(contentsOfFile: folder(for: app.id).appendingPathComponent(icon).path) {
                loaded[app.id] = image
            }
        }
        apps = records.sorted { $0.signedAt > $1.signedAt }
        icons = loaded
    }

    /// Writes the new list, then shows it. False, and reported, when it couldn't be written.
    private func commit(_ records: [SignedApp]) -> Bool {
        do {
            try index.save(records)
        } catch {
            StorageReports.shared.couldNotSave("signed apps", error)
            return false
        }
        apps = records
        return true
    }

    /// Creates an empty folder for a signing job and returns its id + folder.
    func reserve() -> (UUID, URL) {
        let id = UUID()
        let folder = folder(for: id)
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        return (id, folder)
    }

    func discard(_ id: UUID) {
        try? fm.removeItem(at: folder(for: id))
    }

    /// Persists the finished IPA record before publishing it. Its icon is optional.
    func add(_ app: SignedApp, iconSource: URL?) throws {
        guard (try? ipaURL(for: app).resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
            throw SigningError.package("The signed IPA is missing.")
        }
        var record = app
        if let iconSource, fm.fileExists(atPath: iconSource.path) {
            let destination = folder(for: app.id).appendingPathComponent("icon.png")
            try? fm.removeItem(at: destination)
            if (try? fm.copyItem(at: iconSource, to: destination)) != nil {
                record.iconFileName = "icon.png"
            }
        }
        let records = [record] + apps
        do { try index.save(records) }
        catch { throw SigningError.package("Couldn't save the signed app record: \(error.localizedDescription)") }
        if let icon = record.iconFileName {
            icons[app.id] = UIImage(contentsOfFile: folder(for: app.id).appendingPathComponent(icon).path)
        }
        apps = records
    }

    @discardableResult
    func delete(_ app: SignedApp) -> Bool {
        guard commit(apps.filter { $0.id != app.id }) else { return false }
        try? fm.removeItem(at: folder(for: app.id))
        icons[app.id] = nil
        return true
    }

    // MARK: Delete with Undo

    /// An app taken out of the list whose files are kept until the Undo window closes.
    struct PendingDeletion {
        let app: SignedApp
        let index: Int
        let icon: UIImage?
    }

    /// Removes the app from the list and index right away (so a stale card can never come back),
    /// keeping its signed files until `finalizeDeletion` (or `restore` on Undo).
    @discardableResult
    func removeForUndo(_ app: SignedApp) -> PendingDeletion? {
        guard let index = apps.firstIndex(where: { $0.id == app.id }) else { return nil }
        let pending = PendingDeletion(app: apps[index], index: index, icon: icons[app.id])
        guard commit(apps.filter { $0.id != app.id }) else { return nil }
        icons[app.id] = nil
        pendingDeleteIDs.append(app.id)
        return pending
    }

    /// Undo: put the app back where it was.
    func restore(_ pending: PendingDeletion) {
        guard !apps.contains(where: { $0.id == pending.app.id }),
              fm.fileExists(atPath: ipaURL(for: pending.app).path) else { return }
        var records = apps
        records.insert(pending.app, at: min(pending.index, records.count))
        guard commit(records) else { return }
        icons[pending.app.id] = pending.icon
        pendingDeleteIDs.removeAll { $0 == pending.app.id }
    }

    /// The Undo window closed: delete the files for good (same removal as `delete`).
    func finalizeDeletion(_ pending: PendingDeletion) {
        pendingDeleteIDs.removeAll { $0 == pending.app.id }
        guard !apps.contains(where: { $0.id == pending.app.id }) else { return }
        try? fm.removeItem(at: folder(for: pending.app.id))
    }

    private static let pendingKey = "signed.pendingDeletes"
    private var pendingDeleteIDs: [UUID] {
        get { (defaults.stringArray(forKey: Self.pendingKey) ?? []).compactMap(UUID.init(uuidString:)) }
        set { defaults.set(newValue.map(\.uuidString), forKey: Self.pendingKey) }
    }
}
