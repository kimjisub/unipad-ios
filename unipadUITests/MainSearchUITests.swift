//
//  MainSearchUITests.swift
//  unipadUITests
//

import XCTest

/// Searches isolated generated packs with English and Korean titles and producers.
final class MainSearchUITests: XCTestCase {

    private static let faded = "Alan Walker - Faded"
    private static let sunflower = "Sunflower"
    private static let spring = "봄날"

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = UITestSupport.englishLaunchArguments(library: "search")
        app.launch()
        UITestSupport.dismissSystemAlerts()
    }

    private func row(_ title: String) -> XCUIElement {
        app.scrollViews["main.packList"].staticTexts[title].firstMatch
    }

    private var searchField: XCUIElement {
        app.textFields.firstMatch
    }

    private func search(_ text: String) {
        searchField.tap()
        searchField.typeText(text)
    }

    /// Deletes the query one character at a time, the way a user clears it.
    private func clearSearch() {
        let current = searchField.value as? String ?? ""
        searchField.tap()
        searchField.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count))
    }

    private var panelPlayCount: XCUIElement {
        app.staticTexts["main.pack.playCount"]
    }

    private var panelLastPlayed: XCUIElement {
        app.staticTexts["main.pack.lastPlayed"]
    }

    private var panelDownloaded: XCUIElement {
        app.staticTexts["main.pack.downloaded"]
    }

    private func expectOnly(_ visible: [String], _ step: String) {
        for title in visible {
            XCTAssertTrue(row(title).waitForExistence(timeout: 5), "\(step): '\(title)' is missing")
        }
        for title in [Self.faded, Self.sunflower, Self.spring] where !visible.contains(title) {
            XCTAssertFalse(row(title).exists, "\(step): '\(title)' should be filtered out")
        }
        UITestSupport.attachScreenshot(step, to: self)
    }

    @MainActor
    func testSearchFiltersAndSurvivesPlay() throws {
        XCTAssertTrue(row(Self.faded).waitForExistence(timeout: 30), "the search fixture must prepare Faded")
        XCTAssertTrue(row(Self.sunflower).exists, "the search fixture must prepare Sunflower")
        XCTAssertTrue(row(Self.spring).exists, "the search fixture must prepare the Korean pack")
        UITestSupport.attachScreenshot("01-library", to: self)

        app.buttons["magnifyingglass"].tap()
        XCTAssertTrue(searchField.waitForExistence(timeout: 5), "search field never appeared")

        search("faded")
        expectOnly([Self.faded], "02-title-faded")
        clearSearch()

        search("post")
        expectOnly([Self.sunflower], "03-producer-post")
        clearSearch()

        search("봄날")
        expectOnly([Self.spring], "04-korean-title")
        clearSearch()

        search("김지섭")
        expectOnly([Self.faded], "05-korean-producer")
        clearSearch()

        search("zzz")
        XCTAssertTrue(app.staticTexts["No results found"].waitForExistence(timeout: 5), "empty result message missing")
        expectOnly([], "06-no-results")
        clearSearch()
        expectOnly([Self.faded, Self.sunflower, Self.spring], "07-cleared")

        // The keyboard's autocorrect rewrites an English word ("faded" → "fades") once the row is tapped.
        search("김지섭")
        searchField.typeText("\n")
        row(Self.faded).tap()
        // A pack never played shows its size and arrival date where the play count and last play go.
        XCTAssertTrue(panelPlayCount.waitForExistence(timeout: 5) || panelDownloaded.exists,
                      "the selected pack's panel shows neither its play count nor its arrival date")
        let countBeforePlay: Int
        if panelPlayCount.exists {
            countBeforePlay = try XCTUnwrap(Int(panelPlayCount.value as? String ?? ""), "play count '\(panelPlayCount.value ?? "")' is not a number")
        } else {
            countBeforePlay = 0
            XCTAssertFalse(panelLastPlayed.exists, "a pack never played shows a last play")
        }
        UITestSupport.attachScreenshot("08a-selected-before-play", to: self)
        let play = app.buttons["Play"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 5), "Play never appeared for the selected pack")
        play.tap()
        let menu = app.buttons["line.3.horizontal"]
        XCTAssertTrue(menu.waitForExistence(timeout: 30), "play screen never opened")
        UITestSupport.attachScreenshot("08-play", to: self)
        menu.tap()
        let quit = app.buttons["rectangle.portrait.and.arrow.right"]
        XCTAssertTrue(quit.waitForExistence(timeout: 5), "option panel never opened")
        quit.tap()

        XCTAssertTrue(app.buttons["gearshape"].waitForExistence(timeout: 10), "never returned home")
        expectOnly([Self.faded], "09-back-home-search-kept")
        // Playing records one open; the panel still showing the old count is the bug this guards.
        let expectedCount = "\(countBeforePlay + 1)"
        let counted = NSPredicate(format: "value == %@", expectedCount)
        let updated = expectation(for: counted, evaluatedWith: panelPlayCount)
        let measured = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: app.staticTexts["Measuring"].firstMatch)
        let waited = XCTWaiter().wait(for: [updated, measured], timeout: 10)
        UITestSupport.attachScreenshot("09b-panel-after-play", to: self)
        XCTAssertEqual(waited, .completed, "panel play count '\(panelPlayCount.value ?? "")' (expected \(expectedCount)) or its sound/LED counts never settled")
        // A play just before midnight reads "Yesterday" once the day turns.
        XCTAssertTrue(["Today", "Yesterday"].contains(panelLastPlayed.value as? String ?? ""),
                      "panel last played was not updated to today: \(panelLastPlayed.value ?? "nil")")

        clearSearch()
        expectOnly([Self.faded, Self.sunflower, Self.spring], "10-cleared-after-play")
        // Recent packs sit in the total panel, which shows only while no pack is selected
        // and drops them when the keyboard leaves too little height.
        searchField.typeText("\n")
        if app.buttons["bookmark"].firstMatch.exists {
            row(Self.faded).tap()
        }
        XCTAssertTrue(app.buttons["main.recentPack"].firstMatch.waitForExistence(timeout: 5), "recent packs never showed the play")
        UITestSupport.attachScreenshot("11-recent", to: self)
    }
}
