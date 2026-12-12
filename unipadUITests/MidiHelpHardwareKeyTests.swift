import XCTest

/// The web guide and the next action are separate VoiceOver targets beside the spoken state.
final class MidiHelpHardwareKeyTests: XCTestCase {
    private let app = XCUIApplication()
    private var navigation: VoiceOverNavigation?

    override func tearDownWithError() throws {
        #if compiler(>=6.4)
        if #available(iOS 27.0, *), XCUIDevice.shared.voiceOverService.isEnabled {
            try XCUIDevice.shared.voiceOverService.disable()
        }
        #endif
        app.terminate()
    }

    #if compiler(>=6.4)
    @MainActor func testVoiceOverReadsStateActionAndWebGuideInBothLanguages() throws {
        guard #available(iOS 27.0, *) else { throw XCTSkip("VoiceOver automation requires iOS 27") }
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        let service = XCUIDevice.shared.voiceOverService
        defer {
            try? service.disable()
            app.terminate()
        }
        for language in ["en", "ko"] {
            navigation = try VoiceOverNavigation(app: app)
            app.launchArguments = UITestSupport.launchArguments(language: language, locale: language == "ko" ? "ko_KR" : "en_US")
            app.launch()
            XCTAssertTrue(app.buttons["gearshape"].waitForExistence(timeout: 30))
            try activate(app.buttons["gearshape"], identifier: "gearshape", label: language == "ko" ? "설정" : "Settings")
            let row = app.buttons[language == "ko" ? "런치패드 다시 연결하기" : "Reconnect Launchpad"]
            XCTAssertTrue(row.waitForExistence(timeout: 10))
            try activate(row, identifier: "", label: language == "ko" ? "런치패드 다시 연결하기" : "Reconnect Launchpad")
            XCTAssertTrue(app.buttons["midi.webGuide"].waitForExistence(timeout: 5))
            if !service.isEnabled { try service.enable() }
            let stateName = language == "ko" ? "런치패드 없음" : "No Launchpad"
            var speech = try VoiceOverReading.firstSpeech { try service.moveForward().utterance }
            var transcript = [speech]
            var entryRecorded = false
            defer {
                if !entryRecorded {
                    UITestSupport.attachText(transcript.joined(separator: "\n"),
                                             name: "connection-voiceover-entry-\(language)", to: self)
                }
            }
            // Entry focus may be on the tab rail or header, before the connection state.
            for _ in 0..<32 where !speech.contains(stateName) {
                speech = try service.moveForward().utterance
                transcript.append(speech)
            }
            for _ in 0..<32 where !speech.contains(stateName) {
                speech = try service.moveBackward().utterance
                transcript.append(speech)
            }
            UITestSupport.attachText(transcript.joined(separator: "\n"),
                                     name: "connection-voiceover-entry-\(language)", to: self)
            entryRecorded = true
            XCTAssertTrue(speech.contains(stateName), "VoiceOver did not reach the connection state")
            for _ in 0..<16 { transcript.append(try service.moveForward().utterance) }
            let text = transcript.joined(separator: "\n")
            let attachment = XCTAttachment(string: text)
            attachment.name = "connection-voiceover-\(language)"
            attachment.lifetime = .keepAlways
            add(attachment)
            for expected in language == "ko" ? ["런치패드 없음", "다시 연결", "웹 안내"] : ["No Launchpad", "Reconnect", "Web guide"] {
                XCTAssertTrue(text.contains(expected), "missing \(expected): \(text)")
            }
            app.terminate()
        }
    }

    @MainActor func testVoiceOverEntryFromFocusedSettingsButton() throws {
        guard #available(iOS 27.0, *) else { throw XCTSkip("VoiceOver automation requires iOS 27") }
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        let service = XCUIDevice.shared.voiceOverService
        defer { try? service.disable(); app.terminate() }
        for language in ["en", "ko"] {
            for largest in [false, true] {
                navigation = try VoiceOverNavigation(app: app)
                app.launchArguments = UITestSupport.launchArguments(language: language,
                    locale: language == "ko" ? "ko_KR" : "en_US")
                if largest {
                    app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
                }
                app.launch()
                let korean = language == "ko"
                XCTAssertTrue(app.buttons["gearshape"].waitForExistence(timeout: 30))
                try activate(app.buttons["gearshape"], identifier: "gearshape", label: korean ? "설정" : "Settings")
                let reconnect = korean ? "런치패드 다시 연결하기" : "Reconnect Launchpad"
                let row = app.buttons[reconnect]
                XCTAssertTrue(row.waitForExistence(timeout: 10))
                if !service.isEnabled { try service.enable() }
                var speech = try VoiceOverReading.firstSpeech { try service.moveForward().utterance }
                var entry = [speech]
                for _ in 0..<12 where !speech.contains(reconnect) {
                    speech = try service.moveForward().utterance
                    entry.append(speech)
                }
                let name = "focused-entry-\(language)-\(largest ? "largest" : "normal")"
                UITestSupport.attachText(entry.joined(separator: "\n"), name: name + "-settings", to: self)
                XCTAssertTrue(speech.contains(reconnect), "the settings row must have spoken focus")
                try activate(row, identifier: "", label: reconnect)
                XCTAssertTrue(app.buttons["midi.webGuide"].waitForExistence(timeout: 5))
                var readings: [String] = []
                if let current = try? service.currentSpeech().utterance { readings.append(current) }
                for _ in 0..<8 { readings.append(try service.moveForward().utterance) }
                let text = readings.joined(separator: "\n")
                UITestSupport.attachText(text, name: name, to: self)
                UITestSupport.attachScreenshot(name, to: self)
                let state = try XCTUnwrap(readings.firstIndex { $0.contains(korean ? "런치패드 없음" : "No Launchpad") }, text)
                XCTAssertLessThanOrEqual(state, 2, "only Back and the screen title may precede the state")
                let afterState = readings.dropFirst(state + 1).joined(separator: "\n")
                for expected in korean ? ["다시 연결", "웹 안내", "Launchpad S"] : ["Reconnect", "Web guide", "Launchpad S"] {
                    XCTAssertTrue(afterState.contains(expected), "missing \(expected) after the state: \(text)")
                }
                app.terminate()
            }
        }
    }

    @available(iOS 27.0, *)
    @MainActor private func activate(_ button: XCUIElement, identifier: String, label: String) throws {
        guard XCUIDevice.shared.voiceOverService.isEnabled else { button.tap(); return }
        try XCTUnwrap(navigation).activate(identifier: identifier, label: label, to: self)
    }
    #endif
}
