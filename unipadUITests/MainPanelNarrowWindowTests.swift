//
//  MainPanelNarrowWindowTests.swift
//  unipadUITests
//
//  In the narrowest iPad window the selected pack's panel sits under the list
//  with little room beside its play button. Its tiles must still give a short
//  value such as "8 × 8" or "Today" the room it takes in a full window.
//

import XCTest

@MainActor
final class MainPanelNarrowWindowTests: XCTestCase {

    /// The system stops a window at 375pt wide; asking for less gets the narrowest one.
    private static let narrowWidth: CGFloat = 250
    private static let pack = "Alan Walker - Faded"

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        try XCTSkipUnless(UITestSupport.isPad, "only an iPad window can be resized")
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        app = XCUIApplication()
        app.launchArguments = UITestSupport.englishLaunchArguments(library: "search")
        app.launch()
        UITestSupport.dismissSystemAlerts()
        UITestSupport.fillScreen(of: app)
    }

    override func tearDownWithError() throws {
        guard app != nil else { return }
        // iPadOS remembers the window size, so the next test starts full screen.
        UITestSupport.fillScreen(of: app)
    }

    private var values: [String: XCUIElement] {
        ["pad size": app.staticTexts["main.pack.padSize"], "downloaded": app.staticTexts["main.pack.downloaded"]]
    }

    private func widths(_ step: String) throws -> [String: CGFloat] {
        var widths: [String: CGFloat] = [:]
        for (name, value) in values {
            XCTAssertTrue(value.waitForExistence(timeout: 10), "\(step): no \(name) tile")
            widths[name] = try XCTUnwrap(UITestSupport.currentFrame(of: value), "\(step): \(name)").width
        }
        return widths
    }

    func testTileValuesKeepTheirRoomInTheNarrowestWindow() throws {
        let row = app.scrollViews["main.packList"].staticTexts[Self.pack].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30), "the search fixture must prepare \(Self.pack)")
        row.tap()
        let full = try widths("full window")
        UITestSupport.attachScreenshot("full-window", to: self)

        UITestSupport.resizeWindow(of: app, to: CGSize(width: Self.narrowWidth, height: UITestSupport.screenSize.height))
        XCTAssertLessThan(app.windows.firstMatch.frame.width, 500, "the window did not shrink")
        let narrow = try widths("narrow window")
        UITestSupport.attachScreenshot("narrow-window", to: self)

        for (name, width) in full {
            let shrunk = try XCTUnwrap(narrow[name])
            XCTAssertGreaterThanOrEqual(shrunk, width - 1,
                                        "the \(name) value is squeezed in a narrow window: \(shrunk)pt, \(width)pt in a full one")
        }
    }
}
