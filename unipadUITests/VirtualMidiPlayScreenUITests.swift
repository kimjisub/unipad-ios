import XCTest

/// What a MIDI device's presses, releases and chain buttons show on the play screen, from devices
/// that ci/midi-input-tests.sh publishes in the simulator's MIDI server (ci/virtual-midi-device.c).
/// Every step leaves a screenshot named after it. Skipped unless that script runs it.
///
/// The "Virtual MIDI" pack loops a silent sample on every pad and has no LEDs, so a pad shows the
/// feedback light only while it is held. A virtual endpoint connects as port 0; a device's second
/// port travels in the Universal MIDI Packet group. Not covered: USB hardware and its port order.
final class VirtualMidiPlayScreenUITests: XCTestCase {
    private let app = XCUIApplication()
    private var device: VirtualMidiDevice!
    /// Where this test's messages start. Every test of a run shares one log, and an earlier
    /// test's controller can end with lights on at notes this one never uses.
    private var firstMessage = 0
    private var grid: XCUIElement { app.otherElements["playPadGrid"] }

    override func setUpWithError() throws {
        guard let path = ProcessInfo.processInfo.environment["UNIPAD_VIRTUAL_MIDI_DIR"] else {
            throw XCTSkip("Run ci/midi-input-tests.sh to publish virtual MIDI devices")
        }
        // Each step is reported and pictured even after an earlier one fails.
        continueAfterFailure = true
        XCUIDevice.shared.orientation = .landscapeLeft
        device = try VirtualMidiDevice(folder: URL(fileURLWithPath: path))
    }

    override func tearDownWithError() throws {
        app.terminate()
        try device?.run("close")
    }

    @MainActor
    func testLaunchpadInputAndLightsReturnAfterUnpluggingDuringPlay() throws {
        try checkInputAndLightsAfterUnplugging(deviceName: "Launchpad MK2", driverName: "Launchpad MK2")
    }

    @MainActor
    func testProMK3InputAndLightsReturnAfterUnpluggingDuringPlay() throws {
        try checkInputAndLightsAfterUnplugging(deviceName: "LPProMK3 MIDI", driverName: "Launchpad Pro MK3", archive: "VirtualMIDI")
    }

    @MainActor
    private func checkInputAndLightsAfterUnplugging(deviceName: String, driverName: String, archive: String? = nil) throws {
        continueAfterFailure = false
        let idle = try openPlayScreen(device: deviceName, connectedAs: driverName, picture: "unplug", archive: archive)
        let arrivals = device.folder.appendingPathComponent("arrivals")
        func received() throws -> [String] {
            try String(contentsOf: arrivals, encoding: .utf8).split(separator: "\n").map(String.init)
        }
        func expectReply(_ reply: String, after count: Int) throws {
            let deadline = Date().addingTimeInterval(5)
            while !(try received().dropFirst(count).contains(reply)) && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.05)
            }
            XCTAssertTrue(try received().dropFirst(count).contains(reply), "the recreated Launchpad did not receive \(reply)")
        }
        // Leave a real input held at each removal. A disconnect must release it
        // before another device exists; a later note-off cannot hide a stuck pad.
        for cycle in 1...2 {
            let before = try received().count
            try device.send(0x90, 81, 100)
            XCTAssertEqual(try waitForLitPads(["1,1"], comparedWith: idle, picture: "unplug-\(cycle)-held"), ["1,1"])
            try expectReply("90 51 03", after: before)
            try device.run("close")
            XCTAssertThrowsError(try device.send(0x90, 81, 0), "input must be unavailable after endpoint removal")
            waitForConnectionBannerToGo("MIDI disconnected: \(driverName)")
            XCTAssertEqual(try waitForLitPads([], comparedWith: idle, picture: "unplug-\(cycle)-disconnected"), [])
            let reconnectStart = try received().count
            try device.run("open \(deviceName)")
            // New initialization messages prove the app found the new destination.
            // Do not leave play, rescan manually, or relaunch to make it recover.
            let deadline = Date().addingTimeInterval(10)
            while try received().count == reconnectStart && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.05)
            }
            XCTAssertGreaterThan(try received().count, reconnectStart, "the app never initialized the recreated endpoint")
            waitForConnectionBannerToGo("MIDI connected: \(driverName)")
            XCTAssertTrue(grid.exists)
            XCTAssertFalse(app.buttons["gearshape"].exists, "the app left play during reconnect")
            let beforePress = try received().count
            try device.send(0x90, 82, 100)
            XCTAssertEqual(try waitForLitPads(["1,2"], comparedWith: idle, picture: "unplug-\(cycle)-reconnected-pressed"), ["1,2"])
            try expectReply("90 52 03", after: beforePress)
            let beforeRelease = try received().count
            try device.send(0x90, 82, 0)
            XCTAssertEqual(try waitForLitPads([], comparedWith: idle, picture: "unplug-\(cycle)-reconnected-released"), [])
            try expectReply("90 52 00", after: beforeRelease)
        }
    }

    /// A pack can leave a pad lit after its press. Only the full redraw sends that light to a
    /// reconnected controller; the top row and the chain buttons are also sent on their own.
    @MainActor
    func testProMK3PackLightReturnsAfterUnpluggingDuringPlay() throws {
        continueAfterFailure = false
        let driverName = "Launchpad Pro MK3"
        _ = try openPlayScreen(device: "LPProMK3 MIDI", connectedAs: driverName, picture: "pack-light",
                               archive: "PackLight", packTitle: "Pack Light")
        try device.send(0x90, 81, 100)
        try device.send(0x90, 81, 0)
        let lights = try settledDeviceLights()
        XCTAssertTrue(lights.contains("90 12 05"), "the pack did not leave the bottom-right pad lit: \(lights)")
        UITestSupport.attachScreenshot("pack-light-1-lit", to: self)
        for cycle in 1...2 {
            try device.run("close")
            waitForConnectionBannerToGo("MIDI disconnected: \(driverName)")
            let reconnectStart = try deviceMessages().count
            try device.run("open LPProMK3 MIDI")
            waitForConnectionBannerToGo("MIDI connected: \(driverName)")
            UITestSupport.attachScreenshot("pack-light-2-reconnected-\(cycle)", to: self)
            XCTAssertEqual(try settledDeviceLights(from: reconnectStart), lights,
                           "the reconnected controller does not show the lights it had")
        }
    }

    @MainActor
    private func waitForConnectionBannerToGo(_ message: String) {
        // The connection banner covers the top row. Its dark overlay is not a
        // pad light, so compare the unobscured grid without sending a note-off.
        let banner = app.staticTexts[message]
        XCTAssertTrue(banner.waitForExistence(timeout: 5), "the connection banner did not appear")
        XCTAssertTrue(banner.waitForNonExistence(timeout: 10), "the connection banner still covers the pads")
    }

    @MainActor
    func testLaunchpadInputAndLightsReturnAfterHome() throws {
        try checkInputAndLightsAfterHome(deviceName: "Launchpad MK2", driverName: "Launchpad MK2")
    }

    @MainActor
    func testProMK3InputAndLightsReturnAfterHome() throws {
        try checkInputAndLightsAfterHome(deviceName: "LPProMK3 MIDI", driverName: "Launchpad Pro MK3", archive: "VirtualMIDI")
    }

    @MainActor
    private func checkInputAndLightsAfterHome(deviceName: String, driverName: String, archive: String? = nil) throws {
        let idle = try openPlayScreen(device: deviceName, connectedAs: driverName, picture: "home-return", archive: archive)
        let arrivalsURL = device.folder.appendingPathComponent("arrivals")
        // The top row and the selected chain; leaving the app ends every pad light.
        let lights = try settledDeviceLights()
        XCTAssertFalse(lights.isEmpty, "the play screen lit nothing on the controller")
        for (step, note) in [UInt32(81), 82, 83].enumerated() {
            if step > 0 {
                XCUIDevice.shared.press(.home)
                let background = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                    self.app.state == .runningBackground || self.app.state == .runningBackgroundSuspended
                }, object: app)
                XCTAssertEqual(XCTWaiter().wait(for: [background], timeout: 10), .completed)
                UITestSupport.attachScreenshot("home-return-\(step)-home", to: self)
                XCTAssertEqual(try settledDeviceLights(), [], "leaving the app left lights on the controller")
                app.activate()
                XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
                XCTAssertTrue(grid.waitForExistence(timeout: 10))
                waitForConnectionBannerToGo("MIDI connected: \(driverName)")
                XCTAssertEqual(try settledDeviceLights(), lights, "the controller's lights did not come back with the app")
            }
            let previous = try String(contentsOf: arrivalsURL, encoding: .utf8).split(separator: "\n").count
            try device.send(0x90, note, 100)
            XCTAssertEqual(try waitForLitPads(["1,\(step + 1)"], comparedWith: idle, picture: "home-return-\(step)-pressed"),
                           ["1,\(step + 1)"], "the MIDI pad did not reach play after returning from Home")
            let feedback = String(format: "90 %02X 03", note)
            let deadline = Date().addingTimeInterval(3)
            var replies: [String] = []
            repeat {
                replies = try String(contentsOf: arrivalsURL, encoding: .utf8).split(separator: "\n").dropFirst(previous).map(String.init)
                if replies.contains(feedback) { break }
                Thread.sleep(forTimeInterval: 0.05)
            } while Date() < deadline
            XCTAssertTrue(replies.contains(feedback), "the Launchpad did not receive its pad light after returning from Home")
            try device.send(0x90, note, 0)
            XCTAssertEqual(try waitForLitPads([], comparedWith: idle, picture: "home-return-\(step)-released"), [])
        }
    }

    @MainActor
    func testFirstConnectionPrefersLaunchpadOverKeyboard() throws {
        _ = try openPlayScreen(device: "Test Keyboard", additionalDevices: ["Launchpad MK2"],
                               connectedAs: "Launchpad MK2", picture: "initial-device-priority")
    }

    @MainActor
    func testLaunchpadProMK3SecondPortPressesReleasesAndSelectsAChain() throws {
        let idle = try openPlayScreen(device: "LPProMK3 MIDI", connectedAs: "Launchpad Pro MK3", picture: "pro-mk3", archive: "VirtualMIDI")
        try device.send(0x90, 81, 100, port: 1)
        XCTAssertEqual(try waitForLitPads(["1,1"], comparedWith: idle, picture: "pro-mk3-1-note-on"), ["1,1"],
                       "a note on from the second port did not press the top-left pad")
        try device.send(0x90, 81, 0, port: 1)
        XCTAssertEqual(try waitForLitPads([], comparedWith: idle, picture: "pro-mk3-2-note-on-velocity-0"), [],
                       "a note on with velocity 0 from the second port did not release the pad")
        try device.send(0xB0, 79, 127, port: 1)
        XCTAssertTrue(waitForSelectedChain(2, picture: "pro-mk3-3-chain-2"),
                      "the second right-hand button did not select chain 2")
    }

    @MainActor
    func testOpeningOptionsReleasesAControllerPadWhoseNoteOffIsHidden() throws {
        let idle = try openPlayScreen(device: "UniPad Test Keyboard", connectedAs: "Master Keyboard", picture: "options-release")
        try device.send(0x90, 36, 100)
        XCTAssertEqual(try waitForLitPads(["8,1"], comparedWith: idle, picture: "options-release-1-held"), ["8,1"])
        app.buttons["line.3.horizontal"].tap()
        let quit = app.buttons["Quit"]
        XCTAssertTrue(quit.waitForExistence(timeout: 5))
        try device.send(0x80, 36, 64)
        UITestSupport.attachScreenshot("options-release-2-hidden-note-off", to: self)
        grid.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).tap()
        let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: quit)
        XCTAssertEqual(XCTWaiter.wait(for: [closed], timeout: 5), .completed)
        XCTAssertEqual(try waitForLitPads([], comparedWith: idle, picture: "options-release-3-closed"), [],
                       "a note-off hidden by the options left the controller pad held")
    }

    @MainActor
    func testFingerReleaseStopsItsChainLightWhileTheControllerRemainsPressed() throws {
        _ = try openPlayScreen(device: "UniPad Test Keyboard", connectedAs: "Master Keyboard",
                                      picture: "separate-owners", archive: "InputOwners", packTitle: "Input Owners")
        app.buttons["line.3.horizontal"].tap()
        let quit = app.buttons["Quit"]
        XCTAssertTrue(quit.waitForExistence(timeout: 5))
        UITestSupport.setPlayOption("Feedback light", on: true, in: app)
        UITestSupport.setPlayOption("Trace Log", on: false, in: app)
        grid.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).tap()
        XCTAssertTrue(quit.waitForNonExistence(timeout: 5))
        let idle = try PadPixels.settled(grid)
        try device.send(0x90, 36, 100)
        XCTAssertEqual(try waitForLitPads(["8,1", "8,2"], comparedWith: idle, picture: "separate-owners-1-controller"), ["8,1", "8,2"])
        app.descendants(matching: .any)["playChain.2"].tap()
        XCTAssertTrue(waitForSelectedChain(2, picture: "separate-owners-2-chain"))
        grid.coordinate(withNormalizedOffset: CGVector(dx: 0.0625, dy: 0.9375)).press(forDuration: 0.4)
        XCTAssertEqual(try waitForLitPads(["8,1", "8,2"], comparedWith: idle, picture: "separate-owners-3-finger-released"), ["8,1", "8,2"],
                       "the finger's chain light outlived its release while the controller was held")
        try device.send(0x80, 36, 64)
        XCTAssertEqual(try waitForLitPads([], comparedWith: idle, picture: "separate-owners-4-controller-released"), [])
    }

    @MainActor
    func testKeyboardReleasesOnNoteOffWithVelocityAndIgnoresAftertouch() throws {
        let idle = try openPlayScreen(device: "UniPad Test Keyboard", connectedAs: "Master Keyboard", picture: "keyboard")
        try device.send(0x90, 36, 100)
        XCTAssertEqual(try waitForLitPads(["8,1"], comparedWith: idle, picture: "keyboard-1-note-on"), ["8,1"],
                       "the lowest key did not press the bottom-left pad")
        try device.send(0xA0, 36, 0)
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertEqual(try litPads(comparedWith: idle, picture: "keyboard-2-aftertouch-0"), ["8,1"],
                       "aftertouch easing off released the pad")
        try device.send(0x80, 36, 64)
        XCTAssertEqual(try waitForLitPads([], comparedWith: idle, picture: "keyboard-3-note-off-velocity-64"), [],
                       "a note off with a release velocity left the pad pressed")
        // Again without aftertouch first, which could have released the pad on its own.
        try device.send(0x90, 37, 100)
        XCTAssertEqual(try waitForLitPads(["8,2"], comparedWith: idle, picture: "keyboard-4-second-key-on"), ["8,2"],
                       "the second key did not press the next pad")
        try device.send(0x80, 37, 64)
        XCTAssertEqual(try waitForLitPads([], comparedWith: idle, picture: "keyboard-5-second-key-off-velocity-64"), [],
                       "a note off with a release velocity left the second pad pressed")
    }

    @MainActor
    func testMatrixReleasesOnVelocityZeroAndSelectsRingChains() throws {
        let idle = try openPlayScreen(device: "Matrix Test", connectedAs: "Mystrix", picture: "matrix")
        try device.send(0x90, 36, 100)
        XCTAssertEqual(try waitForLitPads(["8,1"], comparedWith: idle, picture: "matrix-1-note-on"), ["8,1"],
                       "the bottom-left note did not press the bottom-left pad")
        try device.send(0x90, 36, 0)
        XCTAssertEqual(try waitForLitPads([], comparedWith: idle, picture: "matrix-2-note-on-velocity-0"), [],
                       "a note on with velocity 0 left the pad pressed")
        for (step, (note, chain)) in [(UInt32(101), 2), (123, 9), (116, 16), (115, 17), (108, 24)].enumerated() {
            try device.send(0x90, note, 127)
            XCTAssertTrue(waitForSelectedChain(chain, picture: "matrix-\(step + 3)-ring-note-\(note)-chain-\(chain)"),
                          "ring note \(note) did not select chain \(chain)")
            try device.send(0x90, note, 0)
        }
    }

    /// Publishes `device`, launches the app, shows that it connected, and opens the pack. Returns
    /// the idle pads to compare later pictures with.
    @MainActor
    private func openPlayScreen(
        device name: String, additionalDevices: [String] = [], connectedAs driver: String, picture: String,
        archive: String? = nil, packTitle: String = "Virtual MIDI"
    ) throws -> PadPixels {
        firstMessage = try deviceMessages().count
        try device.run("open \(name)")
        for name in additionalDevices { try device.run("add \(name)") }
        if let archive {
            let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                .appendingPathComponent("ExternalImportFixtures/\(archive).uni")
            app.launchArguments = UITestSupport.englishLaunchArguments(library: "chain-release", archive: try Data(contentsOf: url))
        } else {
            app.launchArguments = UITestSupport.isolatedLibraryLaunchArguments() + ["-UniPadReleaseInputEdges", "YES"]
        }
        app.launch()
        UITestSupport.dismissSystemAlerts()
        let settings = app.buttons["gearshape"]
        XCTAssertTrue(settings.waitForExistence(timeout: 30))
        settings.tap()
        let connected = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "Connected: \(driver)", "Connected: \(driver)")).firstMatch
        XCTAssertTrue(connected.waitForExistence(timeout: 15), "the app did not connect \(name) as \(driver)")
        UITestSupport.attachScreenshot("\(picture)-0-connected", to: self)
        UITestSupport.showLibrary(in: app)
        UITestSupport.searchForPack(packTitle, in: app)
        let row = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", packTitle)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20), "the \(packTitle) pack was not prepared")
        row.tap()
        let play = app.buttons["Play"].firstMatch
        if play.waitForExistence(timeout: 5) { play.tap() } else { row.tap() }
        XCTAssertTrue(grid.waitForExistence(timeout: 30))
        // The grid appears before loading completes; this control appears on the ready screen.
        XCTAssertTrue(app.buttons["line.3.horizontal"].waitForExistence(timeout: 15), "the play screen did not get ready")
        XCTAssertTrue(UITestSupport.waitForHiddenWindowsPillToGo(timeout: 30), "the system pill stayed over the pads")
        return try PadPixels.settled(grid)
    }

    private func deviceMessages() throws -> [String] {
        try String(contentsOf: device.folder.appendingPathComponent("arrivals"), encoding: .utf8)
            .split(separator: "\n").map(String.init)
    }

    /// The lights the controller shows once messages stop arriving, as "status note color". Later
    /// messages replace earlier ones, so a light that was cleared and not sent again is missing.
    /// Counts from this test's first message, or from `start`.
    private func settledDeviceLights(from start: Int? = nil) throws -> Set<String> {
        let deadline = Date().addingTimeInterval(10)
        var messages = try deviceMessages()
        var lastArrival = Date()
        while Date().timeIntervalSince(lastArrival) < 1 && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.1)
            let latest = try deviceMessages()
            if latest.count != messages.count { lastArrival = Date() }
            messages = latest
        }
        var colors: [String: String] = [:]
        // Mode messages are logged too; lights are notes and control changes.
        for message in messages.dropFirst(start ?? firstMessage) where message.hasPrefix("9") || message.hasPrefix("B") {
            colors[String(message.prefix(5))] = String(message.suffix(2))
        }
        return Set(colors.filter { $0.value != "00" }.map { "\($0.key) \($0.value)" })
    }

    /// Pads lit now, as "row,column" from 1, with a picture of the whole screen.
    @MainActor
    private func litPads(comparedWith idle: PadPixels, picture: String) throws -> [String] {
        let lit = try PadPixels(grid.screenshot()).changedPads(comparedWith: idle)
        UITestSupport.attachScreenshot(picture, to: self)
        return lit
    }

    @MainActor
    private func waitForLitPads(_ expected: [String], comparedWith idle: PadPixels, picture: String) throws -> [String] {
        let deadline = Date().addingTimeInterval(3)
        var lit = try PadPixels(grid.screenshot()).changedPads(comparedWith: idle)
        while lit != expected && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.2)
            lit = try PadPixels(grid.screenshot()).changedPads(comparedWith: idle)
        }
        // A pad that stays lit or dark is pictured as it is a moment later, not only at the first look.
        Thread.sleep(forTimeInterval: 0.3)
        return try litPads(comparedWith: idle, picture: picture)
    }

    @MainActor
    private func waitForSelectedChain(_ number: Int, picture: String) -> Bool {
        let chain = app.descendants(matching: .any)["playChain.\(number)"]
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: chain)
        let result = XCTWaiter().wait(for: [selected], timeout: 3) == .completed
        UITestSupport.attachScreenshot(picture, to: self)
        return result
    }
}
