import XCTest

/// The menu's auto mapping and restore on the silent PlaybackStop fixture: the restore row appears
/// only once there is a backup, both questions are a title and their buttons, the finished notice
/// undoes at once, and the saved autoPlay survives a new launch.
final class AutoMappingUITests: XCTestCase {
    private struct Words {
        let language: String
        let locale: String
        let playButton: String
        let mapQuestion: String
        let cancel: String
        let fit: String
        let fitted: String
        let restoreQuestion: String
        let restore: String
        let restored: String
        let undo: String
    }

    private static let english = Words(
        language: "en", locale: "en_US", playButton: "Play",
        mapQuestion: "Fit autoplay to sound lengths?", cancel: "Cancel", fit: "Fit",
        fitted: "Autoplay fitted", restoreQuestion: "Restore previous autoplay?", restore: "Restore",
        restored: "Previous autoplay restored", undo: "Undo")

    private static let korean = Words(
        language: "ko", locale: "ko_KR", playButton: "재생",
        mapQuestion: "자동 연주를 소리 길이에 맞출까요?", cancel: "취소", fit: "맞추기",
        fitted: "자동 연주를 맞췄어요", restoreQuestion: "이전 자동 연주로 복원할까요?", restore: "복원하기",
        restored: "이전 자동 연주로 복원했어요", undo: "되돌리기")

    @MainActor
    func testMappingAsksFirstSavesAcrossLaunchesAndRestores() {
        walk(Self.english)
    }

    @MainActor
    func testMappingAsksFirstSavesAcrossLaunchesAndRestoresInKorean() {
        walk(Self.korean)
    }

    @MainActor
    private func walk(_ words: Words) {
        continueAfterFailure = false
        let orientation = XCUIDevice.shared.orientation
        defer { XCUIDevice.shared.orientation = orientation }
        XCUIDevice.shared.orientation = .landscapeLeft
        let token = UUID().uuidString
        let shot = { (name: String) in UITestSupport.attachScreenshot("mapping-\(words.language)-\(name)", to: self) }
        let app = XCUIApplication()
        app.launchArguments = UITestSupport.launchArguments(language: words.language, locale: words.locale,
                                                            token: token, isolated: true)
        app.launch()
        defer { app.terminate() }
        UITestSupport.dismissSystemAlerts()
        UITestSupport.openPlaybackStopFixture(in: app, playButtonTitle: words.playButton)
        let menu = app.buttons["line.3.horizontal"]
        XCTAssertTrue(menu.waitForExistence(timeout: 30))
        menu.tap()

        let map = app.buttons["autoMapping"]
        let restore = app.buttons["restoreAutoPlay"]
        XCTAssertTrue(map.waitForExistence(timeout: 5))
        XCTAssertFalse(restore.exists, "a pack never mapped has no backup, so no restore row")
        shot("01-no-backup")

        map.tap()
        let question = app.alerts[words.mapQuestion]
        XCTAssertTrue(question.waitForExistence(timeout: 5))
        XCTAssertEqual(question.staticTexts.count, 1, "the question is its title alone: \(question.staticTexts.allElementsBoundByIndex.map(\.label))")
        shot("02-confirm")
        question.buttons[words.cancel].tap()
        XCTAssertFalse(restore.waitForExistence(timeout: 1), "cancelling must change nothing")

        map.tap()
        XCTAssertTrue(question.waitForExistence(timeout: 5))
        question.buttons[words.fit].tap()
        XCTAssertTrue(app.staticTexts[words.fitted].waitForExistence(timeout: 20))
        let undo = app.buttons["autoPlayUndo"]
        XCTAssertTrue(undo.exists, "the finished notice carries the undo")
        XCTAssertEqual(undo.label, words.undo)
        shot("03-fitted")
        XCTAssertTrue(enabled(restore), "the backup the mapping left makes the restore row appear")
        shot("04-backup-row")

        // A new launch reads the pack from disk.
        app.terminate()
        app.launch()
        UITestSupport.dismissSystemAlerts()
        UITestSupport.openPlaybackStopFixture(in: app, playButtonTitle: words.playButton)
        XCTAssertTrue(menu.waitForExistence(timeout: 30))
        menu.tap()
        XCTAssertTrue(enabled(restore), "the backup did not survive a new launch")

        restore.tap()
        let restoreQuestion = app.alerts[words.restoreQuestion]
        XCTAssertTrue(restoreQuestion.waitForExistence(timeout: 5))
        XCTAssertEqual(restoreQuestion.staticTexts.count, 1, "the question is its title alone: \(restoreQuestion.staticTexts.allElementsBoundByIndex.map(\.label))")
        shot("05-confirm-restore")
        restoreQuestion.buttons[words.restore].tap()
        let restored = app.staticTexts[words.restored]
        XCTAssertTrue(restored.waitForExistence(timeout: 10))
        shot("06-restored")

        // The notice's undo swaps back at once, with no question, and brings its own notice.
        XCTAssertTrue(undo.waitForExistence(timeout: 2))
        undo.tap()
        XCTAssertEqual(app.alerts.count, 0, "the undo must not ask")
        XCTAssertTrue(restored.waitForExistence(timeout: 5))
        shot("07-undone")
        XCTAssertTrue(enabled(restore), "the replaced version must stay one restore away")
    }

    private func enabled(_ element: XCUIElement) -> Bool {
        element.waitForExistence(timeout: 5)
            && XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: element)], timeout: 5) == .completed
    }
}
