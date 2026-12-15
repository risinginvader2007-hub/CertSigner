import SwiftUI
import UIKit
import XCTest
@testable import CertSigner

/// Renders every screen in the simulator, to be looked at beside the approved Round 8 images. All names
/// are made up (no real certificates, team IDs or UDIDs). Runs only when CS_SCREENSHOTS names a folder
/// (set by .github/workflows/signing-test.yml).
@MainActor
final class PrismScreenshotTests: XCTestCase {
    /// The stores every screen reads, filled with made-up data in their own folder.
    @MainActor
    private struct World {
        let certificates: CertificateStore
        let library: LibraryStore
        let signedApps: SignedAppsStore
        let queue: SigningQueue
        let sources: RepositoryStore
        let toasts = ToastCenter()
        let router = TabRouter()
        let importer = ImportCoordinator()

        init(documents: URL, defaults: UserDefaults, worker: @escaping SigningWorkerRun) {
            certificates = CertificateStore(documents: documents, defaults: defaults)
            library = LibraryStore(documents: documents)
            signedApps = SignedAppsStore(documents: documents, defaults: defaults)
            sources = RepositoryStore(documents: documents, refreshesOnLaunch: false)
            queue = SigningQueue(certificates: certificates, library: library, signedApps: signedApps, toasts: toasts,
                                 documents: documents, automaticallyProcesses: false, runWorker: worker)
        }

        func around<V: View>(_ view: V) -> some View {
            view.tint(Accent(.aurora).text)
                .toggleStyle(PrismToggleStyle())
                .environmentObject(certificates).environmentObject(library).environmentObject(signedApps)
                .environmentObject(queue).environmentObject(sources).environmentObject(ServerCertificateStore())
                .environmentObject(toasts).environmentObject(router).environmentObject(importer)
        }

        /// Presented as the app presents it, over the app, so its surface is the real one.
        func sheet<V: View>(_ view: V) -> some View {
            around(RootView().sheet(isPresented: .constant(true)) { view.sheetChrome() })
        }
    }

    /// A signer that stops at a chosen point until the test lets it go on.
    private final class HeldSigner: @unchecked Sendable {
        struct Stop: LocalizedError { let errorDescription: String? = "The code can\u{2019}t be signed" }
        private let gate = DispatchSemaphore(value: 0)
        private let lock = NSLock()
        private var stops = true

        func run(_ input: SigningInput, emit: (SigningEvent) -> Void) throws -> SigningOutput {
            for (step, progress) in [(SigningStep.unpacking, 0.35), (.patching, 0.45), (.signing, 0.45)] {
                emit(.step(step))
                emit(.progress(progress))
                emit(.log(step.sentence, isError: false))
            }
            gate.wait()
            if lock.withLock({ stops }) { throw Stop() }
            emit(.step(.packaging))
            emit(.progress(1))
            try Data("SIGNED".utf8).write(to: input.outputURL)
            return SigningOutput(bundleID: "org.example.tidepool", displayName: "Tidepool", version: "4.2.0", size: 1_400_000)
        }

        func finish(failing: Bool) {
            lock.withLock { stops = failing }
            gate.signal()
        }
    }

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
    }

    override func tearDown() async throws {
        if !suite.isEmpty {
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            UserDefaults.standard.removeObject(forKey: SettingsKeys.appearance) // set by present()
        }
        if let documents { try? FileManager.default.removeItem(at: documents) }
    }

    private func makeWorld(empty: Bool = false, worker: @escaping SigningWorkerRun = { try SigningWorker.run($0, emit: $1) }) throws -> World {
        if empty { try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true) } else { try makeFixtures() }
        return World(documents: documents, defaults: try XCTUnwrap(UserDefaults(suiteName: suite)), worker: worker)
    }

    // MARK: Shots

    /// The whole app with its real tab bar, on every tab.
    func testTabs() async throws {
        let world = try makeWorld()
        XCTAssertNotNil(world.certificates.active, "the fixture certificate is active")
        XCTAssertEqual(world.signedApps.apps.count, 7, "the fixture apps load")
        for (tab, name) in [(AppTab.home, "Home"), (.library, "Library"), (.sources, "Sources"), (.settings, "Settings"), (.search, "Search")] {
            world.router.tab = tab
            try await both(world.around(RootView()), name, end: tab != .search)
        }
    }

    func testPages() async throws {
        let world = try makeWorld()
        let certificate = try XCTUnwrap(world.certificates.active?.id), app = try XCTUnwrap(world.signedApps.apps.first?.id)
        let repo = try XCTUnwrap(world.sources.repositories.first), listed = try XCTUnwrap(repo.apps.first)
        // A debug build takes seconds to make a cover; these are ready before the pictures are taken.
        _ = await CoverStore.shared.cover(icon: world.signedApps.icons[app], name: "Tidepool", layout: .app)
        let icon = await RemoteImageCache.shared.icon(try XCTUnwrap(listed.iconURL))
        let ready = await CoverStore.shared.cover(icon: icon, name: listed.name, layout: .page)
        XCTAssertNotNil(ready)
        func page<V: View>(_ view: V) -> some View { world.around(NavigationStack { view }.prismBars()) }
        try await both(page(CertificatesView()), "Certificates")
        try await both(page(CertificateDetailView(certificateID: certificate)), "CertificateDetail", end: true)
        try await both(page(SignedAppDetailView(appID: app)), "AppDetail", end: true)
        try await both(page(RepositoryView(repoID: repo.id)), "SourceDetail", settle: 3)
        try await both(page(SourceAppDetailView(repoID: repo.id, appID: listed.id)), "SourceApp", end: true)
        try await both(page(AllSourceAppsView()), "AllApps")
        try await both(page(AppearanceView()), "Appearance", end: true)
        try await both(page(AppIconView.Picker()), "AppIcon")
        try await both(page(StorageView()), "Storage", end: true)
        try await both(page(StorageCategoryView(category: .signed)), "StorageSigned")
        try await both(page(InstallSettingsView()), "InstallSettings", end: true)
        try await both(page(CustomServerCertificateView()), "ServerCertificate")
        try await both(page(DeviceIDView()), "DeviceID")
        try await both(page(PrivacyView()), "Privacy")
    }

    func testSheets() async throws {
        let world = try makeWorld()
        await world.library.load()
        let app = try XCTUnwrap(world.library.apps.first)
        try await both(world.sheet(SignAppSheet(app: app)), "ReviewAndSign", end: true, settle: 3)
        try await both(world.sheet(ImportCertificateView()), "ImportCertificate", settle: 3)
        try await both(world.sheet(CertificatePickerSheet(title: "Active certificate", selectedID: world.certificates.activeID) { _ in }), "CertificatePicker", settle: 3)
        try await both(world.sheet(AddSourceSheet()), "AddSource", settle: 3)
        try await both(world.sheet(UpdateSheet()), "Update", settle: 3)
        try await both(world.sheet(CustomBlendSheet { _, _ in }), "CustomBlend", settle: 3)
    }

    /// The real signing screen, driven by the real queue: held while signing, then stopped, then finished.
    func testSigningSheet() async throws {
        let signer = HeldSigner()
        let world = try makeWorld { try signer.run($0, emit: $1) }
        await world.library.load()
        let app = try XCTUnwrap(world.library.apps.first), certificate = try XCTUnwrap(world.certificates.active)
        let task = world.queue.enqueue(app: app, certificateID: certificate.id, options: SigningOptions(mode: .strict), installWhenDone: false)
        func sheet() -> some View { world.sheet(SigningLogSheet(taskID: task.id)) }

        let failing = Task { await world.queue.process() }
        try await both(sheet(), "SheetSigning", settle: 3)
        signer.finish(failing: true)
        await failing.value
        XCTAssertEqual(world.queue.tasks.first?.status, .failed)
        try await both(sheet(), "SheetStopped", settle: 3)

        world.queue.retry(task.id, playsHaptic: false)
        let finishing = Task { await world.queue.process() }
        signer.finish(failing: false)
        await finishing.value
        XCTAssertNotNil(world.queue.results[task.id]?.signedAppID)
        try await both(sheet(), "SheetSigned", settle: 3)
    }

    /// The real install screen, waiting for iOS and after a failure. Nothing leaves the simulator.
    func testInstallSheet() async throws {
        let world = try makeWorld(), session = InstallSession.shared
        let app = try XCTUnwrap(world.signedApps.apps.first)
        let open = session.openSystemURL, check = session.checkManifestService, defaults = UserDefaults.standard
        defaults.set(InstallMethod.semiLocal.rawValue, forKey: SettingsKeys.installMethod)
        defaults.set(false, forKey: SettingsKeys.installPaleraFallback)
        defer {
            session.cancel()
            session.openSystemURL = open
            session.checkManifestService = check
            defaults.removeObject(forKey: SettingsKeys.installMethod)
            defaults.removeObject(forKey: SettingsKeys.installPaleraFallback)
        }
        session.openSystemURL = { _ in true }
        session.checkManifestService = { nil }
        try await both(world.sheet(InstallSheet(app: app)), "SheetInstalling", settle: 3)
        session.cancel()
        session.checkManifestService = { "The service is offline" }
        try await both(world.sheet(InstallSheet(app: app)), "SheetInstallFailed", settle: 3)
    }

    func testSigningStates() async throws {
        let icon = Self.icon(symbol: "water.waves", colors: [0x5CCBF6, 0x1E4FD8])
        let states: [(String, SigningArcState, Double)] = [
            ("Unpacking", SigningArcState(step: .unpacking, progress: 0.19, isEstimated: false, failed: false, isCommitted: false), 0.19),
            ("Signing", SigningArcState(step: .signing, progress: 0.5, isEstimated: true, failed: false, isCommitted: false), 0.37),
            ("Signed", .finished, 1), ("Stopped", .stopped(at: .packaging, share: 0.55), 0.93)
        ]
        for (name, state, share) in states {
            let view = SigningInstrument(state: state, share: share, icon: icon, name: "Tidepool")
                .frame(maxWidth: .infinity, maxHeight: .infinity).padding(Prism.Metrics.margin).background(PrismGround(tone: .work))
            try await both(view, "Instrument\(name)")
        }
    }

    /// Nothing signed, no certificate, no source.
    func testEmptyScreens() async throws {
        let world = try makeWorld(empty: true)
        XCTAssertTrue(world.signedApps.apps.isEmpty)
        for (tab, name) in [(AppTab.home, "HomeEmpty"), (.library, "LibraryEmpty"), (.sources, "SourcesEmpty"), (.settings, "SettingsEmpty")] {
            world.router.tab = tab
            try await both(world.around(RootView()), name)
        }
        try await both(world.around(NavigationStack { CertificatesView() }), "CertificatesEmpty")
    }

    /// The largest text people set. Everything has to stay readable and reachable.
    func testLargeText() async throws {
        let world = try makeWorld()
        let certificate = try XCTUnwrap(world.certificates.active?.id)
        for (tab, name) in [(AppTab.home, "Home"), (.library, "Library"), (.sources, "Sources"), (.settings, "Settings")] {
            world.router.tab = tab
            try await shoot(world.around(RootView()).environment(\.dynamicTypeSize, .accessibility3), "\(name)-Large", .light, end: true)
        }
        let pages: [(String, AnyView)] = [("CertificateDetail", AnyView(CertificateDetailView(certificateID: certificate))), ("Storage", AnyView(StorageView())),
                                          ("Appearance", AnyView(AppearanceView()))]
        for (name, view) in pages {
            try await shoot(world.around(NavigationStack { view }).environment(\.dynamicTypeSize, .accessibility3), "\(name)-Large", .dark, end: true)
        }
    }

    func testComponentGallery() async throws {
        let gallery = ScrollView {
            VStack(alignment: .leading, spacing: Space.x4) {
                Button { } label: { Label("Install Tidepool", systemImage: "arrow.down.to.line") }.buttonStyle(.app(.primary))
                KeyPair {
                    Button("Install") { }.buttonStyle(.app(.primary))
                } other: {
                    Button("Share") { }.buttonStyle(.app(.secondary))
                }
                Button("Remove Certificate") { }.buttonStyle(.app(.destructive))
                Button("Disabled") { }.buttonStyle(.app(.primary)).disabled(true)
                HStack {
                    Button("Switch") { }.buttonStyle(.app(.secondary, size: .compact))
                    Button("Manage") { }.buttonStyle(.app(.primary, size: .compact))
                    Button("Skip") { }.buttonStyle(.app(.text))
                }
                PrimaryButton(title: "Signing", isLoading: true) { }
                ProgressBar(progress: 0.62)
                PrismWaitingBar()
                HStack(spacing: Space.x4) {
                    ForEach([PrismCheck.Kind.ok, .warn, .bad, .wait, .now], id: \.self) { PrismCheck(state: $0) }
                }
                PrismReadout(figure: "212", eyebrow: "Days", title: "until it expires", detail: "15 July 2027")
                PrismStatement("Nothing here", message: "An empty place says what to do next.")
                PrismNote(text: "The profile doesn\u{2019}t include this iPhone.")
                PrismGroup("Rows") {
                    PrismRow("Storage", value: "142 MB", opens: true)
                    PrismRow("Remove my certificate", tint: Prism.bad)
                }
            }
            .padding(Prism.Metrics.margin)
            .padding(.top, 60)
        }
        .background(PrismGround())
        try await both(gallery, "Components")
    }

    // MARK: Layout

    /// Regression: "Review and sign" filled itself in after appearing, and its rows flew into place from
    /// a collapsed page while the sheet rose; so did Import Certificate when opened with a file. The
    /// first picture has to be the last.
    func testSheetsThatOpenFilledAreCompleteFromTheirFirstFrame() async throws {
        let world = try makeWorld()
        await world.library.load()
        let app = try XCTUnwrap(world.library.apps.first)
        try await assertStill(world.around(SignAppSheet(app: app)), "Review and sign")

        let file = documents.appendingPathComponent("Personal Development.p12")
        try Data([0x30]).write(to: file)
        guard case .certificateFile = world.importer.handleIncoming(file) else { return XCTFail("the file is taken") }
        try await assertStill(world.around(ImportCertificateView()), "Import Certificate")
    }

    private func assertStill<V: View>(_ view: V, _ name: String) async throws {
        let window = try present(view, .dark)
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        // The rows: a banner may still be moving at the top.
        let rows = (88 * 84)...
        let first = try Self.small(window)[rows]
        try await Task.sleep(nanoseconds: 2_000_000_000)
        let last = try Self.small(window)[rows]
        let difference = Double(zip(first, last).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }) / Double(last.count) / 255
        XCTAssertLessThan(difference, 0.01, "\(name): rows were still on their way")
    }

    /// The window in 88 × 191 grey pixels.
    private static func small(_ window: UIWindow) throws -> [UInt8] {
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        var grey = [UInt8](repeating: 0, count: 88 * 191)
        let drawing = try XCTUnwrap(image.cgImage)
        grey.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: 88, height: 191, bitsPerComponent: 8, bytesPerRow: 88,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            context?.draw(drawing, in: CGRect(x: 0, y: 0, width: 88, height: 191))
        }
        return grey
    }

    /// Regression: Library's title stood lower than the other tabs', because a list starts lower.
    func testEveryTabsTitleStandsLevel() async throws {
        let world = try makeWorld()
        var tops: [String: Int] = [:]
        for tab in [AppTab.home, .library, .settings] {
            world.router.tab = tab
            let window = try present(world.around(RootView()), .light)
            defer {
                window.isHidden = true
                window.rootViewController = nil
            }
            try await Task.sleep(nanoseconds: 1_600_000_000)
            if let scroll = Self.pageScroll(in: window) {
                print("title \(tab): offset \(scroll.contentOffset) inset \(scroll.contentInset) adjusted \(scroll.adjustedContentInset)",
                      scroll.subviews.prefix(3).map { "\(type(of: $0)) \($0.frame)" })
            }
            tops[tab.title] = try XCTUnwrap(Self.firstInk(in: window, x: 18..<110, y: 64..<130), "\(tab) has a title")
        }
        print("title tops \(tops)")
        // Capitals all start at the same height.
        for (name, top) in tops { XCTAssertEqual(top, tops[AppTab.home.title]!, accuracy: 2, name) }
    }

    /// The first row with something dark in it, in points.
    private static func firstInk(in window: UIWindow, x: Range<Int>, y: Range<Int>) -> Int? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: x.count, height: y.count)
        guard let image = UIGraphicsImageRenderer(size: size, format: format).image(actions: { _ in
            _ = window.drawHierarchy(in: window.bounds.offsetBy(dx: -CGFloat(x.lowerBound), dy: -CGFloat(y.lowerBound)), afterScreenUpdates: true)
        }).cgImage else { return nil }
        var grey = [UInt8](repeating: 255, count: x.count * y.count)
        grey.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: x.count, height: y.count, bitsPerComponent: 8, bytesPerRow: x.count,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            context?.draw(image, in: CGRect(origin: .zero, size: size))
        }
        return (0..<y.count).first { row in grey[(row * x.count)..<((row + 1) * x.count)].contains { $0 < 90 } }.map { $0 + y.lowerBound }
    }

    /// Regression: the last control of a certificate's page stood under the tab bar.
    func testContentEndsAboveTheTabBar() async throws {
        let world = try makeWorld()
        world.router.tab = .settings
        let window = try present(world.around(RootView()), .light)
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        try await Task.sleep(nanoseconds: 1_500_000_000)
        let bar = try XCTUnwrap(Self.all(UITabBar.self, in: window).first { !$0.isHidden && $0.window != nil }, "the system tab bar is on screen")
        let top = bar.convert(bar.bounds, to: window).minY
        let scroll = try XCTUnwrap(Self.pageScroll(in: window))
        Self.scrollToEnd(scroll)
        try await Task.sleep(nanoseconds: 500_000_000)
        let end = scroll.convert(CGPoint(x: 0, y: scroll.contentSize.height), to: window).y
        XCTAssertLessThanOrEqual(end, top + 1, "the page's end scrolls clear of the bar")
    }

    // MARK: Rendering

    /// `settle`: seconds before the picture. A cover is made from an icon the first time it is shown.
    private func both<V: View>(_ view: V, _ name: String, end: Bool = false, settle: Double = 1.6) async throws {
        try await shoot(view, "\(name)-Light", .light, end: end, settle: settle)
        try await shoot(view, "\(name)-Dark", .dark, end: end)
    }

    private func present<V: View>(_ view: V, _ style: UIUserInterfaceStyle) throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        // RootView applies the stored choice to its window.
        UserDefaults.standard.set(style == .dark ? "dark" : "light", forKey: SettingsKeys.appearance)
        let window = UIWindow(windowScene: scene)
        window.frame = scene.screen.bounds
        window.windowLevel = .alert + 1
        window.overrideUserInterfaceStyle = style
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        return window
    }

    private func shoot<V: View>(_ view: V, _ name: String, _ style: UIUserInterfaceStyle, end: Bool = false, settle: Double = 1.6) async throws {
        // Said before drawing, so a screen that never finishes is named in the log.
        FileHandle.standardError.write(Data("SHOT \(name)\n".utf8))
        let window = try present(view, style)
        defer {
            window.isHidden = true
            window.rootViewController = nil
            UserDefaults.standard.removeObject(forKey: SettingsKeys.appearance)
        }
        try await Task.sleep(nanoseconds: UInt64(settle * 1_000_000_000)) // stores load, covers are made, entrances settle
        try save(window, name)
        guard end, let scroll = Self.pageScroll(in: window), scroll.contentSize.height > scroll.bounds.height else { return }
        Self.scrollToEnd(scroll)
        try await Task.sleep(nanoseconds: 500_000_000)
        Self.scrollToEnd(scroll) // lazy rows have their real heights now
        try await Task.sleep(nanoseconds: 300_000_000)
        try save(window, name + "-End")
    }

    private func save(_ window: UIWindow, _ name: String) throws {
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        // JPEG: the ground's fine grain makes every PNG 6 MB, and these are only looked at.
        try XCTUnwrap(image.jpegData(compressionQuality: 0.93)).write(to: output.appendingPathComponent("Prism-\(name).jpg"))
    }

    private static func all<T: UIView>(_ type: T.Type, in view: UIView) -> [T] {
        ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { all(type, in: $0) }
    }

    /// The vertical scroll view that fills the screen, or the sheet on it.
    private static func pageScroll(in window: UIWindow) -> UIScrollView? {
        func scrolls(_ view: UIView) -> [UIScrollView] { ((view as? UIScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrolls) }
        var top = window.rootViewController
        while let sheet = top?.presentedViewController { top = sheet }
        return scrolls(top?.view ?? window).filter { !$0.isHidden && $0.window != nil && $0.bounds.height > window.bounds.height * 0.5 }
            .max { $0.contentSize.height < $1.contentSize.height }
    }

    private static func scrollToEnd(_ scroll: UIScrollView) {
        let y = scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height
        scroll.setContentOffset(CGPoint(x: 0, y: max(-scroll.adjustedContentInset.top, y)), animated: false)
    }

    // MARK: Fixtures (made up)

    private func makeFixtures() throws {
        let fm = FileManager.default
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let now = Date(), day = 86_400.0
        func folder(_ parts: String...) throws -> URL {
            let url = parts.reduce(documents!) { $0.appendingPathComponent($1, isDirectory: true) }
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        }

        // Three certificates: a development one, one about to expire, one that has.
        let people: [(name: String, team: String, development: Bool, age: Double, left: Double)] = [
            ("Personal Development", "ABCDE12345", true, 153, 212.5), ("Studio Distribution", "FGHIJ67890", false, 353, 12.5),
            ("Archive Team", "KLMNO24680", false, 400, -35)
        ]
        var certificates: [CertificateRecord] = []
        for person in people {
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
        UserDefaults(suiteName: suite)?.set(certificates[0].id.uuidString, forKey: "certificates.activeID")

        let icons: [(name: String, symbol: String, colors: [Int])] = [
            ("Tidepool", "water.waves", [0x5CCBF6, 0x1E4FD8]), ("Pixel Forge", "hammer.fill", [0x3A3F4F, 0x0B0D14]),
            ("Fieldclock", "clock.fill", [0x6FDCA6, 0x13804F]), ("Low Tide Radio", "music.note", [0xFF7CC0, 0x8E1F6B]),
            ("Ember", "flame.fill", [0xFFC071, 0xE0482B]), ("Northstar", "star.fill", [0x7887FF, 0x2B2F8F]), ("Papermill", "book.fill", [0xF2E6D0, 0xC99A56])
        ]
        var signed: [SignedApp] = []
        for (index, left) in [6, 12, 12, 199, 212, 212, -4].map(Double.init).enumerated() {
            let icon = icons[index], id = UUID(), home = try folder("Signed", id.uuidString)
            let by = left < 0 ? certificates[2] : left == 12 ? certificates[1] : certificates[0]
            try Data(count: (index + 1) * 900_000).write(to: home.appendingPathComponent("app.ipa"))
            try Self.icon(symbol: icon.symbol, colors: icon.colors).pngData()?.write(to: home.appendingPathComponent("icon.png"))
            signed.append(SignedApp(id: id, name: icon.name, bundleID: "org.example.\(index)", version: "\(index + 1).2", signedAt: now.addingTimeInterval(-Double(index) * day),
                                    certificateID: by.id, certificateName: by.nickname, expiresAt: now.addingTimeInterval(left * day + 3600),
                                    fileName: "app.ipa", iconFileName: "icon.png", size: Int64((index + 1) * 900_000), sourceAppID: nil))
        }
        try encoder.encode(signed).write(to: folder("Signed").appendingPathComponent("index.json"))

        // One imported IPA, waiting to be signed.
        let imported = UUID(), home = try folder("Library", imported.uuidString)
        try Data(count: 1_400_000).write(to: home.appendingPathComponent("tidepool.ipa"))
        try Self.icon(symbol: icons[0].symbol, colors: icons[0].colors).pngData()?.write(to: home.appendingPathComponent("icon.png"))
        try encoder.encode([LibraryApp(id: imported, name: "Tidepool", bundleID: "org.example.tidepool", version: "4.2.0", build: "420", size: 1_400_000,
                                       dateAdded: now, minimumOS: "17.0", fileName: "tidepool.ipa", iconFileName: "icon.png",
                                       originalFileName: "Tidepool.ipa", extensionBundleIDs: ["org.example.tidepool.widget"])])
            .write(to: folder("Library").appendingPathComponent("index.json"))

        // Two sources; their icons are files on this Mac, so nothing is loaded from the internet.
        let pictures = try folder("Pictures")
        func listed(_ index: Int, days: Double, notes: String? = nil) throws -> RepoApp {
            let icon = icons[index], file = pictures.appendingPathComponent("\(index).png")
            try Self.icon(symbol: icon.symbol, colors: icon.colors).pngData()?.write(to: file)
            let link = URL(string: "https://example.org/\(index).ipa")
            return RepoApp(name: icon.name, bundleID: "org.example.listed\(index)", developer: "Example Studio", subtitle: "A small, calm tool",
                           appDescription: "Keeps an eye on the tides near you and tells you when to go. Works without a connection.", iconURL: file,
                           category: "Utilities", screenshotURLs: [],
                           versions: [RepoVersion(version: "4.2.0", date: now.addingTimeInterval(-days * day), downloadURL: link, size: 24_800_000, minOSVersion: "17.0", notes: notes),
                                      RepoVersion(version: "4.1.2", date: now.addingTimeInterval(-(days + 30) * day), downloadURL: link, size: 24_100_000, minOSVersion: "17.0")])
        }
        let harbour = Repository(id: UUID(), url: URL(string: "https://example.org/harbour.json")!, name: "Harbour", subtitle: "Small tools by the sea",
                                 apps: [try listed(4, days: 1, notes: "The map opens where you left it."), try listed(0, days: 3), try listed(2, days: 5), try listed(3, days: 9)],
                                 lastUpdated: now.addingTimeInterval(-300), dateAdded: now)
        let workshop = Repository(id: UUID(), url: URL(string: "https://example.org/workshop.json")!, name: "Workshop", subtitle: nil,
                                  apps: [try listed(1, days: 2), try listed(5, days: 20)], lastUpdated: now.addingTimeInterval(-7200), dateAdded: now)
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
