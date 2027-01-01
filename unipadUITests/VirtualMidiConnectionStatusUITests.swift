import XCTest

/// Connection status and next actions with endpoints published by ci/midi-input-tests.sh.
/// Skipped unless that script supplies the simulator's virtual MIDI devices.
/// A virtual endpoint has no USB device behind it, so its endpoint name is the name it reports.
/// Not covered: real Launchpads and their firmware.
final class VirtualMidiConnectionStatusUITests: XCTestCase {
    private let app = XCUIApplication()
    private var device: VirtualMidiDevice!
    private var navigation: VoiceOverNavigation?

    private struct Labels {
        let korean: Bool
        init(_ language: String) { korean = language == "ko" }
        var reconnect: String { korean ? "런치패드 다시 연결하기" : "Reconnect Launchpad" }
        var connected: String { korean ? "연결됨" : "Connected" }
        var received: String { korean ? "신호 받음" : "Pad signal" }
        var disconnected: String { korean ? "연결 끊김" : "Disconnected" }
        var unknown: String { korean ? "기종 모름" : "Unknown model" }
        var openFailed: String { korean ? "열지 못함" : "Can't open" }
        var ok: String { korean ? "확인" : "OK" }
    }

    override func setUpWithError() throws {
        guard let path = ProcessInfo.processInfo.environment["UNIPAD_VIRTUAL_MIDI_DIR"] else {
            throw XCTSkip("Run ci/midi-input-tests.sh to publish virtual MIDI devices")
        }
        continueAfterFailure = true
        XCUIDevice.shared.orientation = .landscapeLeft
        device = try VirtualMidiDevice(folder: URL(fileURLWithPath: path))
    }

    override func tearDownWithError() throws {
        #if compiler(>=6.4)
        if #available(iOS 27.0, *), XCUIDevice.shared.voiceOverService.isEnabled {
            try XCUIDevice.shared.voiceOverService.disable()
        }
        #endif
        app.terminate()
        try device?.run("close")
    }

    private var status: XCUIElement { app.descendants(matching: .any)["midi.status"] }
    private var confirm: XCUIElement { app.buttons["midi.confirm"] }

    @discardableResult
    @MainActor private func openSelection(with name: String?, language: String = "en", extra: [String] = [],
                               keepCountdown: Bool = false, voiceOver: Bool = false) throws -> Labels {
        let labels = Labels(language)
        if keepCountdown, let name { try device.run("open \(name)") } else { try device.run("close") }
        if voiceOver { navigation = try VoiceOverNavigation(app: app) }
        app.launchArguments = UITestSupport.launchArguments(language: language, locale: language == "ko" ? "ko_KR" : "en_US")
            + ["-LaunchpadConnectMethod", "0"] + extra
        app.launch()
        if UIDevice.current.userInterfaceIdiom == .pad {
            UITestSupport.fillScreen(of: app)
        }
        XCTAssertTrue(app.buttons["gearshape"].waitForExistence(timeout: 30))
        UITestSupport.tapOnScreen(app.buttons["gearshape"], in: app)
        UITestSupport.chooseSettingsCategory(language == "ko" ? "기기" : "Device", in: app)
        XCTAssertTrue(app.buttons[labels.reconnect].waitForExistence(timeout: 10))
        app.buttons[labels.reconnect].tap()
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        // Walks attach after opening the screen, so they keep the recognised model without
        // racing its five-second confirmation. The initial-connection tests retain that timer.
        if !keepCountdown, let name {
            try device.run("open \(name)")
            XCTAssertTrue(waitForStatus(containing: name))
        }
        return labels
    }

    private func waitForStatus(containing text: String, timeout: TimeInterval = 10) -> Bool {
        waitForStatus(containingAnyOf: [text], timeout: timeout)
    }

    private func waitForStatus(containingAnyOf texts: [String], timeout: TimeInterval = 10) -> Bool {
        let shown = XCTNSPredicateExpectation(predicate: NSPredicate { [unowned self] _, _ in
            self.status.exists && texts.contains { self.status.label.contains($0) }
        }, object: nil)
        let ok = XCTWaiter().wait(for: [shown], timeout: timeout) == .completed
        if !ok { XCTFail("status never showed \(texts); it shows \(status.exists ? status.label : "nothing")") }
        return ok
    }

    private func waitSixSeconds() {
        let elapsed = expectation(description: "six seconds elapsed")
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { elapsed.fulfill() }
        wait(for: [elapsed], timeout: 8)
    }

    @MainActor func testRecognisedLaunchpadWalkInBothLanguages() throws {
        for language in ["en", "ko"] {
            let labels = try openSelection(with: "Launchpad MK2", language: language)
            XCTAssertTrue(waitForStatus(containing: labels.connected))
            XCTAssertTrue(status.label.contains("Launchpad MK2"), "the device remains in the spoken label")
            XCTAssertFalse(app.buttons["midi.status.action"].exists)
            XCTAssertFalse(app.staticTexts["midi.model.source"].exists)
            UITestSupport.attachScreenshot("\(language)-connected", to: self)
            try device.send(0x90, 81, 100)
            try device.send(0x90, 81, 0)
            XCTAssertTrue(waitForStatus(containing: labels.received))
            UITestSupport.attachScreenshot("\(language)-input", to: self)
            try device.run("close")
            XCTAssertTrue(waitForStatus(containing: labels.disconnected))
            UITestSupport.attachScreenshot("\(language)-disconnected", to: self)
            app.buttons["midi.status.action"].tap()
            XCTAssertTrue(waitForStatus(containing: labels.disconnected), "no device leaves the status unchanged")
            try device.run("open Launchpad MK2")
            XCTAssertTrue(waitForStatus(containing: labels.connected))
            UITestSupport.attachScreenshot("\(language)-reconnected", to: self)
            app.terminate()
        }
    }

    @MainActor func testRecognisedLaunchpadKeepsAutomaticConfirmation() throws {
        let labels = try openSelection(with: "Launchpad MK2", keepCountdown: true)
        XCTAssertTrue(confirm.label.hasPrefix(labels.ok + ", ("), confirm.label)
        waitSixSeconds()
        XCTAssertTrue(app.buttons[labels.reconnect].waitForExistence(timeout: 3))
    }

    @MainActor func testChoosingAModelByHandStopsConfirmationAndResetsOnReplug() throws {
        let labels = try openSelection(with: "Launchpad MK2", keepCountdown: true)
        app.buttons["Launchpad Mini MK3"].firstMatch.tap()
        XCTAssertEqual(confirm.label, labels.ok)
        waitSixSeconds()
        XCTAssertTrue(confirm.exists)
        try device.run("close")
        XCTAssertTrue(waitForStatus(containing: labels.disconnected))
        try device.run("open Launchpad MK2")
        XCTAssertTrue(waitForStatus(containing: labels.connected))
        XCTAssertEqual(app.staticTexts["midi.model.name"].label, "Launchpad MK2")
    }

    @MainActor func testUnknownModelOffersTheListWithoutApplyingUntilConfirmation() throws {
        for language in ["en", "ko"] {
            let labels = try openSelection(with: "USB MIDI Device", language: language, voiceOver: true)
            XCTAssertTrue(waitForStatus(containing: labels.unknown))
            let action = app.buttons["midi.status.action"]
            XCTAssertEqual(action.label, language == "ko" ? "기종 고르기" : "Choose model")
            app.scrollViews["midi.models"].swipeUp()
            try chooseModelAndCheckVoiceOverFocus(action, language: language)
            XCTAssertTrue(UITestSupport.isFullyVisible(app.buttons["Launchpad S"].firstMatch, in: app),
                          "choosing a model returns to the first card before moving screen-reader focus")
            XCTAssertGreaterThan(app.buttons["Launchpad S"].firstMatch.frame.minY, app.scrollViews["midi.models"].frame.minY + 8,
                                 "the outline around the list must not cross the first row")
            UITestSupport.attachScreenshot("\(language)-choose-model", to: self)
            app.buttons["Launchpad MK2"].firstMatch.tap()
            XCTAssertTrue(status.label.contains(labels.unknown), "pending selection does not apply the driver")
            confirm.tap()
            XCTAssertTrue(app.buttons[labels.reconnect].waitForExistence(timeout: 5))
            app.buttons[labels.reconnect].tap()
            XCTAssertTrue(waitForStatus(containing: labels.connected))
            XCTAssertEqual(confirm.label, labels.ok, "a manually applied model never starts automatic confirmation")
            app.terminate()
        }
    }

    @MainActor private func chooseModelAndCheckVoiceOverFocus(_ action: XCUIElement, language: String) throws {
        #if compiler(>=6.4)
        if #available(iOS 27.0, *) {
            continueAfterFailure = false
            let service = XCUIDevice.shared.voiceOverService
            if !service.isEnabled { try service.enable() }
            defer { try? service.disable() }
            let expected = action.label
            var speech = try VoiceOverReading.firstSpeech { try service.moveForward().utterance }
            var transcript = [speech]
            var entryRecorded = false
            defer {
                if !entryRecorded {
                    UITestSupport.attachText(transcript.joined(separator: "\n"),
                                             name: "choose-model-voiceover-entry-\(language)", to: self)
                }
            }
            for _ in 0..<32 where !speech.contains(expected) {
                speech = try service.moveForward().utterance
                transcript.append(speech)
            }
            for _ in 0..<32 where !speech.contains(expected) {
                speech = try service.moveBackward().utterance
                transcript.append(speech)
            }
            UITestSupport.attachText(transcript.joined(separator: "\n"),
                                     name: "choose-model-voiceover-entry-\(language)", to: self)
            entryRecorded = true
            XCTAssertTrue(speech.contains(expected), "VoiceOver did not reach the model action")
            try XCTUnwrap(navigation).activate(identifier: "midi.status.action", label: expected, to: self)
            let firstModel = app.buttons["Launchpad S"].firstMatch
            XCTAssertTrue(UITestSupport.waitUntilHittable(firstModel, timeout: 5),
                          "the activation must reveal the first model before focus is checked")
            UITestSupport.attachScreenshot("choose-model-activated-\(language)", to: self)
            // The app hands focus over once VoiceOver has finished the activation.
            var focused = try service.currentSpeech().utterance
            let focusDeadline = Date().addingTimeInterval(3)
            while !focused.contains("Launchpad S"), Date() < focusDeadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.2))
                focused = try service.currentSpeech().utterance
            }
            UITestSupport.attachText(focused, name: "choose-model-voiceover-focus-\(language)", to: self)
            XCTAssertTrue(focused.contains("Launchpad S"), "the first model must receive VoiceOver focus: \(focused)")
            return
        }
        #endif
        action.tap()
    }

    @MainActor func testOpenFailureOffersReconnectInBothLanguages() throws {
        for language in ["en", "ko"] {
            let labels = try openSelection(with: "Launchpad MK2", language: language, extra: ["-UniPadMidiRefuseOpen"])
            XCTAssertTrue(waitForStatus(containing: labels.openFailed))
            XCTAssertTrue(app.buttons["midi.status.action"].exists)
            app.buttons["midi.status.action"].tap()
            XCTAssertTrue(waitForStatus(containing: labels.openFailed))
            UITestSupport.attachScreenshot("\(language)-open-failed", to: self)
            if UIDevice.current.userInterfaceIdiom == .pad {
                UITestSupport.resizeWindow(of: app, to: CGSize(width: 375, height: 375))
                UITestSupport.attachScreenshot("\(language)-open-failed-narrow", to: self)
                try UITestSupport.assertDrawnText(labels.openFailed, in: app,
                    languages: language == "ko" ? ["ko-KR", "en-US"] : ["en-US"], name: "\(language)-open-failed-narrow-text", to: self)
                XCTAssertTrue(UITestSupport.isFullyVisible(app.buttons["midi.status.action"], in: app))
                UITestSupport.resizeWindow(of: app, to: UITestSupport.screenSize)
            }
            app.terminate()
        }
    }
    @MainActor func testTopRowAndQuietPeriodKeepTheConnectedState() throws {
        let labels = try openSelection(with: "Launchpad MK2")
        Thread.sleep(forTimeInterval: 21)
        XCTAssertTrue(status.label.hasPrefix(labels.connected))
        try device.send(0xB0, 104, 127)
        try device.send(0xB0, 104, 0)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(status.label.hasPrefix(labels.connected), "top-row input is not a pad signal")
        XCTAssertFalse(app.buttons["midi.status.action"].exists)
        UITestSupport.attachScreenshot("connected-after-quiet-period", to: self)
    }

    @MainActor func testRecognisedCustomFirmwareUsesItsSelectedCardInBothLanguages() throws {
        for language in ["en", "ko"] {
            let labels = try openSelection(with: "Pro (MIDI)", language: language)
            XCTAssertTrue(waitForStatus(containing: labels.connected))
            XCTAssertEqual(app.staticTexts["midi.model.name"].label, "Launchpad (CoreFW)")
            XCTAssertFalse(app.staticTexts["midi.model.source"].exists)
            try device.send(0x90, 81, 100)
            try device.send(0x90, 81, 0)
            XCTAssertTrue(waitForStatus(containing: labels.received))
            UITestSupport.attachScreenshot("\(language)-custom-firmware", to: self)
            app.terminate()
        }
    }

    @MainActor func testStatusNamesStayWholeInBothLanguagesAndTextSizes() throws {
        defer {
            if UIDevice.current.userInterfaceIdiom == .pad {
                UITestSupport.resizeWindow(of: app, to: UITestSupport.screenSize)
            }
        }
        for language in ["en", "ko"] {
            for large in [false, true] {
                let extra = large ? ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] : []
                let labels = try openSelection(with: "Test Synth With A Long Device Name", language: language, extra: extra)
                if UIDevice.current.userInterfaceIdiom == .pad {
                    UITestSupport.resizeWindow(of: app, to: CGSize(width: 375, height: 375))
                    XCTAssertLessThanOrEqual(app.windows.firstMatch.frame.width, 400)
                    XCTAssertLessThanOrEqual(app.windows.firstMatch.frame.height, 500)
                }
                func check(_ title: String, action: Bool) throws {
                    XCTAssertTrue(waitForStatus(containing: title))
                    let name = "status-\(language)-\(large ? "largest" : "normal")-\(title)"
                    UITestSupport.attachScreenshot(name, to: self)
                    try UITestSupport.assertDrawnText(title, in: app,
                        languages: language == "ko" ? ["ko-KR", "en-US"] : ["en-US"], name: name + "-text", to: self)
                    var controls = [app.buttons["midi.webGuide"], confirm]
                    if action { controls.append(app.buttons["midi.status.action"]) }
                    for control in controls {
                        XCTAssertTrue(UITestSupport.isFullyVisible(control, in: app))
                        XCTAssertGreaterThanOrEqual(control.frame.width, 44)
                        XCTAssertGreaterThanOrEqual(control.frame.height, 44)
                    }
                }
                try check(labels.unknown, action: true)
                try device.run("close")
                try check(labels.disconnected, action: true)
                try device.run("open Launchpad MK2")
                try check(labels.connected, action: false)
                if UIDevice.current.userInterfaceIdiom == .pad {
                    UITestSupport.resizeWindow(of: app, to: UITestSupport.screenSize)
                }
            }
        }
    }

    @MainActor func testLongDeviceNamesDoNotHideActionsAtLargestTextSize() throws {
        for language in ["en", "ko"] {
            let labels = try openSelection(with: "Test Synth With A Long Device Name", language: language,
                                           extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
            XCTAssertTrue(waitForStatus(containing: labels.unknown))
            XCTAssertTrue(status.label.contains("Test Synth With A Long Device Name"))
            for control in [app.buttons["midi.webGuide"], app.buttons["midi.status.action"], confirm] {
                XCTAssertTrue(UITestSupport.isFullyVisible(control, in: app))
                XCTAssertGreaterThanOrEqual(control.frame.height, 44)
            }
            UITestSupport.attachScreenshot("\(language)-long-name-largest", to: self)
            app.terminate()
        }
    }

}
