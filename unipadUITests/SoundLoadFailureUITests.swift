import XCTest

/// What the play screen says about sound files that will not play, on staged packs whose one
/// unreadable sound is an empty file.
final class SoundLoadFailureUITests: XCTestCase {
    private func launch(_ library: String) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = UITestSupport.englishLaunchArguments(library: library, isolated: true)
        app.launch()
        return app
    }

    private func open(_ title: String, in app: XCUIApplication) {
        XCTAssertTrue(app.buttons["gearshape"].waitForExistence(timeout: 30))
        let card = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 30), "\(title) was not staged")
        card.tap()
        let play = app.buttons["Play"].firstMatch
        if play.waitForExistence(timeout: 5) { play.tap() } else { card.tap() }
    }

    private func element(_ id: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func checkDetails(in app: XCUIApplication, step: String) {
        app.buttons["line.3.horizontal"].tap()
        let details = app.buttons["soundLoadDetailsButton"]
        XCTAssertTrue(details.waitForExistence(timeout: 10))
        details.tap()
        let file = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "empty.wav")).firstMatch
        XCTAssertTrue(file.waitForExistence(timeout: 10), "the file is not named")
        let reason = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Can't read the file")).firstMatch
        XCTAssertTrue(reason.exists, "the reason is not given")
        XCTAssertFalse(app.navigationBars["Details"].exists, "details belong in the play menu")
        UITestSupport.attachScreenshot("\(step)-details", to: self)
    }

    @MainActor
    func testAPartlyReadablePackKeepsPlayingAndListsFailedFilesInItsMenu() {
        let app = launch("sound-partial")
        defer { app.terminate() }
        open("Partial Sound Fixture", in: app)
        XCTAssertTrue(element("soundPreparationFailure", in: app).waitForExistence(timeout: 20))
        XCTAssertTrue(app.otherElements["playPadGrid"].exists)
        XCTAssertFalse(app.alerts.firstMatch.exists, "failure must not interrupt playing")
        UITestSupport.attachScreenshot("01-playing-with-failure", to: self)
        checkDetails(in: app, step: "02")
        app.buttons["soundLoadDetailsBack"].tap()
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["line.3.horizontal"].waitForExistence(timeout: 10))
        XCTAssertTrue(element("soundPreparationFailure", in: app).exists, "file failures persist after details close")
        XCTAssertTrue(app.otherElements["playPadGrid"].exists)
        UITestSupport.attachScreenshot("03-after-details", to: self)
    }

    @MainActor
    func testAPackWithNoReadableSoundKeepsItsPadsAndConfirmsBeforeLoadingAgain() {
        let app = launch("sound-none")
        defer { app.terminate() }
        open("No Sound Fixture", in: app)
        let failure = element("soundPreparationFailure", in: app)
        XCTAssertTrue(failure.waitForExistence(timeout: 20))
        XCTAssertTrue(app.otherElements["playPadGrid"].exists)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        UITestSupport.attachScreenshot("01-all-sounds-failed", to: self)
        checkDetails(in: app, step: "02")
        app.buttons["soundLoadRetryButton"].tap()
        XCTAssertTrue(app.buttons["soundLoadConfirmReload"].waitForExistence(timeout: 10))
        UITestSupport.attachScreenshot("03-reload-confirmation", to: self)
        app.buttons["soundLoadCancelReload"].tap()
        XCTAssertTrue(app.buttons["soundLoadRetryButton"].waitForExistence(timeout: 10))
        app.buttons["soundLoadRetryButton"].tap()
        app.buttons["soundLoadConfirmReload"].tap()
        XCTAssertTrue(app.buttons["line.3.horizontal"].waitForExistence(timeout: 20))
        XCTAssertTrue(failure.waitForExistence(timeout: 20), "the same unreadable file still fails")
        XCTAssertTrue(app.otherElements["playPadGrid"].exists)
        UITestSupport.attachScreenshot("04-after-reload", to: self)
        app.buttons["line.3.horizontal"].tap()
        app.buttons["Quit"].tap()
        XCTAssertTrue(app.buttons["gearshape"].waitForExistence(timeout: 10))
    }
}
