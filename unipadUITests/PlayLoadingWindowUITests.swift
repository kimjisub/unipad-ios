import XCTest

/// The window a pack opens behind is its progress bar alone: no title saying it is loading and no
/// line naming each step, in English and in Korean. A pack with a very long LED file keeps the
/// window up long enough to look at it.
final class PlayLoadingWindowUITests: XCTestCase {
    @MainActor
    func testLoadingWindowIsTheBarAlone() throws {
        try look(language: "en", locale: "en_US", play: "Play")
    }

    @MainActor
    func testLoadingWindowIsTheBarAloneInKorean() throws {
        try look(language: "ko", locale: "ko_KR", play: "재생")
    }

    @MainActor
    private func look(language: String, locale: String, play: String) throws {
        let orientation = XCUIDevice.shared.orientation
        defer { XCUIDevice.shared.orientation = orientation }
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication()
        app.launchArguments = UITestSupport.launchArguments(language: language, locale: locale,
                                                            isolated: true, themeLoading: true)
        app.launch()
        defer { app.terminate() }
        UITestSupport.dismissSystemAlerts()
        XCTAssertTrue(app.buttons["gearshape"].waitForExistence(timeout: 30), "never reached home")
        let title = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Faded - Tests")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 15), "the slow-loading fixture was not prepared")
        title.tap()
        let playButton = app.buttons[play].firstMatch
        if playButton.waitForExistence(timeout: 5) { playButton.tap() } else { title.tap() }

        // The window shows only until the pads appear, so it is looked for without waiting.
        let bar = app.progressIndicators.firstMatch
        let grid = app.otherElements["playPadGrid"]
        let deadline = Date().addingTimeInterval(60)
        var seen = false
        while !seen, !grid.exists, Date() < deadline {
            seen = bar.exists
        }
        XCTAssertTrue(seen, "the loading window never appeared")
        UITestSupport.attachScreenshot("loading-\(language)", to: self)
        // The window is 280 wide around the bar; anything written above or below it is in here.
        let window = bar.frame.insetBy(dx: -24, dy: -60)
        let words = app.staticTexts.allElementsBoundByIndex
            .filter { $0.exists && $0.frame.intersects(window) }
            .map(\.label)
        XCTAssertTrue(bar.exists, "the pack finished loading before the window could be read")
        XCTAssertEqual(words, [], "the loading window says more than its bar")
        XCTAssertTrue(app.otherElements["playPadGrid"].waitForExistence(timeout: 120), "the pack never opened")
    }
}
