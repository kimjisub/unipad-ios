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
        let outputStopped: String
        let autoPlayStopped: String
        let largestText: Bool
        var name: String { "\(language)-\(largestText ? "largest" : "default")" }
    }

    private let variants = [
        Variant(language: "ko", locale: "ko_KR", play: "재생", autoPlay: "자동재생",
                outputStopped: "소리 출력 멈춤", autoPlayStopped: "자동 연주 멈춤", largestText: false),
        Variant(language: "ko", locale: "ko_KR", play: "재생", autoPlay: "자동재생",
                outputStopped: "소리 출력 멈춤", autoPlayStopped: "자동 연주 멈춤", largestText: true),
        Variant(language: "en", locale: "en_US", play: "Play", autoPlay: "Autoplay",
                outputStopped: "Sound output stopped", autoPlayStopped: "Auto-play stopped", largestText: false),
        Variant(language: "en", locale: "en_US", play: "Play", autoPlay: "Autoplay",
                outputStopped: "Sound output stopped", autoPlayStopped: "Auto-play stopped", largestText: true),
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

    /// A stopped performance is a red mark on the menu button and the status's icon; the menu's
    /// first row names the stop in a few words. A stopped output has no failed file, so the row goes
    /// straight to loading again; autoplay stops because a file was lost, so the row lists that file
    /// first, as a real stop does.
    @MainActor
    func testStoppedPlaybackShowsInTheMenu() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        for variant in variants {
            try XCTContext.runActivity(named: variant.name) { _ in try captureStops(variant) }
        }
    }

    @MainActor
    private func captureStops(_ variant: Variant) throws {
        let token = UUID().uuidString
        let app = launch(variant, library: "preparing-sounds", token: token)
        defer { app.terminate() }
        open("Sound Preparation Fixture", variant, in: app)

        // The preparation gate holds each file until released.
        let progress = element("soundPreparationProgress", in: app)
        XCTAssertTrue(progress.waitForExistence(timeout: 30))
        for _ in 0..<3 { release(token) }
        XCTAssertTrue(progress.waitForNonExistence(timeout: 20))
        XCTAssertTrue(UITestSupport.waitForHiddenWindowsPillToGo(timeout: 30))
        let menu = app.buttons["line.3.horizontal"]
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        let plainMenu = menu.label
        XCTAssertFalse(element("soundPreparationStatus", in: app).exists, "nothing went wrong yet")

        stop(.output, token: token)
        try expectStop(variant.outputStopped, menu: menu, in: app, picture: "\(variant.name)-05-output-stopped")

        // Loading again opens the pack on a fresh model whose output works. The gate holds the pack
        // opened again too, so autoplay below is chosen only once every sound is ready.
        app.buttons["soundLoadConfirmReload"].tap()
        XCTAssertTrue(progress.waitForExistence(timeout: 30), "the pack opened again prepares its sounds")
        for _ in 0..<3 { release(token) }
        XCTAssertTrue(progress.waitForNonExistence(timeout: 20), "every sound is ready")
        XCTAssertFalse(element("soundPreparationFailure", in: app).exists)
        XCTAssertTrue(menu.waitForExistence(timeout: 20))
        XCTAssertEqual(menu.label, plainMenu, "a pack opened again has no red mark")

        menu.tap()
        let autoPlay = app.buttons[variant.autoPlay]
        tapOnceSettled(autoPlay)
        // Every sound is ready, so choosing autoplay starts the song at once.
        XCTAssertTrue(app.buttons["pause.fill"].waitForExistence(timeout: 10), "the song starts")
        let transport = app.buttons["play.fill"]
        stop(.autoplay, token: token)
        XCTAssertTrue(transport.waitForExistence(timeout: 5), "the song stops")
        // Chain 2's first pad, the one autoplay starts with, plays c.wav.
        try expectStop(variant.autoPlayStopped, lostFile: "c.wav", menu: menu, in: app,
                       picture: "\(variant.name)-08-autoplay-stopped")
        app.buttons["soundLoadCancelReload"].tap()
        XCTAssertTrue(app.buttons["soundLoadRetryButton"].waitForExistence(timeout: 5),
                      "cancelling returns to the list of the lost file")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "c.wav")).firstMatch.exists)
    }

    /// The play screen shows the stop only as icons and the menu row in its few words. The row
    /// lists the lost file, if any, under the same title, then leads to the reload confirmation.
    @MainActor
    private func expectStop(_ summary: String, lostFile: String? = nil, menu: XCUIElement, in app: XCUIApplication,
                            picture: String) throws {
        let failure = element("soundPreparationFailure", in: app)
        XCTAssertTrue(failure.waitForExistence(timeout: 10), "the status shows its failure icon")
        expectOnlyThePercentage(in: element("soundPreparationStatus", in: app))
        XCTAssertTrue(menu.label.hasSuffix(", " + summary), "the menu button carries the mark: \(menu.label)")
        UITestSupport.attachScreenshot(picture, to: self)

        menu.tap()
        let row = app.buttons["soundLoadDetailsButton"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertEqual(row.label, summary)
        tapOnceSettled(row, screenshot: picture + "-menu")
        let page = app.descendants(matching: .any).matching(identifier: "soundLoadMenuPage").firstMatch
        let retry = app.buttons["soundLoadRetryButton"]
        let confirm = app.buttons["soundLoadConfirmReload"]
        if let lostFile {
            XCTAssertTrue(retry.waitForExistence(timeout: 5), "the lost file is listed first")
            XCTAssertFalse(confirm.exists, "the list comes before the confirmation")
            let words = page.staticTexts.allElementsBoundByIndex.map(\.label)
            XCTAssertEqual(words.first, summary, "the list is titled with the row's words")
            // The file's row reads its name and then why it cannot play.
            XCTAssertTrue(words.dropFirst().first?.hasPrefix(lostFile) == true, "the list names the lost file: \(words)")
            UITestSupport.attachScreenshot(picture + "-files", to: self)
            retry.tap()
        }
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertFalse(retry.exists, lostFile == nil ? "no empty file list in between" : "the list gave way")
        XCTAssertTrue(app.staticTexts[summary].exists, "the page is titled with the row's words")
        let words = page.staticTexts.allElementsBoundByIndex.map(\.label)
        XCTAssertEqual(words, [summary], "the page holds no sentence besides its title and buttons")
        UITestSupport.attachScreenshot(picture + "-reload", to: self)
    }

    @MainActor
    private func launch(_ variant: Variant, library: String, token: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = UITestSupport.launchArguments(language: variant.language, locale: variant.locale,
                                                            library: library, token: token, isolated: true)
        // A simulator keeps the theme chosen last; these pictures are of the default theme.
        app.launchArguments += ["-SelectedTheme", "kim.jisub.unipad"]
        if variant.largestText {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        }
        app.launch()
        UITestSupport.dismissSystemAlerts()
        return app
    }

    @MainActor
    private func open(_ title: String, _ variant: Variant, in app: XCUIApplication) {
        let card = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 30), "the fixture was not staged")
        card.tap()
        let play = app.buttons[variant.play].firstMatch
        if play.waitForExistence(timeout: 5) { play.tap() } else { card.tap() }
    }

    @MainActor
    private func capture(_ variant: Variant) throws {
        let token = UUID().uuidString
        let app = launch(variant, library: "preparing-sounds-failure", token: token)
        defer { app.terminate() }
        open("Sound Preparation Failure Fixture", variant, in: app)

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
        // With failed files to list, cancelling returns to the list rather than the menu.
        app.buttons["soundLoadCancelReload"].tap()
        XCTAssertTrue(retry.waitForExistence(timeout: 5))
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

    /// The menu slides in; a tap aimed at a button still moving lands outside the panel and
    /// closes it, so wait for the button to stop first.
    @MainActor
    private func tapOnceSettled(_ button: XCUIElement, screenshot: String? = nil) {
        XCTAssertTrue(UITestSupport.waitForSettledFrame(timeout: 5,
            waitForArrival: { button.waitForExistence(timeout: $0) },
            frame: {
                guard button.isHittable else { return nil }
                return UITestSupport.currentFrame(of: button)
            }), "\(button) must stop moving before it is tapped")
        if let screenshot { UITestSupport.attachScreenshot(screenshot, to: self) }
        button.tap()
    }

    private enum Stop: String { case output, autoplay }

    private func stop(_ kind: Stop, token: String) {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName(rawValue: "unipad.sound.stop.\(kind.rawValue).\(token)" as CFString), nil, nil, true)
    }

    private func release(_ token: String) {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName(rawValue: "unipad.preparation.release.\(token)" as CFString), nil, nil, true)
    }
}
