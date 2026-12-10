//
//  HomeGuidingCardsTests.swift
//  unipadUITests
//
//  The home screen reaches the store and file import through the rail's icons and
//  through the two worded buttons at the end of the list. These tests make sure both
//  lead somewhere, that the icons have names, and that search, settings and rotation
//  survive around them.
//

import XCTest

final class HomeGuidingCardsTests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        app = XCUIApplication()
        app.launchArguments += UITestSupport.englishLaunchArguments()
        app.launch()
        UITestSupport.dismissSystemAlerts()
        XCTAssertTrue(home.waitForExistence(timeout: 30), "home never appeared")
    }

    override func tearDownWithError() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
    }

    private var home: XCUIElement { app.buttons["gearshape"] }
    private var backButton: XCUIElement { UITestSupport.backButton(in: app) }

    /// The rail shows search only once there is at least one pack.
    private func requireSearch() throws -> XCUIElement {
        let search = app.buttons["magnifyingglass"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 30), "the fixture must prepare a populated library")
        return search
    }

    @MainActor
    func testRailIconsAreNamedAndLargeEnough() throws {
        _ = try requireSearch()
        UITestSupport.attachScreenshot("home", to: self)
        let names = ["main.rail.library": "Library", "main.rail.store": "Store", "gearshape": "Settings",
                     "magnifyingglass": "Search", "main.rail.sort": "Sort", "main.rail.import": "Import downloaded packs"]
        for (identifier, name) in names {
            let icon = app.buttons[identifier].firstMatch
            XCTAssertTrue(icon.exists, "no \(identifier) in the rail")
            XCTAssertEqual(icon.label, name)
            XCTAssertTrue(icon.isHittable, "\(identifier) is covered")
            XCTAssertGreaterThanOrEqual(icon.frame.width, 44, "\(identifier) is too narrow")
            XCTAssertGreaterThanOrEqual(icon.frame.height, 44, "\(identifier) is too short")
        }
        XCTAssertTrue(UITestSupport.revealHomeCard(.download, in: app).isHittable, "download card is not reachable")
        XCTAssertTrue(UITestSupport.revealHomeCard(.import, in: app).isHittable, "import card is not reachable")
    }

    @MainActor
    func testRailOpensStoreAndFilePicker() throws {
        let store = UITestSupport.storeTab(in: app)
        store.tap()
        XCTAssertTrue(UITestSupport.waitUntilSelected(store, timeout: 10), "the rail did not open the store")
        XCTAssertFalse(app.buttons["main.rail.import"].exists, "the library's import stays on the store tab")
        XCTAssertTrue(UITestSupport.showLibrary(in: app), "the library tab did not come back")
        // As with the hidden library, the store's list may stay readable, but none of its packs may be reachable.
        let hiddenRows = UITestSupport.storeRows(in: app.scrollViews["store.list"])
        let rowsLeft = XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "count == 0"),
                                                                         object: hiddenRows)], timeout: 5) == .completed
        if !rowsLeft {
            let tree = XCTAttachment(string: app.debugDescription)
            tree.name = "tree-with-store-list"
            tree.lifetime = .keepAlways
            add(tree)
        }
        XCTAssertTrue(rowsLeft, "the store's packs are still reachable from the library")
        XCTAssertFalse(app.buttons["store.pack.download"].exists, "the store's panel is still reachable from the library")
        app.buttons["main.rail.import"].tap()
        let cancel = app.buttons.matching(NSPredicate(format: "label IN %@", ["Cancel", "취소"])).firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 10), "the rail did not open the file picker")
        cancel.tap()
    }

    @MainActor
    func testDownloadCardOpensStoreAndReturnsHome() throws {
        UITestSupport.revealHomeCard(.download, in: app).tap()
        XCTAssertTrue(UITestSupport.waitUntilSelected(UITestSupport.storeTab(in: app), timeout: 10),
                      "download card did not open the store")
        // The hidden library keeps its pull-to-refresh control readable (SwiftUI offers no way to
        // switch it off without rebuilding the list, which would lose its place), but none of its
        // packs may be reachable from the store.
        let hiddenRows = app.scrollViews["main.packList"].descendants(matching: .button)
        let rowsLeft = XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "count == 0"),
                                                                         object: hiddenRows)], timeout: 5) == .completed
        if !rowsLeft {
            let tree = XCTAttachment(string: app.debugDescription)
            tree.name = "tree-with-pack-list"
            tree.lifetime = .keepAlways
            add(tree)
        }
        XCTAssertTrue(rowsLeft, "the library's packs are still reachable after tapping the download card")
        XCTAssertFalse(app.buttons["main.guide.download"].exists, "the library's cards are still reachable from the store")
        XCTAssertFalse(backButton.exists, "the store tab has a back button")
        UITestSupport.attachScreenshot("store-from-card", to: self)
        XCTAssertTrue(UITestSupport.showLibrary(in: app), "the library tab did not come back")
        XCTAssertTrue(app.scrollViews["main.packList"].waitForExistence(timeout: 10), "the pack list did not come back")
    }

    @MainActor
    func testImportCardOpensFilePicker() throws {
        UITestSupport.revealHomeCard(.import, in: app).tap()
        // The picker is a system sheet; its cancel button is the one control
        // every locale and iOS version shows.
        let cancel = app.buttons.matching(NSPredicate(format: "label IN %@", ["Cancel", "취소"])).firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 10), "import card did not open the file picker")
        UITestSupport.attachScreenshot("file-picker-from-card", to: self)
        cancel.tap()
        XCTAssertTrue(home.waitForExistence(timeout: 10), "home did not come back after cancelling the picker")
    }

    @MainActor
    func testSearchStillOpensFromRail() throws {
        let search = try requireSearch()
        search.tap()
        XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 5), "search field did not open")
        UITestSupport.attachScreenshot("search-open", to: self)
        search.tap()
        XCTAssertFalse(app.textFields.firstMatch.waitForExistence(timeout: 2), "search field did not close")
    }

    @MainActor
    func testCardsStayWhenSearchFindsNothing() throws {
        try requireSearch().tap()
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "search field did not open")
        field.tap()
        // In landscape the keyboard covers the cards, so return has to put it
        // away before the cards can be reached.
        field.typeText("zz-no-such-pack-zz\n")
        let keyboardGone = NSPredicate(format: "exists == false")
        let dismissal = expectation(for: keyboardGone, evaluatedWith: app.keyboards.firstMatch)
        wait(for: [dismissal], timeout: 5)
        let card = app.buttons[UITestSupport.HomeCard.download.rawValue].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 5), "no download card when search finds nothing")
        XCTAssertTrue(app.buttons[UITestSupport.HomeCard.import.rawValue].exists, "no import card when search finds nothing")
        XCTAssertTrue(card.isHittable, "download card is covered after the keyboard went away")
        UITestSupport.attachScreenshot("search-empty", to: self)
        card.tap()
        XCTAssertTrue(UITestSupport.waitUntilSelected(UITestSupport.storeTab(in: app), timeout: 10),
                      "download card in empty search did not open the store")
    }

    @MainActor
    func testSettingsStillOpensFromHome() throws {
        XCTAssertTrue(UITestSupport.openSettings(in: app), "settings never opened")
        XCTAssertTrue(home.isSelected, "the rail does not mark settings as shown")
        XCTAssertFalse(backButton.exists, "the settings tab has a back button")
        XCTAssertTrue(UITestSupport.showLibrary(in: app), "the library tab did not come back")
    }

    @MainActor
    func testCardsSurviveRotation() throws {
        for orientation in [UIDeviceOrientation.landscapeRight, .landscapeLeft] {
            XCUIDevice.shared.orientation = orientation
            XCTAssertTrue(home.waitForExistence(timeout: 5), "home lost after rotating to \(orientation.rawValue)")
            let card = UITestSupport.revealHomeCard(.download, in: app)
            XCTAssertTrue(card.isHittable, "download card not reachable after rotating to \(orientation.rawValue)")
            UITestSupport.attachScreenshot("rotated-\(orientation.rawValue)", to: self)
        }
    }
}
