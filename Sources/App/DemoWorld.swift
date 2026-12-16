#if DEBUG
import SwiftUI
import UIKit
import ZIPFoundation

/// Made-up certificates, apps and sources in a folder of their own: for the pictures of every screen,
/// and for the tests that tap through the real app. Compiled into test builds only, never into a
/// release; nothing in it is a real certificate, team or device.
@MainActor
struct DemoWorld {
    let documents: URL
    let defaults: UserDefaults
    /// Seconds each step takes. The worker stands in for the signer; everything around it is the app's own.
    let pace: Double

    /// Set when the app was started by a tapping test.
    static let current: DemoWorld? = {
        let environment = ProcessInfo.processInfo.environment
        guard let count = environment["CS_DEMO_CERTIFICATES"].flatMap(Int.init) else { return nil }
        let documents = FileManager.default.temporaryDirectory.appendingPathComponent("demo-\(UUID().uuidString)", isDirectory: true)
        let suite = "certsigner.demo"
        guard let defaults = UserDefaults(suiteName: suite) else { return nil }
        defaults.removePersistentDomain(forName: suite)
        do {
            try write(to: documents, defaults: defaults, certificates: count, signed: environment["CS_DEMO_SIGNED"].flatMap(Int.init) ?? 7)
        } catch {
            fatalError("demo data: \(error)")
        }
        return DemoWorld(documents: documents, defaults: defaults, pace: environment["CS_DEMO_PACE"].flatMap(Double.init) ?? 0.8)
    }()

    /// Reports every step as the signer does, then writes a file.
    var worker: SigningWorkerRun {
        let pace = pace
        return { input, emit in
            for (step, from, to) in [(SigningStep.unpacking, 0.0, 0.38), (.patching, 0.38, 0.45), (.signing, 0.45, 0.45), (.packaging, 0.6, 1.0)] {
                emit(.step(step))
                emit(.log(step.sentence, isError: false))
                for part in 1...10 {
                    Thread.sleep(forTimeInterval: pace / 10)
                    emit(.progress(from + (to - from) * Double(part) / 10))
                }
            }
            try Data("SIGNED".utf8).write(to: input.outputURL)
            return SigningOutput(bundleID: "org.example.tidepool", displayName: "Tidepool", version: "4.2.0", size: 1_400_000)
        }
    }

    /// What "Files" gives back: a small app archive the importer really reads.
    func pickedIPA() throws -> URL {
        let fm = FileManager.default
        let folder = documents.appendingPathComponent("Picked-\(UUID().uuidString)", isDirectory: true)
        let app = folder.appendingPathComponent("Payload/Tidepool.app", isDirectory: true)
        try fm.createDirectory(at: app, withIntermediateDirectories: true)
        let info: [String: Any] = [
            "CFBundleIdentifier": "org.example.tidepool", "CFBundleName": "Tidepool", "CFBundleExecutable": "Tidepool", "CFBundleShortVersionString": "4.2.0",
            "CFBundleVersion": "420", "MinimumOSVersion": "17.0", "CFBundleIconFiles": ["AppIcon"]
        ]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: app.appendingPathComponent("Info.plist"))
        try Data(count: 4_000).write(to: app.appendingPathComponent("Tidepool"))
        try Self.icon(symbol: "water.waves", colors: [0x5CCBF6, 0x1E4FD8]).pngData()?.write(to: app.appendingPathComponent("AppIcon.png"))
        let ipa = folder.appendingPathComponent("Tidepool.ipa")
        try fm.zipItem(at: folder.appendingPathComponent("Payload"), to: ipa, shouldKeepParent: true)
        return ipa
    }

    static func write(to documents: URL, defaults: UserDefaults, certificates count: Int = 3, signed shown: Int = 7) throws {
        let fm = FileManager.default
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let now = Date(), day = 86_400.0
        func folder(_ parts: String...) throws -> URL {
            let url = parts.reduce(documents) { $0.appendingPathComponent($1, isDirectory: true) }
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        }

        // Three certificates: a development one, one about to expire, one that has.
        var people: [(name: String, team: String, development: Bool, age: Double, left: Double)] = [
            ("Personal Development", "ABCDE12345", true, 153, 212.5), ("Studio Distribution", "FGHIJ67890", false, 353, 12.5),
            ("Archive Team", "KLMNO24680", false, 400, -35)
        ]
        // More of them, for a large collection.
        people += (3..<max(3, count)).map { ("Client \($0 - 2)", "TEAM00000\($0)", $0.isMultiple(of: 2), 60, 30 + Double($0) * 41) }
        var certificates: [CertificateRecord] = []
        for person in people.prefix(max(1, count)) {
            let record = CertificateRecord(id: UUID(), nickname: person.name, dateAdded: now.addingTimeInterval(-person.age * day),
                                           signingCertificate: nil, matchesProfile: true)
            var profile: [String: Any] = [
                "Name": person.name, "UUID": UUID().uuidString, "TeamIdentifier": [person.team], "TeamName": "Example Team",
                "CreationDate": now.addingTimeInterval(-person.age * day), "ExpirationDate": now.addingTimeInterval(person.left * day),
                "Entitlements": ["application-identifier": "\(person.team).*", "get-task-allow": person.development] as [String: Any]
            ]
            if person.development { profile["ProvisionedDevices"] = ["00000000-0000000000000000"] } else { profile["ProvisionsAllDevices"] = true }
            try PropertyListSerialization.data(fromPropertyList: profile, format: .xml, options: 0)
                .write(to: folder("Certificates", record.id.uuidString).appendingPathComponent("embedded.mobileprovision"))
            certificates.append(record)
        }
        try encoder.encode(certificates).write(to: folder("Certificates").appendingPathComponent("index.json"))
        defaults.set(certificates[0].id.uuidString, forKey: "certificates.activeID")

        let icons: [(name: String, symbol: String, colors: [Int])] = [
            ("Tidepool", "water.waves", [0x5CCBF6, 0x1E4FD8]), ("Pixel Forge", "hammer.fill", [0x3A3F4F, 0x0B0D14]),
            ("Fieldclock", "clock.fill", [0x6FDCA6, 0x13804F]), ("Low Tide Radio", "music.note", [0xFF7CC0, 0x8E1F6B]),
            ("Ember", "flame.fill", [0xFFC071, 0xE0482B]), ("Northstar", "star.fill", [0x7887FF, 0x2B2F8F]), ("Papermill", "book.fill", [0xF2E6D0, 0xC99A56])
        ]
        var signed: [SignedApp] = []
        for (index, left) in [6, 12, 12, 199, 212, 212, -4].map(Double.init).prefix(shown).enumerated() {
            let art = icons[index], id = UUID(), home = try folder("Signed", id.uuidString)
            let by = certificates[min(certificates.count - 1, left < 0 ? 2 : left == 12 ? 1 : 0)]
            try Data(count: (index + 1) * 900_000).write(to: home.appendingPathComponent("app.ipa"))
            try icon(symbol: art.symbol, colors: art.colors).pngData()?.write(to: home.appendingPathComponent("icon.png"))
            signed.append(SignedApp(id: id, name: art.name, bundleID: "org.example.\(index)", version: "\(index + 1).2", signedAt: now.addingTimeInterval(-Double(index) * day),
                                    certificateID: by.id, certificateName: by.nickname, expiresAt: now.addingTimeInterval(left * day + 3600),
                                    fileName: "app.ipa", iconFileName: "icon.png", size: Int64((index + 1) * 900_000), sourceAppID: nil))
        }
        try encoder.encode(signed).write(to: folder("Signed").appendingPathComponent("index.json"))

        // One imported IPA, waiting to be signed.
        let imported = UUID(), home = try folder("Library", imported.uuidString)
        try Data(count: 1_400_000).write(to: home.appendingPathComponent("tidepool.ipa"))
        try icon(symbol: icons[0].symbol, colors: icons[0].colors).pngData()?.write(to: home.appendingPathComponent("icon.png"))
        try encoder.encode([LibraryApp(id: imported, name: "Tidepool", bundleID: "org.example.tidepool", version: "4.2.0", build: "420", size: 1_400_000,
                                       dateAdded: now, minimumOS: "17.0", fileName: "tidepool.ipa", iconFileName: "icon.png",
                                       originalFileName: "Tidepool.ipa", extensionBundleIDs: ["org.example.tidepool.widget"])])
            .write(to: folder("Library").appendingPathComponent("index.json"))

        // Two sources; their icons are files on this Mac, so nothing is loaded from the internet.
        let pictures = try folder("Pictures")
        func listed(_ index: Int, days: Double, notes: String? = nil, plain: Bool = false) throws -> RepoApp {
            let art = icons[index], file = pictures.appendingPathComponent("\(index).png")
            try icon(symbol: art.symbol, colors: art.colors).pngData()?.write(to: file)
            let link = URL(string: "https://example.org/\(index).ipa")
            if plain {
                let versions = (0..<39).map { RepoVersion(version: "5.\(41 - $0).7", date: now.addingTimeInterval(-(days + Double($0) * 9) * day), downloadURL: link, size: 290_600_000, minOSVersion: "17.0") }
                return RepoApp(name: art.name, bundleID: "org.example.listed\(index)", developer: nil, subtitle: nil, appDescription: nil, iconURL: file,
                               category: nil, screenshotURLs: [], versions: versions)
            }
            return RepoApp(name: art.name, bundleID: "org.example.listed\(index)", developer: "Example Studio", subtitle: "A small, calm tool",
                           appDescription: "Keeps an eye on the tides near you and tells you when to go. Works without a connection.", iconURL: file,
                           category: "Utilities", screenshotURLs: [],
                           versions: [RepoVersion(version: "4.2.0", date: now.addingTimeInterval(-days * day), downloadURL: link, size: 24_800_000, minOSVersion: "17.0", notes: notes),
                                      RepoVersion(version: "4.1.2", date: now.addingTimeInterval(-(days + 30) * day), downloadURL: link, size: 24_100_000, minOSVersion: "17.0")])
        }
        let harbour = Repository(id: UUID(), url: URL(string: "https://example.org/harbour.json")!, name: "Harbour", subtitle: "Small tools by the sea",
                                 apps: [try listed(4, days: 1, notes: "The map opens where you left it."), try listed(0, days: 3), try listed(2, days: 5), try listed(3, days: 9)],
                                 lastUpdated: now.addingTimeInterval(-300), dateAdded: now)
        let workshop = Repository(id: UUID(), url: URL(string: "https://example.org/workshop.json")!, name: "Workshop", subtitle: nil,
                                  apps: [try listed(1, days: 2), try listed(5, days: 20, plain: true)], lastUpdated: now.addingTimeInterval(-7200), dateAdded: now)
        try encoder.encode([harbour, workshop]).write(to: folder("Sources").appendingPathComponent("sources.json"))
    }

    /// A fictional app icon: a two-colour gradient with a white SF Symbol.
    static func icon(symbol: String, colors: [Int]) -> UIImage {
        let size = CGSize(width: 180, height: 180)
        return UIGraphicsImageRenderer(size: size).image { context in
            let cgColors = colors.map { UIColor(Prism.rgb($0)).cgColor } as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: cgColors, locations: nil) {
                context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
            }
            let config = UIImage.SymbolConfiguration(pointSize: 76, weight: .semibold)
            if let glyph = UIImage(systemName: symbol, withConfiguration: config)?.withTintColor(.white, renderingMode: .alwaysOriginal) {
                glyph.draw(at: CGPoint(x: (size.width - glyph.size.width) / 2, y: (size.height - glyph.size.height) / 2))
            }
        }
    }
}
#endif
