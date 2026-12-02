import XCTest

/// Text that follows the system text size grows up to the largest size without Larger Text and
/// stops there: the accessibility sizes draw it at that size. This covers the app's own views and
/// what the system draws for the app in its window: an alert, a menu and a sheet.
final class TextSizeCapUITests: XCTestCase {
    private var app: XCUIApplication!

    /// Launch values of the system text sizes measured, smallest first.
    private static let sizes: [(name: String, category: String)] = [
        ("XS", "UICTContentSizeCategoryXS"),
        ("S", "UICTContentSizeCategoryS"),
        ("L", "UICTContentSizeCategoryL"),
        ("XXL", "UICTContentSizeCategoryXXL"),
        ("XXXL", "UICTContentSizeCategoryXXXL"),
        ("AX1", "UICTContentSizeCategoryAccessibilityM"),
        ("AX5", "UICTContentSizeCategoryAccessibilityXXXL"),
    ]

    override func setUpWithError() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        app = XCUIApplication()
    }

    @MainActor
    func testTextStopsGrowingAtTheCap() throws {
        var heights: [String: [String: CGFloat]] = [:]
        for size in Self.sizes {
            heights[size.name] = try measure(size.name, category: size.category)
        }
        let report = heights.keys.sorted().map { size in
            "\(size): " + heights[size, default: [:]].sorted { $0.key < $1.key }
                .map { "\($0.key)=\($0.value)" }.joined(separator: " ")
        }.joined(separator: "\n")
        let attachment = XCTAttachment(string: report)
        attachment.name = "text-heights"
        attachment.lifetime = .keepAlways
        add(attachment)

        // Text grows below the cap, so a check that nothing grows past it cannot pass by itself.
        // Buttons keep their minimum height, so they are only checked against the cap. The app's
        // own text also shrinks below the default size; the system draws its alerts and sheet
        // titles no smaller than at the default size.
        let buttons: Set = ["help button", "sheet button"]
        let shrinks: Set = ["status", "help status", "help title"]
        for item in heights["L", default: [:]].keys.sorted() {
            func height(_ size: String) -> CGFloat { heights[size]?[item] ?? .nan }
            if !buttons.contains(item) {
                XCTAssertLessThan(height("L"), height("XXXL"), "\(item) does not grow\n\(report)")
            }
            if shrinks.contains(item) {
                XCTAssertLessThanOrEqual(height("XS"), height("S"), "\(item)\n\(report)")
                XCTAssertLessThan(height("S"), height("L"), "\(item) does not shrink\n\(report)")
                XCTAssertLessThan(height("XS"), height("L"), "\(item) does not shrink\n\(report)")
            }
            XCTAssertLessThanOrEqual(height("L"), height("XXL"), "\(item)\n\(report)")
            XCTAssertLessThanOrEqual(height("XXL"), height("XXXL"), "\(item)\n\(report)")
            XCTAssertEqual(height("AX1"), height("XXXL"), accuracy: 1, "\(item) grows past the cap\n\(report)")
            XCTAssertEqual(height("AX5"), height("XXXL"), accuracy: 1, "\(item) grows past the cap\n\(report)")
        }
    }

    /// With no packs the settings button is whole on the screen, large enough to tap and opens the
    /// settings: when the app first shows the list, after coming back from the settings or another
    /// app, and when the app is opened again.
    @MainActor
    func testSettingsButtonIsWholeOnTheEmptyList() throws {
        for size in Self.sizes where ["XS", "L", "XXXL", "AX5"].contains(size.name) {
            let name = size.name
            app.terminate()
            app.launchArguments = UITestSupport.isolatedLibraryLaunchArguments(library: "empty")
                + ["-UIPreferredContentSizeCategoryName", size.category]
            app.launch()
            UITestSupport.dismissSystemAlerts()
            let first = try checkSettingsButton("\(name)-first")
            openSettingsAndReturn(name)
            let returned = try checkSettingsButton("\(name)-returned")
            XCTAssertEqual(returned, first, "\(name): moved after the settings")

            XCUIDevice.shared.press(.home)
            XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10), "\(name): the app stayed in front")
            app.activate()
            let resumed = try checkSettingsButton("\(name)-resumed")
            XCTAssertEqual(resumed, first, "\(name): moved after another app")

            app.terminate()
            app.launch()
            let reopened = try checkSettingsButton("\(name)-reopened")
            XCTAssertEqual(reopened, first, "\(name): moved after opening the app again")
            openSettingsAndReturn(name)
        }
    }

    /// Checks the settings button over the empty list and returns its frame.
    @MainActor
    private func checkSettingsButton(_ state: String) throws -> CGRect {
        let gear = app.buttons["gearshape"]
        XCTAssertTrue(app.buttons["main.guide.getStarted"].waitForExistence(timeout: 30), "\(state): not the empty list")
        XCTAssertTrue(UITestSupport.waitForSettledFrame(
            timeout: 10, waitForArrival: { gear.waitForExistence(timeout: $0) },
            frame: { UITestSupport.currentFrame(of: gear) }), "\(state): settings button never settled")
        UITestSupport.attachScreenshot("empty-\(state)", to: self)
        let frame = try XCTUnwrap(UITestSupport.currentFrame(of: gear), "\(state): no settings button")
        XCTAssertTrue(UITestSupport.isFullyVisible(gear, in: app), "\(state): settings button runs off the screen: \(frame)")
        XCTAssertGreaterThanOrEqual(frame.height, 44, "\(state): settings button is too short to tap")
        XCTAssertGreaterThanOrEqual(frame.width, 44, "\(state): settings button is too narrow to tap")
        XCTAssertTrue(UITestSupport.waitUntilHittable(gear, timeout: 5), "\(state): settings button is covered")
        return frame
    }

    @MainActor
    private func openSettingsAndReturn(_ name: String) {
        UITestSupport.tapOnScreen(app.buttons["gearshape"], in: app)
        XCTAssertTrue(app.buttons["Information"].waitForExistence(timeout: 10), "\(name): settings never opened")
        UITestSupport.tapBack(in: app)
        XCTAssertTrue(app.buttons["Information"].waitForNonExistence(timeout: 10), "\(name): settings stayed open")
    }

    /// Heights of text that follows the system text size, at one size.
    @MainActor
    private func measure(_ name: String, category: String) throws -> [String: CGFloat] {
        app.terminate()
        // The sort menu only shows with packs, so the app gets a library of its own.
        app.launchArguments = UITestSupport.isolatedLibraryLaunchArguments()
            + ["-LaunchpadConnectMethod", "0", "-UIPreferredContentSizeCategoryName", category]
        app.launch()
        var heights: [String: CGFloat] = [:]
        let gear = app.buttons["gearshape"]
        XCTAssertTrue(gear.waitForExistence(timeout: 30), "\(name): home never appeared")
        XCTAssertTrue(UITestSupport.waitUntilHittable(gear, timeout: 5))

        // A menu the system draws: the sort menu on the home screen.
        let sortNames = ["Title", "Producer", "Play Count", "Last Opened Date", "Download Date"]
        let names = app.buttons.matching(NSPredicate(format: "label IN %@", sortNames))
        let menu = names.firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 5), "\(name): no sort menu")
        let menuFrame = menu.frame
        let current = menu.label
        menu.tap()
        XCTAssertTrue(names.element(boundBy: 1).waitForExistence(timeout: 5), "\(name): the sort menu did not open")
        let other = sortNames.first { $0 != current && !$0.contains(" ") } ?? "Producer"
        heights["menu"] = app.buttons[other].frame.height
        UITestSupport.attachScreenshot("\(name)-menu", to: self)
        let item = app.buttons.matching(NSPredicate(format: "label == %@", current)).allElementsBoundByIndex
            .first { $0.frame != menuFrame }
        try XCTUnwrap(item, "\(name): the sort menu lists no \(current)").tap()
        XCTAssertTrue(names.element(boundBy: 1).waitForNonExistence(timeout: 5), "\(name): the sort menu did not close")

        UITestSupport.tapOnScreen(gear, in: app)
        XCTAssertTrue(app.buttons["Information"].waitForExistence(timeout: 10), "\(name): settings never opened")

        // A sheet: its title and its OK button.
        let community = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Community")).firstMatch
        XCTAssertTrue(UITestSupport.scrollIntoView(community, in: app.scrollViews.containing(
            NSPredicate(format: "label BEGINSWITH %@", "Community")).firstMatch, app: app, maxSwipes: 5))
        community.tap()
        let sheetTitle = app.navigationBars.staticTexts["Community"]
        XCTAssertTrue(sheetTitle.waitForExistence(timeout: 5), "\(name): the community sheet did not open")
        heights["sheet title"] = sheetTitle.frame.height
        let sheetOK = app.navigationBars.buttons["OK"]
        heights["sheet button"] = sheetOK.frame.height
        UITestSupport.attachScreenshot("\(name)-sheet", to: self)
        sheetOK.tap()
        XCTAssertTrue(sheetTitle.waitForNonExistence(timeout: 5), "\(name): the community sheet did not close")

        // An alert: the one the push identifier row shows.
        let token = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "FCM Token")).firstMatch
        XCTAssertTrue(UITestSupport.scrollIntoView(token, in: app.scrollViews.containing(
            NSPredicate(format: "label BEGINSWITH %@", "FCM Token")).firstMatch, app: app, maxSwipes: 5))
        token.tap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 10), "\(name): no alert")
        heights["alert title"] = alert.staticTexts["Information"].frame.height
        heights["alert message"] = alert.staticTexts["FCM token unavailable"].frame.height
        UITestSupport.attachScreenshot("\(name)-alert", to: self)
        alert.buttons.firstMatch.tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5))

        // The app's own views: the Launchpad screen's status and help.
        let reconnect = app.buttons["Reconnect Launchpad"]
        XCTAssertTrue(reconnect.waitForExistence(timeout: 10))
        XCTAssertTrue(UITestSupport.waitUntilHittable(reconnect, timeout: 5), "\(name): Launchpad row is out of reach")
        reconnect.tap()
        let help = app.buttons["midi.help.open"]
        XCTAssertTrue(help.waitForExistence(timeout: 5))
        XCTAssertTrue(UITestSupport.waitUntilHittable(help, timeout: 5), "\(name): help button is out of reach")
        heights["status"] = app.descendants(matching: .any)["midi.status"].frame.height
        heights["help button"] = help.frame.height
        UITestSupport.attachScreenshot("\(name)-launchpad", to: self)
        help.tap()
        let close = app.buttons["midi.help.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 3))
        XCTAssertTrue(UITestSupport.waitUntilHittable(close, timeout: 5), "\(name): help cannot be closed")
        heights["help status"] = app.staticTexts["midi.help.status"].frame.height
        heights["help title"] = app.staticTexts["midi.help.title"].frame.height
        UITestSupport.attachScreenshot("\(name)-help", to: self)
        close.tap()
        return heights
    }
}
