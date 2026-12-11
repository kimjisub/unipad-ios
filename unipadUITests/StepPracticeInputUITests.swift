import XCTest

/// Screen touches go through the real pad view. The silent fixture lengthens the runner's
/// interval so changing chains and pressing fit in one interval; the deadline is checked below.
final class StepPracticeInputUITests: XCTestCase {
    @MainActor
    func testWrongChainPressDoesNotConsumeTheDisplayedStep() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication()
        app.launchArguments = UITestSupport.englishLaunchArguments(library: "step-chain")
        app.launch()
        defer { app.terminate() }
        UITestSupport.dismissSystemAlerts()
        UITestSupport.openPack(titled: "Step Chain Fixture", in: app,
                               missingMessage: "The isolated step-chain fixture was not prepared")
        let grid = app.otherElements["playPadGrid"]
        XCTAssertTrue(grid.waitForExistence(timeout: 20))
        let idle = try PadPixels(grid.screenshot(), insetFraction: 0.02)
        app.buttons["line.3.horizontal"].tap()
        let step = app.buttons["Step"].firstMatch
        XCTAssertTrue(step.waitForExistence(timeout: 5))
        let started = ProcessInfo.processInfo.systemUptime
        step.tap()
        UITestSupport.attachScreenshot("step-chain-01-first-guide", to: self)
        XCTAssertEqual(try PadPixels(grid.screenshot(), insetFraction: 0.02).changedPads(comparedWith: idle), ["1,1"])

        app.descendants(matching: .any)["playChain.2"].tap()
        grid.coordinate(withNormalizedOffset: CGVector(dx: 0.0625, dy: 0.0625)).tap()
        app.descendants(matching: .any)["playChain.1"].tap()
        let elapsed = ProcessInfo.processInfo.systemUptime - started
        XCTAssertLessThan(elapsed, 20, "The gestures did not finish before the next runner tick")
        let timing = XCTAttachment(string: "Step invocation to chain 1 return: \(elapsed) seconds; runner interval: 20 seconds")
        timing.lifetime = .keepAlways
        add(timing)
        Thread.sleep(forTimeInterval: max(0, 22 - elapsed))
        UITestSupport.attachScreenshot("step-chain-02-after-wrong-chain-return", to: self)
        XCTAssertEqual(try PadPixels(grid.screenshot(), insetFraction: 0.02).changedPads(comparedWith: idle), ["1,1"])

        grid.coordinate(withNormalizedOffset: CGVector(dx: 0.0625, dy: 0.0625)).tap()
        Thread.sleep(forTimeInterval: 21)
        UITestSupport.attachScreenshot("step-chain-03-after-correct-press", to: self)
        XCTAssertEqual(try PadPixels(grid.screenshot(), insetFraction: 0.02).changedPads(comparedWith: idle), ["1,2"])
    }
}

/// Optional unchanged real-pack check. A local archive path avoids putting sound files in source
/// control or passing a large archive through launch arguments.
final class StepPracticeRealPackUITests: XCTestCase {
    @MainActor
    func testSpectreAutoplayAndPractice() throws {
        guard let path = ProcessInfo.processInfo.environment["UNIPAD_PRACTICE_ARCHIVE"] else {
            throw XCTSkip("Set UNIPAD_PRACTICE_ARCHIVE to the unchanged Spectre archive")
        }
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication()
        app.launchArguments = UITestSupport.englishLaunchArguments(library: "practice-real-pack")
            + ["-UniPadReleasePracticePackPath", path]
        defer { app.terminate() }

        func open() {
            app.launch()
            UITestSupport.dismissSystemAlerts()
            UITestSupport.openPack(titled: "Spectre", in: app,
                                   missingMessage: "The supplied real pack was not extracted")
        }
        func choose(_ mode: String) {
            app.buttons["line.3.horizontal"].tap()
            let button = app.buttons[mode].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 5))
            button.tap()
        }
        func shot(_ name: String) { UITestSupport.attachScreenshot(name, to: self) }
        open()
        choose("Autoplay")
        XCTAssertTrue(app.buttons["pause.fill"].waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 3)
        shot("spectre-01-autoplay")
        app.buttons["pause.fill"].tap()
        XCTAssertTrue(app.buttons["play.fill"].waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 2)
        shot("spectre-02-paused")
        app.buttons["play.fill"].tap()
        XCTAssertTrue(app.buttons["pause.fill"].waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 2)
        shot("spectre-03-resumed")

        // Relaunch for the same first step, independent of the autoplay capture's duration.
        app.terminate()
        open()
        let grid = app.otherElements["playPadGrid"]
        let idle = try PadPixels(grid.screenshot(), insetFraction: 0.02)
        choose("Step")
        Thread.sleep(forTimeInterval: 1)
        shot("spectre-04-first-step-2-1")
        XCTAssertEqual(try PadPixels(grid.screenshot(), insetFraction: 0.02).changedPads(comparedWith: idle), ["2,1"])
        grid.coordinate(withNormalizedOffset: CGVector(dx: 0.0625, dy: 0.0625)).tap()
        Thread.sleep(forTimeInterval: 2)
        shot("spectre-05-wrong-1-1-keeps-2-1")
        XCTAssertEqual(try PadPixels(grid.screenshot(), insetFraction: 0.02).changedPads(comparedWith: idle), ["2,1"])
        grid.coordinate(withNormalizedOffset: CGVector(dx: 0.0625, dy: 0.1875)).tap()
        Thread.sleep(forTimeInterval: 2)
        shot("spectre-06-correct-2-1-guides-3-3")
        XCTAssertEqual(try PadPixels(grid.screenshot(), insetFraction: 0.02).changedPads(comparedWith: idle), ["3,3"])
        choose("Guide")
        XCTAssertTrue(app.buttons["pause.fill"].waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 3)
        shot("spectre-07-timed-guide-without-input")
        app.buttons["pause.fill"].tap()
        XCTAssertTrue(app.buttons["play.fill"].waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 2)
        shot("spectre-08-guide-paused")
        app.buttons["play.fill"].tap()
        XCTAssertTrue(app.buttons["pause.fill"].waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 2)
        shot("spectre-09-guide-resumed")
    }
}
