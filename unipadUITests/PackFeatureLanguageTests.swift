import XCTest

final class PackFeatureLanguageTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = true
        XCUIDevice.shared.orientation = .landscapeLeft
    }

    @MainActor
    private func check(language: String, locale: String, autoplay: String, large: Bool) {
        let app = XCUIApplication()
        app.launchArguments = UITestSupport.isolatedLibraryLaunchArguments(language: language, locale: locale)
        if large {
            // The largest system size, which the app draws at its cap.
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        }
        app.launch()
        defer { app.terminate() }
        UITestSupport.dismissSystemAlerts()
        XCTAssertTrue(app.buttons["gearshape"].waitForExistence(timeout: 30))
        let prefix = "\(language)-\(large ? "accessibility-xxxl" : "default")"

        let home = app.scrollViews["main.packList"]
        let indicator = home.buttons.matching(NSPredicate(format: "label ENDSWITH %@", autoplay)).firstMatch
        XCTAssertTrue(indicator.waitForExistence(timeout: 5), "home rows must name the autoplay feature")
        UITestSupport.attachScreenshot("\(prefix)-home", to: self)

        let store = UITestSupport.openStore(in: app, testCase: self)
        let rows = store.buttons.matching(identifier: "store.row")
            .matching(NSPredicate(format: "label BEGINSWITH %@", "Downloaded Fixture, "))
        let row = rows.firstMatch
        guard row.waitForExistence(timeout: 10) else {
            XCTFail("the downloaded fixture must have a store row button")
            return
        }
        XCTAssertEqual(rows.count, 1, "the fixture must identify exactly one store row")
        XCTAssertTrue(row.label.hasSuffix(", \(autoplay)"), "the fixture row must name autoplay in the selected language")
        UITestSupport.attachScreenshot("\(prefix)-store-list", to: self)

        row.tap()
        let badge = app.staticTexts[autoplay].firstMatch
        XCTAssertTrue(badge.waitForExistence(timeout: 5), "store details must translate the autoplay badge")
        if badge.exists {
            XCTAssertTrue(app.windows.firstMatch.frame.contains(badge.frame), "the badge must remain on screen")
        }
        UITestSupport.attachScreenshot("\(prefix)-store-detail", to: self)
    }

    @MainActor func testEnglish() {
        check(language: "en", locale: "en_US", autoplay: "Autoplay", large: false)
    }

    @MainActor func testGerman() {
        check(language: "de", locale: "de_DE", autoplay: "Automatische Wiedergabe", large: false)
    }

    @MainActor func testKorean() {
        check(language: "ko", locale: "ko_KR", autoplay: "자동재생", large: false)
    }

    @MainActor func testJapanese() {
        check(language: "ja", locale: "ja_JP", autoplay: "\u{81ea}\u{52d5}\u{518d}\u{751f}", large: false)
    }

    @MainActor func testEnglishLargestText() {
        check(language: "en", locale: "en_US", autoplay: "Autoplay", large: true)
    }

    @MainActor func testKoreanLargestText() {
        check(language: "ko", locale: "ko_KR", autoplay: "자동재생", large: true)
    }

    @MainActor func testJapaneseLargestText() {
        check(language: "ja", locale: "ja_JP", autoplay: "\u{81ea}\u{52d5}\u{518d}\u{751f}", large: true)
    }
}
