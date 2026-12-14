import SwiftUI
import UIKit
import XCTest
@testable import CertSigner

/// Native simulator renders of every Prism screen and state for visual review against
/// design-lab/shots/PrismF-*.png. Fictional data only (no real certificates, team IDs or UDIDs).
/// Runs only when CS_SCREENSHOTS names an output folder (set by .github/workflows/signing-test.yml);
/// every image is also attached to the test result.
@MainActor
final class PrismScreenshotTests: XCTestCase {
    private var output: URL!
    private var documents: URL!
    private var suite = ""

    override func setUp() async throws {
        guard let path = ProcessInfo.processInfo.environment["CS_SCREENSHOTS"], !path.isEmpty else {
            throw XCTSkip("CS_SCREENSHOTS not set")
        }
        output = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        documents = FileManager.default.temporaryDirectory.appendingPathComponent("prism-shots-\(UUID().uuidString)", isDirectory: true)
        suite = "certsigner.prism-shots.\(UUID().uuidString)"
        UserDefaults.standard.set(true, forKey: "ui.introSeen")
        try makeFixtures()
    }

    override func tearDown() async throws {
        if !suite.isEmpty { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        if let documents { try? FileManager.default.removeItem(at: documents) }
    }

    // MARK: Shots

    func testHomeLightAndDark() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let certificates = CertificateStore(documents: documents, defaults: defaults)
        let library = LibraryStore(documents: documents)
        let signedApps = SignedAppsStore(documents: documents, defaults: defaults)
        let toasts = ToastCenter()
        let queue = SigningQueue(certificates: certificates, library: library, signedApps: signedApps, toasts: toasts,
                                 documents: documents, automaticallyProcesses: false)
        XCTAssertNotNil(certificates.active, "fixture certificate is active")
        XCTAssertEqual(signedApps.apps.count, 6, "fixture signed apps load")
        let root = RootView()
            .environmentObject(certificates)
            .environmentObject(library)
            .environmentObject(signedApps)
            .environmentObject(queue)
            .environmentObject(ServerCertificateStore())
            .environmentObject(toasts)
            .environmentObject(TabRouter())
            .environmentObject(ImportCoordinator())
            .environmentObject(RepositoryStore())
        try await capture(root, name: "Home-Light", style: .light)
        try await capture(root, name: "Home-Dark", style: .dark)
    }

    func testSigningInstrumentStates() async throws {
        for style in [UIUserInterfaceStyle.light, .dark] {
            let suffix = style == .dark ? "Dark" : "Light"
            try await capture(instrument(.measured(0.64), stage: .signing, status: "Packaging…"),
                              name: "Signing-\(suffix)", style: style)
            try await capture(instrument(.indeterminate, stage: .signing, status: "Signing with your certificate…"),
                              name: "SigningIndeterminate-\(suffix)", style: style)
            try await capture(instrument(nil, stage: .packaging, status: "Saved to Signed Apps", title: "Tidepool is signed"),
                              name: "SigningDone-\(suffix)", style: style)
        }
    }

    /// Every migrated screen, light and dark, on the same fictional fixtures. Sheets are rendered
    /// as their root view inside a NavigationStack (the sheet chrome itself is the system's).
    func testScreensLightAndDark() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let certificates = CertificateStore(documents: documents, defaults: defaults)
        let library = LibraryStore(documents: documents)
        let signedApps = SignedAppsStore(documents: documents, defaults: defaults)
        let toasts = ToastCenter()
        let queue = SigningQueue(certificates: certificates, library: library, signedApps: signedApps, toasts: toasts,
                                 documents: documents, automaticallyProcesses: false)
        let certificateID = try XCTUnwrap(certificates.active?.id)
        let appID = try XCTUnwrap(signedApps.apps.first?.id)

        // Tab roots and sheets own their NavigationStack; pushed screens (pushed: true) get one here.
        func screen<V: View>(_ view: V, pushed: Bool = false) -> AnyView {
            // Same root environment as RootView: ink tint and Prism toggles.
            AnyView(Group { if pushed { NavigationStack { view } } else { view } }
                .tint(Prism.ink)
                .toggleStyle(PrismToggleStyle())
                .environmentObject(certificates)
                .environmentObject(library)
                .environmentObject(signedApps)
                .environmentObject(queue)
                .environmentObject(ServerCertificateStore())
                .environmentObject(toasts)
                .environmentObject(TabRouter())
                .environmentObject(ImportCoordinator())
                .environmentObject(RepositoryStore()))
        }

        let screens: [(String, AnyView)] = [
            ("Library", screen(LibraryView())),
            ("AppDetail", screen(SignedAppDetailView(appID: appID), pushed: true)),
            ("Certificates", screen(CertificatesView(), pushed: true)),
            ("CertificateDetail", screen(CertificateDetailView(certificateID: certificateID), pushed: true)),
            ("ImportCertificate", screen(ImportCertificateView())),
            ("Sources", screen(SourcesView())),
            ("AddSource", screen(AddSourceSheet())),
            ("Search", screen(SearchView())),
            ("Settings", screen(SettingsView())),
            ("InstallSettings", screen(InstallSettingsView(), pushed: true)),
            ("Update", screen(UpdateSheet()))
        ]
        for (name, view) in screens {
            try await capture(view, name: "\(name)-Light", style: .light)
            try await capture(view, name: "\(name)-Dark", style: .dark)
        }
    }

    /// Empty library (no signed apps, no certificate): the empty state and its two actions.
    func testEmptyStates() async throws {
        let empty = FileManager.default.temporaryDirectory.appendingPathComponent("prism-empty-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: empty) }
        let emptySuite = "certsigner.prism-empty.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: emptySuite))
        defer { defaults.removePersistentDomain(forName: emptySuite) }
        let certificates = CertificateStore(documents: empty, defaults: defaults)
        let library = LibraryStore(documents: empty)
        let signedApps = SignedAppsStore(documents: empty, defaults: defaults)
        let toasts = ToastCenter()
        let queue = SigningQueue(certificates: certificates, library: library, signedApps: signedApps, toasts: toasts,
                                 documents: empty, automaticallyProcesses: false)
        XCTAssertTrue(signedApps.apps.isEmpty)
        // Tab roots and sheets own their NavigationStack; pushed screens (pushed: true) get one here.
        func screen<V: View>(_ view: V, pushed: Bool = false) -> AnyView {
            // Same root environment as RootView: ink tint and Prism toggles.
            AnyView(Group { if pushed { NavigationStack { view } } else { view } }
                .tint(Prism.ink)
                .toggleStyle(PrismToggleStyle())
                .environmentObject(certificates)
                .environmentObject(library)
                .environmentObject(signedApps)
                .environmentObject(queue)
                .environmentObject(ServerCertificateStore())
                .environmentObject(toasts)
                .environmentObject(TabRouter())
                .environmentObject(ImportCoordinator())
                .environmentObject(RepositoryStore()))
        }
        for (name, view) in [("LibraryEmpty", screen(LibraryView())),
                             ("CertificatesEmpty", screen(CertificatesView(), pushed: true))] {
            try await capture(view, name: "\(name)-Light", style: .light)
            try await capture(view, name: "\(name)-Dark", style: .dark)
        }
    }

    func testComponentGallery() async throws {
        let gallery = ScrollView {
            VStack(alignment: .leading, spacing: Space.x4) {
                Text("Buttons").font(Prism.Typeface.section).foregroundStyle(Prism.ink2)
                Button { } label: { Label("Install Tidepool", systemImage: "arrow.down.to.line") }.buttonStyle(.app(.primary))
                Button { } label: { Label("Share IPA", systemImage: "square.and.arrow.up") }.buttonStyle(.app(.secondary))
                Button("Remove Certificate") { }.buttonStyle(.app(.destructive))
                Button("Disabled") { }.buttonStyle(.app(.primary)).disabled(true)
                HStack {
                    Button("Switch") { }.buttonStyle(.app(.secondary, size: .compact))
                    Button("Manage") { }.buttonStyle(.app(.primary, size: .compact))
                }
                PrimaryButton(title: "Signing", isLoading: true) { }
                Text("Status").font(Prism.Typeface.section).foregroundStyle(Prism.ink2)
                HStack {
                    PrismStatusPill(text: "Valid", tone: .ok)
                    PrismStatusPill(text: "Expiring soon", tone: .warn, systemImage: "clock")
                    PrismStatusPill(text: "Expired", tone: .bad, systemImage: "xmark")
                }
                Text("Surfaces").font(Prism.Typeface.section).foregroundStyle(Prism.ink2)
                Text("Content glass (M1)").padding(Space.x4).frame(maxWidth: .infinity, alignment: .leading).prismContent()
                Text("Functional glass (M2)").padding(Space.x4).frame(maxWidth: .infinity, alignment: .leading)
                    .prismGlass(in: Capsule())
                PrismLens(lifted: true).frame(height: 44)
            }
            .padding(Prism.Metrics.margin)
            .padding(.top, 60)
        }
        .background(PrismGround())
        try await capture(gallery, name: "Components-Light", style: .light)
        try await capture(gallery, name: "Components-Dark", style: .dark)
    }

    // MARK: Rendering

    private func instrument(_ quantity: SigningPresentation.Quantification?, stage: SigningPresentation.Stage,
                            status: String, title: String = "Tidepool") -> some View {
        let attempt = UUID()
        let session = SigningMotionSession(attempt: attempt)
        // Reduce Motion context: the ring lands on the value without a running curve, so the frame
        // is deterministic. Success still needs the committed result.
        let context = MotionContext(isVisible: true, isSceneActive: true, reduceMotion: true)
        let now = ProcessInfo.processInfo.systemUptime
        if let quantity {
            session.receive(.init(attempt: attempt, sequence: 1, event: .progress(stage, quantity)),
                            at: now, in: context, hapticsEnabled: false)
        } else {
            session.receive(.init(attempt: attempt, sequence: 1, event: .progress(.packaging, .measured(0.9))),
                            at: now, in: context, hapticsEnabled: false)
            session.receive(.init(attempt: attempt, sequence: 2, event: .committed(CommittedSigningResult(signedAppID: UUID()))),
                            at: now, in: context, hapticsEnabled: false)
        }
        return ScrollView {
            PrismSigningRing(session: session, context: context, title: title, status: status) {
                AppIconView(image: Self.icon(symbol: "water.waves", colors: [0x5CCBF6, 0x1E4FD8]), name: "Tidepool", size: 104)
            }
            .padding(.horizontal, Prism.Metrics.margin)
            .padding(.top, 80)
        }
        .background(PrismGround())
    }

    private func capture<V: View>(_ view: V, name: String, style: UIUserInterfaceStyle) async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = scene.screen.bounds
        window.windowLevel = .alert + 1
        window.overrideUserInterfaceStyle = style
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await Task.sleep(nanoseconds: 2_000_000_000) // layout, store loads, glass and entrance settle
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let png = try XCTUnwrap(image.pngData())
        try png.write(to: output.appendingPathComponent("Prism-\(name).png"))
        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    // MARK: Fixtures (fictional)

    private func makeFixtures() throws {
        let fm = FileManager.default
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let now = Date()

        let certificatesRoot = documents.appendingPathComponent("Certificates", isDirectory: true)
        let record = CertificateRecord(id: UUID(), nickname: "Personal Development", dateAdded: now,
                                       signingCertificate: nil, matchesProfile: true)
        let folder = certificatesRoot.appendingPathComponent(record.id.uuidString, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let profile: [String: Any] = [
            "Name": "Personal Development", "UUID": UUID().uuidString, "TeamIdentifier": ["ABCDE12345"],
            "TeamName": "Example Team", "ProvisionsAllDevices": true,
            "CreationDate": now.addingTimeInterval(-86400 * 153), "ExpirationDate": now.addingTimeInterval(86400 * 212.5),
            "Entitlements": ["application-identifier": "ABCDE12345.*"]
        ]
        try PropertyListSerialization.data(fromPropertyList: profile, format: .xml, options: 0)
            .write(to: folder.appendingPathComponent("embedded.mobileprovision"))
        try encoder.encode([record]).write(to: certificatesRoot.appendingPathComponent("index.json"))
        UserDefaults(suiteName: suite)?.set(record.id.uuidString, forKey: "certificates.activeID")

        let signedRoot = documents.appendingPathComponent("Signed", isDirectory: true)
        let apps: [(String, String, String, [Int], Double)] = [
            ("Tidepool", "4.2.0", "water.waves", [0x5CCBF6, 0x1E4FD8], 6),
            ("Pixel Forge", "1.0.3", "exclamationmark.triangle", [0x3A3F4F, 0x0B0D14], 212),
            ("Fieldclock", "7.1.0", "clock", [0x6FDCA6, 0x13804F], 212),
            ("Low Tide Radio", "3.3.1", "music.note", [0xFF7CC0, 0x8E1F6B], 212),
            ("Ember", "2.0", "flame", [0xFFC071, 0xE0482B], 199),
            ("Northstar", "5.4", "star", [0x7887FF, 0x2B2F8F], 180)
        ]
        var records: [SignedApp] = []
        for (index, app) in apps.enumerated() {
            let id = UUID()
            let appFolder = signedRoot.appendingPathComponent(id.uuidString, isDirectory: true)
            try fm.createDirectory(at: appFolder, withIntermediateDirectories: true)
            try Data("IPA".utf8).write(to: appFolder.appendingPathComponent("\(app.0)-signed.ipa"))
            try Self.icon(symbol: app.2, colors: app.3).pngData()?.write(to: appFolder.appendingPathComponent("icon.png"))
            records.append(SignedApp(id: id, name: app.0, bundleID: "org.example.\(index)", version: app.1,
                                     signedAt: now.addingTimeInterval(-Double(index) * 3600), certificateID: record.id,
                                     certificateName: record.nickname, expiresAt: now.addingTimeInterval(86400 * app.4 + 3600),
                                     fileName: "\(app.0)-signed.ipa", iconFileName: "icon.png", size: 3, sourceAppID: nil))
        }
        try encoder.encode(records).write(to: signedRoot.appendingPathComponent("index.json"))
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
