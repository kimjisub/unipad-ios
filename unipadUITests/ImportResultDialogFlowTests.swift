//
//  ImportResultDialogFlowTests.swift
//  unipadUITests
//
//  Imports a generated archive through the file picker in Korean, English and German and
//  checks the import-complete card: its wording, its two buttons, that OK only
//  closes it without counting a play, that Play now opens the imported pack, and
//  that tapping outside closes it.
//
//  Every launch starts from its own empty test library and generated archive, so
//  the imported copies never reach the simulator's real library.
//

import XCTest

final class ImportResultDialogFlowTests: XCTestCase {

    private struct Language {
        let code: String
        let locale: String
        let success: String
        let ok: String
        let playNow: String
        let playCount: String
    }

    private static let korean = Language(
        code: "ko", locale: "ko_KR", success: "불러오기 성공!", ok: "확인", playNow: "지금 연주", playCount: "플레이 횟수")
    private static let english = Language(
        code: "en", locale: "en_US", success: "Pack imported!", ok: "OK", playNow: "Play now", playCount: "Play Count")
    private static let german = Language(
        code: "de", locale: "de_DE", success: "Pack importiert!", ok: "OK", playNow: "Jetzt spielen", playCount: "Wiedergaben")

    private let token = UUID().uuidString
    private static let packTitle = "Downloaded Fixture"

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
    }

    private var home: XCUIElement { app.buttons["gearshape"] }
    private var okButton: XCUIElement { app.buttons["main.importResult.ok"] }
    private var playNowButton: XCUIElement { app.buttons["main.importResult.playNow"] }
    private var dialogTitle: XCUIElement { app.staticTexts["main.importResult.title"] }
    private var playGrid: XCUIElement { app.descendants(matching: .any)["playPadGrid"] }

    private func launch(_ language: Language) {
        app = XCUIApplication()
        app.launchArguments = UITestSupport.launchArguments(language: language.code, locale: language.locale,
                                                            library: "empty", token: token, file: true)
        app.launch()
        UITestSupport.dismissSystemAlerts()
        XCTAssertTrue(home.waitForExistence(timeout: 30), "[\(language.code)] home never appeared")
    }

    private func shot(_ language: Language, _ name: String) {
        UITestSupport.attachScreenshot("\(language.code)-\(name)", to: self)
    }

    /// Stable identifier of the total count, independent of translation and text layout.
    private func playCount() -> String? {
        let count = app.staticTexts["main.total.playCount"].firstMatch
        return count.waitForExistence(timeout: 5) ? count.value as? String : nil
    }

    private func importPack(_ language: Language) throws {
        UITestSupport.revealHomeCard(.import, in: app).tap()
        try UITestSupport.selectPreparedArchive(token: token, in: app)
    }

    private func assertDialog(_ language: Language, _ name: String) {
        XCTAssertTrue(dialogTitle.waitForExistence(timeout: 60), "[\(language.code)] the card never appeared")
        XCTAssertEqual(dialogTitle.label, language.success)
        XCTAssertEqual(app.staticTexts["main.importResult.packTitle"].label, Self.packTitle, "[\(language.code)] the card does not name the pack")
        XCTAssertEqual(okButton.label, language.ok)
        XCTAssertEqual(playNowButton.label, language.playNow)
        XCTAssertTrue(okButton.isHittable && playNowButton.isHittable, "[\(language.code)] a button is covered")

        let window = app.windows.firstMatch.frame
        let ok = okButton.frame, play = playNowButton.frame
        XCTAssertFalse(ok.intersects(play), "[\(language.code)] the buttons overlap")
        XCTAssertTrue(window.contains(ok) && window.contains(play), "[\(language.code)] a button is off screen")
        XCTAssertEqual(ok.midY, play.midY, accuracy: 1, "[\(language.code)] the buttons are not on one row")
        XCTAssertLessThan(ok.maxX, play.minX, "[\(language.code)] OK is not left of Play now")
        XCTAssertGreaterThan(play.width, ok.width, "[\(language.code)] Play now is not the wide button")

        let rawKeys = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'import'")).count
        XCTAssertEqual(rawKeys, 0, "[\(language.code)] a raw string key is shown")
        shot(language, "\(name)-card")
    }

    // Each action gets its own launch and file-picker session. Running both imports in
    // one test spends the per-test time allowance navigating the system picker twice.
    private func runOKFlow(_ language: Language) throws {
        launch(language)
        shot(language, "01-home")
        // An empty library shows no totals; the imported pack brings them, with nothing played.

        try importPack(language)
        assertDialog(language, "02")
        okButton.tap()
        XCTAssertFalse(dialogTitle.waitForExistence(timeout: 2), "[\(language.code)] OK did not close the card")
        XCTAssertTrue(home.waitForExistence(timeout: 5), "[\(language.code)] OK did not return home")
        XCTAssertFalse(playGrid.exists, "[\(language.code)] OK opened the play screen")
        XCTAssertEqual(playCount(), "0", "[\(language.code)] OK counted a play")
        shot(language, "03-after-ok")
    }

    private func runPlayNowFlow(_ language: Language) throws {
        launch(language)
        shot(language, "01-home")
        try importPack(language)
        assertDialog(language, "04")
        playNowButton.tap()
        XCTAssertTrue(playGrid.waitForExistence(timeout: 30), "[\(language.code)] Play now did not open the pack")
        XCTAssertFalse(dialogTitle.exists, "[\(language.code)] the card stayed over the play screen")
        sleep(2)
        shot(language, "05-play")
    }

    @MainActor
    func testKoreanOK() throws {
        try runOKFlow(Self.korean)
    }

    @MainActor
    func testKoreanPlayNow() throws {
        try runPlayNowFlow(Self.korean)
    }

    @MainActor
    func testEnglishOK() throws {
        try runOKFlow(Self.english)
    }

    @MainActor
    func testEnglishPlayNow() throws {
        try runPlayNowFlow(Self.english)
    }

    @MainActor
    func testGermanOK() throws {
        try runOKFlow(Self.german)
    }

    @MainActor
    func testGermanPlayNow() throws {
        try runPlayNowFlow(Self.german)
    }

    @MainActor
    func testTappingOutsideCloses() throws {
        launch(Self.korean)
        try importPack(Self.korean)
        XCTAssertTrue(dialogTitle.waitForExistence(timeout: 60), "the card never appeared")
        // Window coordinates stay in portrait while the app is landscape-left, so this is the
        // middle of the left edge on screen; the bottom edge is the home indicator's and never
        // reaches the app.
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.04)).tap()
        UITestSupport.attachScreenshot("ko-06-after-outside-tap", to: self)
        XCTAssertFalse(dialogTitle.waitForExistence(timeout: 2), "tapping outside did not close the card")
        XCTAssertFalse(playGrid.exists, "tapping outside opened the play screen")
    }
}
