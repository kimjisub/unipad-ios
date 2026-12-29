import XCTest

/// The open play menu in the app's own colours and in a theme's: the chosen mode's mark and a switch
/// that is on.
final class PlayOptionThemeUITests: XCTestCase {
    @MainActor
    private func checkMenu(colors: String?, accent: (Int, Int, Int), on: (Int, Int, Int), name: String) throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        let token = UUID().uuidString
        app.launchArguments += UITestSupport.englishLaunchArguments(token: token, isolated: true)
        app.launchArguments += ["-SelectedTheme", colors == nil ? "default" : "../ReleaseTests/\(token)/Theme"]
        if let colors {
            // Argument-domain defaults may parse JSON as a dictionary instead of a string.
            app.launchArguments += ["-UniPadReleaseThemeColors", Data(colors.utf8).base64EncodedString()]
        }
        app.launch()
        defer { app.terminate() }
        UITestSupport.dismissSystemAlerts()
        UITestSupport.openPlaybackStopFixture(in: app)
        app.buttons["line.3.horizontal"].tap()
        XCTAssertTrue(app.buttons["rectangle.portrait.and.arrow.right"].waitForExistence(timeout: 5))
        UITestSupport.setPlayOption("Feedback light", on: true, in: app)
        UITestSupport.attachScreenshot("\(name)-play-menu", to: self)
        try assertTint(app.switches["Feedback light"].firstMatch, expected: on)
        try assertTint(app.buttons["Free play"], expected: accent)
        app.buttons["Guide"].tap()
        app.buttons["line.3.horizontal"].tap()
        XCTAssertTrue(app.buttons["rectangle.portrait.and.arrow.right"].waitForExistence(timeout: 5))
        UITestSupport.attachScreenshot("\(name)-selected-mode", to: self)
        try assertTint(app.buttons["Guide"], expected: accent)
    }

    @MainActor
    private func assertTint(_ element: XCUIElement, expected: (Int, Int, Int)) throws {
        // The menu fades in.
        sleep(1)
        let image = try XCTUnwrap(element.screenshot().image.cgImage)
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = try XCTUnwrap(CGContext(data: &pixels, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let matching = stride(from: 0, to: pixels.count, by: 4).filter {
            abs(Int(pixels[$0]) - expected.0) < 12 &&
            abs(Int(pixels[$0 + 1]) - expected.1) < 12 &&
            abs(Int(pixels[$0 + 2]) - expected.2) < 12
        }.count
        XCTAssertGreaterThan(matching, 100, "the control must visibly use the expected accent: \(element)")
    }

    @MainActor func testDefaultThemeIsDarkWithCyanAndWhite() throws {
        try checkMenu(colors: nil, accent: (0, 184, 212), on: (255, 255, 255), name: "default")
    }

    @MainActor func testThemeWithoutOptionAccentIsDarkWithCyanAndWhite() throws {
        try checkMenu(colors: "{}", accent: (0, 184, 212), on: (255, 255, 255), name: "unspecified")
    }

    @MainActor func testExplicitOptionAccentColorsTheMenu() throws {
        try checkMenu(colors: ##"{"option_window_checkbox":"#FFA726"}"##,
                      accent: (255, 167, 38), on: (255, 167, 38), name: "custom")
    }
}
