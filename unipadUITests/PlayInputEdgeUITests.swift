import XCTest

/// Play screen input at its edges, through the real touch and pointer paths: a pad held while the
/// screen rotates, a finger sliding across pads, pointer presses, drags, clicks and a chain click
/// (iPad), and pads with and without `squareButton`. Each launch generates its packs in its own
/// library ("Input Edges": every pad of both chains loops a silent sample forever, no LEDs, so a
/// pad shows the feedback light only while it is held).
///
/// XCUITest has no API to hold one input while sending another, but it waits for a gesture by
/// running the main run loop, so a step on a run loop timer runs while an earlier press is still
/// down. Every step must finish before invocation + the requested hold duration minus a
/// safety margin, as well as before the command returns. A late capture fails even when the
/// command has not returned yet. Pictures show that the press really held. Pictures and rotation
/// work there;
/// a second gesture does not ("only one gesture can be performed at a time"), so these are not
/// covered on screen: two fingers, a pointer held with a finger in either order, and a finger
/// resting on the margin while a chain button is tapped. MultiTouchPlayTests covers two inputs
/// through the pad view (pointer presses arrive there as touches too, with no separate path).
/// Nor is an iPad window resized under a held pad: no public API resizes the window.
///
/// Not covered: sound. A UI test sees pixels only; the sound each finger starts and stops through
/// the same pad view is checked by MultiTouchPlayTests. Synthetic input, not physical fingers.
final class PlayInputEdgeUITests: XCTestCase {
    private let app = XCUIApplication()
    private var grid: XCUIElement { app.otherElements["playPadGrid"] }

    override func setUp() {
        continueAfterFailure = true
        XCUIDevice.shared.orientation = .landscapeLeft
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .landscapeLeft
    }

    @MainActor
    func testPadHeldWhileTheScreenRotatesLeavesNothingLit() throws {
        openPack("Input Edges")
        let idle = try settledPads()
        let held = (row: 2, col: 2)
        var heldBefore: [String] = [], heldAfter: [String] = []
        try whileHolding(for: 8, { duration in pad(held.row, held.col).press(forDuration: duration) },
                         seenWhen: anyPadLit(comparedWith: idle, keepingAs: "before-rotation-while-held") { heldBefore = $0 },
                         steps: [
            Step(0.5, "rotate") { XCUIDevice.shared.orientation = .landscapeRight },
            Step(2.5, "picture after rotating") {
                heldAfter = try self.litPads(comparedWith: idle, attachment: "after-rotation-while-held")
            },
        ])
        XCTAssertEqual(heldBefore, ["3,3"], "the press was not down before the screen rotated")
        XCTAssertEqual(XCUIDevice.shared.orientation, .landscapeRight)
        // Screen changes release held pads and ignore those fingers until they are lifted.
        XCTAssertEqual(heldAfter, [], "turning the screen did not release the held pad")
        UITestSupport.attachScreenshot("rotated-held-cancelled", to: self)
        try expectNoPadLit(comparedWith: idle, after: "lifting the pad held through the rotation")
        try expectOnlyPadLitWhilePressed(5, 6, comparedWith: idle, "a new press after rotating")
    }

    @MainActor
    func testPointerClicksDragsAndChangesChain() throws {
        try XCTSkipUnless(XCUIDevice.shared.supportsPointerInteraction, "only an iPad has a pointer")
        openPack("Input Edges")
        let idle = try settledPads()
        try expectOnlyPadLitWhilePressed(4, 4, comparedWith: idle, "a held pointer press") { pad, duration in
            pad.click(forDuration: duration, thenDragTo: pad)
        }
        pad(3, 3).click(forDuration: 0.3, thenDragTo: pad(3, 6))
        try expectNoPadLit(comparedWith: idle, after: "a pointer drag across pads")
        pad(0, 0).click()
        try expectNoPadLit(comparedWith: idle, after: "a pointer click")
        let chain2 = chain(2)
        XCTAssertTrue(chain2.waitForExistence(timeout: 5))
        chain2.click()
        XCTAssertTrue(waitForSelected(chain2), "a pointer click did not select chain 2")
        XCTAssertFalse(chain(1).isSelected)
        try expectOnlyPadLitWhilePressed(2, 5, comparedWith: idle, "a new press after a pointer chain change")
    }

    /// `squareButton=false` packs are drawn and hit like `true` ones: PlayView sizes the grid from
    /// square cells (PlayLayoutTests checks the pad view's cells), so rectangular pads do not apply.
    @MainActor
    func testSquareButtonFalseDrawsTheSameGridAsTrue() throws {
        for size in ["8x8", "4x3"] {
            var frames: [CGRect] = []
            for shape in ["square", "rect"] {
                openPack("Grid \(size) \(shape)")
                frames.append(grid.frame)
                UITestSupport.attachScreenshot("grid-\(size)-\(shape)", to: self)
                app.terminate()
            }
            XCTAssertEqual(frames[0], frames[1], "\(size): squareButton=false moved or resized the pads")
            let columns: CGFloat = size == "8x8" ? 8 : 3, rows: CGFloat = size == "8x8" ? 8 : 4
            XCTAssertEqual(frames[1].width / columns, frames[1].height / rows, accuracy: 0.5, "\(size): pads are not square")
        }
    }

    @MainActor
    func testChainChangesBeforeTheFingerIsLifted() throws {
        openPack("Input Edges")
        let second = chain(2)
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        // The press shows as the selection, which must come before the earliest possible release.
        try whileHolding(for: 5, { duration in second.press(forDuration: duration) }, seenWhen: {
            guard second.isSelected else { return false }
            UITestSupport.attachScreenshot("chain-two-before-release", to: self)
            return true
        }, steps: [])
        XCTAssertTrue(second.isSelected, "release must not undo the selection")
    }

    @MainActor
    func testTurningTraceRecordingOffKeepsTheDrawnTrace() throws {
        openPack("Input Edges")
        let menu = app.buttons["line.3.horizontal"]
        menu.tap()
        UITestSupport.setPlayOption("Trace Log", on: true, in: app)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).tap()
        let empty = try settledTracePads()
        pad(2, 2).tap(); pad(2, 4).tap(); pad(2, 2).tap()
        let recorded = try settledTracePads()
        XCTAssertTrue(zip(recorded.means, empty.means).contains { current, idle in
            zip(current, idle).contains { abs($0 - $1) > 0.5 }
        }, "the test must first draw a visible trace")
        UITestSupport.attachScreenshot("trace-before-recording-off", to: self)
        menu.tap()
        UITestSupport.setPlayOption("Trace Log", on: false, in: app)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).tap()
        pad(5, 5).tap()
        let stopped = try settledTracePads()
        UITestSupport.attachScreenshot("trace-after-recording-off", to: self)
        for pad in recorded.means.indices {
            for channel in 0..<3 {
                XCTAssertEqual(stopped.means[pad][channel], recorded.means[pad][channel], accuracy: 0.5,
                               "recording off must preserve the trace and add no new pad: pad \(pad + 1)")
            }
        }
    }

    @MainActor
    func testSlideSettingChangesWhichPadsAreTraced() throws {
        openPack("Input Edges")
        let menu = app.buttons["line.3.horizontal"]
        menu.tap()
        let slide = app.switches["SlideEnabled"]
        guard slide.waitForExistence(timeout: 5) else {
            XCTFail("the play menu must offer the slide-between-pads setting")
            return
        }
        let original = (slide.value as? String) == "1"
        func setSlide(_ enabled: Bool) {
            UITestSupport.setPlayOption("SlideEnabled", on: enabled, in: app)
        }
        func closeMenu() {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).tap()
        }
        defer {
            if !app.buttons["rectangle.portrait.and.arrow.right"].exists { menu.tap() }
            setSlide(original)
            UITestSupport.setPlayOption("Trace Log", on: false, in: app)
            closeMenu()
        }
        UITestSupport.setPlayOption("Trace Log", on: true, in: app)
        setSlide(false)
        let clear = app.buttons["clearTraceLog"]
        XCTAssertTrue(clear.exists, "clear all traces must be a separate menu action")
        closeMenu()
        let idle = try settledTracePads()
        pad(2, 2).press(forDuration: 0.2, thenDragTo: pad(2, 5))
        let fixed = try settledTracePads()
        UITestSupport.attachScreenshot("slide-off-first-pad-only", to: self)
        menu.tap()
        let panel = app.scrollViews.firstMatch
        for _ in 0..<6 where !panel.frame.contains(clear.frame) { panel.swipeUp(velocity: .slow) }
        XCTAssertTrue(clear.isHittable, "clear all traces must be reachable in the menu")
        clear.tap()
        setSlide(true)
        closeMenu()
        let cleared = try settledTracePads()
        for cell in idle.means.indices {
            for channel in 0..<3 {
                XCTAssertEqual(cleared.means[cell][channel], idle.means[cell][channel], accuracy: 0.5,
                               "clear all traces must remove the already drawn trace")
            }
        }
        pad(2, 2).press(forDuration: 0.2, thenDragTo: pad(2, 5))
        let sliding = try settledTracePads()
        UITestSupport.attachScreenshot("slide-on-pads-along-the-drag", to: self)
        let destination = 2 * 8 + 5
        for channel in 0..<3 {
            XCTAssertEqual(fixed.means[destination][channel], idle.means[destination][channel], accuracy: 0.5,
                           "sliding off must not record the destination pad")
        }
        XCTAssertTrue(zip(sliding.means[destination], idle.means[destination]).contains { abs($0 - $1) > 0.5 },
                      "sliding on must record the destination pad")
    }

    /// Pictures along a slow drag: each pad lights on its own, in order, and none stays lit.
    @MainActor
    func testSlidingPressesEachPadInTurnAndLeavesNothingLit() throws {
        openPack("Input Edges")
        let menu = app.buttons["line.3.horizontal"]
        menu.tap()
        let slide = app.switches["SlideEnabled"]
        guard slide.waitForExistence(timeout: 5) else {
            XCTFail("the play menu must offer the slide-between-pads setting")
            return
        }
        let original = (slide.value as? String) == "1"
        defer {
            menu.tap()
            UITestSupport.setPlayOption("SlideEnabled", on: original, in: app)
            UITestSupport.closePlayMenu(in: app)
        }
        UITestSupport.setPlayOption("SlideEnabled", on: true, in: app)
        UITestSupport.closePlayMenu(in: app)
        let idle = try settledPads()

        let row = 2, columns = Array(2...5)
        // The rest at the end leaves room for a touch that lands seconds after the command started.
        let press: TimeInterval = 0.5, secondsPerPad: TimeInterval = 2, restAtTheEnd: TimeInterval = 5
        let drag = press + secondsPerPad * Double(columns.count - 1)
        let duration = drag + restAtTheEnd
        let velocity = XCUIGestureVelocity(rawValue: grid.frame.width / 8 / secondsPerPad)
        var pictures: [[String]] = []
        let steps = stride(from: 0.5, through: drag + 1, by: 0.5).map { at in
            Step(at, "picture at \(at) s") { pictures.append(try self.litPads(comparedWith: idle)) }
        }
        try whileHolding(for: duration, { _ in
            pad(row, columns[0]).press(forDuration: press, thenDragTo: pad(row, columns[columns.count - 1]),
                                       withVelocity: velocity, thenHoldForDuration: restAtTheEnd)
        }, seenWhen: anyPadLit(comparedWith: idle) { pictures.append($0) }, steps: steps)

        // A picture taken as the finger crosses a border can catch two pads, one of them fading.
        let litAlone = pictures.filter { $0.count == 1 }.map { $0[0] }
            .reduce(into: [String]()) { if $0.last != $1 { $0.append($1) } }
        XCTAssertEqual(litAlone, columns.map { "\(row + 1),\($0 + 1)" },
                       "pads along the drag did not light one after another: \(pictures)")
        try expectNoPadLit(comparedWith: idle, after: "sliding across the pads")
    }

    @MainActor
    func testExplicitPerformanceChoicesSurviveRelaunch() throws {
        openPack("Input Edges")
        let menu = app.buttons["line.3.horizontal"]
        menu.tap()
        let watermark = app.switches["Watermark"].firstMatch
        let slide = app.switches["SlideEnabled"].firstMatch
        XCTAssertTrue(watermark.waitForExistence(timeout: 5))
        guard slide.waitForExistence(timeout: 5) else {
            XCTFail("the slide setting must be available before checking persistence")
            return
        }
        let originalWatermark = (watermark.value as? String) == "1"
        let originalSlide = (slide.value as? String) == "1"
        defer {
            UITestSupport.setPlayOption("Watermark", on: originalWatermark, in: app)
            UITestSupport.setPlayOption("SlideEnabled", on: originalSlide, in: app)
            UITestSupport.closePlayMenu(in: app)
        }
        for showWatermark in [false, true] {
            UITestSupport.setPlayOption("Watermark", on: showWatermark, in: app)
            UITestSupport.setPlayOption("SlideEnabled", on: !showWatermark, in: app)
            UITestSupport.closePlayMenu(in: app)
            app.terminate()
            openPack("Input Edges")
            menu.tap()
            XCTAssertEqual((watermark.value as? String) == "1", showWatermark,
                           "opening a pack after relaunch must keep the explicit watermark choice")
            XCTAssertEqual((slide.value as? String) == "1", !showWatermark,
                           "opening a pack after relaunch must keep the explicit slide choice")
            UITestSupport.attachScreenshot("saved-performance-choices-\(showWatermark)", to: self)
        }
    }

    // MARK: - Steps

    /// Something done at `at` seconds after a held input started, or after it was first seen.
    struct Step {
        let at: TimeInterval
        let name: String
        let run: @MainActor () throws -> Void
        init(_ at: TimeInterval, _ name: String, _ run: @escaping @MainActor () throws -> Void) {
            self.at = at
            self.name = name
            self.run = run
        }
    }

    @MainActor
    private final class StepLog {
        var timings: [String: HeldInputTiming] = [:]
        var failures: [Error] = []
        var lookFailure: Error?
        var timers: [Timer] = []
        var lookTimer: Timer?
        var looking = false
    }

    /// Carries a main-thread step into a timer.
    private final class Fire: @unchecked Sendable {
        let run: () -> Void
        init(_ run: @escaping () -> Void) { self.run = run }
    }

    /// Uses the requested duration, not the gesture command's return time, to bound observations.
    /// Invocation is earlier than the synthesized touch-down, so this deadline is conservative.
    /// If rotation or capture runs late, fail rather than claiming it occurred under a held input.
    ///
    /// After "Synthesize event" XCUITest finds the element again before it sends the touch, and runs
    /// this run loop while it waits, so a timer can fire before the touch is down: on a busy Mac the
    /// touch landed seconds after invocation, after pictures and even a rotation meant to happen
    /// during the hold. With `seenWhen`, which looks at the screen every `lookInterval` s until it
    /// returns true, steps are timed from the moment the press is seen, not from invocation.
    @MainActor
    private func whileHolding(for duration: TimeInterval,
                              _ hold: @MainActor (TimeInterval) -> Void,
                              seenWhen pressShows: (@MainActor () throws -> Bool)? = nil,
                              steps: [Step]) throws {
        let lookInterval: TimeInterval = 0.25
        let start = ProcessInfo.processInfo.systemUptime
        let log = StepLog()
        func now() -> TimeInterval { ProcessInfo.processInfo.systemUptime - start }
        func schedule(_ timer: Timer) {
            RunLoop.main.add(timer, forMode: .common)
            log.timers.append(timer)
        }
        func scheduleSteps() {
            for step in steps {
                let fire = Fire {
                    MainActor.assumeIsolated {
                        let started = now()
                        do { try step.run() } catch { log.failures.append(error) }
                        log.timings[step.name] = HeldInputTiming(started: started, completed: now())
                    }
                }
                schedule(Timer(timeInterval: step.at, repeats: false) { _ in fire.run() })
            }
        }
        let seenName = "press seen"
        if let pressShows {
            let look = Fire {
                MainActor.assumeIsolated {
                    guard !log.looking, log.timings[seenName] == nil else { return }
                    log.looking = true
                    defer { log.looking = false }
                    let started = now()
                    let seen: Bool
                    do { seen = try pressShows() } catch {
                        log.lookFailure = error
                        log.lookTimer?.invalidate()
                        return
                    }
                    guard seen else { return }
                    log.lookTimer?.invalidate()
                    log.timings[seenName] = HeldInputTiming(started: started, completed: now())
                    scheduleSteps()
                }
            }
            let lookTimer = Timer(timeInterval: lookInterval, repeats: true) { _ in look.run() }
            log.lookTimer = lookTimer
            schedule(lookTimer)
        } else {
            scheduleSteps()
        }
        defer { log.timers.forEach { $0.invalidate() } }
        hold(duration)
        let returned = now()
        let names = (pressShows == nil ? [] : [seenName]) + steps.map(\.name)
        for name in names {
            // A look that threw stops looking, so the press is never recorded as seen: report its error.
            if name == seenName, log.timings[name] == nil, let error = log.lookFailure { throw error }
            let missing = name == seenName
                ? "the press never showed on screen while the gesture was running"
                : "step \(name) did not complete during the hold"
            let timing = try XCTUnwrap(log.timings[name], missing)
            let detail = "\(name): started=\(timing.started), completed=\(timing.completed), "
                + "release deadline=\(duration - HeldInputTiming.releaseMargin), command returned=\(returned) s"
            let attachment = XCTAttachment(string: detail)
            attachment.name = "held-input-timing-\(name)"
            attachment.lifetime = .keepAlways
            add(attachment)
            XCTAssertTrue(timing.finishedWhileHeld(duration: duration, commandReturned: returned),
                          "Cannot establish that the step completed before release: \(detail)")
        }
        if let error = log.failures.first { throw error }
    }

    // MARK: - Helpers

    @MainActor
    private func openPack(_ title: String, expectsPads: Bool = true) {
        if app.launchArguments.isEmpty {
            app.launchArguments = UITestSupport.isolatedLibraryLaunchArguments() + ["-UniPadReleaseInputEdges", "YES"]
        }
        app.launch()
        UITestSupport.dismissSystemAlerts()
        XCTAssertTrue(app.buttons["gearshape"].waitForExistence(timeout: 20))
        UITestSupport.searchForPack(title, in: app)
        let row = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20), "the \(title) pack was not prepared")
        row.tap()
        let play = app.buttons["Play"].firstMatch
        if play.waitForExistence(timeout: 5) { play.tap() } else { row.tap() }
        if expectsPads {
            XCTAssertTrue(grid.waitForExistence(timeout: 20))
            XCTAssertTrue(UITestSupport.waitForHiddenWindowsPillToGo(timeout: 30), "the system pill stayed over the pads")
        }
    }

    @MainActor
    private func pad(_ row: Int, _ col: Int) -> XCUICoordinate {
        grid.coordinate(withNormalizedOffset: CGVector(dx: (CGFloat(col) + 0.5) / 8, dy: (CGFloat(row) + 0.5) / 8))
    }

    /// A chain button, whatever element type its traits give it.
    @MainActor
    private func chain(_ number: Int) -> XCUIElement {
        app.descendants(matching: .any)["playChain.\(number)"]
    }

    @MainActor
    private func waitForSelected(_ element: XCUIElement) -> Bool {
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: element)
        return XCTWaiter().wait(for: [selected], timeout: 3) == .completed
    }

    /// Pads lit now, as "row,column" from 1. One picture, so a press is caught while it is held.
    @MainActor
    private func litPads(comparedWith idle: PadPixels, attachment name: String? = nil) throws -> [String] {
        let screenshot = grid.screenshot()
        let lit = try PadPixels(screenshot).changedPads(comparedWith: idle)
        if let name { keep(screenshot, as: name) }
        return lit
    }

    /// A `seenWhen` look: the press shows once a pad is lit. Only that picture is passed to
    /// `record` and kept as `name`, so the empty looks before the touch lands leave nothing behind.
    @MainActor
    private func anyPadLit(comparedWith idle: PadPixels, keepingAs name: String? = nil,
                           _ record: @escaping @MainActor ([String]) -> Void) -> @MainActor () throws -> Bool {
        { [self] in
            let screenshot = grid.screenshot()
            let lit = try PadPixels(screenshot).changedPads(comparedWith: idle)
            guard !lit.isEmpty else { return false }
            if let name { keep(screenshot, as: name) }
            record(lit)
            return true
        }
    }

    @MainActor
    private func keep(_ screenshot: XCUIScreenshot, as name: String) {
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Trace digits occupy the pad centre. Sampling the middle tenth keeps their colour from
    /// being diluted by the empty area of a large iPad pad; lights still use the middle half.
    @MainActor
    private func settledTracePads() throws -> PadPixels {
        try PadPixels.settled(grid, insetFraction: 0.45)
    }

    /// The pads' pixels once two consecutive shots agree, so a fading press is not compared.
    @MainActor
    private func settledPads() throws -> PadPixels {
        try PadPixels.settled(grid)
    }

    @MainActor
    private func expectNoPadLit(comparedWith idle: PadPixels, after gesture: String) throws {
        let changed = try settledPads().changedPads(comparedWith: idle)
        if !changed.isEmpty { UITestSupport.attachScreenshot("lit-after-\(gesture)", to: self) }
        XCTAssertEqual(changed, [], "pads (row, column from 1) still lit after \(gesture)")
    }

    /// A held `press` (a finger by default) lights the pad under it and no other, still so a second
    /// after it shows, and nothing stays lit.
    @MainActor
    private func expectOnlyPadLitWhilePressed(
        _ row: Int, _ col: Int, comparedWith idle: PadPixels, _ press: String,
        by gesture: @MainActor (XCUICoordinate, TimeInterval) -> Void = { $0.press(forDuration: $1) }
    ) throws {
        var lit: [String] = [], stillLit: [String] = []
        try whileHolding(for: 5, { duration in gesture(self.pad(row, col), duration) },
                         seenWhen: anyPadLit(comparedWith: idle, keepingAs: press) { lit = $0 }, steps: [
            Step(1, "picture while held") {
                stillLit = try self.litPads(comparedWith: idle, attachment: "\(press)-while-held")
            },
        ])
        let expected = ["\(row + 1),\(col + 1)"]
        XCTAssertEqual(lit, expected, "\(press) lit other pads")
        XCTAssertEqual(stillLit, expected, "\(press) did not keep only its pad lit while held")
        try expectNoPadLit(comparedWith: idle, after: press)
    }
}


extension PlayInputEdgeUITests {
    /// Actual input and decode completion, held apart by a UUID-scoped fixture gate rather than
    /// file size or sleeps. This checks visuals and input; the fixture's WAVs are silent.
    @MainActor
    func testSoundPreparationKeepsPadsUsableAndRequiresANewPlayPress() throws {
        continueAfterFailure = false
        let token = UUID().uuidString
        app.launchArguments = UITestSupport.englishLaunchArguments(library: "preparing-sounds", token: token)
        defer { app.terminate() }
        openPack("Sound Preparation Fixture", expectsPads: false)
        let progress = app.descendants(matching: .any).matching(identifier: "soundPreparationProgress").firstMatch
        let legacy = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", ".*\\(0/[0-9]+\\).*" )).firstMatch
        let opened = XCTNSPredicateExpectation(predicate: NSPredicate { [self] _, _ in
            grid.exists || progress.exists || legacy.exists
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [opened], timeout: 20), .completed)
        UITestSupport.attachScreenshot("preparation-01-open", to: self)
        XCTAssertTrue(grid.exists, "pads must be visible while the first file waits")
        XCTAssertTrue(UITestSupport.waitForHiddenWindowsPillToGo(timeout: 30))
        XCTAssertTrue(progress.waitForExistence(timeout: 5))

        let status = app.descendants(matching: .any).matching(identifier: "soundPreparationStatus").firstMatch
        pad(0, 0).tap()
        expectPreparationShowsOnlyItsPercentage(status)
        UITestSupport.attachScreenshot("preparation-02-loading-press", to: self)
        releasePreparationFile(token: token)
        expectPreparationProgress(progress, contains: "33%")
        chain(2).tap()
        XCTAssertTrue(waitForSelected(chain(2)))
        releasePreparationFile(token: token)
        expectPreparationProgress(progress, contains: "66%")

        app.buttons["line.3.horizontal"].tap()
        let autoPlay = app.buttons["Autoplay"]
        XCTAssertTrue(autoPlay.waitForExistence(timeout: 5))
        autoPlay.tap()
        let transport = app.buttons["play.fill"]
        XCTAssertTrue(transport.waitForExistence(timeout: 5))
        transport.tap()
        XCTAssertEqual(transport.label, "Play", "a waiting request must not start the song")
        XCTAssertTrue(progress.exists)
        expectPreparationShowsOnlyItsPercentage(status)
        UITestSupport.attachScreenshot("preparation-03-waiting-play", to: self)

        let idle = try PadPixels.settled(grid)
        var heldBefore: [String] = [], heldAfter: [String] = []
        try whileHolding(for: 12, { duration in pad(0, 0).press(forDuration: duration) },
                         seenWhen: anyPadLit(comparedWith: idle, keepingAs: "preparation-held-before") { heldBefore = $0 },
                         steps: [
            Step(0.1, "finish the held sound") { self.releasePreparationFile(token: token) },
            Step(1, "progress gone before release") {
                XCTAssertTrue(progress.waitForNonExistence(timeout: 5), "the last file removes progress")
                XCTAssertFalse(status.exists, "no notice is left for the held input")
                heldAfter = try self.litPads(comparedWith: idle, attachment: "preparation-held-ready")
                UITestSupport.attachScreenshot("preparation-04-last-file-ready-while-held", to: self)
            },
        ])
        XCTAssertEqual(heldBefore, ["1,1"])
        XCTAssertEqual(heldAfter, ["1,1"])
        XCTAssertFalse(status.exists)
        XCTAssertEqual(transport.label, "Play", "a completed wait still requires a fresh Play press")
        transport.tap()
        XCTAssertTrue(app.buttons["pause.fill"].waitForExistence(timeout: 5), "a fresh Play press starts the song")
        XCTAssertFalse(status.exists)
        UITestSupport.attachScreenshot("preparation-05-started-and-indicator-gone", to: self)
    }

    @MainActor
    private func releasePreparationFile(token: String) {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName(rawValue: "unipad.preparation.release.\(token)" as CFString), nil, nil, true)
    }

    /// The status's only text is its percentage: a press or a waiting Play adds no sentence, not
    /// even one that would arrive a moment after the press, so it is read for a second.
    @MainActor
    private func expectPreparationShowsOnlyItsPercentage(_ status: XCUIElement, file: StaticString = #filePath,
                                                         line: UInt = #line) {
        XCTAssertTrue(status.waitForExistence(timeout: 5), file: file, line: line)
        let end = Date().addingTimeInterval(1)
        repeat {
            let texts = status.staticTexts.allElementsBoundByIndex
            guard texts.map(\.identifier) == ["soundPreparationProgress"] else {
                return XCTFail("the status shows text other than its percentage: \(texts.map(\.label))",
                               file: file, line: line)
            }
        } while Date() < end
    }

    @MainActor
    private func expectPreparationProgress(_ progress: XCUIElement, contains percent: String) {
        let shown = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", percent), object: progress)
        XCTAssertEqual(XCTWaiter.wait(for: [shown], timeout: 10), .completed)
    }
}
