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
            + ["-SelectedTheme", "default"]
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

        let secondChain = app.descendants(matching: .any)["playChain.2"]
        secondChain.tap()
        XCTAssertTrue(secondChain.isSelected, "The wrong-chain press must actually use chain 2")
        grid.coordinate(withNormalizedOffset: CGVector(dx: 0.0625, dy: 0.0625)).tap()
        let firstChain = app.descendants(matching: .any)["playChain.1"]
        firstChain.tap()
        XCTAssertTrue(firstChain.isSelected, "The check must return to chain 1 before the tick")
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
