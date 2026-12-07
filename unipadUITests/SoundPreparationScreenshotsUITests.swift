import XCTest

/// Real-build pictures of the preparation status for design review: progress, a failed file and
/// the autoplay wait at once, then the reload confirmation, in Korean and English, at the default
/// text size and the largest accessibility size. Elements are found by identifier so every
/// language takes the same path; the assertions make sure each picture shows its state and that
/// the status holds no sentence, only its percentage and the failure icon.
final class SoundPreparationScreenshotsUITests: XCTestCase {
    private struct Variant {
        let language: String
        let locale: String
        let play: String
        let autoPlay: String
        let largestText: Bool
        var name: String { "\(language)-\(largestText ? "largest" : "default")" }
    }

    private let variants = [
        Variant(language: "ko", locale: "ko_KR", play: "재생", autoPlay: "자동재생", largestText: false),
        Variant(language: "ko", locale: "ko_KR", play: "재생", autoPlay: "자동재생", largestText: true),
        Variant(language: "en", locale: "en_US", play: "Play", autoPlay: "Autoplay", largestText: false),
        Variant(language: "en", locale: "en_US", play: "Play", autoPlay: "Autoplay", largestText: true),
    ]

    @MainActor
    func testCombinedStatusAndReloadConfirmation() throws {
        continueAfterFailure = false
        // The play screen is landscape-only; an iPad simulator starts upright.
        XCUIDevice.shared.orientation = .landscapeLeft
        for variant in variants {
            try XCTContext.runActivity(named: variant.name) { _ in try capture(variant) }
        }
    }

    @MainActor
    private func capture(_ variant: Variant) throws {
        let token = UUID().uuidString
        let app = XCUIApplication()
        app.launchArguments = UITestSupport.launchArguments(language: variant.language, locale: variant.locale,
                                                            library: "preparing-sounds-failure", token: token,
                                                            isolated: true)
        // A simulator keeps the theme chosen last; these pictures are of the default theme.
        app.launchArguments += ["-SelectedTheme", "kim.jisub.unipad"]
        if variant.largestText {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        }
        app.launch()
        defer { app.terminate() }
        UITestSupport.dismissSystemAlerts()

        let card = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Sound Preparation Failure Fixture")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 30), "the fixture was not staged")
        card.tap()
        let play = app.buttons[variant.play].firstMatch
        if play.waitForExistence(timeout: 5) { play.tap() } else { card.tap() }

        let status = element("soundPreparationStatus", in: app)
        XCTAssertTrue(status.waitForExistence(timeout: 30))
        XCTAssertTrue(element("soundPreparationProgress", in: app).waitForExistence(timeout: 10))
        expectOnlyThePercentage(in: status)
        XCTAssertTrue(UITestSupport.waitForHiddenWindowsPillToGo(timeout: 30))
        UITestSupport.attachScreenshot("\(variant.name)-01-loading", to: self)

        // The unreadable file of the visible chain fails, released here unless it was refused before
        // decoding; chain 2's file, which autoplay needs, stays held.
        let failure = element("soundPreparationFailure", in: app)
        if !failure.waitForExistence(timeout: 3) { release(token) }
        XCTAssertTrue(failure.waitForExistence(timeout: 20))
        app.buttons["line.3.horizontal"].tap()
        let autoPlay = app.buttons[variant.autoPlay]
        XCTAssertTrue(autoPlay.waitForExistence(timeout: 5))
        autoPlay.tap()
        let transport = app.buttons["play.fill"]
        XCTAssertTrue(transport.waitForExistence(timeout: 5))
        transport.tap()
        XCTAssertEqual(transport.label, variant.play, "a waiting request must not start the song")
        XCTAssertTrue(element("soundPreparationProgress", in: app).exists)
        XCTAssertTrue(failure.exists)
        expectOnlyThePercentage(in: status)
        UITestSupport.attachScreenshot("\(variant.name)-02-loading-failure-autoplay", to: self)

        for _ in 0..<3 { release(token) }
        XCTAssertTrue(element("soundPreparationProgress", in: app).waitForNonExistence(timeout: 20))
        app.buttons["line.3.horizontal"].tap()
        let details = app.buttons["soundLoadDetailsButton"]
        XCTAssertTrue(details.waitForExistence(timeout: 10))
        details.tap()
        let retry = app.buttons["soundLoadRetryButton"]
        XCTAssertTrue(retry.waitForExistence(timeout: 10))
        UITestSupport.attachScreenshot("\(variant.name)-03-failure-details", to: self)
        retry.tap()
        XCTAssertTrue(app.buttons["soundLoadConfirmReload"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["soundLoadCancelReload"].exists)
        UITestSupport.attachScreenshot("\(variant.name)-04-reload-confirmation", to: self)
    }

    /// The status's only text is its percentage; a failure is an icon, never a sentence. Read for a
    /// second so a sentence arriving a moment late is caught too.
    private func expectOnlyThePercentage(in status: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let end = Date().addingTimeInterval(1)
        repeat {
            let texts = status.staticTexts.allElementsBoundByIndex
            guard texts.map(\.identifier) == (texts.isEmpty ? [] : ["soundPreparationProgress"]) else {
                return XCTFail("the status shows text other than its percentage: \(texts.map(\.label))",
                               file: file, line: line)
            }
        } while Date() < end
    }

    private func element(_ id: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func release(_ token: String) {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName(rawValue: "unipad.preparation.release.\(token)" as CFString), nil, nil, true)
    }
}
