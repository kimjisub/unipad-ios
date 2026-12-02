import XCTest

/// The App Store review request on the real pack list. Each launch gets its own library and history,
/// starting after two successful days, with a short minimum play time instead of two minutes unless a
/// test says otherwise. Nothing is submitted: the system's prompt is only looked at and closed.
final class ReviewRequestUITests: XCTestCase {
    private static let packTitle = "First Input Fixture"
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    override func tearDown() {
        app.terminate()
    }

    // MARK: - Steps

    private func launch(remote: String = "on", days: Int = 2, seconds: Int = 3, language: String = "en",
                        locale: String = "en_US", extra: [String] = []) {
        app.launchArguments = UITestSupport.launchArguments(
            language: language, locale: locale, library: "play-usage", isolated: true
        ) + ["-UniPadReviewRequest", remote, "-UniPadReviewDays", "\(days)", "-UniPadReviewSeconds", "\(seconds)"] + extra
        app.launch()
        XCTAssertTrue(app.buttons["gearshape"].waitForExistence(timeout: 30), "never reached home")
    }

    private var status: String {
        app.descendants(matching: .any).matching(identifier: "test.reviewRequest").firstMatch.value as? String ?? "no status"
    }

    private var requests: String { String(status.prefix { $0 != " " }) }

    /// Opens the pack, presses a pad, stays, and leaves with the menu's quit button.
    private func playAndQuit(staying seconds: TimeInterval = 4) {
        let list = app.scrollViews["main.packList"]
        let title = list.staticTexts.matching(NSPredicate(format: "label == %@", Self.packTitle)).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 10), "the isolated pack must be prepared")
        XCTAssertTrue(UITestSupport.scrollIntoView(title, in: list, app: app, maxSwipes: 20))
        // The row of a pack already selected shows its play button; a row shows it after a tap.
        let play = list.buttons.matching(NSPredicate(format: "label IN %@", ["Play", "플레이", "재생"])).firstMatch
        let grid = app.otherElements["playPadGrid"]
        for _ in 0..<3 where !grid.exists {
            if !play.isHittable { title.tap() }
            sleep(1)
            if play.isHittable { play.tap() }
            _ = grid.waitForExistence(timeout: 10)
        }
        XCTAssertTrue(grid.waitForExistence(timeout: 20), "pad grid never appeared")
        sleep(1)
        grid.coordinate(withNormalizedOffset: CGVector(dx: 3.5 / 8, dy: 3.5 / 8)).tap()
        Thread.sleep(forTimeInterval: seconds)
        app.buttons["line.3.horizontal"].tap()
        let quit = app.buttons["rectangle.portrait.and.arrow.right"]
        XCTAssertTrue(quit.waitForExistence(timeout: 5))
        quit.tap()
    }

    private func waitForStatus(containing text: String, timeout: TimeInterval = 10) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if status.contains(text) { return true }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return status.contains(text)
    }

    private func expectNoRequest(_ message: String, file: StaticString = #filePath, line: UInt = #line) {
        Thread.sleep(forTimeInterval: 5)
        XCTAssertEqual(requests, "requests=0", "\(message): \(status)", file: file, line: line)
    }

    private func shot(_ label: String) {
        UITestSupport.attachScreenshot("\(name)-\(label)", to: self)
    }

    /// The system decides whether to show its prompt, so a missing one is not a failure. Another process
    /// draws it out of the app's reach, so its lower button is tapped by place; the app has nothing there.
    private func closePrompt(buttonAt height: CGFloat = 0.755) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: height)).tap()
        sleep(2)
    }

    // MARK: - iPhone

    func testRestingOnTheListAsksOnceAndPlayingGoesOn() throws {
        try XCTSkipIf(UITestSupport.isPad, "only an iPhone asks")
        launch()
        playAndQuit()
        XCTAssertTrue(waitForStatus(containing: "chance=resting"), status)
        XCTAssertTrue(waitForStatus(containing: "requests=1"), status)
        sleep(10)
        shot("prompt")
        XCTAssertTrue(status.contains("days=0"), status)
        closePrompt()
        shot("prompt-closed")
        playAndQuit()
        Thread.sleep(forTimeInterval: 5)
        XCTAssertEqual(requests, "requests=1", "asked again: \(status)")
        shot("after-second-performance")
    }

    func testTheRealTwoMinutes() throws {
        try XCTSkipIf(UITestSupport.isPad, "only an iPhone asks")
        launch(seconds: 0)
        playAndQuit(staying: 100)
        expectNoRequest("100 s counted")
        XCTAssertTrue(status.contains("days=2"), status)
        playAndQuit(staying: 123)
        XCTAssertTrue(waitForStatus(containing: "requests=1"), status)
        sleep(10)
        shot("prompt")
    }

    func testAnythingElseThanRestingDropsTheChance() throws {
        try XCTSkipIf(UITestSupport.isPad, "only an iPhone asks")
        launch()
        let list = app.scrollViews["main.packList"]
        let interruptions: [(String, () -> Void)] = [
            ("pack row", { list.staticTexts[Self.packTitle].tap() }),
            ("scroll", { list.swipeUp() }),
            ("settings", {
                self.app.buttons["gearshape"].tap()
                Thread.sleep(forTimeInterval: 3)
                UITestSupport.tapBack(in: self.app)
            }),
            ("other app", {
                XCUIDevice.shared.press(.home)
                Thread.sleep(forTimeInterval: 2)
                self.app.activate()
            }),
        ]
        for (name, interrupt) in interruptions {
            playAndQuit()
            XCTAssertTrue(waitForStatus(containing: "chance=resting"), "\(name): \(status)")
            interrupt()
            expectNoRequest(name)
            XCTAssertTrue(status.contains("days=3"), "\(name): \(status)")
            shot(name)
        }
    }

    func testWithoutAFreshOnValueNothingChanges() throws {
        try XCTSkipIf(UITestSupport.isPad, "only an iPhone asks")
        for remote in ["off", "missing", "stale"] {
            launch(remote: remote)
            playAndQuit()
            XCTAssertTrue(app.buttons["gearshape"].waitForExistence(timeout: 10))
            XCTAssertTrue(waitForStatus(containing: "days=3"), status)
            XCTAssertTrue(status.contains("chance=none"), "\(remote): \(status)")
            expectNoRequest(remote)
            shot(remote)
            app.terminate()
        }
    }

    /// The prompt as Korean users see it, and over the list at the largest text size, which the app's cap
    /// keeps on the screen: its lower button can be tapped, and the list takes taps again after it.
    func testPromptInKoreanAndAtTheLargestText() throws {
        try XCTSkipIf(UITestSupport.isPad, "only an iPhone asks")
        let largest = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        for (name, extra, buttonHeight) in [("korean", [], 0.755), ("korean-largest", largest, 0.873)] {
            launch(language: "ko", locale: "ko_KR", extra: extra)
            playAndQuit()
            XCTAssertTrue(waitForStatus(containing: "requests=1"), "\(name): \(status)")
            sleep(10)
            shot(name)
            // The prompt is modal: without it this tap would open the settings.
            app.buttons["gearshape"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            sleep(2)
            XCTAssertTrue(app.buttons["gearshape"].exists, "\(name): no prompt over the list")
            shot("\(name)-tapped-outside")
            closePrompt(buttonAt: buttonHeight)
            shot("\(name)-closed")
            playAndQuit()
            XCTAssertTrue(app.buttons["gearshape"].waitForExistence(timeout: 10), "\(name): never back on the list")
            // Longer than the wait on the list that comes before a request.
            Thread.sleep(forTimeInterval: 5)
            XCTAssertEqual(requests, "requests=1", "\(name): asked again: \(status)")
            shot("\(name)-after-second-performance")
            app.terminate()
        }
    }

    // MARK: - iPad

    func testAniPadNeverAsks() throws {
        try XCTSkipUnless(UITestSupport.isPad, "an iPad is needed")
        launch()
        playAndQuit()
        XCTAssertTrue(app.buttons["gearshape"].waitForExistence(timeout: 10))
        expectNoRequest("iPad")
        XCTAssertTrue(status.contains("days=0") && status.contains("chance=none"), status)
        shot("list")
    }
}
