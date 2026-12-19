import Foundation

enum CertificateImportError: LocalizedError {
    case missingNickname
    case wrongPassword
    case fileWrite(String)

    var errorDescription: String? {
        switch self {
        case .missingNickname: return "Give this certificate a nickname."
        case .wrongPassword: return "That password doesn't open the .p12."
        case .fileWrite(let reason): return "Couldn't save the files: \(reason)"
        }
    }
}

struct CertificateImportResult {
    let certificate: Certificate
    /// Non-fatal note to show the user (e.g. password couldn't be verified).
    let warning: String?
}

/// Stores certificate pairs in Documents/Certificates/<uuid>/ with an index.json.
/// p12 passwords live in the Keychain under "p12-<uuid>".
@MainActor
final class CertificateStore: ObservableObject {
    @Published private(set) var certificates: [Certificate] = []
    @Published private(set) var activeID: UUID?

    private let fm = FileManager.default
    private let root: URL
    private let defaults: UserDefaults
    private let activeKey = "certificates.activeID"
    private let index: IndexFile<CertificateRecord>

    init(documents: URL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0],
         defaults: UserDefaults = .standard) {
        self.defaults = defaults
        root = documents.appendingPathComponent("Certificates", isDirectory: true)
        index = IndexFile(url: root.appendingPathComponent("index.json"), pretty: true)
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        if let raw = defaults.string(forKey: activeKey) {
            activeID = UUID(uuidString: raw)
        }
        migrateLegacyIfNeeded(documents: documents)
        reload()
    }

    var active: Certificate? {
        certificates.first { $0.id == activeID }
    }

    // MARK: Paths

    func folder(for id: UUID) -> URL { root.appendingPathComponent(id.uuidString, isDirectory: true) }
    func p12URL(for id: UUID) -> URL { folder(for: id).appendingPathComponent("certificate.p12") }
    func profileURL(for id: UUID) -> URL { folder(for: id).appendingPathComponent("embedded.mobileprovision") }
    private func keychainAccount(_ id: UUID) -> String { "p12-\(id.uuidString)" }

    func password(for id: UUID) -> String? { Keychain.load(account: keychainAccount(id)) }

    // MARK: Loading

    func reload() {
        let found = index.load()
        StorageReports.shared.loaded("certificates", index)
        // Can't be opened right now: what is on screen, and which one is the default, stay as they are.
        guard var records = found else { return }
        if case .damaged = index.problem {
            records += rebuilt(except: Set(records.map(\.id)))
            save(records.map(makeCertificate))
        }
        certificates = records.map(makeCertificate)
        if active == nil { chooseDefault() }
    }

    private func makeCertificate(_ record: CertificateRecord) -> Certificate {
        let profile = try? ProfileParser.parse(url: profileURL(for: record.id))
        var record = record
        record.signingCertificate = record.signingCertificate.map { Self.identified($0, by: profile) }
        return Certificate(record: record, profile: profile, hasPassword: password(for: record.id) != nil)
    }

    /// Records written before serial numbers and fingerprints were kept: the profile lists the same
    /// certificate, so they are read from there. Without an exact match they stay unknown.
    static func identified(_ summary: CertificateSummary, by profile: ProvisioningProfile?) -> CertificateSummary {
        guard summary.fingerprint == nil || summary.serial == nil, let profile else { return summary }
        let same = profile.developerCertificates.compactMap(DERCertificateParser.parse)
            .filter { $0.commonName == summary.commonName && $0.notAfter == summary.notAfter && $0.notBefore == summary.notBefore }
        guard same.count == 1, summary.notAfter != nil else { return summary }
        return same[0]
    }

    /// Records for pairs whose entry in a damaged list couldn't be read. Their files and passwords are
    /// still here; only the name they were given is lost.
    private func rebuilt(except known: Set<UUID>) -> [CertificateRecord] {
        let folders = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.creationDateKey])) ?? []
        return folders.compactMap { folder -> CertificateRecord? in
            guard let id = UUID(uuidString: folder.lastPathComponent), !known.contains(id),
                  let p12 = try? Data(contentsOf: p12URL(for: id)), let profileData = try? Data(contentsOf: profileURL(for: id)) else { return nil }
            let profile = try? ProfileParser.parse(data: profileData)
            let created = (try? folder.resourceValues(forKeys: [.creationDateKey]))?.creationDate
            var record = CertificateRecord(id: id, nickname: profile?.name ?? "Recovered certificate", dateAdded: created ?? Date(),
                                           signingCertificate: nil, matchesProfile: nil)
            if case .valid(let der, let summary) = P12Inspector.inspect(data: p12, password: password(for: id) ?? "") {
                record.signingCertificate = summary
                record.matchesProfile = profile.flatMap { $0.developerCertificates.isEmpty ? nil : $0.containsCertificate(der) }
            }
            return record
        }.sorted { $0.dateAdded < $1.dateAdded }
    }

    /// False, and reported, when it couldn't be written.
    @discardableResult
    private func save(_ list: [Certificate]) -> Bool {
        do {
            try index.save(list.map(\.record))
            return true
        } catch {
            StorageReports.shared.couldNotSave("certificates", error)
            return false
        }
    }

    // MARK: Mutations

    /// Makes a certificate the default: the one Quick Sign and imports use. One that can't sign can be
    /// looked at, but never becomes it. One that expires later stays the default and says so.
    @discardableResult
    func setActive(_ id: UUID) -> Bool {
        guard certificates.contains(where: { $0.id == id && $0.canSign() }) else { return false }
        remember(id)
        return true
    }

    /// The ones that can sign now, in their own order.
    var signable: [Certificate] { certificates.filter { $0.canSign() } }

    /// When there is no default: the first one that can sign, or none.
    private func chooseDefault() { remember(certificates.first { $0.canSign() }?.id) }

    private func remember(_ id: UUID?) {
        activeID = id
        defaults.set(id?.uuidString, forKey: activeKey)
    }

    /// The certificate already stored with exactly this .p12 and profile, if any.
    func existing(p12Data: Data, profileData: Data) -> Certificate? {
        certificates.first { certificate in
            (try? Data(contentsOf: p12URL(for: certificate.id))) == p12Data
                && (try? Data(contentsOf: profileURL(for: certificate.id))) == profileData
        }
    }

    func importCertificate(nickname: String, p12Data: Data, profileData: Data, password: String) async throws -> CertificateImportResult {
        let trimmed = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw CertificateImportError.missingNickname }
        let profile = try ProfileParser.parse(data: profileData)

        let outcome = await Task.detached(priority: .userInitiated) {
            P12Inspector.inspect(data: p12Data, password: password)
        }.value

        var record = CertificateRecord(id: UUID(), nickname: trimmed, dateAdded: Date(), signingCertificate: nil, matchesProfile: nil)
        var warning: String?
        switch outcome {
        case .wrongPassword:
            throw CertificateImportError.wrongPassword
        case .unverifiable(let reason):
            warning = "Saved, but iOS couldn't verify the .p12 (\(reason))."
        case .valid(let der, let summary):
            record.signingCertificate = summary
            record.matchesProfile = profile.developerCertificates.isEmpty ? nil : profile.containsCertificate(der)
            if record.matchesProfile == false {
                warning = "Saved, but this .p12 isn't listed in the profile. Signing will likely fail."
            }
        }

        do {
            try fm.createDirectory(at: folder(for: record.id), withIntermediateDirectories: true)
            try p12Data.write(to: p12URL(for: record.id), options: .atomic)
            try profileData.write(to: profileURL(for: record.id), options: .atomic)
        } catch {
            try? fm.removeItem(at: folder(for: record.id))
            throw CertificateImportError.fileWrite(error.localizedDescription)
        }

        if !Keychain.save(password, account: keychainAccount(record.id)) {
            warning = "Saved, but the password couldn't be stored in the Keychain."
        }

        // It exists once the list that names it is written.
        let certificate = makeCertificate(record)
        do {
            try index.save(certificates.map(\.record) + [record])
        } catch {
            try? fm.removeItem(at: folder(for: record.id))
            Keychain.delete(account: keychainAccount(record.id))
            throw CertificateImportError.fileWrite(error.localizedDescription)
        }
        certificates.append(certificate)
        if active == nil { setActive(record.id) }
        return CertificateImportResult(certificate: certificate, warning: warning)
    }

    /// Verifies and stores a new password for an existing certificate.
    func updatePassword(_ password: String, for id: UUID) async throws {
        guard let index = certificates.firstIndex(where: { $0.id == id }) else { return }
        let data = (try? Data(contentsOf: p12URL(for: id))) ?? Data()
        let outcome = await Task.detached(priority: .userInitiated) {
            P12Inspector.inspect(data: data, password: password)
        }.value
        if case .wrongPassword = outcome { throw CertificateImportError.wrongPassword }
        if case .valid(let der, let summary) = outcome {
            certificates[index].record.signingCertificate = summary
            if let profile = certificates[index].profile, !profile.developerCertificates.isEmpty {
                certificates[index].record.matchesProfile = profile.containsCertificate(der)
            }
        }
        Keychain.save(password, account: keychainAccount(id))
        certificates[index].hasPassword = true
        save(certificates)
    }

    func rename(_ id: UUID, to nickname: String) {
        let trimmed = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = certificates.firstIndex(where: { $0.id == id }) else { return }
        var renamed = certificates
        renamed[index].record.nickname = trimmed
        if save(renamed) { certificates = renamed }
    }

    /// The list is written before the files go, so a certificate is never listed without them.
    @discardableResult
    func delete(_ id: UUID) -> Bool {
        guard certificates.contains(where: { $0.id == id }), save(certificates.filter { $0.id != id }) else { return false }
        try? fm.removeItem(at: folder(for: id))
        Keychain.delete(account: keychainAccount(id))
        certificates.removeAll { $0.id == id }
        if active == nil { chooseDefault() }
        return true
    }

    // MARK: Stage 1 migration

    /// Stage 1 stored a single pair in Documents/Certs. Move it into the new layout once.
    private func migrateLegacyIfNeeded(documents: URL) {
        let legacy = documents.appendingPathComponent("Certs", isDirectory: true)
        let p12 = legacy.appendingPathComponent("cert.p12")
        let prov = legacy.appendingPathComponent("profile.mobileprovision")
        guard !fm.fileExists(atPath: index.url.path),
              let p12Data = try? Data(contentsOf: p12),
              let profileData = try? Data(contentsOf: prov) else { return }

        let id = UUID()
        let profile = try? ProfileParser.parse(data: profileData)
        let password = Keychain.load(account: "p12password") ?? ""
        var record = CertificateRecord(id: id, nickname: profile?.name ?? "My certificate", dateAdded: Date(), signingCertificate: nil, matchesProfile: nil)
        if case .valid(let der, let summary) = P12Inspector.inspect(data: p12Data, password: password) {
            record.signingCertificate = summary
            record.matchesProfile = profile.map { $0.containsCertificate(der) }
        }
        do {
            try fm.createDirectory(at: folder(for: id), withIntermediateDirectories: true)
            try p12Data.write(to: p12URL(for: id))
            try profileData.write(to: profileURL(for: id))
        } catch { return }
        if !password.isEmpty { Keychain.save(password, account: keychainAccount(id)) }

        // The old pair stays until the new list is written.
        guard (try? index.save([record])) != nil else { return }
        try? fm.removeItem(at: legacy)
        Keychain.delete(account: "p12password")
        remember(id) // it was the only one, so it was the one that signed
    }
}
