//
//  DesignScreenshots.swift
//  unipadUITests
//
//  Walks the app and attaches a screenshot of every screen, so a maintenance run
//  can look at the design rather than guess at it from source.
//
//  This is not a pass/fail test of appearance. It never asserts on how anything
//  looks, because a test that fails when a colour changes is a test somebody
//  deletes. It asserts that each screen was reached, which is a real regression
//  when it breaks, and it fails loudly rather than quietly attaching the previous
//  screen again. The first version of this file did exactly that: three of its
//  four "screenshots" were byte-identical copies of the home screen, and the
//  file count looked like coverage.
//
//  Run it with:
//    xcodebuild test -project unipad.xcodeproj -scheme unipad \
//      -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
//      -only-testing:unipadUITests/DesignScreenshots \
//      -resultBundlePath /tmp/unipad-shots.xcresult
//
//  and pull the images out with unipad-maintain/scripts/ios_shots.sh, which is
//  what the harness actually calls.
//

import XCTest

final class DesignScreenshots: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        // Keep going after a failure: a screen that cannot be reached should not
        // cost every screen after it. The failures are still reported. A failed
        // back is the exception, handled in `back(to:_:)`.
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments += UITestSupport.englishLaunchArguments()
        app.launch()
        UITestSupport.dismissSystemAlerts()
    }

    private func shot(_ name: String) {
        UITestSupport.attachScreenshot(name, to: self)
    }

    /// The accessibility tree, so whoever extends this file can see what is
    /// actually on screen instead of guessing at labels. Every control below was
    /// found by reading one of these.
    private func dumpTree(_ name: String) {
        let a = XCTAttachment(string: app.debugDescription)
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    /// Wait for something that only exists on the screen we just navigated to.
    /// Without this the shot is taken mid-transition, or on the previous screen
    /// when the tap did nothing at all.
    @discardableResult
    private func arrive(_ marker: XCUIElement, _ screen: String) -> Bool {
        let ok = marker.waitForExistence(timeout: 10)
        XCTAssertTrue(ok, "never arrived at \(screen); read the attached tree for what was on screen")
        return ok
    }

    /// Tap the screen's own back chevron and wait for `marker`. Every screen here
    /// hides the navigation bar, so there is no edge swipe to fall back on; a
    /// swipe used to stand in for a back that could not be tapped and the walk
    /// then shot and asserted on whatever screen it was left on. A back that does
    /// not arrive stops the walk instead.
    private func back(to marker: XCUIElement, _ screen: String) throws {
        let chevron = UITestSupport.backButton(in: app)
        let tapped = chevron.waitForExistence(timeout: 5) && chevron.isHittable
        if tapped { UITestSupport.tapBack(in: app) }
        guard tapped, marker.waitForExistence(timeout: 10) else {
            dumpTree("00-tree-back-failed-\(screen)")
            throw BackFailed(screen: screen)
        }
    }

    private struct BackFailed: LocalizedError {
        let screen: String
        var errorDescription: String? {
            "back never arrived at \(screen); later screens were not walked"
        }
    }

    @MainActor
    func testWalkEveryScreen() throws {
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 30), "app never came to the foreground")

        // Home. The gear is the marker for "we are on the home screen" everywhere
        // below, because it exists here and nowhere else.
        arrive(app.buttons["gearshape"], "home")
        shot("01-main")
        dumpTree("00-tree-main")

        // Settings, and Theme from inside it. Theme is not on the home screen;
        // looking for it there was why the first version silently re-shot home.
        app.buttons["gearshape"].tap()
        if arrive(app.buttons["Information"], "settings") {
            shot("02-settings")
            dumpTree("00-tree-settings")

            app.buttons["Theme"].tap()
            if arrive(app.staticTexts["Theme"].firstMatch, "theme") {
                shot("03-theme")
                dumpTree("00-tree-theme")
                try back(to: app.buttons["Information"], "settings from theme")
            }
            XCTAssertTrue(UITestSupport.showLibrary(in: app), "the library tab never came back from settings")
        }

        // Store, reached by the download card under the pack list.
        UITestSupport.revealHomeCard(.download, in: app).tap()
        if arrive(app.scrollViews["store.list"], "store") {
            // The store loads over the network; give the list a moment so the shot
            // is of the store rather than of its placeholder rows.
            _ = UITestSupport.storeRows(in: app.scrollViews["store.list"]).firstMatch.waitForExistence(timeout: 15)
            shot("04-store")
            dumpTree("00-tree-store")
            XCTAssertTrue(UITestSupport.showLibrary(in: app), "the library tab never came back from the store")
        }

        // Play. The pack row is not a cell and not a button; it is an `Other`
        // holding the title as static text, so the title is what gets tapped.
        arrive(app.buttons["gearshape"], "home before play")
        if let title = try visiblePackTitle() {
            title.tap()          // first tap selects and opens the detail panel
            sleep(1)
            shot("05-pack-selected")

            // Selecting reveals the panel's Play button.
            let play = app.buttons["Play"].firstMatch
            if play.waitForExistence(timeout: 5) {
                play.tap()
            } else {
                title.tap()      // second tap on the row opens it
            }
            arrive(app.otherElements["playPadGrid"], "play")
            shot("06-play")
            dumpTree("00-tree-play")
        } else {
            XCTFail("no pack title on screen; ios_shots.sh installs one before the walk")
            dumpTree("00-tree-no-pack")
            shot("06-empty-list")
        }
    }

    /// A screen point on a pack title the screen shows whole. The store card sits after the last
    /// pack, so the list comes back from the store scrolled to its end, and the lazy list keeps
    /// rows above the viewport in the tree: the first title found can be off screen, and another
    /// pack can carry the same title. The title is picked from one snapshot of the list, so the
    /// frame that was checked is the frame that is tapped, scrolling back up until one is visible.
    private func visiblePackTitle(maxSwipes: Int = 6) throws -> XCUICoordinate? {
        let list = app.scrollViews["main.packList"]
        guard list.waitForExistence(timeout: 10) else { return nil }
        func titles(in snapshot: XCUIElementSnapshot) -> [XCUIElementSnapshot] {
            let own = snapshot.elementType == .staticText && snapshot.label.contains(" - ")
            return (own ? [snapshot] : []) + snapshot.children.flatMap(titles(in:))
        }
        for swipe in 0...maxSwipes {
            let tree = try list.snapshot()
            let viewport = tree.frame.intersection(app.windows.firstMatch.frame)
            if let title = titles(in: tree).first(where: { !$0.frame.isEmpty && viewport.contains($0.frame) }) {
                return app.coordinate(withNormalizedOffset: .zero)
                    .withOffset(CGVector(dx: title.frame.midX, dy: title.frame.midY))
            }
            if swipe < maxSwipes { list.swipeDown(velocity: .slow) }
        }
        return nil
    }
}
