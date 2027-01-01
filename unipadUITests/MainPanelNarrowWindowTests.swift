//
//  MainPanelNarrowWindowTests.swift
//  unipadUITests
//
//  In a narrow iPad window the selected pack's panel sits under the list with little room beside its
//  play button. Its tiles must still give a value such as "8 × 8" or a full date the room it takes in
//  a full window, and a tall window must show all of them without scrolling.
//

import XCTest

@MainActor
final class MainPanelNarrowWindowTests: XCTestCase {

    /// The system stops a window at 375pt wide; asking for less gets the narrowest one.
    private static let narrowWidth: CGFloat = 250
    /// Wide enough for three columns of tiles, still with the panel under the list.
    private static let threeColumnWidth: CGFloat = 560
    private static let pack = "Alan Walker - Faded"
    /// Noon on 28 December 2026, UTC. A pack that arrived today would read "Today", which fits anywhere.
    private static let arrival = 1_798_459_200

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        try XCTSkipUnless(UITestSupport.isPad, "only an iPad window can be resized")
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
    }

    override func tearDownWithError() throws {
        guard app != nil else { return }
        // iPadOS remembers the window size, so the next test starts full screen.
        UITestSupport.fillScreen(of: app)
    }

    private var values: [String: XCUIElement] {
        ["pad size": app.staticTexts["main.pack.padSize"], "downloaded": app.staticTexts["main.pack.downloaded"]]
    }

    private func frames(_ step: String) throws -> [String: CGRect] {
        var frames: [String: CGRect] = [:]
        for (name, value) in values {
            XCTAssertTrue(value.waitForExistence(timeout: 10), "\(step): no \(name) tile")
            frames[name] = try XCTUnwrap(UITestSupport.currentFrame(of: value), "\(step): \(name)")
        }
        return frames
    }

    private func checkTileValues(language: String, locale: String, date: String) throws {
        app = XCUIApplication()
        app.launchArguments = UITestSupport.launchArguments(language: language, locale: locale, library: "search")
            + ["-UniPadReleasePackDate", "\(Self.arrival)"]
        app.launch()
        UITestSupport.dismissSystemAlerts()
        UITestSupport.fillScreen(of: app)

        let row = app.scrollViews["main.packList"].staticTexts[Self.pack].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30), "the search fixture must prepare \(Self.pack)")
        row.tap()
        let full = try frames("full window")
        XCTAssertEqual(values["downloaded"]?.value as? String, date)
        UITestSupport.attachScreenshot("\(language)-full-window", to: self)

        for (step, width) in [("three columns", Self.threeColumnWidth), ("narrowest", Self.narrowWidth)] {
            UITestSupport.resizeWindow(of: app, to: CGSize(width: width, height: UITestSupport.screenSize.height))
            XCTAssertLessThan(app.windows.firstMatch.frame.width, 600, "\(step): the window did not shrink")
            let narrow = try frames(step)
            UITestSupport.attachScreenshot("\(language)-\(step)", to: self)
            // Read like the values: `frame` and a snapshot count from different corners in a small window.
            let details = try XCTUnwrap(UITestSupport.currentFrame(of: app.scrollViews["main.pack.details"]))
            for (name, frame) in full {
                let shrunk = try XCTUnwrap(narrow[name])
                XCTAssertGreaterThanOrEqual(
                    shrunk.width, frame.width - 1,
                    "\(step): the \(name) value is squeezed to \(shrunk.width)pt from \(frame.width)pt")
                XCTAssertTrue(details.contains(shrunk),
                              "\(step): the \(name) value at \(shrunk) is out of sight in \(details)")
            }
        }
    }

    func testTileValuesKeepTheirRoomInTheNarrowestWindow() throws {
        try checkTileValues(language: "en", locale: "en_US", date: "Dec 28, 2026")
    }

    func testTileValuesKeepTheirRoomInTheNarrowestWindowInKorean() throws {
        try checkTileValues(language: "ko", locale: "ko_KR", date: "2026. 12. 28.")
    }
}
