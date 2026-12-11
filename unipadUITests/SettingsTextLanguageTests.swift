//
//  SettingsTextLanguageTests.swift
//  unipadUITests
//
//  Every line Settings draws comes from Localizable.strings or the system's own
//  language names, including the MIDI status, the app's language and the storage
//  count, which used to be English literals on every device. Each test launches in one language,
//  requires those lines in that language and that no English literal is left,
//  and attaches a shot of both categories.
//

import XCTest

final class SettingsTextLanguageTests: XCTestCase {

    private struct Language {
        let code: String
        let locale: String
        let information: String
        let storage: String
        let notConnected: String
        /// The app's language as the Information pane names it, in that language.
        let languageName: String
        /// `settings_unipack_count` with the number left out, so any count matches.
        let unipackCountFragment: String
    }

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    private func check(_ language: Language) {
        app = XCUIApplication()
        app.launchArguments += UITestSupport.launchArguments(language: language.code, locale: language.locale)
        app.launch()
        UITestSupport.dismissSystemAlerts()
        XCTAssertTrue(app.buttons["gearshape"].waitForExistence(timeout: 30), "[\(language.code)] home never appeared")
        app.buttons["gearshape"].tap()
        XCTAssertTrue(app.buttons[language.information].waitForExistence(timeout: 10),
                      "[\(language.code)] settings never opened")

        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "value == %@", language.notConnected)).firstMatch
                        .waitForExistence(timeout: 5),
                      "[\(language.code)] MIDI status is not \"\(language.notConnected)\"")
        UITestSupport.attachScreenshot("\(language.code)-settings-device", to: self)
        if language.code != "en" {
            XCTAssertFalse(app.buttons.matching(NSPredicate(format: "value == %@", "Not connected")).firstMatch.exists,
                           "[\(language.code)] MIDI status is still English")
        }
        UITestSupport.chooseSettingsCategory(language.information, in: app)
        let named = NSPredicate(format: "label CONTAINS %@", language.languageName)
        let languageRow = app.descendants(matching: .any).matching(named).firstMatch
        let pane = app.scrollViews.containing(named).firstMatch
        XCTAssertTrue(UITestSupport.scrollIntoView(languageRow, in: pane, app: app, maxSwipes: 4),
                      "[\(language.code)] the language row does not say \"\(language.languageName)\"")
        UITestSupport.attachScreenshot("\(language.code)-settings-info", to: self)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Translated by")).firstMatch.exists,
                       "[\(language.code)] the translator line is still shown")

        app.buttons[language.storage].tap()
        let count = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", language.unipackCountFragment)).firstMatch
        XCTAssertTrue(count.waitForExistence(timeout: 10),
                      "[\(language.code)] storage count does not contain \"\(language.unipackCountFragment)\"")
        UITestSupport.attachScreenshot("\(language.code)-settings-storage", to: self)
    }

    @MainActor
    func testEnglish() {
        check(Language(code: "en", locale: "en_US", information: "Information", storage: "Storage",
                       notConnected: "Not connected", languageName: "English", unipackCountFragment: " UniPacks"))
    }

    @MainActor
    func testKorean() {
        check(Language(code: "ko", locale: "ko_KR", information: "정보", storage: "저장소",
                       notConnected: "연결 안 됨", languageName: "한국어", unipackCountFragment: "개의 유니팩"))
    }

    @MainActor
    func testGerman() {
        check(Language(code: "de", locale: "de_DE", information: "Informationen", storage: "Speicher",
                       notConnected: "Nicht verbunden", languageName: "Deutsch", unipackCountFragment: " UniPacks"))
    }
}
