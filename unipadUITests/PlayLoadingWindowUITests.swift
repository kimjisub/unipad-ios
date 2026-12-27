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

        // The window shows only until the pads appear. Capture the whole hierarchy so that
        // its bar, frame and text all describe the same screen, even if loading then finishes.
        let deadline = Date().addingTimeInterval(60)
        var snapshot: XCUIElementSnapshot?
        var bar: XCUIElementSnapshot?
        while Date() < deadline {
            let current = try app.snapshot()
            snapshot = current
            let elements = elements(in: current)
            bar = elements.first {
                $0.elementType == .progressIndicator && $0.identifier == "packLoadingProgress"
                    && !$0.frame.isEmpty
            }
            if bar != nil || elements.contains(where: { $0.identifier == "playPadGrid" }) { break }
        }
        if let snapshot {
            let hierarchy = XCTAttachment(string: String(describing: snapshot.dictionaryRepresentation))
            hierarchy.name = "loading-hierarchy-\(language)"
            hierarchy.lifetime = .keepAlways
            add(hierarchy)
        }
        guard let snapshot, let bar else {
            XCTFail("the loading window never appeared")
            return
        }
        // The window is 280 wide around the bar; anything written above or below it is in here.
        let window = bar.frame.insetBy(dx: -24, dy: -60)
        let words = elements(in: snapshot)
            .filter { $0.elementType == .staticText && $0.frame.intersects(window) }
            .map(\.label)
        XCTAssertEqual(words, [], "the loading window says more than its bar")
        // This later image is context; the attached hierarchy above is what was inspected.
        UITestSupport.attachScreenshot("loading-\(language)", to: self)
        XCTAssertTrue(app.otherElements["playPadGrid"].waitForExistence(timeout: 120), "the pack never opened")
    }

    @MainActor
    private func elements(in snapshot: XCUIElementSnapshot) -> [XCUIElementSnapshot] {
        [snapshot] + snapshot.children.flatMap { elements(in: $0) }
    }
}
