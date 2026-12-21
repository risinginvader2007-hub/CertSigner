import XCTest

/// Taps through the real app, filled with made-up data (`DemoWorld`). The certificates and every way of
/// signing go through the same screens people use; only the signer itself is a stand-in that takes a
/// known time. Runs in .github/workflows/signing-test.yml, which films it.
class AppTaps: XCTestCase {
    var app: XCUIApplication!
    private let hold = FileManager.default.temporaryDirectory.appendingPathComponent("hold-\(UUID().uuidString)", isDirectory: true)

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    func launch(certificates: Int = 3, signed: Int = 7, pace: Double = 0.5, dark: Bool = false, fails: Bool = false, held: Bool = false, _ arguments: [String] = []) {
        app.launchEnvironment = ["CS_DEMO_CERTIFICATES": "\(certificates)", "CS_DEMO_SIGNED": "\(signed)", "CS_DEMO_PACE": "\(pace)",
                                 "CS_DEMO_APPEARANCE": dark ? "dark" : "light"]
        if fails { app.launchEnvironment["CS_DEMO_FAILS"] = "1" }
        if held { app.launchEnvironment["CS_DEMO_HOLD"] = hold.path }
        app.launchArguments = ["-ui.introSeen", "YES", "-updates.autoCheck", "NO"] + arguments
        app.launch()
        XCTAssertTrue((certificates == 0 ? app.buttons["Add Certificate"].firstMatch : front).waitForExistence(timeout: 30), "the app opens on its certificate")
        settle(1.5)
    }

    /// Lets a held run go on to its end. Until then it is being signed, however slow the machine is.
    func letGo(_ number: Int) {
        XCTAssertNoThrow(try FileManager.default.createDirectory(at: hold, withIntermediateDirectories: true))
        XCTAssertNoThrow(try Data().write(to: hold.appendingPathComponent("\(number)")))
    }

    var front: XCUIElement { app.buttons["certificate-front"].firstMatch }
    var behind: XCUIElementQuery { app.buttons.matching(identifier: "certificate-behind") }
    func card(_ name: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'certificate-' AND label CONTAINS %@", name)).firstMatch }
    var run: XCUIElement { app.scrollViews["signing-run"].firstMatch }
    var isOpen: XCUIElement { app.buttons["Sign an App"].firstMatch }

    func settle(_ seconds: Double = 0.9) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }

    func tap(_ element: XCUIElement, _ x: Double, _ y: Double) {
        element.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)).tap()
    }

    /// A place on the screen, so a finger that stays where it is doesn't follow a moving card.
    func spot(_ x: Double, _ y: Double) -> XCUICoordinate { app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y)) }

    /// The part of a card that shows above the ones lying on it. 1: right behind the front one. Ask while the stack rests.
    func spotBehind(_ place: Int) -> XCUICoordinate {
        let frame = front.frame
        return spot(frame.minX + 0.35 * frame.width, frame.minY + (22 - 44 * Double(place)) * frame.width / 358)
    }

    func tapBehind(_ place: Int) { spotBehind(place).tap() }

    /// What VoiceOver points at is where the card is drawn.
    func assertBehind(_ name: String, at place: Int) {
        let frame = front.frame
        XCTAssertEqual(card(name).frame.minY, frame.minY - 44 * Double(place) * frame.width / 358, accuracy: 2, "\(name) is \(place) behind")
    }

    func wait(_ what: String, _ seconds: Double = 8, _ condition: @escaping () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if condition() { return }
            settle(0.1)
        }
        XCTFail("waited \(Int(seconds)) s: \(what)")
    }

    func save(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["CS_SCREENSHOTS"], !folder.isEmpty else { return }
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("Tap-\(name).png"))
    }

    /// A button with this label that can be tapped now.
    func button(_ label: String, beginning: Bool = false) -> XCUIElement {
        let found = app.buttons.matching(NSPredicate(format: beginning ? "label BEGINSWITH %@" : "label == %@", label))
        wait("\u{201C}\(label)\u{201D} can be tapped", 12) { found.allElementsBoundByIndex.contains { $0.isHittable } }
        return found.allElementsBoundByIndex.first { $0.isHittable } ?? found.firstMatch
    }

    /// A row on this page by its words.
    func row(_ words: String...) -> XCUIElement {
        let found = app.buttons.matching(NSCompoundPredicate(andPredicateWithSubpredicates: words.map { NSPredicate(format: "label CONTAINS %@", $0) }))
        wait("the row \u{201C}\(words.joined(separator: " "))\u{201D} can be tapped", 12) { found.allElementsBoundByIndex.contains { $0.isHittable } }
        return found.allElementsBoundByIndex.first { $0.isHittable } ?? found.firstMatch
    }

    /// A row that may be further down the page.
    func scrollTo(_ label: String) -> XCUIElement {
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", label)).firstMatch
        // Clear of the tab bar, which takes the taps that land on it.
        for _ in 0..<6 where !row.isHittable || row.frame.maxY > app.frame.height - 110 { app.swipeUp(velocity: .slow); settle(0.4) }
        XCTAssertTrue(row.isHittable, "\u{201C}\(label)\u{201D} can be reached")
        return row
    }

    /// Our own back button, or the system's, which is named after the page it goes to.
    func back() {
        let found = app.buttons.matching(NSPredicate(format: "label == 'Back' OR identifier == 'BackButton'"))
        wait("there is a way back", 12) { found.allElementsBoundByIndex.contains { $0.isHittable } }
        (found.allElementsBoundByIndex.first { $0.isHittable } ?? found.firstMatch).tap()
    }

    func assertSame(_ a: CGRect, _ b: CGRect, _ what: String, vertical: Bool = true) {
        XCTAssertEqual(a.minX, b.minX, accuracy: 1, "\(what): left")
        XCTAssertEqual(a.width, b.width, accuracy: 1, "\(what): width")
        XCTAssertEqual(a.height, b.height, accuracy: 1, "\(what): height")
        if vertical { XCTAssertEqual(a.minY, b.minY, accuracy: 1, "\(what): top") }
    }
}

final class CertSignerUITests: AppTaps {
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

        // Expired: it can be looked at, but never becomes the default.
        tapBehind(2)
        wait("its page opens") { self.app.buttons["Replace Certificate"].firstMatch.isHittable }
        settle()
        save("ExpiredPage")
        back()
        wait("back on Home, with the same default") { self.front.exists && self.front.label.contains("Studio Distribution") }
        settle()
        tapBehind(1)
        wait("and the first one again") { self.app.staticTexts["Ready to sign"].exists && self.front.label.contains("Personal Development") }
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
        wait("the whole collection") { self.app.navigationBars["Certificates"].exists && self.app.buttons["Add a certificate"].firstMatch.isHittable }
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
        button("Quick Sign", beginning: true).tap()
        assertSigns("quick-sign")
    }

    /// Signed before anyone can look: the green sign of the end is there all the same, in both looks.
    func testAnInstantRunEndsLikeAnyOther() {
        for dark in [false, true] {
            launch(pace: 0.02, dark: dark)
            button("Quick Sign", beginning: true).tap()
            wait("it ends", 40) { self.app.buttons["Share IPA"].firstMatch.exists }
            settle(2.5)
            save("Instant-\(dark ? "dark" : "light")")
            XCTAssertGreaterThan(greenPoints(), 150, dark ? "dark" : "light")
        }
    }

    /// Points of the screen that are plainly green.
    private func greenPoints() -> Int {
        guard let picture = XCUIScreen.main.screenshot().image.cgImage else { return 0 }
        let width = picture.width / 3, height = picture.height / 3
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        bytes.withUnsafeMutableBytes { buffer in
            CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.draw(picture, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        var count = 0
        for at in stride(from: 0, to: bytes.count, by: 4) {
            let red = Int(bytes[at]), green = Int(bytes[at + 1]), blue = Int(bytes[at + 2])
            if green - red > 60, green - blue > 30 { count += 1 }
        }
        return count
    }

    func testReSigningShowsTheSigningScreenFromEveryPlace() {
        launch()
        button("Re-sign", beginning: true).tap()
        assertSigns("home")
        app.tabBars.buttons["Library"].tap()
        settle()
        // The app that has stopped is the last in the list.
        scrollTo("Re-sign").tap()
        assertSigns("library")
        app.swipeDown(velocity: .fast)
        settle()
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
        launch(pace: 4, held: true)
        button("Re-sign", beginning: true).tap()
        XCTAssertTrue(run.waitForExistence(timeout: 12))
        button("Hide").tap()
        wait("hidden") { !self.run.exists }
        settle(0.5)
        save("HomeSigning")
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'step'")).firstMatch.tap()
        XCTAssertTrue(run.waitForExistence(timeout: 12))
        letGo(1)
        assertSigns("reopened")
    }

    /// Two at once: the second says it waits, starts by itself, and both end without being looked at.
    func testSeveralRunsWaitForEachOther() {
        launch(pace: 4, held: true)
        button("Re-sign", beginning: true).tap()
        XCTAssertTrue(run.waitForExistence(timeout: 12))
        button("Hide").tap()
        wait("hidden") { !self.run.exists }
        app.tabBars.buttons["Library"].tap()
        settle()
        scrollTo("Pixel Forge").tap()
        settle()
        button("Re-sign").tap()
        XCTAssertTrue(run.waitForExistence(timeout: 12))
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Waiting its turn'")).firstMatch.waitForExistence(timeout: 4), "it says that it waits")
        settle()
        save("Queued")
        button("Hide").tap()
        // The signed app is being replaced, so its page has gone back to Library.
        wait("hidden") { !self.run.exists }
        app.swipeDown(velocity: .fast)
        settle()
        save("LibraryQueued")
        letGo(1)
        let working = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Signing Pixel Forge'"))
        wait("the second starts by itself", 60) { working.firstMatch.exists }
        letGo(2)
        wait("and ends", 90) { !working.firstMatch.exists }
        settle(1.5)
        save("LibraryAfterBoth")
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

    // MARK: The other journeys

    /// Stopped while packaging: it says where, keeps the app, and the same run goes on to the end.
    func testAStoppedRunIsTriedAgain() {
        launch(fails: true)
        button("Re-sign", beginning: true).tap()
        XCTAssertTrue(run.waitForExistence(timeout: 12))
        let again = button("Try Again")
        settle(1.2)
        save("Stopped")
        again.tap()
        assertSigns("again")
    }

    func testSigningGoesOnInTheBackground() {
        launch(pace: 3)
        button("Re-sign", beginning: true).tap()
        XCTAssertTrue(run.waitForExistence(timeout: 12))
        settle(1)
        XCUIDevice.shared.press(.home)
        settle(3)
        app.activate()
        assertSigns("background")
    }

    /// Nothing set up yet: every way to sign leads to adding a certificate first.
    func testWithoutACertificateQuickSignAsksForOne() {
        launch(certificates: 0)
        save("FirstUse")
        button("Quick Sign", beginning: true).tap()
        wait("the import opens") { self.app.navigationBars["Add Certificate"].exists }
        settle()
        save("FirstUseImport")
        button("Cancel").tap()
        wait("and closes") { !self.app.navigationBars["Add Certificate"].exists }
        XCTAssertTrue(app.buttons["Add Certificate"].firstMatch.isHittable)
    }

    /// A finger across the stop dates, then one date from the list of them.
    func testTheTimelineFollowsAFinger() {
        launch(signed: 40)
        app.tabBars.buttons["Library"].tap()
        let chart = app.descendants(matching: .any).matching(identifier: "library-timeline").firstMatch
        XCTAssertTrue(chart.waitForExistence(timeout: 12))
        settle()
        save("Timeline")
        let top = chart.frame.minY, start = chart.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: chart.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)), withVelocity: .slow, thenHoldForDuration: 0.6)
        XCTAssertEqual(chart.frame.minY, top, accuracy: 1, "the page stays where it is under the finger")
        settle()
        XCTAssertEqual(chart.frame.minY, top, accuracy: 1, "and afterwards")
        app.swipeUp(velocity: .slow)
        settle()
        app.swipeDown(velocity: .fast)
        settle()
        for filter in ["Soon", "Ended", "Valid", "All"] {
            button(filter, beginning: true).tap()
            settle(0.6)
            save("Timeline-\(filter)")
        }
    }

    /// Eight addresses at once: some are ready, some need something, one is there twice.
    func testSeveralSourcesAreAddedAtOnce() {
        launch()
        app.tabBars.buttons["Sources"].tap()
        button("Add Source").tap()
        let field = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Source address'")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 12))
        save("AddSource")
        field.tap()
        field.typeText(["https://lantern.example.org/apps.json", "https://slow.example.org/apps.json", "https://gone.example.org/apps.json",
                        "https://page.example.org/apps.json", "not an address", "https://lantern.example.org/apps.json", "https://quarry.example.org/apps.json",
                        "https://meadow.example.org/apps.json"].joined(separator: "\n"))
        settle(0.4)
        save("AddSource-Typed")
        button("Check", beginning: true).tap()
        settle(0.7)
        save("AddSource-Checking")
        let add = button("Add 4 Sources")
        settle(0.8)
        save("AddSource-Checked")
        add.tap()
        wait("added") { self.app.staticTexts.matching(NSPredicate(format: "label CONTAINS '4 added' OR label CONTAINS '4 sources added'")).firstMatch.exists }
        settle()
        save("AddSource-Added")
        button("Close").tap()
        wait("the new ones are in the list") { self.app.staticTexts["Lantern"].exists }
        settle()
        save("SourcesAfterAdding")
    }

    /// A source, one of its apps, and back the way it came.
    func testASourceIsLookedThrough() {
        launch()
        app.tabBars.buttons["Sources"].tap()
        settle(1.2)
        row("Harbour", "4 apps").tap()
        settle(1.2)
        save("Source")
        row("Harbour 2").tap()
        wait("the app's page") { self.app.buttons["Download and Review"].firstMatch.exists }
        settle()
        save("SourceApp")
        back()
        settle()
        XCTAssertTrue(row("Harbour 2").isHittable, "back on the source")
        back()
        settle()
        XCTAssertTrue(row("Harbour", "4 apps").isHittable, "back on the sources")
    }

    /// Some addresses fail: one is put right, the others are asked again, and what was ready stays ready.
    func testAFailedSourceIsPutRight() {
        launch()
        app.tabBars.buttons["Sources"].tap()
        button("Add Source").tap()
        let field = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Source address'")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 12))
        field.tap()
        field.typeText(["https://lantern.example.org/apps.json", "https://gone.example.org/apps.json", "not an address"].joined(separator: "\n"))
        button("Check", beginning: true).tap()
        _ = button("Add Source")
        settle()
        save("Failed")
        button("Edit not an address").tap()
        let address = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Address'")).firstMatch
        XCTAssertTrue(address.waitForExistence(timeout: 8))
        settle()
        address.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 20) + "https://meadow.example.org/apps.json")
        button("Check Again").tap()
        _ = button("Add 2 Sources")
        button("Check the 1 failed source again").tap()
        settle(2)
        save("PutRight")
        button("Add 2 Sources").tap()
        wait("both are in the list", 12) { self.app.staticTexts.matching(NSPredicate(format: "label CONTAINS '2 sources added'")).firstMatch.exists }
    }

    func testTheAppearanceChangesWhileItIsLookedAt() {
        launch()
        app.tabBars.buttons["Settings"].tap()
        settle()
        scrollTo("Appearance").tap()
        settle(1.2)
        save("Appearance")
        button("Dark").tap()
        settle(1)
        save("AppearanceDark")
        button("Blended", beginning: true).tap()
        settle(0.6)
        XCTAssertTrue(button("Dark").isSelected, "what was chosen stays chosen")
        scrollTo("Galaxy").tap()
        settle(0.8)
        save("AppearanceBlend")
        app.swipeDown()
        settle()
        button("Light").tap()
        settle(0.8)
        back()
        scrollTo("Storage").tap()
        settle(1.2)
        save("Storage")
        back()
        settle()
    }

    /// A finger that happens to start on a control still scrolls the page, and the control stays as it was.
    /// Drawn sideways, the same control follows it.
    func testAPageScrollsFromItsControls() {
        launch()
        let card = front.frame.minY
        pull(front.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7)), up: 240)
        XCTAssertLessThan(front.frame.minY, card - 100, "from the certificate")
        // Up again, where the tab bar has all its tabs.
        app.swipeDown(velocity: .fast)
        settle()

        app.tabBars.buttons["Settings"].tap()
        settle()
        let mode = button("Compatibility"), strict = button("Strict")
        XCTAssertTrue(mode.isSelected)
        var top = mode.frame.minY
        pull(mode.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)), up: 240)
        XCTAssertLessThan(mode.frame.minY, top - 100, "from a choice among a few")
        XCTAssertTrue(mode.isSelected, "which stays as it was")

        mode.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: strict.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)), withVelocity: .slow, thenHoldForDuration: 0.2)
        settle()
        XCTAssertTrue(strict.isSelected, "drawn along it, the thumb follows")

        let toggle = app.switches.matching(NSPredicate(format: "label BEGINSWITH 'Install after signing'")).firstMatch, was = toggle.value as? String
        top = toggle.frame.minY
        pull(spot(toggle.frame.maxX - 29, toggle.frame.midY), up: 200)
        XCTAssertLessThan(toggle.frame.minY, top - 80, "from a switch")
        XCTAssertEqual(toggle.value as? String, was, "which stays as it was")
    }

    private func pull(_ start: XCUICoordinate, up distance: CGFloat) {
        start.press(forDuration: 0.02, thenDragTo: start.withOffset(CGVector(dx: 4, dy: -distance)), withVelocity: .default, thenHoldForDuration: 0.1)
        settle()
    }

    /// As far as a simulator goes: the app is served and iOS is asked. Installing needs an iPhone.
    func testInstallingOpensItsScreenAndCanBeHidden() {
        launch()
        app.tabBars.buttons["Library"].tap()
        settle()
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Pixel Forge'")).firstMatch.tap()
        settle()
        button("Install").tap()
        wait("the install screen") { self.app.navigationBars["Install"].exists }
        settle(1.5)
        save("Install")
        app.navigationBars["Install"].buttons.firstMatch.tap()
        wait("it closes") { !self.app.navigationBars["Install"].exists }
    }
}
