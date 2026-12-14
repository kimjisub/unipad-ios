import XCTest

/// Text that follows the system text size grows up to the largest size without Larger Text and
/// stops there: the accessibility sizes draw it at that size. This covers the app's own views and
/// what the system draws for the app in its window: an alert and a menu.
final class TextSizeCapUITests: XCTestCase {
    private var app: XCUIApplication!
    private var measurementWindow: CGRect?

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
        let report = Self.sizes.map(\.name).map { size in
            "\(size): " + heights[size, default: [:]].sorted { $0.key < $1.key }
                .map { "\($0.key)=\($0.value)" }.joined(separator: " ")
        }.joined(separator: "\n")
        let attachment = XCTAttachment(string: report)
        attachment.name = "text-heights"
        attachment.lifetime = .keepAlways
        add(attachment)

        // Text grows below the cap, so a check that nothing grows past it cannot pass by itself.
        // Buttons keep their minimum height, so they are only checked against the cap. The app's
        // own text also shrinks below the default size; the system draws its alerts
        // no smaller than at the default size.
        let buttons: Set = ["help button"]
        let shrinks: Set = ["status", "help status", "help title", "settings title", "settings subtitle"]
        for item in heights["L", default: [:]].keys.sorted() {
            func height(_ size: String) -> CGFloat { heights[size]?[item] ?? .nan }
            if !buttons.contains(item) {
                XCTAssertLessThan(height("L"), height("XXXL"), "\(item) does not grow\n\(report)")
            }
            // A frame can differ by floating-point rounding as its origin moves, so the orderings
            // that allow equal heights take a tolerance far below a display pixel. Growing and
            // shrinking stay strict.
            let orderingTolerance: CGFloat = 1e-9
            if shrinks.contains(item) {
                XCTAssertLessThanOrEqual(height("XS"), height("S") + orderingTolerance, "\(item)\n\(report)")
                XCTAssertLessThan(height("S"), height("L"), "\(item) does not shrink\n\(report)")
                XCTAssertLessThan(height("XS"), height("L"), "\(item) does not shrink\n\(report)")
            }
            XCTAssertLessThanOrEqual(height("L"), height("XXL") + orderingTolerance, "\(item)\n\(report)")
            XCTAssertLessThanOrEqual(height("XXL"), height("XXXL") + orderingTolerance, "\(item)\n\(report)")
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
        XCTAssertTrue(UITestSupport.libraryTab(in: app).isSelected, "\(state): library tab is not selected")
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
        XCTAssertTrue(UITestSupport.waitUntilSelected(UITestSupport.settingsTab(in: app), timeout: 5),
                      "\(name): settings tab is not selected")
        XCTAssertTrue(UITestSupport.showLibrary(in: app), "\(name): library tab never returned")
        XCTAssertTrue(app.buttons["main.guide.getStarted"].waitForExistence(timeout: 10), "\(name): empty list never returned")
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
        XCTAssertTrue(UITestSupport.waitUntilHittable(gear, timeout: 5), "\(name): settings button is out of reach")

        // A menu the system draws: the sort menu on the home screen.
        let sortNames = UITestSupport.sortMethodNames
        let names = app.buttons.matching(NSPredicate(format: "label IN %@", sortNames))
        let menu = app.buttons["main.rail.sort"]
        XCTAssertTrue(menu.waitForExistence(timeout: 5), "\(name): no sort menu")
        let current = menu.value as? String ?? ""
        let method = UITestSupport.sortMethod(in: current)
        XCTAssertNotNil(method, "\(name): the sort menu does not say its method and direction: \(current)")
        menu.tap()
        XCTAssertTrue(names.element(boundBy: 1).waitForExistence(timeout: 5), "\(name): the sort menu did not open")
        // Measure the same row before scrolling: revealing the current item can move it away.
        let other = sortNames.first { $0 != method && !$0.contains(" ") } ?? "Producer"
        XCTAssertTrue(UITestSupport.isFullyVisible(app.buttons[other], in: app), "\(name): the measured menu row is clipped")
        heights["menu"] = app.buttons[other].frame.height
        UITestSupport.attachScreenshot("\(name)-menu", to: self)
        // On some OS versions a short menu only exposes the rows currently on screen.
        // The item in use must still be reachable and read the method and direction.
        let item = try XCTUnwrap(revealCurrentSortItem(current, name: name),
                                "\(name): the current sort item is unreachable or does not say its direction")
        UITestSupport.attachScreenshot("\(name)-menu-current", to: self)
        item.tap()
        XCTAssertTrue(item.waitForNonExistence(timeout: 5), "\(name): the sort menu did not close")
        XCTAssertEqual(menu.value as? String, UITestSupport.sortValueTurnedAround(current),
                       "\(name): choosing the current sort item did not reverse its direction")

        UITestSupport.tapOnScreen(gear, in: app)
        XCTAssertTrue(app.buttons["Information"].waitForExistence(timeout: 10), "\(name): settings never opened")

        // The settings tab's link title (.subheadline) and subtitle (.caption).
        // Official Website's single combined StaticText has the whole button's frame. The
        // Facebook row exposes its two Text frames separately, using the same rowLabel styles.
        // Never tap a link or use the row's minimum height as a text measurement.
        UITestSupport.chooseSettingsCategory("Community", in: app)
        XCTAssertTrue(app.buttons["Community"].isSelected, "\(name): community is not selected")
        let window = app.windows.firstMatch.frame
        if let measurementWindow {
            XCTAssertEqual(window, measurementWindow, "\(name): measurement viewport changed")
        } else {
            measurementWindow = window
        }
        let website = app.buttons["Official Website"]
        let facebook = app.buttons["Official Facebook"]
        XCTAssertTrue(website.waitForExistence(timeout: 5), "\(name): no Official Website link")
        XCTAssertTrue(UITestSupport.isFullyVisible(website, in: app), "\(name): Official Website runs off the screen")
        XCTAssertTrue(UITestSupport.isFullyVisible(facebook, in: app), "\(name): Official Facebook runs off the screen")
        let tree = XCTAttachment(string: app.debugDescription)
        tree.name = "\(name)-community-accessibility"
        tree.lifetime = .keepAlways
        add(tree)
        heights["settings title"] = try textHeight("Official Facebook", in: facebook, name: name)
        heights["settings subtitle"] = try textHeight("Technical Support", in: facebook, name: name)
        UITestSupport.attachScreenshot("\(name)-community", to: self)

        // An alert: the one the push identifier row shows.
        UITestSupport.chooseSettingsCategory("Information", in: app)
        let token = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "FCM Token")).firstMatch
        XCTAssertTrue(UITestSupport.scrollIntoView(token, in: app.scrollViews.containing(
            NSPredicate(format: "label BEGINSWITH %@", "FCM Token")).firstMatch, app: app, maxSwipes: 5),
                      "\(name): no push identifier row")
        token.tap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 10), "\(name): no alert")
        heights["alert title"] = alert.staticTexts["Information"].frame.height
        heights["alert message"] = alert.staticTexts["FCM token unavailable"].frame.height
        UITestSupport.attachScreenshot("\(name)-alert", to: self)
        alert.buttons.firstMatch.tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5), "\(name): the alert did not close")

        // The app's own views: the Launchpad screen's status and help.
        UITestSupport.chooseSettingsCategory("Device", in: app)
        let reconnect = app.buttons["Reconnect Launchpad"]
        XCTAssertTrue(reconnect.waitForExistence(timeout: 10), "\(name): no Reconnect Launchpad")
        reconnect.tap()
        let help = app.buttons["midi.help.open"]
        XCTAssertTrue(help.waitForExistence(timeout: 5), "\(name): no help button")
        XCTAssertTrue(UITestSupport.waitUntilHittable(help, timeout: 5), "\(name): help button is out of reach")
        heights["status"] = app.descendants(matching: .any)["midi.status"].frame.height
        heights["help button"] = help.frame.height
        UITestSupport.attachScreenshot("\(name)-launchpad", to: self)
        help.tap()
        let close = app.buttons["midi.help.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 3), "\(name): help never opened")
        XCTAssertTrue(UITestSupport.waitUntilHittable(close, timeout: 5), "\(name): help cannot be closed")
        heights["help status"] = app.staticTexts["midi.help.status"].frame.height
        heights["help title"] = app.staticTexts["midi.help.title"].frame.height
        UITestSupport.attachScreenshot("\(name)-help", to: self)
        close.tap()
        let sample = XCTAttachment(string: heights.sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }.joined(separator: "\n"))
        sample.name = "\(name)-text-heights"
        sample.lifetime = .keepAlways
        add(sample)
        return heights
    }

    /// Reveals an offscreen current item with bounded drags inside the visible menu rows.
    /// Never drag the app itself: that can dismiss the menu and scroll the library instead.
    @MainActor
    private func revealCurrentSortItem(_ current: String, name: String) -> XCUIElement? {
        let item = app.buttons[current]
        for attempt in 0...4 {
            if item.exists && item.isHittable && UITestSupport.isFullyVisible(item, in: app) { return item }
            guard attempt < 4 else { break }
            let rows = app.buttons.matching(NSPredicate(format: "label IN %@", UITestSupport.sortMethodNames))
                .allElementsBoundByIndex.filter { UITestSupport.isFullyVisible($0, in: app) && $0.isHittable }
                .compactMap { UITestSupport.currentFrame(of: $0) }.sorted { $0.minY < $1.minY }
            guard let first = rows.first, let last = rows.last, last.maxY - first.minY > 32 else { break }
            let origin = app.coordinate(withNormalizedOffset: .zero)
            // A row can extend below the menu's rounded viewport while remaining inside
            // the app window. Its lower edge can dismiss the menu; keep both ends in rows.
            let start = origin.withOffset(CGVector(dx: last.midX, dy: last.midY))
            let end = origin.withOffset(CGVector(dx: first.midX, dy: first.midY))
            XCTContext.runActivity(named: "\(name): reveal current sort item, drag \(attempt + 1)") { _ in
                start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
            }
            _ = item.waitForExistence(timeout: 1)
        }
        UITestSupport.attachScreenshot("\(name)-menu-unreachable", to: self)
        let tree = XCTAttachment(string: app.debugDescription)
        tree.name = "\(name)-menu-unreachable-accessibility"
        tree.lifetime = .keepAlways
        add(tree)
        return nil
    }

    /// Measures a separately exposed Text, rejecting the combined element of a whole row.
    @MainActor
    private func textHeight(_ text: String, in row: XCUIElement, name: String) throws -> CGFloat {
        let element = row.staticTexts[text]
        XCTAssertTrue(element.waitForExistence(timeout: 5), "\(name): no separate \(text) element")
        XCTAssertTrue(UITestSupport.isFullyVisible(element, in: app), "\(name): \(text) runs off the screen")
        let height = try XCTUnwrap(UITestSupport.currentFrame(of: element), "\(name): no frame for \(text)").height
        XCTAssertGreaterThan(height, 0, "\(name): \(text) has no height")
        XCTAssertLessThan(height, row.frame.height, "\(name): the text element includes the whole row")
        return height
    }
}
