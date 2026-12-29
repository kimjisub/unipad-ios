import XCTest

/// The pack editor on a silent pack of its own: nothing reaches the pack before a save, a save survives a
/// new launch, and every part is on screen in each window.
final class PackEditUITests: XCTestCase {
    private var app: XCUIApplication!
    private static let title = "Editor Fixture"

    override func setUpWithError() throws { continueAfterFailure = false }
    override func tearDown() { app?.terminate() }

    @MainActor
    private func launch(token: String = UUID().uuidString, language: String = "en", locale: String = "en_US", arguments: [String] = []) {
        XCUIDevice.shared.orientation = .landscapeLeft
        app = XCUIApplication()
        app.launchArguments = UITestSupport.launchArguments(language: language, locale: locale, library: "editor", token: token, isolated: true)
            + ["-SelectedTheme", "default"] + arguments
        app.launch()
        UITestSupport.dismissSystemAlerts()
    }

    private func shot(_ name: String) { UITestSupport.attachScreenshot(name, to: self) }

    private func waitUntil(_ element: XCUIElement, _ format: String, timeout: TimeInterval = 10, _ message: String) {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: format), object: element)
        XCTAssertEqual(XCTWaiter().wait(for: [expectation], timeout: timeout), .completed, message)
    }

    private func pad(_ x: Int, _ y: Int) -> XCUIElement { app.descendants(matching: .any)["editPad.\(x).\(y)"].firstMatch }

    /// Saves, then leaves with the same button, which has nothing left to save.
    private func saveAndClose() {
        app.buttons["editSave"].tap()
        XCTAssertTrue(app.staticTexts["editNotice"].waitForExistence(timeout: 20), "the save did not say it was done")
        waitUntil(app.buttons["editUndo"], "exists == true", "the editor left before it was closed")
        app.buttons["editSave"].tap()
        XCTAssertTrue(app.buttons["editSave"].waitForNonExistence(timeout: 10), "the editor did not close")
    }

    /// The first keyboard after a boot comes late, and moves what is on screen when it does. A simulator
    /// with a hardware keyboard shows none.
    private func waitForKeyboard() {
        _ = app.keyboards.firstMatch.waitForExistence(timeout: 5)
        sleep(1)
    }

    /// Typing can put the keyboard away and back, and an alert moves with it: a tap aimed in between misses.
    private func tapOnceStill(_ element: XCUIElement) {
        var last = CGRect.null
        var still = 0
        let deadline = Date().addingTimeInterval(10)
        while still < 4, Date() < deadline {
            let frame = element.frame
            still = frame == last ? still + 1 : 0
            last = frame
            Thread.sleep(forTimeInterval: 0.4)
        }
        XCTAssertGreaterThanOrEqual(still, 4, "the button kept moving")
        element.tap()
    }

    // MARK: - Autoplay

    @MainActor
    func testAFitIsSavedSurvivesALaunchAndIsRestored() {
        let token = UUID().uuidString
        launch(token: token)
        UITestSupport.openPackEditor(titled: Self.title, in: app)
        app.buttons["editTab.autoPlay"].tap()
        let first = app.buttons["editStep.1"]
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertEqual(first.label, "Step 1, pad 1-1, Chain 1, 120 ms")
        XCTAssertFalse(app.buttons["editRestore"].exists, "a pack never changed has nothing to restore")

        let fit = app.buttons["editFit"]
        fit.tap()
        waitUntil(fit, "isSelected == true", timeout: 20, "the fit never finished")
        XCTAssertEqual(first.label, "Step 1, pad 1-1, Chain 1, 400 ms, was 120 ms")
        shot("fit-old-and-new-waits")
        fit.tap()
        waitUntil(fit, "isSelected == false", "the fit was not taken back")
        XCTAssertEqual(first.label, "Step 1, pad 1-1, Chain 1, 120 ms")
        fit.tap()
        waitUntil(fit, "isSelected == true", timeout: 20, "the fit never finished")
        saveAndClose()

        // A new launch reads the pack from disk.
        app.terminate()
        launch(token: token)
        UITestSupport.openPackEditor(titled: Self.title, in: app)
        app.buttons["editTab.autoPlay"].tap()
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertEqual(first.label, "Step 1, pad 1-1, Chain 1, 400 ms")
        app.buttons["editRestore"].tap()
        waitUntil(first, "label ENDSWITH '120 ms'", "the earlier autoplay did not come back")
        app.buttons["editUndo"].tap()
        waitUntil(first, "label ENDSWITH '400 ms'", "undo did not take the restore back")
    }

    @MainActor
    func testRecordingAsksThenWritesWhatIsPlayedAndLeavingAsksToo() {
        launch()
        UITestSupport.openPackEditor(titled: Self.title, in: app)
        app.buttons["editTab.autoPlay"].tap()
        app.buttons["editRecord"].tap()
        let question = app.alerts["Replace the current autoplay?"]
        XCTAssertTrue(question.waitForExistence(timeout: 5))
        question.buttons["Tap to record"].tap()
        let stop = app.buttons["editStopRecord"]
        XCTAssertTrue(stop.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["editTab.sound"].isEnabled, "the parts hold still while recording")
        pad(1, 2).tap()
        pad(1, 3).tap()
        shot("recording")
        stop.tap()
        let first = app.buttons["editStep.1"]
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertTrue(first.label.hasPrefix("Step 1, pad 1-2, Chain 1, "), first.label)
        XCTAssertTrue(app.buttons["editStep.2"].label.hasPrefix("Step 2, pad 1-3"))
        XCTAssertFalse(app.buttons["editStep.3"].exists)

        app.buttons["editBack"].tap()
        let leaving = app.alerts["Leave without saving?"]
        XCTAssertTrue(leaving.waitForExistence(timeout: 5))
        shot("leave-question")
        leaving.buttons["Discard"].tap()
        XCTAssertTrue(app.buttons["editSave"].waitForNonExistence(timeout: 10))
        UITestSupport.openPackEditor(titled: Self.title, in: app)
        app.buttons["editTab.autoPlay"].tap()
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertEqual(first.label, "Step 1, pad 1-1, Chain 1, 120 ms", "a discarded recording must not reach the pack")
    }

    @MainActor
    func testPlayingFollowsTheStepsAndStops() {
        launch()
        UITestSupport.openPackEditor(titled: Self.title, in: app)
        app.buttons["editTab.autoPlay"].tap()
        app.buttons["editPlay"].tap()
        let stop = app.buttons["editStop"]
        XCTAssertTrue(stop.waitForExistence(timeout: 5))
        // The fixture's last step comes 60 s after the one before it, which stays chosen.
        waitUntil(app.buttons["editStep.4"], "isSelected == true", "the list does not follow the song")
        stop.tap()
        XCTAssertTrue(app.buttons["editPlay"].waitForExistence(timeout: 5))
    }

    // MARK: - Sounds and info

    @MainActor
    func testSoundsAreAddedSetAndRemoved() {
        launch()
        UITestSupport.openPackEditor(titled: Self.title, in: app)
        pad(2, 1).tap()
        XCTAssertEqual(app.staticTexts["editTitle"].label, "Pad 2-1")
        XCTAssertFalse(app.buttons["editSound.1"].exists)
        app.buttons["editAddSound"].tap()
        let fromPack = app.buttons["From this pack"]
        XCTAssertTrue(fromPack.waitForExistence(timeout: 5))
        fromPack.tap()
        let sound = app.buttons["editPackSound"].firstMatch
        XCTAssertTrue(sound.waitForExistence(timeout: 5))
        shot("pack-sounds")
        sound.tap()
        XCTAssertTrue(app.buttons["editSound.1"].waitForExistence(timeout: 5))

        let times = app.buttons["editRepeat"]
        times.tap()
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        waitForKeyboard()
        field.typeText(XCUIKeyboardKey.delete.rawValue + "3")
        shot("repeat")
        tapOnceStill(app.buttons["Apply"])
        waitUntil(times, "label CONTAINS '3×'", "the repeat did not change")
        app.buttons["editThenChain"].tap()
        let chain = app.buttons["Chain 2"].firstMatch
        XCTAssertTrue(chain.waitForExistence(timeout: 5))
        chain.tap()
        waitUntil(app.buttons["editThenChain"], "label CONTAINS '2'", "the chain did not change")
        shot("sound-set")
        saveAndClose()

        UITestSupport.openPackEditor(titled: Self.title, in: app)
        pad(2, 1).tap()
        XCTAssertTrue(times.waitForExistence(timeout: 5))
        XCTAssertTrue(times.label.contains("3×"), "the saved pack lost the repeat: \(times.label)")
        app.buttons["editRemoveSound"].tap()
        XCTAssertTrue(app.buttons["editSound.1"].waitForNonExistence(timeout: 5))
    }

    /// The first row's handle dragged below the second changes which sound the first press plays.
    @MainActor
    func testDraggingAHandleChangesTheOrder() {
        launch()
        UITestSupport.openPackEditor(titled: Self.title, in: app)
        let first = app.buttons["editSound.1"], second = app.buttons["editSound.2"]
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        XCTAssertTrue(first.label.hasPrefix("kick") && second.label.hasPrefix("snare"))
        let handle = first.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: -16, dy: first.frame.height / 2))
        handle.press(forDuration: 0.1, thenDragTo: handle.withOffset(CGVector(dx: 0, dy: second.frame.midY - first.frame.midY)),
                     withVelocity: .slow, thenHoldForDuration: 0.3)
        waitUntil(first, "label BEGINSWITH 'snare'", "the dragged sound did not move")
        XCTAssertTrue(second.label.hasPrefix("kick"))
        app.buttons["editUndo"].tap()
        waitUntil(first, "label BEGINSWITH 'kick'", "undo did not put it back")
    }

    @MainActor
    func testInfoIsTypedAboveTheKeyboardAndAWrongAddressIsHeldBack() {
        launch()
        UITestSupport.openPackEditor(titled: Self.title, in: app)
        app.buttons["editTab.info"].tap()
        let website = app.textFields["editInfo.website"]
        XCTAssertTrue(website.waitForExistence(timeout: 5))
        website.tap()
        waitForKeyboard()
        website.typeText("javascript:x")
        XCTAssertTrue(app.staticTexts["editInfoError"].waitForExistence(timeout: 5))
        shot("info-keyboard")
        if app.keyboards.firstMatch.exists {
            XCTAssertLessThanOrEqual(website.frame.maxY, app.keyboards.firstMatch.frame.minY + 1, "the keyboard covers the field")
        }
        website.typeText("\n")
        app.buttons["editSave"].tap()
        XCTAssertFalse(app.staticTexts["editNotice"].waitForExistence(timeout: 2), "a wrong address must not be saved")
        app.buttons["editUndo"].tap()
        XCTAssertTrue(app.staticTexts["editInfoError"].waitForNonExistence(timeout: 5))
    }

    // MARK: - Windows

    /// The play menu and each part of the editor on this screen, and on an iPad in windows of other shapes.
    @MainActor
    func testEveryPartIsOnScreenInEachWindow() {
        launch(language: "ko", locale: "ko_KR")
        XCTAssertTrue(app.buttons["gearshape"].waitForExistence(timeout: 30))
        walkWindow("full")
        guard UITestSupport.isPad else { return }
        XCUIDevice.shared.orientation = .portrait
        sleep(2)
        walkWindow("upright")
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)
        let screen = UITestSupport.screenSize
        defer { UITestSupport.fillScreen(of: app) }
        // Shapes of a tall window, half and two thirds of the screen, and a home button phone in landscape.
        for (name, size) in [("tall", CGSize(width: 640, height: screen.height - 60)), ("half", CGSize(width: screen.width / 2, height: screen.height - 60)),
                             ("low", CGSize(width: 760, height: 460))] {
            UITestSupport.resizeWindow(of: app, to: size)
            walkWindow(name)
        }
    }

    @MainActor
    private func walkWindow(_ name: String) {
        UITestSupport.openPackEditor(titled: Self.title, in: app)
        for tab in ["sound", "autoPlay", "info"] {
            app.buttons["editTab.\(tab)"].tap()
            sleep(1)
            shot("\(name)-edit-\(tab)")
            expectOnScreen(["editBack", "editTab.sound", "editTab.autoPlay", "editTab.info", "editUndo", "editRedo", "editSave"], name)
        }
        app.buttons["editBack"].tap()
        let play = app.buttons["main.pack.play"]
        XCTAssertTrue(play.waitForExistence(timeout: 10))
        shot("\(name)-main")
        play.tap()
        let menu = app.buttons["line.3.horizontal"]
        XCTAssertTrue(menu.waitForExistence(timeout: 20))
        sleep(1)
        menu.tap()
        XCTAssertTrue(app.buttons["menuClose"].waitForExistence(timeout: 5))
        sleep(1)
        shot("\(name)-play-menu")
        expectOnScreen(["menuClose", "traceOptions", "play_mode_none", "play_mode_autoPlay", "play_mode_guidePlay", "play_mode_stepPractice",
                        "rectangle.portrait.and.arrow.right"], name)
        for option in ["Trace Log", "Pro Light Mode", "SlideEnabled"] {
            XCTAssertTrue(UITestSupport.isFullyVisible(app.switches[option].firstMatch, in: app), "\(name): \(option) is not wholly on screen")
        }
        app.buttons["rectangle.portrait.and.arrow.right"].tap()
        XCTAssertTrue(play.waitForExistence(timeout: 10))
    }

    @MainActor
    private func expectOnScreen(_ ids: [String], _ name: String) {
        for id in ids {
            let button = app.buttons[id]
            XCTAssertTrue(UITestSupport.isFullyVisible(button, in: app), "\(name): \(id) is not wholly on screen")
            XCTAssertGreaterThanOrEqual(button.frame.height, 43.5, "\(name): \(id) is too small to touch")
        }
    }
}
