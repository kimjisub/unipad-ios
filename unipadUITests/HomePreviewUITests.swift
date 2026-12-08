import XCTest

/// Choosing a pack plays the start of its autoplay. The chosen row's mark stops and restarts it, and
/// opening play ends it for good.
final class HomePreviewUITests: XCTestCase {
    @MainActor
    func testChoosingAPackPreviewsItUntilPlayOpens() {
        continueAfterFailure = false
        let orientation = XCUIDevice.shared.orientation
        defer { XCUIDevice.shared.orientation = orientation }
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication()
        app.launchArguments = UITestSupport.isolatedLibraryLaunchArguments()
        app.launch()
        defer { app.terminate() }
        UITestSupport.dismissSystemAlerts()
        let list = app.scrollViews["main.packList"]
        XCTAssertTrue(list.waitForExistence(timeout: 30))
        UITestSupport.searchForPack("Playback Stop Fixture", in: app)
        let title = list.staticTexts["Playback Stop Fixture"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 10), "the Playback Stop fixture was not prepared")
        let preview = app.buttons["main.pack.preview"]
        XCTAssertFalse(preview.exists, "only the chosen pack's mark is a button")

        title.tap()
        // The fixture's autoplay lasts 20 seconds, so it is still playing at every check below.
        expect(preview, label: "Stop preview", "choosing the pack must start its preview")
        UITestSupport.attachScreenshot("preview-1-listening", to: self)
        preview.tap()
        expect(preview, label: "Listen again", "the mark must stop the preview")
        UITestSupport.attachScreenshot("preview-2-stopped", to: self)
        preview.tap()
        expect(preview, label: "Stop preview", "the mark must start the preview again")

        let play = app.buttons["Play"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 5))
        play.tap()
        let menu = app.buttons["line.3.horizontal"]
        XCTAssertTrue(menu.waitForExistence(timeout: 30), "the play screen never became ready")
        menu.tap()
        let exit = app.buttons["rectangle.portrait.and.arrow.right"]
        XCTAssertTrue(exit.waitForExistence(timeout: 5))
        exit.tap()
        XCTAssertTrue(UITestSupport.waitUntilHittable(title, timeout: 15), "the main screen did not come back")
        expect(preview, label: "Listen again", "coming back from play must not resume the preview")
        UITestSupport.attachScreenshot("preview-3-after-play", to: self)
    }

    @MainActor
    private func expect(_ button: XCUIElement, label: String, _ message: String) {
        let reached = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND label == %@", label),
                                                object: button)
        XCTAssertEqual(XCTWaiter().wait(for: [reached], timeout: 5), .completed,
                       "\(message); the mark reads '\(button.exists ? button.label : "missing")'")
    }
}
