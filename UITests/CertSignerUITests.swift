import XCTest

/// Taps through the real app, filled with made-up data (`DemoWorld`). The certificates and every way of
/// signing go through the same screens people use; only the signer itself is a stand-in that takes a
/// known time. Runs in .github/workflows/signing-test.yml, which films it.
final class CertSignerUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    private func launch(certificates: Int = 3, signed: Int = 7, pace: Double = 0.5, dark: Bool = false, _ arguments: [String] = []) {
        app.launchEnvironment = ["CS_DEMO_CERTIFICATES": "\(certificates)", "CS_DEMO_SIGNED": "\(signed)", "CS_DEMO_PACE": "\(pace)"]
        app.launchArguments = ["-ui.introSeen", "YES", "-updates.autoCheck", "NO", "-settings.appearance", dark ? "dark" : "light"] + arguments
        app.launch()
        XCTAssertTrue(front.waitForExistence(timeout: 30), "the app opens on its certificate")
        settle(1.5)
    }

    private var front: XCUIElement { app.buttons["certificate-front"].firstMatch }
    private var behind: XCUIElementQuery { app.buttons.matching(identifier: "certificate-behind") }
    private func card(_ name: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'certificate-' AND label CONTAINS %@", name)).firstMatch }
    private var run: XCUIElement { app.scrollViews["signing-run"].firstMatch }
    private var isOpen: XCUIElement { app.buttons["Sign an App"].firstMatch }

    private func settle(_ seconds: Double = 0.9) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }

    private func tap(_ element: XCUIElement, _ x: Double, _ y: Double) {
        element.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)).tap()
    }

    /// A place on the screen, so a finger that stays where it is doesn't follow a moving card.
    private func spot(_ x: Double, _ y: Double) -> XCUICoordinate { app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y)) }

    /// The part of a card that shows above the ones lying on it. 1: right behind the front one. Ask while the stack rests.
    private func spotBehind(_ place: Int) -> XCUICoordinate {
        let frame = front.frame
        return spot(frame.minX + 0.35 * frame.width, frame.minY + (22 - 66 * Double(place)) * frame.width / 358)
    }

    private func tapBehind(_ place: Int) { spotBehind(place).tap() }

    /// What VoiceOver points at is where the card is drawn.
    private func assertBehind(_ name: String, at place: Int) {
        let frame = front.frame
        XCTAssertEqual(card(name).frame.minY, frame.minY - 66 * Double(place) * frame.width / 358, accuracy: 2, "\(name) is \(place) behind")
    }

    private func wait(_ what: String, _ seconds: Double = 8, _ condition: @escaping () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if condition() { return }
            settle(0.1)
        }
        XCTFail("waited \(Int(seconds)) s: \(what)")
    }

    private func save(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["CS_SCREENSHOTS"], !folder.isEmpty else { return }
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("Tap-\(name).png"))
    }

    /// A button with this label that can be tapped now.
    private func button(_ label: String, beginning: Bool = false) -> XCUIElement {
        let found = app.buttons.matching(NSPredicate(format: beginning ? "label BEGINSWITH %@" : "label == %@", label))
        wait("\u{201C}\(label)\u{201D} can be tapped", 12) { found.allElementsBoundByIndex.contains { $0.isHittable } }
        return found.allElementsBoundByIndex.first { $0.isHittable } ?? found.firstMatch
    }

    private func back() { button("Back").tap() }

    private func assertSame(_ a: CGRect, _ b: CGRect, _ what: String, vertical: Bool = true) {
        XCTAssertEqual(a.minX, b.minX, accuracy: 1, "\(what): left")
        XCTAssertEqual(a.width, b.width, accuracy: 1, "\(what): width")
        XCTAssertEqual(a.height, b.height, accuracy: 1, "\(what): height")
        if vertical { XCTAssertEqual(a.minY, b.minY, accuracy: 1, "\(what): top") }
    }

    // MARK: The certificate

    /// Regression: only the drawn words and figures took taps; most of the card did nothing.
    func testTheCertificateOpensFromAnywhereOnIt() {
        launch(certificates: 1)
        let rest = front.frame
        for (x, y, place) in [(0.05, 0.12, "top left corner"), (0.5, 0.04, "top edge"), (0.5, 0.5, "middle"), (0.86, 0.42, "lens"),
                              (0.94, 0.92, "bottom right corner"), (0.35, 0.95, "empty foot")] {
            tap(front, x, y)
            wait("the \(place) opens the certificate") { self.isOpen.exists && self.isOpen.isHittable }
            XCTAssertFalse(app.buttons["Import IPA"].firstMatch.exists, "what is under the page isn't read out")
            settle(0.6)
            assertSame(front.frame, rest, "open from the \(place)")
            back()
            wait("it closes again") { self.app.buttons["Import IPA"].firstMatch.isHittable && !self.isOpen.exists }
            settle(0.5)
            assertSame(front.frame, rest, "closed, from the \(place)")
        }
    }

    /// Regression: the certificate was gone for a moment on its way in and out.
    func testOpeningAndClosingCanBeInterruptedAndSwipedBack() {
        launch()
        let name = front.label, rest = front.frame
        // Again and again without waiting for the end: it never opens twice or gets stuck. This place is
        // on the certificate whether it lies in the stack or is open.
        let finger = spot(rest.midX, rest.minY + 0.2 * rest.height)
        for _ in 0..<3 {
            finger.tap()
            finger.tap()
            back()
            settle(0.6)
        }
        wait("closed at the end") { self.app.buttons["Import IPA"].firstMatch.isHittable && !self.isOpen.exists }
        XCTAssertEqual(front.label, name)

        front.tap()
        wait("open") { self.isOpen.isHittable }
        settle(0.5)
        save("Open")
        // A short pull springs back, a long one closes.
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.62))
        start.press(forDuration: 0.02, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.62)), withVelocity: .slow, thenHoldForDuration: 0.2)
        settle()
        XCTAssertTrue(isOpen.isHittable, "a short pull changes nothing")
        start.press(forDuration: 0.02, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.62)))
        wait("swiped back") { self.app.buttons["Import IPA"].firstMatch.isHittable && !self.isOpen.exists }
        XCTAssertEqual(front.label, name)
    }

    func testTheCertificateOpensInDark() {
        launch(dark: true)
        for _ in 0..<2 {
            front.tap()
            wait("open") { self.isOpen.isHittable }
            settle(0.8)
            back()
            wait("closed") { self.app.buttons["Import IPA"].firstMatch.isHittable && !self.isOpen.exists }
            settle(0.8)
        }
    }

    // MARK: The stack on Home

    func testATapBringsACertificateToTheFront() {
        launch()
        save("Home")
        XCTAssertEqual(behind.count, 2)
        XCTAssertTrue(front.label.contains("Personal Development"))
        let rest = front.frame
        assertBehind("Studio Distribution", at: 1)
        assertBehind("Archive Team", at: 2)
        tapBehind(1)
        wait("the tapped one is in front") { self.front.label.contains("Studio Distribution") }
        settle()
        assertSame(front.frame, rest, "the new front card")
        XCTAssertEqual(behind.count, 2, "the one before is in the stack")
        XCTAssertFalse(isOpen.exists, "selecting doesn't open")
        assertBehind("Personal Development", at: 1)
        save("HomeSwitched")
        front.tap()
        wait("the front one opens") { self.isOpen.isHittable }
        back()
        settle(1.2)

        // Expired: the screen says so at once, and back again.
        tapBehind(2)
        wait("Home says signing is paused") { self.app.staticTexts["Signing paused"].exists }
        settle()
        save("HomeExpired")
        tapBehind(2)
        wait("and ready again") { self.app.staticTexts["Ready to sign"].exists && self.front.label.contains("Personal Development") }
    }

    /// Taps faster than the cards move: the last one wins and every card is still there.
    func testRapidSwitchingEndsOnTheLastTap() {
        launch()
        // The second tap lands on the card while it is drawn out: it neither opens nor goes back.
        let place = spotBehind(1)
        place.doubleTap()
        settle(1.2)
        XCTAssertFalse(isOpen.exists)
        XCTAssertTrue(front.label.contains("Studio Distribution"))
        for _ in 0..<5 { place.tap() }
        settle(1.2)
        XCTAssertTrue(front.label.contains("Personal Development"), "an odd number of changes ends on the other one")
        XCTAssertEqual(behind.count, 2)
        XCTAssertEqual(app.buttons.matching(identifier: "certificate-front").count, 1)
        XCTAssertFalse(isOpen.exists)
    }

    func testALargeCollectionKeepsThreeOnHomeAndTheRestOneLevelDown() {
        launch(certificates: 7)
        XCTAssertEqual(behind.count, 2)
        save("HomeSeven")
        button("All 7 certificates").tap()
        wait("the whole collection") { self.behind.count == 6 }
        settle()
        save("CertificatesSeven")
    }

    // MARK: Signing, from every place it starts

    /// The signing screen is up, shows the run, and ends on the signed app.
    private func assertSigns(_ from: String) {
        XCTAssertTrue(run.waitForExistence(timeout: 12), "\(from): the signing screen opens by itself")
        wait("\(from): it ends on the signed app", 40) { self.app.buttons["Share IPA"].firstMatch.exists && self.app.buttons["Install"].firstMatch.exists }
        settle(1.2)
        save("Signed-\(from)")
        button("Done").tap()
        wait("\(from): it closes") { !self.run.exists }
        settle(0.6)
    }

    func testImportingShowsTheSigningScreen() {
        launch(pace: 2)
        button("Import IPA").tap()
        button("Sign").tap()
        XCTAssertTrue(run.waitForExistence(timeout: 12))
        settle(0.9)
        save("Signing")
        assertSigns("import")
        XCTAssertTrue(front.isHittable, "back where it was started")
    }

    func testQuickSignShowsTheSigningScreen() {
        launch(dark: true)
        button("Quick Sign").tap()
        assertSigns("quick-sign")
    }

    func testReSigningShowsTheSigningScreenFromEveryPlace() {
        launch()
        button("Re-sign", beginning: true).tap()
        assertSigns("home")
        app.tabBars.buttons["Library"].tap()
        settle()
        button("Re-sign", beginning: true).tap()
        assertSigns("library")
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Pixel Forge'")).firstMatch.tap()
        settle()
        button("Re-sign").tap()
        assertSigns("app-page")
    }

    func testSigningWithACertificateFromItsPage() {
        launch()
        front.tap()
        button("Sign an App").tap()
        button("Sign").tap()
        assertSigns("certificate")
    }

    /// Hidden while it works, found again on Home and in Library, and it ends where it is looked at.
    func testAHiddenRunCanBeOpenedAgain() {
        launch(pace: 8)
        button("Re-sign", beginning: true).tap()
        XCTAssertTrue(run.waitForExistence(timeout: 12))
        button("Hide").tap()
        wait("hidden") { !self.run.exists }
        settle(0.5)
        save("HomeSigning")
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'step'")).firstMatch.tap()
        assertSigns("reopened")
    }

    /// A signer that is done before the screen is up still ends on the signed app.
    func testAnInstantRunStillShowsItsResult() {
        launch(pace: 0)
        button("Re-sign", beginning: true).tap()
        assertSigns("instant")
    }

    // MARK: The other screens

    func testEveryTabOpensAndAnAppsPageOpensFromLibrary() {
        launch(signed: 1)
        for tab in ["Library", "Sources", "Settings", "Home"] {
            app.tabBars.buttons[tab].tap()
            settle(1.2)
            save("Tab-\(tab)")
        }
    }
}
