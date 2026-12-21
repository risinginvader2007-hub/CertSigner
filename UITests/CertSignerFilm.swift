import XCTest

/// The app's motion, filmed with the simulator's animations slowed down ten times: a simulator on CI draws
/// a few frames a second, which says nothing about a movement of a third of one. Only made when asked for
/// (`CertSignerFilm` in the workflow's `only`); it checks little, it is there to be looked at.
final class CertSignerFilm: AppTaps {
    override func setUp() {
        super.setUp()
        continueAfterFailure = true
    }

    override func setUpWithError() throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["CS_SLOW"] != "1", "only filmed when asked for")
    }

    func testTheStackAndItsPages() {
        launch()
        tapBehind(1)
        settle(8)
        front.tap()
        settle(11)
        back()
        settle(11)
        // Turned round half way, both ways.
        front.tap()
        settle(1.6)
        back()
        settle(10)
        tapBehind(1)
        settle(1.2)
        tapBehind(1)
        settle(9)
    }

    func testSigningFromQuickSign() {
        launch(pace: 3, dark: true)
        button("Quick Sign", beginning: true).tap()
        XCTAssertTrue(run.waitForExistence(timeout: 20))
        wait("it ends", 60) { self.app.buttons["Share IPA"].firstMatch.exists }
        settle(12)
        button("Done").tap()
        settle(8)
    }

    /// The same work in both looks, done at once and slowly, so the two can be laid beside each other.
    func testTheSameRunsInBothLooks() {
        for dark in [false, true] {
            for pace in [0.02, 4] {
                launch(pace: pace, dark: dark)
                button("Quick Sign", beginning: true).tap()
                XCTAssertTrue(run.waitForExistence(timeout: 20))
                wait("it ends", 60) { self.app.buttons["Share IPA"].firstMatch.exists }
                settle(10)
            }
        }
    }

    func testImportReviewAndAFailure() {
        launch(pace: 3, fails: true)
        button("Import IPA").tap()
        settle(8)
        button("Change the certificate for this app").tap()
        settle(8)
        button("Studio Distribution", beginning: true).tap()
        settle(8)
        button("Sign").tap()
        wait("it stops", 60) { self.app.buttons["Try Again"].firstMatch.exists }
        settle(8)
        button("Done").tap()
        settle(6)
    }

    func testLibraryAndAppearance() {
        launch(signed: 40)
        app.tabBars.buttons["Library"].tap()
        settle(5)
        let chart = app.descendants(matching: .any).matching(identifier: "library-timeline").firstMatch
        XCTAssertTrue(chart.waitForExistence(timeout: 12))
        chart.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: chart.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)), withVelocity: .slow, thenHoldForDuration: 2)
        settle(5)
        button("Soon", beginning: true).tap()
        settle(6)
        app.tabBars.buttons["Settings"].tap()
        settle(4)
        scrollTo("Appearance").tap()
        settle(8)
        button("Dark").tap()
        settle(8)
        button("Blended", beginning: true).tap()
        settle(6)
        back()
        settle(6)
    }

    /// Words and keys that others take the place of: one leaves before the next comes, everywhere.
    func testWordsTakeTurns() {
        launch(certificates: 1)
        app.tabBars.buttons["Sources"].tap()
        settle(4)
        button("Add Source").tap()
        let field = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Source address'")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        field.tap()
        field.typeText("https://lost.example.org/apps.json")
        app.buttons.matching(NSPredicate(format: "label == 'Add Source'")).allElementsBoundByIndex.last { $0.isHittable }?.tap()
        wait("it closes", 40) { !field.exists }
        settle(6)
        button("More").tap()
        button("Refresh All").tap()
        wait("one can't be refreshed", 40) { self.app.buttons["Retry"].firstMatch.exists }
        settle(8)
        app.tabBars.buttons["Settings"].tap()
        settle(8)
        button("Strict").tap()
        settle(6)
        app.tabBars.buttons["Home"].tap()
        settle(4)
        front.tap()
        settle(8)
        scrollTo("Remove Certificate").tap()
        app.alerts.buttons["Remove"].firstMatch.tap()
        settle(12)
    }

    func testSeveralSources() {
        launch()
        app.tabBars.buttons["Sources"].tap()
        settle(4)
        button("Add Source").tap()
        let field = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Source address'")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        field.tap()
        field.typeText(["https://lantern.example.org/apps.json", "https://slow.example.org/apps.json", "https://gone.example.org/apps.json", "https://meadow.example.org/apps.json"].joined(separator: "\n"))
        button("Check", beginning: true).tap()
        settle(12)
        button("Add 3 Sources").tap()
        settle(10)
    }
}
