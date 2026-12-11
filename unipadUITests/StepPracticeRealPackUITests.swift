import XCTest

/// Optional unchanged real-pack check. A local archive path avoids putting sound files in source
/// control or passing a large archive through launch arguments. UNIPAD_PRACTICE_SCRIPT names the
/// archive's unchanged autoPlay file so the check follows its inputs to the nearby pair.
final class StepPracticeRealPackUITests: XCTestCase {
    @MainActor
    func testSpectreAutoplayAndPractice() throws {
        guard let path = ProcessInfo.processInfo.environment["UNIPAD_PRACTICE_ARCHIVE"],
              let script = ProcessInfo.processInfo.environment["UNIPAD_PRACTICE_SCRIPT"] else {
            throw XCTSkip("Set UNIPAD_PRACTICE_ARCHIVE and UNIPAD_PRACTICE_SCRIPT to the unchanged Spectre files")
        }
        var sourceChain = 1
        let inputs = try String(contentsOfFile: script, encoding: .utf8)
            .split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .enumerated().compactMap { index, line -> (line: Int, chain: Int, row: Int, column: Int)? in
                let fields = line.split(separator: " ")
                if fields.count >= 2, ["c", "chain"].contains(fields[0]), let chain = Int(fields[1]) {
                    sourceChain = chain
                    return nil
                }
                guard fields.count >= 3, ["o", "on"].contains(fields[0]),
                      let row = Int(fields[1]), let column = Int(fields[2]) else { return nil }
                return (index + 1, sourceChain, row, column)
            }
        let nearby = try XCTUnwrap(inputs.firstIndex { $0.line == 121 })
        XCTAssertEqual(inputs[nearby + 1].line, 123)
        XCTAssertEqual(inputs[nearby].chain, 2)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication()
        app.launchArguments = UITestSupport.englishLaunchArguments(library: "practice-real-pack")
            + ["-UniPadReleasePracticePackPath", path, "-SelectedTheme", "default"]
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
        func press(_ row: Int, _ column: Int) {
            grid.coordinate(withNormalizedOffset: CGVector(
                dx: (CGFloat(column) - 0.5) / 8, dy: (CGFloat(row) - 0.5) / 8
            )).tap()
        }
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

        for input in inputs[1..<nearby] {
            let chain = app.descendants(matching: .any)["playChain.\(input.chain)"]
            if !chain.isSelected {
                chain.tap()
                XCTAssertTrue(chain.isSelected, "Follow the source chain before pressing its pad")
            }
            press(input.row, input.column)
        }
        Thread.sleep(forTimeInterval: 2)
        shot("spectre-07-nearby-first-guide-1-1")
        XCTAssertEqual(try PadPixels(grid.screenshot(), insetFraction: 0.02).changedPads(comparedWith: idle), ["1,1"])
        press(inputs[nearby].row, inputs[nearby].column)
        Thread.sleep(forTimeInterval: 2)
        shot("spectre-08-nearby-second-guide-1-8")
        XCTAssertEqual(try PadPixels(grid.screenshot(), insetFraction: 0.02).changedPads(comparedWith: idle), ["1,8"])
        // The current player presents this 4 ms pair as two steps. Repeating the first input
        // must leave the second pending; this check does not change how groups are formed.
        press(inputs[nearby].row, inputs[nearby].column)
        Thread.sleep(forTimeInterval: 2)
        shot("spectre-09-repeated-first-keeps-second-1-8")
        XCTAssertEqual(try PadPixels(grid.screenshot(), insetFraction: 0.02).changedPads(comparedWith: idle), ["1,8"])
        press(inputs[nearby + 1].row, inputs[nearby + 1].column)
        Thread.sleep(forTimeInterval: 2)
        shot("spectre-10-nearby-pair-complete-guides-2-1")
        XCTAssertEqual(try PadPixels(grid.screenshot(), insetFraction: 0.02).changedPads(comparedWith: idle), ["2,1"])
        choose("Guide")
        XCTAssertTrue(app.buttons["pause.fill"].waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 3)
        shot("spectre-11-timed-guide-without-input")
        app.buttons["pause.fill"].tap()
        XCTAssertTrue(app.buttons["play.fill"].waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 2)
        shot("spectre-12-guide-paused")
        app.buttons["play.fill"].tap()
        XCTAssertTrue(app.buttons["pause.fill"].waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 2)
        shot("spectre-13-guide-resumed")
    }
}
