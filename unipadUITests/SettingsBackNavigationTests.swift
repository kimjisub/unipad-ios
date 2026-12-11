//
//  SettingsBackNavigationTests.swift
//  unipadUITests
//
//  Settings hides the system navigation bar and draws its own back chevron, so
//  nothing but that button (and the size SwiftUI gives it) gets the user home.
//  These tests tap that button the way a user would and require both that it
//  works and that it is at least the 44pt Apple asks for, repeatedly and after
//  going through Theme, which is pushed on top of Settings.
//

import XCTest

final class SettingsBackNavigationTests: XCTestCase {

    private static let minimumTouchSize: CGFloat = 44

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        // A back that fails leaves the app on the wrong screen; every later step
        // would be measuring something else.
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments += UITestSupport.englishLaunchArguments()
        app.launch()
        UITestSupport.dismissSystemAlerts()
        XCTAssertTrue(home.waitForExistence(timeout: 30), "home never appeared")
    }

    private var home: XCUIElement { app.buttons["gearshape"] }
    private var settings: XCUIElement { app.buttons["Information"] }
    private var backButton: XCUIElement { UITestSupport.backButton(in: app) }

    private func openSettings() {
        home.tap()
        XCTAssertTrue(settings.waitForExistence(timeout: 10), "settings never opened")
    }

    private func assertComfortablyTappable(_ element: XCUIElement, _ screen: String) {
        let frame = element.frame
        XCTContext.runActivity(named: "\(screen) back button frame \(frame)") { _ in
            XCTAssertGreaterThanOrEqual(frame.width, Self.minimumTouchSize, "\(screen) back is \(frame.width)pt wide")
            XCTAssertGreaterThanOrEqual(frame.height, Self.minimumTouchSize, "\(screen) back is \(frame.height)pt tall")
        }
    }

    private func tapBack(from screen: String, expecting marker: XCUIElement) {
        XCTAssertTrue(backButton.waitForExistence(timeout: 5), "\(screen) has no back button")
        XCTAssertTrue(backButton.isHittable, "\(screen) back button is not hittable")
        UITestSupport.tapBack(in: app)
        XCTAssertTrue(marker.waitForExistence(timeout: 10), "back from \(screen) did not arrive")
    }

    /// Settings is a tab: the rail takes you away from it, so it draws no back chevron of its own.
    @MainActor
    func testSettingsTabHasNoBackAndItsControlsAreLargeEnoughToTap() throws {
        openSettings()
        UITestSupport.attachScreenshot("settings", to: self)
        XCTAssertFalse(backButton.exists, "the settings tab draws a back button")
        for tab in [UITestSupport.libraryTab(in: app), UITestSupport.storeTab(in: app), home] {
            XCTAssertTrue(tab.isHittable, "\(tab.label) tab is not hittable")
            assertComfortablyTappable(tab, "\(tab.label) tab")
        }
        for category in ["Device", "Play", "Storage", "Theme", "Community", "Information"] {
            let button = app.buttons[category].firstMatch
            XCTAssertTrue(button.exists, "settings has no \(category) category")
            XCTAssertGreaterThanOrEqual(button.frame.height, Self.minimumTouchSize, "\(category) is \(button.frame.height)pt tall")
        }
    }

    @MainActor
    func testLibraryTabReturnsFromSettingsRepeatedly() throws {
        for round in 1...3 {
            XCTContext.runActivity(named: "round \(round)") { _ in
                openSettings()
                XCTAssertTrue(UITestSupport.showLibrary(in: app), "the library tab did not come back")
                XCTAssertFalse(settings.exists, "settings still on screen after the library tab")
            }
        }
    }

    @MainActor
    func testBackThroughThemeReturnsToSettings() throws {
        openSettings()
        app.buttons["Theme"].tap()
        XCTAssertTrue(app.staticTexts["Theme"].firstMatch.waitForExistence(timeout: 10), "theme never opened")
        XCTAssertTrue(home.isSelected, "the rail does not mark settings while the theme is open")
        assertComfortablyTappable(backButton, "theme")
        tapBack(from: "theme", expecting: settings)
        XCTAssertTrue(UITestSupport.showLibrary(in: app), "the library tab did not come back")
        UITestSupport.attachScreenshot("home-after-theme", to: self)
    }

    /// The tab remembers the screen open in it; pressing the shown tab again closes it.
    @MainActor
    func testThemeStaysOpenAcrossTabsUntilSettingsIsPressedAgain() throws {
        openSettings()
        app.buttons["Theme"].tap()
        XCTAssertTrue(backButton.waitForExistence(timeout: 10), "theme never opened")
        XCTAssertTrue(UITestSupport.showLibrary(in: app), "the library tab did not come back")
        home.tap()
        XCTAssertTrue(backButton.waitForExistence(timeout: 10), "coming back to settings closed the theme")
        home.tap()
        XCTAssertTrue(settings.waitForExistence(timeout: 10), "pressing settings again did not close the theme")
        XCTAssertFalse(backButton.exists, "the theme is still open")
    }
}
