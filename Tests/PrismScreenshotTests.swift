import SwiftUI
import UIKit
import XCTest
@testable import CertSigner

/// Renders every screen in the simulator, to be looked at beside the approved design. All names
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
            }
            // What the signer really says, so its strip has its lines.
            for line in ["Unpacking Tidepool.ipa", ">>> SignFolder: Payload/Tidepool.app, (example)", ">>> SignFile: \tFrameworks/Tides.framework", ">>> SignFile: \tPlugIns/TideWidget.appex"] {
                emit(.log(line, isError: false))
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
    /// What the next windows are told about the person's settings.
    private var adapt: ((UIWindow) -> Void)?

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
        if empty { try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true) } else { try DemoWorld.write(to: documents, defaults: try XCTUnwrap(UserDefaults(suiteName: suite))) }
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
        let timeline = LibraryTimeline(world.signedApps.apps)
        try await both(world.sheet(StopDatesSheet(timeline: timeline, filter: .all) { _ in }), "StopDates", settle: 3)
        try await both(world.sheet(LibraryFilterSheet(sort: .constant(.expiry), statusFilter: .constant(.all), certificateFilter: .constant(nil),
                                                      certificates: world.certificates.certificates.map { ($0.id, $0.displayName) }, isFiltering: false,
                                                      shown: "Showing 7 of 7 apps.") { }), "SortAndFilter", settle: 3)
        try await both(world.sheet(ImportCertificateView()), "ImportCertificate", settle: 3)
        try await both(world.sheet(CertificatePickerSheet(title: "Active certificate", selectedID: world.certificates.activeID) { _ in }), "CertificatePicker", settle: 3)
        try await both(world.sheet(AddSourceSheet(draft: SourceDraft())), "AddSource", settle: 3)
        try await both(world.sheet(UpdateSheet()), "Update", settle: 3)
        try await both(world.sheet(CustomBlendSheet { _, _ in }), "CustomBlend", settle: 3)
    }

    /// Several sources at once, through the real checks against a made-up server (DemoServer).
    func testAddingSeveralSources() async throws {
        let world = try makeWorld(), store = RepositoryStore(documents: documents.appendingPathComponent("several", isDirectory: true), refreshesOnLaunch: false,
                                                             fetcher: SourceFetcher(configuration: DemoServer.configuration))
        func sheet(_ draft: SourceDraft) -> some View { world.sheet(AddSourceSheet(draft: draft).environmentObject(store)) }
        let typed = SourceDraft()
        typed.text = "https://lantern.example.com/apps.json\nhttps://orchard.example.org/source.json"
        try await both(sheet(typed), "AddSourcesTyped", settle: 3)

        let addresses = (["lantern", "orchard", "harbour", "gone", "page", "slow1", "slow2", "slow3"].map { "https://\($0).example.com/apps.json" } + ["not an address"]).joined(separator: "\n")
        let half = SourceDraft()
        half.text = addresses
        half.start(store, single: false, animation: nil)
        try await until { half.run?.counts.ready == 3 }
        // Closing the sheet stops it, so the finished one below is another.
        try await shoot(sheet(half), "AddSourcesChecking-Light", .light, settle: 1)

        let checking = SourceDraft()
        checking.text = addresses
        checking.start(store, single: false, animation: nil)
        let run = try XCTUnwrap(checking.run)
        try await until { run.counts.pending == 0 }
        try await both(sheet(checking), "AddSourcesChecked", end: true, settle: 3)
        run.add()
        try await until { run.counts.added == 6 }
        try await both(sheet(checking), "AddSourcesAdded", settle: 3)
    }

    private func until(_ condition: () -> Bool) async throws {
        for _ in 0..<600 where !condition() { try await Task.sleep(nanoseconds: 25_000_000) }
        XCTAssertTrue(condition(), "it never came to that")
    }

    /// A hundred signed apps, and what opens from Library.
    func testALargeLibrary() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        try DemoWorld.write(to: documents, defaults: defaults, certificates: 3, signed: 100)
        let world = World(documents: documents, defaults: defaults, worker: { try SigningWorker.run($0, emit: $1) })
        world.router.tab = .library
        try await both(world.around(RootView()), "Library100", end: true)
    }

    /// The smallest width the app runs at.
    func testACompactPhone() async throws {
        let world = try makeWorld()
        await world.library.load()
        let app = try XCTUnwrap(world.library.apps.first), certificate = try XCTUnwrap(world.certificates.active?.id), small = CGSize(width: 375, height: 812)
        for (tab, name) in [(AppTab.home, "Home"), (.library, "Library"), (.sources, "Sources"), (.settings, "Settings")] {
            world.router.tab = tab
            try await shoot(world.around(RootView()), "\(name)-Compact", .light, end: true, size: small)
        }
        try await shoot(world.around(NavigationStack { CertificateDetailView(certificateID: certificate) }), "CertificateDetail-Compact", .dark, end: true, size: small)
        try await shoot(world.around(NavigationStack { AppearanceView() }), "Appearance-Compact", .light, end: true, size: small)
        try await shoot(world.sheet(SignAppSheet(app: app)), "ReviewAndSign-Compact", .light, settle: 3, size: small)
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
        for (tab, name) in [(AppTab.home, "HomeActive"), (.library, "LibraryActive")] {
            world.router.tab = tab
            try await both(world.around(RootView()), name)
        }
        if let job = world.queue.jobs[task.id] { try await both(world.sheet(SigningLogView(name: "Tidepool", icon: nil, job: job, file: nil, share: nil)), "SigningLog", settle: 3) }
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
        let icon = DemoWorld.icon(symbol: "water.waves", colors: [0x5CCBF6, 0x1E4FD8])
        let states: [(String, InstrumentState)] = [
            ("Unpacking", InstrumentState(phase: .running, share: 0.19)), ("Signing", InstrumentState(phase: .running, share: 0.4, isEstimated: true, activity: 5)),
            ("Signed", .finished), ("Stopped", .stopped(at: .packaging, share: 0.55))
        ]
        for (name, state) in states {
            let view = SigningInstrument(state: state, icon: icon, name: "Tidepool", size: 316)
                .frame(maxWidth: .infinity, maxHeight: .infinity).padding(Prism.Metrics.margin).background(PrismGround())
            try await both(view, "Instrument\(name)")
        }
    }

    /// What stands in the way: an expired certificate, and checks that fail.
    func testTroubledStates() async throws {
        let world = try makeWorld()
        await world.library.load()
        let app = try XCTUnwrap(world.library.apps.first), expired = try XCTUnwrap(world.certificates.certificates.first { !$0.canSign() })
        try await both(world.sheet(SignAppSheet(app: app, preferredCertificateID: expired.id)), "ReviewBlocked", settle: 3)
        for certificate in world.certificates.certificates where certificate.id != expired.id { world.certificates.delete(certificate.id) }
        XCTAssertNil(world.certificates.active, "an expired certificate is never the default")
        try await both(world.around(RootView()), "HomeExpired")
        try await both(world.around(NavigationStack { CertificateDetailView(certificateID: expired.id) }.prismBars()), "CertificateExpired", end: true)
        world.certificates.delete(expired.id)
        try await both(world.sheet(SignAppSheet(app: app)), "ReviewWithoutCertificate", settle: 3)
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

    /// Higher contrast, bold text and right to left, the way people set them.
    func testOtherWaysOfReading() async throws {
        defer { adapt = nil }
        let world = try makeWorld()
        await world.library.load()
        let app = try XCTUnwrap(world.library.apps.first), certificate = try XCTUnwrap(world.certificates.active?.id)
        let ways: [(String, (UIWindow) -> Void)] = [("Contrast", { $0.traitOverrides.accessibilityContrast = .high }), ("Bold", { $0.traitOverrides.legibilityWeight = .bold }),
                                                    ("RTL", { $0.traitOverrides.layoutDirection = .rightToLeft })]
        for round in 1...4 { for (way, change) in ways {
            let name = "\(way)\(round)"; adapt = change
            for (tab, page) in [(AppTab.home, "Home"), (.library, "Library"), (.settings, "Settings")] {
                world.router.tab = tab
                try await both(world.around(RootView()), "\(page)-\(name)")
            }
            try await both(world.around(NavigationStack { CertificateDetailView(certificateID: certificate) }.prismBars()), "CertificateDetail-\(name)")
            try await shoot(world.sheet(SignAppSheet(app: app)), "ReviewAndSign-\(name)-Light", .light, settle: 3)
        } }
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
                    ForEach([PrismCheck.Kind.ok, .bad, .wait, .now], id: \.self) { PrismCheck(state: $0) }
                }
                PrismReadout(figure: "212", title: "until it expires", detail: "15 July 2027")
                PrismStatement("Nothing here", message: "An empty place says what to do next.")
                PrismNote(text: "The profile doesn\u{2019}t include this iPhone.")
                PrismGroup("Rows") {
                    PrismRow("Storage", value: "142 MB", opens: true)
                    PrismRow("Remove my certificate", tint: Prism.signal)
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

        let typed = SourceDraft()
        typed.text = "https://lantern.example.com/apps.json\nhttps://orchard.example.org/source.json"
        // Down to the sentence under the keys: below it, the key at the foot goes up with the keyboard.
        try await assertStill(world.around(AddSourceSheet(draft: typed)), "Add Source", to: 85)
    }

    private func assertStill<V: View>(_ view: V, _ name: String, to end: Int = 146) async throws {
        let window = try present(view, .dark)
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        // The rows: not the bar at the top, nor the message that comes in above the key at the foot.
        let rows = (88 * 40)..<(88 * end)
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
        try await shoot(view, "\(name)-Dark", .dark, end: end, settle: settle)
    }

    private func present<V: View>(_ view: V, _ style: UIUserInterfaceStyle, size: CGSize? = nil) throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        // RootView applies the stored choice to its window.
        UserDefaults.standard.set(style == .dark ? "dark" : "light", forKey: SettingsKeys.appearance)
        let window = UIWindow(windowScene: scene)
        window.frame = size.map { CGRect(origin: .zero, size: $0) } ?? scene.screen.bounds
        window.windowLevel = .alert + 1
        window.overrideUserInterfaceStyle = style
        adapt?(window)
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        return window
    }

    private func shoot<V: View>(_ view: V, _ name: String, _ style: UIUserInterfaceStyle, end: Bool = false, settle: Double = 1.6, size: CGSize? = nil) async throws {
        // Said before drawing, so a screen that never finishes is named in the log.
        FileHandle.standardError.write(Data("SHOT \(name)\n".utf8))
        let window = try present(view, style, size: size)
        defer {
            window.isHidden = true
            window.rootViewController = nil
            UserDefaults.standard.removeObject(forKey: SettingsKeys.appearance)
        }
        try await Task.sleep(nanoseconds: UInt64(settle * 1_000_000_000)) // stores load, covers are made, entrances settle
        try await savePage(window, name)
        guard end, let scroll = Self.pageScroll(in: window), scroll.contentSize.height > scroll.bounds.height else { return }
        Self.scrollToEnd(scroll)
        try await Task.sleep(nanoseconds: 500_000_000)
        Self.scrollToEnd(scroll) // lazy rows have their real heights now
        try await Task.sleep(nanoseconds: 300_000_000)
        try await savePage(window, name + "-End")
    }

    /// No page of the app is pure black, not even its dark ground, so a picture that mostly is shows a page that wasn't
    /// drawn. The log says whether the page was there and whether it is drawn a moment later; either way the test fails.
    private func savePage(_ window: UIWindow, _ name: String) async throws {
        let share = try save(window, name)
        guard share > 0.5 else { return }
        let scroll = Self.pageScroll(in: window)
        print("BLANK \(name): \(share) black, page \(scroll.map { "\($0.contentSize), alpha \($0.alpha), \($0.subviews.count) parts" } ?? "missing"), look \(AppearanceSwitch.shared.isChanging ? "changing" : "at rest")")
        for n in 1...3 {
            try await Task.sleep(for: .milliseconds(600))
            print("BLANK \(name), again \(n): \(try save(window, "\(name)-Again\(n)")) black")
        }
        XCTFail("\(name): the page was not drawn")
    }

    /// The share of the picture that is pure black.
    @discardableResult
    private func save(_ window: UIWindow, _ name: String) throws -> Double {
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        // JPEG: the ground's fine grain makes every PNG 6 MB, and these are only looked at.
        try XCTUnwrap(image.jpegData(compressionQuality: 0.93)).write(to: output.appendingPathComponent("Prism-\(name).jpg"))
        let width = 60, height = 130
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        try bytes.withUnsafeMutableBytes { buffer in
            let context = try XCTUnwrap(CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(try XCTUnwrap(image.cgImage), in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        var black = 0
        for at in stride(from: 0, to: bytes.count, by: 4) where bytes[at] == 0 && bytes[at + 1] == 0 && bytes[at + 2] == 0 { black += 1 }
        return Double(black) / Double(width * height)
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
}
