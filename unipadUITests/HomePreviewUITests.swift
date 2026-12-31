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
        expect(preview, label: "Play preview", "the mark must stop the preview")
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
        expect(preview, label: "Play preview", "coming back from play must not resume the preview")
        UITestSupport.attachScreenshot("preview-3-after-play", to: self)
    }

    @MainActor
    func testLeavingLibraryStopsPreviewOnEachTab() {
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
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        title.tap()
        let preview = app.buttons["main.pack.preview"]
        expect(preview, label: "Stop preview", "choosing a pack starts its preview")
        // A fixed 44-point button can read as 43.99999999999997 where its row starts at a fraction.
        XCTAssertGreaterThanOrEqual(preview.frame.width, 44 - 1e-9)
        XCTAssertGreaterThanOrEqual(preview.frame.height, 44 - 1e-9)
        XCTAssertLessThanOrEqual(title.frame.maxX, preview.frame.minX,
                                 "the preview button overlaps the pack title")
        UITestSupport.attachScreenshot("preview-library-before-tabs", to: self)

        for tab in [UITestSupport.storeTab(in: app), UITestSupport.settingsTab(in: app)] {
            tab.tap()
            XCTAssertTrue(UITestSupport.waitUntilSelected(tab, timeout: 5))
            XCTAssertTrue(UITestSupport.showLibrary(in: app))
            expect(preview, label: "Play preview", "leaving the library must stop its preview")
            UITestSupport.attachScreenshot("preview-library-after-tab", to: self)
            preview.tap()
            expect(preview, label: "Stop preview", "the preview can be restarted after returning")
        }
    }

    @MainActor
    func testStoreDownloadRowKeepsItsStatusWithoutAPreviewButton() {
        continueAfterFailure = false
        let orientation = XCUIDevice.shared.orientation
        defer { XCUIDevice.shared.orientation = orientation }
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication()
        app.launchArguments = UITestSupport.isolatedLibraryLaunchArguments() + [
            "-UniPadReleaseSlowDownload", "YES", "-UniPadReleaseSlowDownloadMB", "8",
        ]
        app.launch()
        defer { app.terminate() }
        UITestSupport.dismissSystemAlerts()
        XCTAssertTrue(app.buttons["gearshape"].waitForExistence(timeout: 30))
        let library = app.scrollViews["main.packList"]
        XCTAssertTrue(library.waitForExistence(timeout: 30))
        UITestSupport.searchForPack("Playback Stop Fixture", in: app)
        let title = library.staticTexts["Playback Stop Fixture"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        title.tap()
        XCTAssertTrue(app.staticTexts["main.pack.title"].waitForExistence(timeout: 5))
        // Let the selected panel's 200 ms crossfade finish before capturing a still.
        Thread.sleep(forTimeInterval: 0.3)
        UITestSupport.attachScreenshot("preview-library-selected-row", to: self)
        let store = UITestSupport.storeTab(in: app)
        store.tap()
        XCTAssertTrue(UITestSupport.waitUntilSelected(store, timeout: 5))
        let list = app.scrollViews["store.list"]
        XCTAssertTrue(list.waitForExistence(timeout: 30))
        let row = UITestSupport.storeRows(in: list)
            .containing(NSPredicate(format: "label == %@", "Downloaded Fixture")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        UITestSupport.attachScreenshot("preview-store-selected-row", to: self)
        print("Selected store accessibility tree: \(list.debugDescription)")
        let previews = list.buttons.matching(NSPredicate(format: "label IN %@", ["Play preview", "Stop preview"]))
        XCTAssertFalse(previews.firstMatch.exists,
                       "the store cannot preview packs and must keep its autoplay mark noninteractive")
        let panelTitle = app.staticTexts["store.pack.title"]
        XCTAssertTrue(panelTitle.waitForExistence(timeout: 5))
        // The whole store row selects and deselects, including its decorative autoplay mark.
        // A preview button with no action must not swallow presses in that place.
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        let deselected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: panelTitle)
        XCTAssertEqual(XCTWaiter().wait(for: [deselected], timeout: 5), .completed,
                       "the store row's autoplay mark swallowed the press instead of deselecting the row")
        row.tap()
        XCTAssertTrue(panelTitle.waitForExistence(timeout: 5))
        app.buttons["Download"].firstMatch.tap()
        let decline = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons
            .matching(NSPredicate(format: "label IN %@", ["Don't Allow", "허용 안 함"])).firstMatch
        if decline.waitForExistence(timeout: 3) { decline.tap() }
        let progress = app.descendants(matching: .any)["store.pack.progress"]
        XCTAssertTrue(progress.waitForExistence(timeout: 15))
        let downloading = UITestSupport.storeRows(in: list)
            .matching(NSPredicate(format: "label CONTAINS %@", "Downloaded Fixture")).firstMatch
        XCTAssertTrue(downloading.label.contains("%"), "the row lost the download's progress text")
        XCTAssertFalse(previews.firstMatch.exists,
                       "a running download must not offer an inactive preview button")
        UITestSupport.attachScreenshot("preview-store-downloading-row", to: self)
    }

    @MainActor
    private func expect(_ button: XCUIElement, label: String, _ message: String) {
        let reached = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND label == %@", label),
                                                object: button)
        XCTAssertEqual(XCTWaiter().wait(for: [reached], timeout: 5), .completed,
                       "\(message); the mark reads '\(button.exists ? button.label : "missing")'")
    }
}
