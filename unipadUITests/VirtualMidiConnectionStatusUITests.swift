import XCTest

/// The Launchpad selection screen's status, model source and help with devices that ci/midi-input-tests.sh
/// publishes in the simulator's MIDI server (ci/virtual-midi-device.c). Skipped unless that script runs it.
/// A virtual endpoint has no USB device behind it, so its endpoint name is the name it reports.
/// Not covered: real Launchpads and their firmware.
final class VirtualMidiConnectionStatusUITests: XCTestCase {
    private let app = XCUIApplication()
    private var device: VirtualMidiDevice!

    private struct Labels {
        let korean: Bool
        /// German translates only the settings row; the rest of these texts fall back to English.
        let german: Bool
        init(_ language: String) {
            korean = language == "ko"
            german = language == "de"
        }
        var reconnect: String {
            korean ? "런치패드 다시 연결하기" : german ? "Launchpad neu verbinden" : "Reconnect Launchpad"
        }
        func connected(_ name: String) -> String { (korean ? "연결됨: " : "Connected: ") + name }
        var waiting: String { korean ? "아무 패드나 눌러 보세요. 신호가 오면 여기에 표시돼요." : "Press any pad. You'll see it here when a signal arrives." }
        var longWait: String { korean ? "아직 패드 신호가 없어요. 눌러도 그대로라면 '연결이 안 되나요?'를 봐 주세요." : "No pad signal yet. If pressing doesn't change this, tap “Not connecting?”." }
        var received: String { korean ? "패드 신호를 받았어요." : "Pad signal received." }
        var disconnected: String { korean ? "연결이 끊겼어요" : "Disconnected" }
        var unknownTag: String { korean ? "기종 모름" : "Model unknown" }
        var automatic: String { korean ? "자동으로 알아봄" : "Recognised automatically" }
        var manual: String { korean ? "직접 고름 · 다시 꽂으면 자동으로 돌아가요" : "Chosen by you · resets when you plug in again" }
        var openFailed: String { korean ? "장치를 열지 못했어요" : "Couldn't open the device" }
        func firmware(_ name: String) -> String { (korean ? "커스텀 펌웨어: " : "Custom firmware: ") + name }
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
        app.terminate()
        try device?.run("close")
    }

    private var status: XCUIElement { app.descendants(matching: .any)["midi.status"] }
    private var source: XCUIElement { app.staticTexts["midi.model.source"] }
    private var confirm: XCUIElement { app.buttons["midi.confirm"] }

    /// Opens the selection screen with `name` plugged in, then stops the countdown through the help
    /// unless `keepCountdown`, so the screen stays for the following steps.
    @discardableResult
    private func openSelection(with name: String?, language: String = "en", extra: [String] = [],
                               keepCountdown: Bool = false) throws -> Labels {
        let labels = Labels(language)
        if let name { try device.run("open \(name)") } else { try device.run("close") }
        app.launchArguments = UITestSupport.launchArguments(
            language: language, locale: ["ko": "ko_KR", "de": "de_DE"][language, default: "en_US"]
        ) + ["-LaunchpadConnectMethod", "0"] + extra
        app.launch()
        XCTAssertTrue(app.buttons["gearshape"].waitForExistence(timeout: 30))
        XCTAssertTrue(UITestSupport.waitUntilHittable(app.buttons["gearshape"], timeout: 5))
        UITestSupport.tapOnScreen(app.buttons["gearshape"], in: app)
        XCTAssertTrue(app.buttons[labels.reconnect].waitForExistence(timeout: 10))
        app.buttons[labels.reconnect].tap()
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        if !keepCountdown, confirm.label != labels.ok {
            openHelp()
            closeHelp()
        }
        return labels
    }

    /// A tap on the help's close button while it is still appearing can be lost, so each step waits.
    private func openHelp() {
        app.buttons["midi.help.open"].tap()
        XCTAssertTrue(app.buttons["midi.help.close"].waitForExistence(timeout: 3), "the help opens")
    }

    private func closeHelp() {
        let close = app.buttons["midi.help.close"]
        XCTAssertTrue(UITestSupport.waitUntilHittable(close, timeout: 3))
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 3), "the help closes")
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

    /// Every state the screen shows for a recognised Launchpad, pictured in both languages.
    @MainActor
    func testRecognisedLaunchpadWalkInBothLanguages() throws {
        for language in ["en", "ko"] {
            let labels = try openSelection(with: "Launchpad MK2", language: language)
            XCTAssertTrue(waitForStatus(containing: labels.connected("Launchpad MK2")))
            XCTAssertTrue(status.label.contains(labels.waiting), status.label)
            XCTAssertEqual(source.label, labels.automatic)
            UITestSupport.attachScreenshot("\(language)-connected-before-input", to: self)

            openHelp()
            XCTAssertTrue(app.staticTexts["midi.help.status"].label.hasSuffix(labels.connected("Launchpad MK2")))
            XCTAssertTrue(app.staticTexts["midi.help.model"].label.hasSuffix("Launchpad MK2 · " + labels.automatic))
            XCTAssertTrue(app.staticTexts[labels.korean ? "고른 뒤 '확인'을 눌러야 적용돼요." : "Tap OK to apply your choice."].exists,
                          "the 'pressing does nothing' question opens first")
            let helpSignal = app.staticTexts["midi.help.signal"]
            XCTAssertTrue(helpSignal.exists, "the help shows the pad signal line")
            XCTAssertTrue([labels.waiting, labels.longWait].contains(helpSignal.label), helpSignal.label)
            UITestSupport.attachScreenshot("\(language)-help-connected-before-input", to: self)

            // The help's first step asks for a pad press, so the signal shows inside the open help.
            try device.send(0x90, 81, 100)
            try device.send(0x90, 81, 0)
            let received = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                helpSignal.exists && helpSignal.label == labels.received
            }, object: nil)
            XCTAssertEqual(XCTWaiter().wait(for: [received], timeout: 10), .completed,
                           "the help shows \(helpSignal.exists ? helpSignal.label : "nothing")")
            XCTAssertTrue(app.staticTexts["midi.help.status"].label.hasSuffix(labels.connected("Launchpad MK2")))
            UITestSupport.attachScreenshot("\(language)-help-pad-signal-received", to: self)
            closeHelp()

            XCTAssertTrue(waitForStatus(containing: labels.received))
            UITestSupport.attachScreenshot("\(language)-pad-signal-received", to: self)

            try device.run("close")
            XCTAssertTrue(waitForStatus(containing: labels.disconnected))
            XCTAssertFalse(source.exists, "no source once the device is gone")
            XCTAssertEqual(confirm.label, labels.ok)
            UITestSupport.attachScreenshot("\(language)-disconnected", to: self)
            // The disconnect banner stays for four seconds over every screen. The help opens below
            // it and stays put when it goes, so Close is never covered or moved from under a tap.
            openHelp()
            let banner = app.staticTexts["midi.banner.message"]
            XCTAssertTrue(banner.exists, "the disconnect banner is still shown")
            let closeFrame = app.buttons["midi.help.close"].frame
            XCTAssertGreaterThanOrEqual(closeFrame.minY, banner.frame.maxY, "the banner covers Close")
            UITestSupport.attachScreenshot("\(language)-help-disconnected", to: self)
            XCTAssertTrue(banner.waitForNonExistence(timeout: 8), "the banner goes away")
            Thread.sleep(forTimeInterval: 0.5)
            XCTAssertEqual(app.buttons["midi.help.close"].frame, closeFrame, "Close moved when the banner went")
            closeHelp()

            try device.run("open Launchpad MK2")
            XCTAssertTrue(waitForStatus(containing: labels.waiting), "input resets on reconnection")
            XCTAssertEqual(source.label, labels.automatic)
            UITestSupport.attachScreenshot("\(language)-reconnected", to: self)
            app.terminate()
        }
    }

    @MainActor
    func testRecognisedLaunchpadKeepsAutomaticConfirmation() throws {
        let labels = try openSelection(with: "Launchpad MK2", keepCountdown: true)
        // The button reads its title and the seconds left as one label: "OK, (4)".
        XCTAssertTrue(confirm.label.hasPrefix(labels.ok + ", ("), confirm.label)
        UITestSupport.attachScreenshot("countdown", to: self)
        waitSixSeconds()
        XCTAssertTrue(app.buttons[labels.reconnect].waitForExistence(timeout: 3), "the screen confirms after five seconds")
    }

    @MainActor
    func testChoosingAModelByHandStopsConfirmationAndResetsOnReplug() throws {
        let labels = try openSelection(with: "Launchpad MK2", keepCountdown: true)
        app.buttons["Launchpad Mini MK3"].firstMatch.tap()
        XCTAssertEqual(source.label, labels.manual)
        XCTAssertEqual(confirm.label, labels.ok)
        UITestSupport.attachScreenshot("chosen-by-hand", to: self)
        waitSixSeconds()
        XCTAssertTrue(confirm.exists)
        XCTAssertFalse(status.label.contains("Custom firmware"))
        app.buttons["Launchpad Pro (Launchpad Open)"].firstMatch.tap()
        XCTAssertFalse(status.label.contains("Custom firmware"), "choosing a firmware card by hand is not recognition")

        try device.run("close")
        XCTAssertTrue(waitForStatus(containing: labels.disconnected))
        try device.run("open Launchpad MK2")
        XCTAssertTrue(waitForStatus(containing: labels.connected("Launchpad MK2")))
        XCTAssertEqual(source.label, labels.automatic)
        XCTAssertTrue(app.scrollViews.element(boundBy: 0).staticTexts["Launchpad MK2"].exists)
    }

    @MainActor
    func testLongWaitIsNotShownAsAFailure() throws {
        let labels = try openSelection(with: "Launchpad MK2")
        XCTAssertTrue(waitForStatus(containing: labels.longWait, timeout: 25))
        UITestSupport.attachScreenshot("long-wait", to: self)
        try device.send(0xB0, 104, 127)
        try device.send(0xB0, 104, 0)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(status.label.contains(labels.longWait), "a top-row button is not a pad press")
    }

    @MainActor
    func testUnknownDeviceInBothLanguages() throws {
        for language in ["en", "ko"] {
            let labels = try openSelection(with: "Test Synth", language: language, keepCountdown: true)
            XCTAssertTrue(waitForStatus(containing: labels.connected("Test Synth")))
            XCTAssertTrue(status.label.contains(labels.unknownTag), status.label)
            XCTAssertEqual(confirm.label, labels.ok, "no automatic confirmation for an unknown model")
            XCTAssertFalse(source.exists)
            UITestSupport.attachScreenshot("\(language)-unknown-model", to: self)
            app.buttons["Launchpad Mini MK3"].firstMatch.tap()
            XCTAssertEqual(source.label, labels.manual)
            UITestSupport.attachScreenshot("\(language)-unknown-model-chosen-by-hand", to: self)
            openHelp()
            UITestSupport.attachScreenshot("\(language)-help-unknown-model", to: self)
            closeHelp()

            // Applied by hand, the chosen model replaces the keyboard fallback until the next plug-in.
            confirm.tap()
            let reconnect = app.buttons[labels.reconnect]
            XCTAssertTrue(reconnect.waitForExistence(timeout: 10))
            reconnect.tap()
            // The quiet period counts from plugging in, not from reopening the screen, so on a busy Mac
            // it can already be over here; both texts mean connected on a model with no pad press yet.
            XCTAssertTrue(waitForStatus(containingAnyOf: [labels.waiting, labels.longWait]))
            XCTAssertFalse(status.label.contains(labels.unknownTag), status.label)
            XCTAssertTrue(status.label.contains(labels.connected("Test Synth")), status.label)
            XCTAssertEqual(source.label, labels.manual)
            XCTAssertEqual(app.staticTexts["midi.model.name"].label, "Launchpad Mini MK3", "the chosen model is shown")
            XCTAssertEqual(confirm.label, labels.ok, "no automatic confirmation for a model chosen by hand")
            UITestSupport.attachScreenshot("\(language)-unknown-model-applied-by-hand", to: self)

            try device.run("close")
            XCTAssertTrue(waitForStatus(containing: labels.disconnected))
            try device.run("open Test Synth")
            XCTAssertTrue(waitForStatus(containing: labels.unknownTag), "plugging in again detects it afresh")
            XCTAssertFalse(source.exists)
            app.terminate()
        }
    }

    @MainActor
    func testRecognisedCustomFirmwareInBothLanguages() throws {
        for language in ["en", "ko"] {
            let labels = try openSelection(with: "Pro (MIDI)", language: language)
            XCTAssertTrue(waitForStatus(containing: labels.firmware("CoreFW")))
            XCTAssertEqual(source.label, labels.automatic)
            try device.send(0x90, 81, 100)
            XCTAssertTrue(waitForStatus(containing: labels.received))
            UITestSupport.attachScreenshot("\(language)-custom-firmware-input", to: self)
            openHelp()
            XCTAssertTrue(app.buttons["midi.help.cfwLink"].waitForExistence(timeout: 3),
                          "the custom firmware question opens first")
            UITestSupport.attachScreenshot("\(language)-help-custom-firmware", to: self)
            app.terminate()
        }
    }

    /// The longest statuses, a long device name with a long text and a mark under it, at the app's
    /// largest text size and at a system size above it: all of the status, the help button, the model
    /// source and OK can be reached and pressed. An iPad shows it in a window of the smallest landscape
    /// iPhone screen, 667 by 375 points, held upright as in MidiConnectionHelpTests; an iPhone on its screen.
    @MainActor
    func testLongStatusIsReachableAtTheLargestTextSizes() throws {
        let texts = [("XXXL", "UICTContentSizeCategoryXXXL"), ("AX5", "UICTContentSizeCategoryAccessibilityXXXL")]
        if UITestSupport.isPad {
            XCUIDevice.shared.orientation = .portrait
            sleep(2)
            app.launchArguments = UITestSupport.launchArguments(language: "en", locale: "en_US")
            app.launch()
            XCTAssertTrue(app.buttons["gearshape"].waitForExistence(timeout: 30))
            UITestSupport.resizeWindow(of: app, to: CGSize(width: 375, height: 667))
            let window = try app.windows.firstMatch.snapshot().frame
            XCTAssertEqual(window.width, 667, accuracy: 30, "\(window)")
            XCTAssertEqual(window.height, 375, accuracy: 30, "\(window)")
        }
        defer {
            if UITestSupport.isPad {
                // Each case ends the app, and only a running app has a window to put back.
                if app.state != .runningForeground { app.launch() }
                UITestSupport.resizeWindow(of: app, to: XCUIScreen.main.screenshot().image.size)
                app.terminate()
                XCUIDevice.shared.orientation = .landscapeLeft
                sleep(2)
            }
        }
        for language in ["ko", "de"] {
            for (size, category) in texts {
                for (state, device) in [("firmware", "Pro MK3 (MIDI) Second Launchpad"),
                                        ("unknown", "Test Synth With A Long Device Name")] {
                    let name = "\(language)-\(size)-\(state)"
                    let labels = try openSelection(with: device, language: language,
                                                   extra: ["-UIPreferredContentSizeCategoryName", category],
                                                   keepCountdown: true)
                    // Choosing a model by hand stops the countdown and shows the longest source text.
                    app.buttons["Launchpad S"].firstMatch.tap()
                    XCTAssertTrue(waitForStatus(containing: labels.connected(device)), name)
                    if state == "firmware" {
                        XCTAssertTrue(waitForStatus(containing: labels.longWait, timeout: 30), name)
                        XCTAssertTrue(status.label.contains(labels.firmware("CoreFW")), "\(name): \(status.label)")
                    } else {
                        XCTAssertTrue(status.label.contains(labels.unknownTag), "\(name): \(status.label)")
                    }
                    try checkLongStatus(name, labels)
                    app.terminate()
                }
            }
        }
    }

    /// At the default text size a recognised Launchpad's model source sits at the foot of the left column,
    /// where an iPhone in landscape can show only a sliver of it at first: scrolling the column brings all
    /// of it into view, in both languages.
    @MainActor
    func testRecognisedSourceIsReachableAtTheDefaultTextSize() throws {
        for language in ["en", "ko"] {
            let name = "\(language)-default-automatic"
            let labels = try openSelection(with: "Launchpad MK2", language: language)
            XCTAssertTrue(waitForStatus(containing: labels.connected("Launchpad MK2")), name)
            XCTAssertTrue(source.waitForExistence(timeout: 5), "\(name): no model source")
            XCTAssertEqual(source.label, labels.automatic, name)
            let report = XCTAttachment(string: "window \(try app.windows.firstMatch.snapshot().frame)"
                                       + "\ncolumn \(try column.snapshot().frame)\nsource \(try source.snapshot().frame)")
            report.name = "\(name)-frames-before"
            report.lifetime = .keepAlways
            add(report)
            attachWindow("\(name)-before")
            try reach(source, name)
            attachWindow("\(name)-reached")
            app.terminate()
        }
    }

    @MainActor
    private func checkLongStatus(_ name: String, _ labels: Labels) throws {
        let help = app.buttons["midi.help.open"]
        let window = try app.windows.firstMatch.snapshot().frame
        let frames = try [status, help, confirm, column].map { try $0.snapshot().frame }
        let report = XCTAttachment(string: "window \(window)\nstatus \(frames[0])\nhelp \(frames[1])"
                                   + "\nOK \(frames[2])\ncolumn \(frames[3])\n\(status.label)")
        report.name = "\(name)-frames"
        report.lifetime = .keepAlways
        add(report)
        attachWindow("\(name)-selection")

        XCTAssertTrue(window.contains(frames[2]), "\(name): OK \(frames[2]) outside \(window)")
        XCTAssertGreaterThanOrEqual(frames[2].height, 44 - Self.rounding, "\(name): OK is too short to tap")
        XCTAssertGreaterThanOrEqual(frames[0].minY, window.minY, "\(name): the status starts outside \(window)")
        XCTAssertGreaterThanOrEqual(frames[1].minY, frames[0].maxY - 1, "\(name): the help button covers the status")
        try reach(status, name)
        try reach(help, name)
        XCTAssertGreaterThanOrEqual(try help.snapshot().frame.height, 44 - Self.rounding,
                                    "\(name): the help button is too short to tap")
        XCTAssertTrue(UITestSupport.waitUntilHittable(help, timeout: 3), "\(name): the help button is covered")
        attachWindow("\(name)-help-button")
        openHelp()
        closeHelp()

        XCTAssertEqual(source.label, labels.manual, name)
        try reach(source, name)
        attachWindow("\(name)-source")
        XCTAssertTrue(UITestSupport.waitUntilHittable(confirm, timeout: 3), "\(name): OK is covered")
        confirm.tap()
        XCTAssertTrue(app.buttons[labels.reconnect].waitForExistence(timeout: 5), "\(name): OK did not close the screen")
    }

    /// A fixed 44-point button can read as 43.99999999999994 once its frame is moved by a fractional
    /// origin; this allows that rounding, far below a pixel, and nothing more.
    private static let rounding: CGFloat = 1e-9

    private var column: XCUIElement { app.scrollViews["midi.selection.column"] }

    /// Requires all of `element` to be on screen, scrolling the left column when the element is in it.
    /// Of an element taller than the column the end is what has to come into view.
    /// Each drag goes past the edge it brings in by at most half the room the element leaves in the
    /// column, so an element only just shorter than the column lands with both ends inside. How far a
    /// finger moves before the column starts to follow is measured from each drag, so a short drag
    /// that has to land within a point does not stop at that threshold.
    @MainActor
    private func reach(_ element: XCUIElement, _ name: String) throws {
        let window = try app.windows.firstMatch.snapshot().frame
        guard column.descendants(matching: .any).matching(identifier: element.identifier).firstMatch.exists else {
            let frame = try element.snapshot().frame
            XCTAssertTrue(window.contains(frame), "\(name): \(element.identifier) \(frame) outside \(window)")
            XCTAssertLessThanOrEqual(frame.maxY, try confirm.snapshot().frame.minY, "\(name): OK covers \(element.identifier)")
            return
        }
        var slop: CGFloat = 12, previous: (top: CGFloat, distance: CGFloat)?
        for _ in 0..<10 {
            let view = try column.snapshot().frame.intersection(window), frame = try element.snapshot().frame
            if let previous {
                let moved = abs(previous.top - frame.minY), asked = abs(previous.distance)
                slop = min(40, max(0, moved < 0.5 ? asked + slop + 1 : asked + slop - moved))
            }
            let past = frame.maxY - view.maxY, before = view.minY - frame.minY
            if past <= 0.5, before <= 0.5 || frame.height > view.height { return }
            let margin = frame.height > view.height ? 16 : min(16, (view.height - frame.height) / 2)
            let distance = min(max(past > 0 ? past + margin : -before - margin, -view.height * 0.6), view.height * 0.6)
            dragColumn(view, up: distance, slop: slop)
            previous = (frame.minY, distance)
        }
        let frame = try element.snapshot().frame
        XCTFail("\(name): \(element.identifier) \(frame) cannot be scrolled into \(try column.snapshot().frame)")
    }

    /// Drags the column's content up by about `distance` (negative: down) and holds, so it stops there.
    /// The finger travels `slop` further, the distance it moves before the column follows.
    /// In an upright iPad the landscape app lies a quarter turn from the screen, either way round, so
    /// the drag is made in screen points, turned as OK is.
    @MainActor
    private func dragColumn(_ view: CGRect, up distance: CGFloat, slop: CGFloat) {
        let travel = distance + (distance > 0 ? slop : -slop)
        let start = CGPoint(x: view.midX, y: view.midY + travel / 2), end = CGPoint(x: view.midX, y: view.midY - travel / 2)
        guard UITestSupport.isPad, let window = UITestSupport.currentFrame(of: app.windows.firstMatch),
              let inWindow = UITestSupport.currentFrame(of: confirm) else {
            let origin = app.coordinate(withNormalizedOffset: .zero)
            origin.withOffset(CGVector(dx: start.x, dy: start.y))
                .press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: end.x, dy: end.y)),
                       withVelocity: .slow, thenHoldForDuration: 0.3)
            return
        }
        let screen = app.windows.firstMatch.frame, onScreen = confirm.frame
        let turns: [(CGPoint) -> CGPoint] = [
            { CGPoint(x: screen.maxX - ($0.y - window.minY), y: screen.minY + $0.x - window.minX) },
            { CGPoint(x: screen.minX + $0.y - window.minY, y: screen.maxY - ($0.x - window.minX)) },
        ]
        func miss(_ turn: (CGPoint) -> CGPoint) -> CGFloat {
            let point = turn(CGPoint(x: inWindow.midX, y: inWindow.midY))
            return hypot(point.x - onScreen.midX, point.y - onScreen.midY)
        }
        let turn = turns.min { miss($0) < miss($1) }!
        let origin = XCUIApplication(bundleIdentifier: "com.apple.springboard").coordinate(withNormalizedOffset: .zero)
        let from = turn(start), to = turn(end)
        origin.withOffset(CGVector(dx: from.x, dy: from.y))
            .press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: to.x, dy: to.y)),
                   withVelocity: .slow, thenHoldForDuration: 0.3)
    }

    @MainActor
    private func attachWindow(_ name: String) {
        let shot = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    func testDeviceThatCannotBeOpenedInBothLanguages() throws {
        for language in ["en", "ko"] {
            let labels = try openSelection(with: "Launchpad X", language: language, extra: ["-UniPadMidiRefuseOpen"],
                                           keepCountdown: true)
            XCTAssertTrue(waitForStatus(containing: labels.openFailed))
            XCTAssertTrue(status.label.contains("Launchpad X · "), status.label)
            XCTAssertEqual(confirm.label, labels.ok)
            XCTAssertFalse(source.exists)
            UITestSupport.attachScreenshot("\(language)-open-failed", to: self)
            app.terminate()
        }
    }
}
