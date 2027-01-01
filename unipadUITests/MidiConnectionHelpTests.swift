import XCTest

/// Connection controls without attached hardware. Virtual MIDI covers connected states separately.
final class MidiConnectionHelpTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUpWithError() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
    }

    override func tearDownWithError() throws {
        if UIDevice.current.userInterfaceIdiom == .pad, app.state == .runningForeground {
            UITestSupport.resizeWindow(of: app, to: UITestSupport.screenSize)
        }
        app.terminate()
    }

    private func openSelection(_ language: String, large: Bool = false, rejectLink: Bool = false) {
        app.terminate()
        app.launchArguments = UITestSupport.launchArguments(language: language, locale: language == "ko" ? "ko_KR" : "en_US")
            + ["-LaunchpadConnectMethod", "0"]
        if large { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
        if rejectLink { app.launchArguments += ["-UniPadHelpRejectExternalURL"] }
        app.launch()
        if UIDevice.current.userInterfaceIdiom == .pad {
            UITestSupport.fillScreen(of: app)
        }
        let gear = app.buttons["gearshape"]
        XCTAssertTrue(gear.waitForExistence(timeout: 30))
        UITestSupport.tapOnScreen(gear, in: app)
        UITestSupport.chooseSettingsCategory(language == "ko" ? "기기" : "Device", in: app)
        let reconnect = app.buttons[language == "ko" ? "런치패드 다시 연결하기" : "Reconnect Launchpad"]
        XCTAssertTrue(reconnect.waitForExistence(timeout: 10))
        reconnect.tap()
        XCTAssertTrue(app.buttons["midi.webGuide"].waitForExistence(timeout: 5))
    }

    @MainActor func testNoDeviceHasOneStateOneActionAndNoHelpInBothLanguagesAndTextSizes() throws {
        for language in ["en", "ko"] {
            for large in [false, true] {
                openSelection(language, large: large)
                let status = app.descendants(matching: .any)["midi.status"]
                let action = app.buttons["midi.status.action"]
                let guide = app.buttons["midi.webGuide"]
                XCTAssertEqual(status.label, language == "ko" ? "런치패드 없음" : "No Launchpad")
                XCTAssertEqual(action.label, language == "ko" ? "다시 연결" : "Reconnect")
                XCTAssertEqual(guide.label, language == "ko" ? "웹 안내" : "Web guide")
                XCTAssertFalse(app.buttons["midi.help.open"].exists)
                XCTAssertFalse(app.staticTexts["midi.model.source"].exists)
                if language == "en" {
                    try UITestSupport.assertDrawnEnglishText("No Launchpad", in: app,
                                                           name: "visible-status-\(large ? "largest" : "normal")", to: self)
                }
                XCTAssertTrue(UITestSupport.isFullyVisible(app.staticTexts["midi.model.name"], in: app))
                XCTAssertGreaterThanOrEqual(app.staticTexts["midi.model.name"].frame.height, 16,
                                            "the selected model name must show a whole line")
                let controls = [action, guide, app.buttons["midi.confirm"]]
                for control in controls {
                    XCTAssertTrue(UITestSupport.isFullyVisible(control, in: app), "hidden control: \(control)")
                    XCTAssertGreaterThanOrEqual(control.frame.height, 44)
                    XCTAssertGreaterThanOrEqual(control.frame.width, 44)
                }
                let bounds = controls.map { ["name": $0.identifier, "bounds": String(describing: $0.frame)] }
                let measured = try JSONSerialization.data(withJSONObject: bounds, options: [.sortedKeys, .prettyPrinted])
                UITestSupport.attachText(String(decoding: measured, as: UTF8.self),
                    name: "connection-controls-\(language)-\(large ? "largest" : "normal")", to: self)
                action.tap()
                let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: action)
                XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 5), .completed)
                XCTAssertEqual(status.label, language == "ko" ? "런치패드 없음" : "No Launchpad")
                UITestSupport.attachScreenshot("connection-\(language)-\(large ? "largest" : "normal")", to: self)
                app.buttons["midi.confirm"].tap()
                XCTAssertTrue(app.buttons[language == "ko" ? "런치패드 다시 연결하기" : "Reconnect Launchpad"].waitForExistence(timeout: 5))
            }
        }
    }

    @MainActor func testStatusAndControlsStayWholeInANarrowAndShortIPadWindow() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "requires a resizable iPad window")
        for language in ["en", "ko"] {
            for large in [false, true] {
                openSelection(language, large: large)
                UITestSupport.resizeWindow(of: app, to: CGSize(width: 375, height: 375))
                let window = app.windows.firstMatch.frame
                XCTAssertLessThanOrEqual(window.width, 400, "the regression needs a narrow window")
                XCTAssertLessThanOrEqual(window.height, 500, "the regression needs a short window")
                let name = "narrow-connection-\(language)-\(large ? "largest" : "normal")"
                UITestSupport.attachScreenshot(name, to: self)
                try UITestSupport.assertDrawnText(language == "ko" ? "런치패드 없음" : "No Launchpad",
                    in: app, languages: language == "ko" ? ["ko-KR", "en-US"] : ["en-US"], name: name + "-text", to: self)
                for identifier in ["midi.status.action", "midi.webGuide", "midi.confirm"] {
                    let button = app.buttons[identifier]
                    XCTAssertTrue(UITestSupport.isFullyVisible(button, in: app), "hidden control: \(identifier)")
                    XCTAssertGreaterThanOrEqual(button.frame.width, 44)
                    XCTAssertGreaterThanOrEqual(button.frame.height, 44)
                }
                UITestSupport.attachText("window: \(window); status: \(app.staticTexts["midi.status"].frame); confirm: \(app.buttons["midi.confirm"].frame)",
                    name: name + "-bounds", to: self)
                UITestSupport.resizeWindow(of: app, to: UITestSupport.screenSize)
            }
        }
    }

    @MainActor func testWebGuideOpensSafariAndSelectionSurvivesReturn() {
        openSelection("en")
        app.buttons["Launchpad MK2"].firstMatch.tap()
        app.buttons["midi.webGuide"].tap()
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        XCTAssertTrue(safari.wait(for: .runningForeground, timeout: 15))
        UITestSupport.attachScreenshot("web-guide-opened", to: self)
        app.activate()
        XCTAssertTrue(app.buttons["midi.confirm"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["midi.model.name"].label, "Launchpad MK2")
        UITestSupport.attachScreenshot("web-guide-return", to: self)
    }

    @MainActor func testRejectedWebOpenShowsOnlyAShortAlertAndKeepsTheSelection() {
        for language in ["en", "ko"] {
            openSelection(language, rejectLink: true)
            app.buttons["Launchpad MK2"].firstMatch.tap()
            app.buttons["midi.webGuide"].tap()
            let alert = app.alerts.firstMatch
            XCTAssertTrue(alert.waitForExistence(timeout: 5))
            XCTAssertTrue(alert.staticTexts[language == "ko" ? "웹 안내를 열지 못했어요" : "Couldn't open the web guide"].exists)
            alert.buttons.firstMatch.tap()
            XCTAssertEqual(app.staticTexts["midi.model.name"].label, "Launchpad MK2")
            XCTAssertTrue(app.buttons["midi.confirm"].exists)
        }
    }
}
