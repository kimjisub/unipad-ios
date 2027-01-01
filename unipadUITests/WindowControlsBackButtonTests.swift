//
//  WindowControlsBackButtonTests.swift
//  unipadUITests
//
//  In a shrunk iPad window the system draws its window controls over the top
//  left corner. The rail keeps its tabs below them, and the screens inside the
//  settings tab (Theme, the licenses) put their back chevron right of the rail,
//  clear of them: a touch on the chevron has to reach it, not the controls.
//
//  These windows are small enough that accessibility reports the chevron in the
//  window's own coordinates, and they keep the app's landscape layout when the
//  iPad is held upright, so the tests convert that position to a screen point
//  by hand and touch it through SpringBoard.
//

import XCTest

@MainActor
final class WindowControlsBackButtonTests: XCTestCase {

    /// The system stops a window at 375pt wide; asking for less gets the narrowest one.
    private static let narrowWidth: CGFloat = 250
    private static let mediumWidth: CGFloat = 800
    private static let dragHandleInset: CGFloat = 6
    /// The system reports the window controls this wide from the window's corner.
    private static let controlsWidth: CGFloat = 54
    /// A finger lands anywhere on the chevron, whose glyph is 12.5pt wide.
    private static let chevronTouches: [(edge: String, offset: CGFloat)] = [("left edge", -6), ("middle", 0), ("right edge", 6)]

    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private var app: XCUIApplication!

    private var screenOrigin: XCUICoordinate { springboard.coordinate(withNormalizedOffset: .zero) }
    private var window: XCUIElement { app.windows.firstMatch }
    private var home: XCUIElement { app.buttons["gearshape"] }
    private var settings: XCUIElement { app.buttons["Information"] }
    private var backButton: XCUIElement { UITestSupport.backButton(in: app) }

    override func setUpWithError() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "only an iPad window can be resized")
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        app = XCUIApplication()
        // An upright iPad turns the app on its side, where a swipe cannot scroll the pack list,
        // so use a small private library with the store card already on screen.
        app.launchArguments += UITestSupport.isolatedLibraryLaunchArguments()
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

    /// The window stays centred while its corner is dragged, so both sides move.
    private func dragWindowCorner(to target: CGPoint) {
        let frame = window.frame
        let handle = CGVector(dx: frame.maxX - Self.dragHandleInset, dy: frame.maxY - Self.dragHandleInset)
        screenOrigin.withOffset(handle)
            .press(forDuration: 0.6, thenDragTo: screenOrigin.withOffset(CGVector(dx: target.x, dy: target.y)))
        sleep(2)
    }

    private func shrinkWindow(toWidth width: CGFloat) {
        for _ in 0..<3 where window.frame.width > width + 50 {
            let frame = window.frame
            dragWindowCorner(to: CGPoint(x: frame.midX + width / 2, y: frame.maxY - Self.dragHandleInset))
        }
        XCTAssertLessThan(window.frame.width, width + 150, "the window did not shrink: \(window.frame)")
    }

    private func shrinkWindow(toHeight height: CGFloat) {
        for _ in 0..<3 where window.frame.height > height + 50 {
            let frame = window.frame
            dragWindowCorner(to: CGPoint(x: frame.maxX - Self.dragHandleInset, y: frame.midY + height / 2))
        }
    }

    /// A window can lose either side alone, so a full one has to reach the screen on both.
    private func windowFills(_ screen: CGSize) -> Bool {
        let frame = window.frame
        return frame.width >= screen.width - 1 && frame.height >= screen.height - 1
    }

    private func fillScreen() {
        let screen = XCUIScreen.main.screenshot().image.size
        for _ in 0..<3 where !windowFills(screen) {
            dragWindowCorner(to: CGPoint(x: screen.width - Self.dragHandleInset, y: screen.height - Self.dragHandleInset))
        }
    }

    private func assertWindowFillsScreen() {
        let screen = XCUIScreen.main.screenshot().image.size
        XCTAssertTrue(windowFills(screen), "the window does not fill the screen: \(window.frame) of \(screen)")
    }

    /// Where a point `offset` along the chevron from its middle is on screen. Accessibility
    /// reports a button in screen coordinates, except one reaching outside the window, which
    /// it reports in the window's own; an upright iPad turns the window's axes a quarter turn.
    private func screenPoint(of element: XCUIElement, offset: CGFloat, upright: Bool) -> CGVector {
        let frame = window.frame
        let reported = element.frame
        if frame.contains(reported) {
            return upright
                ? CGVector(dx: reported.midX, dy: reported.midY + offset)
                : CGVector(dx: reported.midX + offset, dy: reported.midY)
        }
        if upright {
            return CGVector(dx: frame.maxX - reported.midY, dy: frame.minY + reported.midX + offset)
        }
        return CGVector(dx: frame.minX + reported.midX + offset, dy: frame.minY + reported.midY)
    }

    private func touchBack(upright: Bool, arrivingAt marker: XCUIElement, _ screen: String) {
        for (edge, offset) in Self.chevronTouches {
            XCTAssertTrue(backButton.waitForExistence(timeout: 5), "\(screen) has no back button")
            let point = screenPoint(of: backButton, offset: offset, upright: upright)
            let name = "\(screen)-\(upright ? "upright" : "landscape")-\(edge)"
            UITestSupport.attachScreenshot("\(name)-before", to: self)
            XCTContext.runActivity(named: "touch \(edge) \(point) in window \(window.frame), back \(backButton.frame)") { _ in
                screenOrigin.withOffset(point).tap()
            }
            let arrived = marker.waitForExistence(timeout: 5)
            UITestSupport.attachScreenshot("\(name)-after", to: self)
            XCTAssertTrue(arrived, "the \(edge) of the back chevron of \(screen) did not respond to a touch")
            guard edge != Self.chevronTouches.last?.edge else { return }
            reopen(screen)
        }
    }

    private func openTheme() {
        app.buttons["Theme"].tap()
        XCTAssertTrue(app.staticTexts["Theme"].firstMatch.waitForExistence(timeout: 10), "theme never opened")
    }

    private func openSettings() {
        home.tap()
        XCTAssertTrue(settings.waitForExistence(timeout: 10), "settings never opened")
    }

    /// Goes back to `screen` from where its back chevron led.
    private func reopen(_ screen: String) {
        switch screen {
        case "theme": openTheme()
        case "licenses": openLicenses()
        case "settings": openSettings()
        default: _ = UITestSupport.openStore(in: app, testCase: self)
        }
    }

    /// The licenses' row in the Information category, where their back chevron leads.
    private var licensesRow: XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Open Source License")).firstMatch
    }

    private func openLicenses() {
        if !licensesRow.exists { UITestSupport.chooseSettingsCategory("Information", in: app) }
        let row = licensesRow
        XCTAssertTrue(row.waitForExistence(timeout: 10), "Open Source License row is missing")
        let pane = app.scrollViews.containing(NSPredicate(format: "label BEGINSWITH %@", "Open Source License")).firstMatch
        for _ in 0..<12 where !row.isHittable { pane.swipeUp() }
        row.tap()
        XCTAssertTrue(app.staticTexts["openSourceLicenseText"].waitForExistence(timeout: 10), "licenses never opened")
    }

    private func walkBackButtons(upright: Bool, windowWidth: CGFloat?) {
        if upright {
            XCUIDevice.shared.orientation = .portrait
            sleep(2)
        }
        if let windowWidth { shrinkWindow(toWidth: windowWidth) }
        UITestSupport.attachScreenshot("home-\(upright ? "upright" : "landscape")", to: self)
        openSettings()

        openTheme()
        touchBack(upright: upright, arrivingAt: settings, "theme")

        openLicenses()
        touchBack(upright: upright, arrivingAt: licensesRow, "licenses")

        // The licenses lead back into the settings tab; the store is opened from the library's card.
        XCTAssertTrue(UITestSupport.showLibrary(in: app), "the library tab did not come back from settings")
        _ = UITestSupport.openStore(in: app, testCase: self)
        // Every tab stays built, so a narrow settings tab's category header is still in the tree
        // behind the store and can come before a chevron the store draws; only one that can be
        // touched belongs to the store, so each of them is checked.
        let chevrons = UITestSupport.backButtons(in: app).allElementsBoundByIndex
        let touchable = chevrons.filter { $0.exists && $0.isHittable }.map(\.frame)
        XCTContext.runActivity(named: "store: \(chevrons.count) back chevrons in the tree, touchable at \(touchable)") { _ in }
        XCTAssertTrue(touchable.isEmpty, "the store tab draws a back chevron at \(touchable)")
        XCTAssertTrue(UITestSupport.showLibrary(in: app), "the library tab did not come back from the store")
        touchWayToFolders(upright: upright)
    }

    /// The pack list's own chevron, which leads up to the folders.
    private func touchWayToFolders(upright: Bool) {
        let folders = app.buttons["main.folder.back"]
        for (edge, offset) in Self.chevronTouches {
            XCTAssertTrue(folders.waitForExistence(timeout: 5), "the pack list has no way to the folders")
            screenOrigin.withOffset(screenPoint(of: folders, offset: offset, upright: upright)).tap()
            let opened = app.buttons["main.folders.create"].waitForExistence(timeout: 5)
            UITestSupport.attachScreenshot("folders-\(upright ? "upright" : "landscape")-\(edge)", to: self)
            XCTAssertTrue(opened, "the \(edge) of the chevron to the folders did not respond to a touch")
            app.buttons["main.folders.all"].tap()
        }
    }

    /// Compares snapshot frames, which stay in the app's own coordinates when the iPad is upright.
    private func assertTitle(_ title: String, ownRow: Bool, _ screen: String) throws {
        let text = app.staticTexts[title].firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 5), "\(screen) has no title")
        UITestSupport.attachScreenshot("\(screen)-title", to: self)
        let titleFrame = try text.snapshot().frame
        let back = try backButton.snapshot().frame
        let appWindow = try window.snapshot().frame
        XCTContext.runActivity(named: "\(screen): title \(titleFrame), back \(back), window \(appWindow)") { _ in }
        if ownRow {
            XCTAssertGreaterThan(titleFrame.minY, back.midY, "the title of \(screen) is not under the chevron")
        } else {
            XCTAssertLessThan(abs(titleFrame.midY - back.midY), back.height / 2, "the title of \(screen) left the chevron's row")
        }
    }

    /// How far the chevron of each screen sits from its window's leading edge, in the app's
    /// own coordinates. Goes back to the home screen.
    private func chevronInsets(upright: Bool) throws -> [String: CGFloat] {
        func inset(_ screen: String) throws -> CGFloat {
            XCTAssertTrue(backButton.waitForExistence(timeout: 5), "\(screen) has no back button")
            UITestSupport.attachScreenshot("\(screen)-chevron", to: self)
            let inset = try backButton.snapshot().frame.minX - window.snapshot().frame.minX
            XCTContext.runActivity(named: "\(screen): chevron \(inset) from the window edge") { _ in }
            return inset
        }
        func back(to marker: XCUIElement) {
            screenOrigin.withOffset(screenPoint(of: backButton, offset: 0, upright: upright)).tap()
            XCTAssertTrue(marker.waitForExistence(timeout: 5), "the back chevron did not respond")
        }
        var insets: [String: CGFloat] = [:]
        openSettings()
        openTheme()
        insets["theme"] = try inset("theme")
        back(to: settings)
        openLicenses()
        insets["licenses"] = try inset("licenses")
        back(to: licensesRow)
        XCTAssertTrue(UITestSupport.showLibrary(in: app), "the library tab did not come back")
        return insets
    }

    private func walkTitles(ownRow: Bool, upright: Bool = false) throws {
        openSettings()
        openTheme()
        try assertTitle("Theme", ownRow: ownRow, "theme")
        screenOrigin.withOffset(screenPoint(of: backButton, offset: 0, upright: upright)).tap()
        XCTAssertTrue(settings.waitForExistence(timeout: 5), "theme did not go back to settings")
        openLicenses()
        try assertTitle("Open Source License", ownRow: ownRow, "licenses")
    }

    /// The rail stands between the window controls and the headers, so a title keeps its place
    /// beside the chevron even in the narrowest window.
    func testTitlesStayBesideChevronInNarrowWindow() throws {
        shrinkWindow(toWidth: Self.narrowWidth)
        try walkTitles(ownRow: false)
    }

    func testTitlesStayBesideChevronInFullWindow() throws {
        fillScreen()
        assertWindowFillsScreen()
        try walkTitles(ownRow: false)
    }

    /// An upright window that only gets narrower leaves the sideways app all of its width.
    func testTitlesStayBesideChevronInNarrowUprightWindow() throws {
        XCUIDevice.shared.orientation = .portrait
        sleep(2)
        shrinkWindow(toWidth: Self.narrowWidth)
        try walkTitles(ownRow: false, upright: true)
    }

    /// The height of an upright window is the width of the sideways app.
    func testTitlesStayBesideChevronInShortUprightWindow() throws {
        XCUIDevice.shared.orientation = .portrait
        sleep(2)
        shrinkWindow(toWidth: Self.narrowWidth)
        shrinkWindow(toHeight: Self.narrowWidth)
        try walkTitles(ownRow: false, upright: true)
    }

    func testTitlesStayBesideChevronInFullUprightWindow() throws {
        XCUIDevice.shared.orientation = .portrait
        sleep(2)
        fillScreen()
        assertWindowFillsScreen()
        try walkTitles(ownRow: false, upright: true)
    }

    /// An upright iPad reports the corner of a resized window here, but shows no window controls.
    func testHeadersStayAtTheEdgeOfFullUprightWindow() throws {
        fillScreen()
        assertWindowFillsScreen()
        let landscape = try chevronInsets(upright: false)
        XCUIDevice.shared.orientation = .portrait
        sleep(2)
        fillScreen()
        assertWindowFillsScreen()
        let upright = try chevronInsets(upright: true)
        XCTAssertEqual(upright, landscape, "the headers moved in the full upright window")
    }

    /// An upright window can change only its height or only its width, each of which has to
    /// bring the headers back beside the controls, and filling the screen again moves them back.
    func testHeadersClearControlsInEveryResizedUprightWindow() throws {
        XCUIDevice.shared.orientation = .portrait
        sleep(2)
        fillScreen()
        assertWindowFillsScreen()
        let full = try chevronInsets(upright: true)

        shrinkWindow(toWidth: Self.narrowWidth)
        assertHeadersClearControls(try chevronInsets(upright: true))

        fillScreen()
        assertWindowFillsScreen()
        XCTAssertEqual(try chevronInsets(upright: true), full, "the headers did not return in the full window")

        shrinkWindow(toHeight: Self.mediumWidth)
        assertHeadersClearControls(try chevronInsets(upright: true))
    }

    private func assertHeadersClearControls(_ insets: [String: CGFloat]) {
        for (screen, inset) in insets {
            XCTAssertGreaterThanOrEqual(inset, Self.controlsWidth, "the chevron of \(screen) sits under the window controls")
        }
    }

    func testBackButtonsRespondInNarrowLandscapeWindow() {
        walkBackButtons(upright: false, windowWidth: Self.narrowWidth)
    }

    func testBackButtonsRespondInNarrowUprightWindow() {
        walkBackButtons(upright: true, windowWidth: Self.narrowWidth)
    }

    func testBackButtonsRespondInMediumWindow() {
        walkBackButtons(upright: false, windowWidth: Self.mediumWidth)
    }

    func testBackButtonsRespondInFullWindow() {
        fillScreen()
        assertWindowFillsScreen()
        walkBackButtons(upright: false, windowWidth: nil)
    }

    func testBackButtonsRespondInFullUprightWindow() {
        XCUIDevice.shared.orientation = .portrait
        sleep(2)
        fillScreen()
        assertWindowFillsScreen()
        walkBackButtons(upright: true, windowWidth: nil)
    }
}
