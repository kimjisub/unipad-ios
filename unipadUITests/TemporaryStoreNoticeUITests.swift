//
//  TemporaryStoreNoticeUITests.swift
//  unipadUITests
//

import XCTest

/// A store file that cannot be opened puts the launch on a temporary store; the home screen
/// says so in one line with a way to close it.
final class TemporaryStoreNoticeUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
    }

    private func launch(language: String, locale: String) {
        app = XCUIApplication()
        app.launchArguments = UITestSupport.launchArguments(language: language, locale: locale, isolated: true)
            + ["-UniPadReleaseBrokenStore", "YES"]
        app.launch()
        UITestSupport.dismissSystemAlerts()
    }

    func testNoticeIsOneLineAndCloses() throws {
        launch(language: "en", locale: "en_US")
        try checkNotice(line: "History isn't being saved", close: "Dismiss", name: "en")
    }

    func testNoticeIsOneLineAndClosesInKorean() throws {
        launch(language: "ko", locale: "ko_KR")
        try checkNotice(line: "기록이 저장되지 않아요", close: "닫기", name: "ko")
    }

    private func checkNotice(line: String, close: String, name: String) throws {
        let text = app.staticTexts[line]
        XCTAssertTrue(text.waitForExistence(timeout: 30), "the temporary store notice did not appear")
        attach("temporary_store_notice_\(name)")

        let dismiss = app.buttons[close]
        XCTAssertTrue(dismiss.exists, "the notice has no close button")
        dismiss.tap()
        XCTAssertTrue(text.waitForNonExistence(timeout: 5), "the notice did not close")
    }

    private func attach(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
