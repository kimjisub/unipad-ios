import XCTest

/// A download whose size the server does not give turns in the store's panel and round the rail's
/// store tab, also while another tab is shown, instead of standing still; and the theme list's last
/// row comes whole above the Apply button.
final class RailDownloadMarkUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// Two pictures of `element` a moment apart differ while something in it moves.
    @MainActor
    private func moves(_ element: XCUIElement) -> Bool {
        let first = element.screenshot().pngRepresentation
        for _ in 0..<4 {
            Thread.sleep(forTimeInterval: 0.3)
            if element.screenshot().pngRepresentation != first { return true }
        }
        return false
    }

    @MainActor
    func testUnknownSizeDownloadTurnsOnEveryTab() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication()
        app.launchArguments = UITestSupport.isolatedLibraryLaunchArguments() + [
            "-UniPadReleaseSlowDownload", "YES", "-UniPadReleaseSlowDownloadMB", "8",
            "-UniPadReleaseUnknownSize", "YES",
        ]
        app.launch()
        defer { app.terminate() }
        UITestSupport.dismissSystemAlerts()
        XCTAssertTrue(app.buttons["gearshape"].waitForExistence(timeout: 30))
        let list = UITestSupport.openStore(in: app, testCase: self)
        let row = UITestSupport.storeRows(in: list)
            .containing(NSPredicate(format: "label == %@", "Downloaded Fixture")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        app.buttons["Download"].firstMatch.tap()
        let decline = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons
            .matching(NSPredicate(format: "label IN %@", ["Don't Allow", "허용 안 함"])).firstMatch
        if decline.waitForExistence(timeout: 3) { decline.tap() }

        let progress = app.descendants(matching: .any)["store.pack.progress"]
        XCTAssertTrue(progress.waitForExistence(timeout: 15), "the download did not start")
        XCTAssertEqual(progress.value as? String ?? "", "", "the test server gave the file's size")
        XCTAssertTrue(moves(progress), "the panel's ring stands still while the size is unknown")
        UITestSupport.attachScreenshot("panel-unknown-size", to: self)

        let store = UITestSupport.storeTab(in: app)
        XCTAssertTrue(UITestSupport.showLibrary(in: app), "the library tab did not come back")
        XCTAssertEqual(store.value as? String, "Downloading", "the store tab does not show the download")
        XCTAssertTrue(moves(store), "the store tab's ring stands still on the library tab")
        UITestSupport.attachScreenshot("rail-unknown-size", to: self)

        store.tap()
        XCTAssertTrue(UITestSupport.waitUntilSelected(store, timeout: 5), "the store tab did not come back")
        XCTAssertTrue(progress.waitForExistence(timeout: 5), "the download stopped on the way")
        XCTAssertTrue(moves(progress), "the panel's ring stopped after the round trip")
    }

    @MainActor
    func testLastThemeRowComesWholeAboveApply() throws {
        try assertLastThemeRowClearsApply(largeText: false)
    }

    @MainActor
    func testLastThemeRowComesWholeAboveApplyAtTextSizeCap() throws {
        try assertLastThemeRowClearsApply(largeText: true)
    }

    @MainActor
    private func assertLastThemeRowClearsApply(largeText: Bool) throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication()
        app.launchArguments = UITestSupport.isolatedLibraryLaunchArguments()
        if largeText {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL"]
        }
        app.launch()
        defer { app.terminate() }
        UITestSupport.dismissSystemAlerts()
        XCTAssertTrue(app.buttons["gearshape"].waitForExistence(timeout: 30))
        XCTAssertTrue(UITestSupport.openSettings(in: app), "settings did not open")
        app.buttons["Theme"].tap()
        let list = app.scrollViews["theme.list"]
        XCTAssertTrue(list.waitForExistence(timeout: 10), "the theme list did not open")
        // The current theme's name also appears in the library's retained info panel.
        let skin = list.staticTexts["UniPad S Skin"].firstMatch
        XCTAssertTrue(skin.waitForExistence(timeout: 10), "the theme list has no second theme")
        let apply = app.buttons["theme.apply"]
        // Choose a theme that is not the one in use; if another run left the skin applied, choose
        // Default and apply it at the end, which puts the simulator back as it was.
        skin.tap()
        var restoresDefault = false
        if !apply.waitForExistence(timeout: 3) {
            list.staticTexts["Default"].firstMatch.tap()
            restoresDefault = true
        }
        XCTAssertTrue(apply.waitForExistence(timeout: 5), "choosing a theme shows no Apply button")

        let add = list.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Add Theme")).firstMatch
        // Keep the drag inside the list, clear of Apply and the screen's system gestures.
        let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
        let end = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2))
        start.press(forDuration: 0.05, thenDragTo: end)
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertTrue(add.waitForExistence(timeout: 5), "scrolling did not reveal the last theme row")
        UITestSupport.attachScreenshot("theme-list-end-with-apply", to: self)
        XCTAssertTrue(apply.exists, "scrolling the list pressed Apply")
        XCTAssertLessThanOrEqual(add.frame.maxY, apply.frame.minY + 1,
                                 "the last theme row \(add.frame) is under Apply \(apply.frame)")
        XCTAssertTrue(add.isHittable, "the last theme row cannot be tapped")
        if restoresDefault { apply.tap() }

        UITestSupport.backButton(in: app).tap()
        XCTAssertTrue(app.buttons["Information"].waitForExistence(timeout: 10), "back did not return to settings")
        XCTAssertTrue(UITestSupport.showLibrary(in: app), "the library tab did not come back")
    }
}
