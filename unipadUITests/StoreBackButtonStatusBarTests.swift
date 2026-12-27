//
//  StoreBackButtonStatusBarTests.swift
//  unipadUITests
//
//  With an iPad held upright, the full-size window's top safe area is shorter than
//  the status bar, and the status bar takes every touch inside its band. The rail's
//  tabs, which take the store back to the library, have to stay below that band
//  whichever way the iPad is turned, and so do the home screen's top controls and the
//  back chevron of a screen inside the settings tab.
//
//  The touch goes to a screen point, because only a touch placed on the screen is
//  taken by the status bar; a tap on the element can miss the problem.
//

import XCTest

@MainActor
final class StoreBackButtonStatusBarTests: XCTestCase {

    private static let dragHandleInset: CGFloat = 6

    private var app: XCUIApplication!

    private var home: XCUIElement { app.buttons["gearshape"] }

    override func setUpWithError() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "only an iPad gets the short safe area")
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        app = XCUIApplication()
        app.launchArguments = UITestSupport.isolatedLibraryLaunchArguments()
        app.launch()
        UITestSupport.dismissSystemAlerts()
        XCTAssertTrue(home.waitForExistence(timeout: 30), "home never appeared")
    }

    override func tearDownWithError() throws {
        guard app != nil else { return }
        // iPadOS remembers a window size per orientation, so each one is restored.
        fillScreen()
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)
        fillScreen()
    }

    private var window: XCUIElement { app.windows.firstMatch }

    /// The window stays centred while its corner is dragged, so both sides move.
    private func dragWindowCorner(to target: CGVector) {
        let frame = window.frame
        let screen = XCUIApplication(bundleIdentifier: "com.apple.springboard").coordinate(withNormalizedOffset: .zero)
        screen.withOffset(CGVector(dx: frame.maxX - Self.dragHandleInset, dy: frame.maxY - Self.dragHandleInset))
            .press(forDuration: 0.6, thenDragTo: screen.withOffset(target))
        sleep(2)
    }

    private var screenSize: CGSize { UITestSupport.screenSize }

    private func fillScreen() {
        UITestSupport.fillScreen(of: app)
    }

    func testFillScreenRestoresFullWidthWindowWithShorterHeight() {
        fillScreen()
        let screen = screenSize
        XCTAssertEqual(window.frame.size, screen)
        let frame = window.frame
        dragWindowCorner(to: CGVector(dx: frame.maxX - Self.dragHandleInset,
                                      dy: frame.maxY - 80 - Self.dragHandleInset))
        XCTAssertEqual(window.frame.width, screen.width, "the regression needs a full-width window")
        XCTAssertLessThan(window.frame.height, screen.height - 1, "the window did not get shorter")
        UITestSupport.attachScreenshot("full-width-shorter-window", to: self)
        fillScreen()
        UITestSupport.attachScreenshot("full-width-restored-window", to: self)
        XCTAssertEqual(window.frame.size, screen, "both dimensions must fill the screen")
    }

    /// Stands the iPad up in a window of the full screen: iPadOS keeps a smaller window an earlier
    /// test left behind, and the status bar does not reach one.
    private func standUp(_ orientation: UIDeviceOrientation = .portrait) {
        turn(orientation)
        fillScreen()
        XCTAssertEqual(window.frame.size, screenSize, "the upright window does not fill the screen")
    }

    private func turn(_ orientation: UIDeviceOrientation) {
        XCUIDevice.shared.orientation = orientation
        sleep(2)
    }

    /// Leaves the store through the rail's library tab, touched where a finger would.
    private func touchLibraryTab(_ name: String) {
        let tab = UITestSupport.libraryTab(in: app)
        UITestSupport.attachScreenshot("\(name)-before", to: self)
        XCTContext.runActivity(named: "touch the library tab at \(tab.frame)") { _ in
            UITestSupport.tapOnScreen(tab, in: app)
        }
        let shown = UITestSupport.waitUntilSelected(tab, timeout: 5)
        UITestSupport.attachScreenshot("\(name)-after", to: self)
        XCTAssertTrue(shown, "the library tab did not respond to a touch")
    }

    func testLibraryTabRespondsWhenStoreOpensUpright() {
        standUp()
        _ = UITestSupport.openStore(in: app, testCase: self)
        touchLibraryTab("opened-upright")
    }

    func testLibraryTabRespondsWhenStoreOpensUprightFromLandscapeRight() {
        turn(.landscapeRight)
        standUp()
        _ = UITestSupport.openStore(in: app, testCase: self)
        touchLibraryTab("opened-upright-from-right")
    }

    func testLibraryTabRespondsWhenStoreOpensUpsideDown() {
        standUp(.portraitUpsideDown)
        _ = UITestSupport.openStore(in: app, testCase: self)
        touchLibraryTab("opened-upside-down")
    }

    func testLibraryTabRespondsWhenStoreOpensUpsideDownFromLandscapeRight() {
        turn(.landscapeRight)
        standUp(.portraitUpsideDown)
        _ = UITestSupport.openStore(in: app, testCase: self)
        touchLibraryTab("opened-upside-down-from-right")
    }

    /// A resized window moves the rail down below its window controls, so the store's first row,
    /// which starts beside the rail at the window's top, is what shows any room made for the status
    /// bar. The list itself reaches under the window's top edge whatever room its rows are given.
    /// An upright iPad keeps the app's landscape layout, turning its top toward the screen's right
    /// edge.
    ///
    /// Room made for the bar fills the window down to the bar's bottom edge, so a row given that
    /// room starts at least the bar's thickness below the window's top. The full window may make
    /// that room too, so comparing with it alone cannot tell whether a shorter window still does.
    func testShorterUprightWindowDoesNotMakeRoomForTheStatusBar() {
        standUp()
        let list = UITestSupport.openStore(in: app, testCase: self)
        let firstRow = UITestSupport.storeRows(in: list).firstMatch
        let fullWindowDrop = window.frame.maxX - firstRow.frame.maxX
        let statusBar = XCUIApplication(bundleIdentifier: "com.apple.springboard").statusBars.firstMatch
        XCTAssertTrue(statusBar.waitForExistence(timeout: 5), "the upright full window shows no status bar")
        let barThickness = min(statusBar.frame.width, statusBar.frame.height)
        XCTContext.runActivity(named: "status bar \(statusBar.frame), \(barThickness)pt thick") { _ in }
        XCTAssertGreaterThan(barThickness, 0, "the status bar has no size: \(statusBar.frame)")

        for height: CGFloat in [600, 375] {
            let frame = window.frame
            dragWindowCorner(to: CGVector(dx: frame.midX + height / 2, dy: frame.maxY - Self.dragHandleInset))
            UITestSupport.attachScreenshot("upright-window-\(height)", to: self)
            XCTAssertLessThan(window.frame.width, frame.width, "the window did not shrink")
            let drop = window.frame.maxX - firstRow.frame.maxX
            XCTContext.runActivity(named: "first store row \(drop)pt below the top of \(window.frame), \(fullWindowDrop)pt in the full window") { _ in }
            XCTAssertLessThanOrEqual(drop, fullWindowDrop,
                                     "the status bar does not reach a \(window.frame) window")
            XCTAssertLessThan(drop, barThickness,
                              "the \(window.frame) window keeps room for a status bar that does not reach it")
        }
    }

    func testLibraryTabRespondsAfterTurningUprightInStore() {
        _ = UITestSupport.openStore(in: app, testCase: self)
        standUp()
        touchLibraryTab("turned-upright")
    }

    func testLibraryTabReturnsToItsPlaceAfterTurningBackToLandscape() {
        _ = UITestSupport.openStore(in: app, testCase: self)
        let landscapeFrame = UITestSupport.libraryTab(in: app).frame
        touchLibraryTab("opened-landscape")

        standUp()
        _ = UITestSupport.openStore(in: app, testCase: self)
        turn(.landscapeLeft)
        XCTAssertEqual(UITestSupport.libraryTab(in: app).frame, landscapeFrame,
                       "the rail kept the upright window's clearance after turning back")
        touchLibraryTab("turned-landscape")
    }

    // MARK: - Home screen

    func testHomeTopControlsRespondInFullUprightWindow() throws {
        standUp()
        try touchHomeTopControls("home-upright")
    }

    func testHomeTopControlsRespondInFullUpsideDownWindow() throws {
        standUp(.portraitUpsideDown)
        try touchHomeTopControls("home-upside-down")
    }

    /// Every control of the home screen, each touched where a finger would and
    /// put back the way it was.
    private func touchHomeTopControls(_ name: String) throws {
        let folders = app.buttons["main.folder.back"]
        let createFolder = app.buttons["main.folders.create"]
        touch(folders, "\(name)-folders", responds: { createFolder.waitForExistence(timeout: 5) })
        app.buttons["main.folders.all"].tap()
        let count = app.staticTexts["main.choice.count"]
        let choose = app.buttons["main.folder.choose"]
        touch(choose, "\(name)-choose", responds: { count.waitForExistence(timeout: 5) })
        touch(choose, "\(name)-choose-end", responds: { count.waitForNonExistence(timeout: 5) })

        let search = app.buttons["magnifyingglass"]
        let field = app.textFields.firstMatch
        touch(search, "\(name)-search-open", responds: { field.waitForExistence(timeout: 5) })
        touch(search, "\(name)-search-close", responds: { field.waitForNonExistence(timeout: 5) })

        touchSortMenu(name)

        let row = app.scrollViews["main.packList"].staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", " - ")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30), "the fixture library has no pack")
        row.tap()
        let bookmark = app.buttons["bookmark"]
        let bookmarked = app.buttons["bookmark.fill"]
        touch(bookmark, "\(name)-bookmark", responds: { bookmarked.waitForExistence(timeout: 5) })
        touch(bookmarked, "\(name)-bookmark-back", responds: { bookmark.waitForExistence(timeout: 5) })

        let alert = app.alerts.firstMatch
        let delete = app.buttons["trash"]
        touch(app.buttons["main.pack.more"], "\(name)-more", responds: { delete.waitForExistence(timeout: 5) })
        touch(delete, "\(name)-delete", responds: { alert.waitForExistence(timeout: 5) })
        alert.buttons["Cancel"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5), "the delete question did not close")

        let information = app.buttons["Information"]
        touch(home, "\(name)-settings", responds: { information.waitForExistence(timeout: 5) })
        let themeTitle = app.staticTexts["Theme"].firstMatch
        touch(app.buttons["Theme"], "\(name)-theme", responds: { themeTitle.waitForExistence(timeout: 5) })
        let backButton = UITestSupport.backButton(in: app)
        XCTAssertTrue(backButton.waitForExistence(timeout: 5), "the theme screen has no back chevron")
        let back = try UITestSupport.screenFrame(of: backButton, besides: themeTitle, in: app)
        XCTContext.runActivity(named: "touch the theme's back chevron at \(back), reported at \(backButton.frame)") { _ in
            UITestSupport.tapOnScreen(frame: back, in: app)
        }
        XCTAssertTrue(information.waitForExistence(timeout: 5), "the theme's back chevron did not return to settings")
        touchLibraryTab("\(name)-library")
    }

    /// Opens the sort menu and picks the method already in use, twice: each pick turns the order
    /// around, so the second puts back the order the test found.
    private func touchSortMenu(_ name: String) {
        let menu = app.buttons["main.rail.sort"]
        XCTAssertTrue(menu.waitForExistence(timeout: 5), "the sort menu is not on the home screen")
        let current = menu.value as? String ?? ""
        XCTAssertNotNil(UITestSupport.sortMethod(in: current),
                        "the sort menu does not say its method and direction: \(current)")
        var shown = current
        for pick in 1...2 {
            // The item in use reads the same as the button: its method and its direction.
            let item = app.buttons.matching(NSPredicate(format: "label == %@", shown)).firstMatch
            touch(menu, "\(name)-sort-menu-\(pick)", responds: { item.waitForExistence(timeout: 5) })
            item.tap()
            XCTAssertTrue(item.waitForNonExistence(timeout: 5), "the sort menu did not close")
            shown = UITestSupport.sortValueTurnedAround(shown)
            XCTAssertEqual(menu.value as? String, shown, "picking the method in use did not turn the order around")
        }
    }

    /// How far below the window's top `element` starts. The app keeps its landscape layout on an
    /// upright iPad, so its top is the screen's left or right edge, whichever is nearer.
    private func depthBelowWindowTop(_ element: XCUIElement) -> CGFloat {
        min(window.frame.maxX - element.frame.maxX, element.frame.minX - window.frame.minX)
    }

    private func touch(_ element: XCUIElement, _ name: String, responds: () -> Bool) {
        XCTAssertTrue(element.waitForExistence(timeout: 10), "\(name): the control is not on screen")
        UITestSupport.attachScreenshot("\(name)-before", to: self)
        XCTContext.runActivity(named: "touch \(name) at \(element.frame), \(depthBelowWindowTop(element))pt below the window's top") { _ in
            UITestSupport.tapOnScreen(element, in: app)
        }
        let responded = responds()
        UITestSupport.attachScreenshot("\(name)-after", to: self)
        XCTAssertTrue(responded, "\(name): the control did not respond to a touch")
    }
}
