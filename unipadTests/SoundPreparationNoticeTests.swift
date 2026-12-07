import Foundation
import XCTest
#if !PREPARATION_STANDALONE
@testable import unipad
#endif

final class SoundPreparationNoticeTests: XCTestCase {
    private func pending() -> SoundPreparation {
        SoundPreparation(files: (0..<3).map {
            .init(url: URL(fileURLWithPath: "/sounds/\($0).wav"), soundIDs: [$0], chains: [$0])
        })
    }

    func testLastFileCompletionKeepsHeldNoticeUntilItsOwnRelease() {
        var notice = SoundPreparationNotice(), state = pending()
        let first = UUID(), second = UUID()
        notice.update(state)
        notice.loadingPress(owner: first, identity: "/sounds/0.wav", now: 0)
        notice.loadingPress(owner: second, identity: "/sounds/0.wav", now: 1)
        for file in state.files { state.set(.ready, for: file.identity) }
        notice.update(state)
        XCTAssertFalse(notice.progressVisible)
        XCTAssertEqual(notice.hint, .heldSoundReady)
        notice.release(owner: first)
        XCTAssertEqual(notice.hint, .heldSoundReady)
        notice.release(owner: second)
        XCTAssertNil(notice.hint)
    }

    func testReleaseBeforeCompletionCannotResurrectAHeldNotice() {
        var notice = SoundPreparationNotice(), state = pending()
        let input = UUID()
        notice.update(state)
        notice.loadingPress(owner: input, identity: "/sounds/0.wav", now: 0)
        notice.release(owner: input)
        notice.expirePress(deadline: 3)
        state.set(.ready, for: "/sounds/0.wav")
        notice.update(state)
        XCTAssertNil(notice.hint)
        XCTAssertTrue(notice.progressVisible)
    }

    func testOldExpiryDoesNotHideANewerPressAndAutoPlayHintReturns() {
        var notice = SoundPreparationNotice()
        notice.update(pending())
        notice.require(["/sounds/2.wav"])
        notice.openAutoPlay()
        XCTAssertEqual(notice.hint, .autoLoading)
        notice.loadingPress(owner: UUID(), identity: "/sounds/0.wav", now: 0)
        notice.loadingPress(owner: UUID(), identity: "/sounds/1.wav", now: 2)
        notice.expirePress(deadline: 3)
        XCTAssertEqual(notice.hint, .loadingPress)
        XCTAssertEqual(notice.transportHint, .autoLoading, "Play describes its readiness even during a pad hint")
        notice.expirePress(deadline: 5)
        XCTAssertEqual(notice.hint, .autoLoading)
    }

    func testAPressWhileRequiredFilesArePendingNeverQueuesAStart() {
        var notice = SoundPreparationNotice(), state = pending()
        notice.require(["/sounds/0.wav"])
        notice.update(state)
        notice.openAutoPlay()
        notice.startAutoPlay()
        XCTAssertFalse(notice.autoPlayPlaying, "a loading Play request must be rejected")
        state.set(.ready, for: "/sounds/0.wav")
        notice.update(state)
        XCTAssertFalse(notice.autoPlayPlaying, "completion cannot fulfil an old Play request")
        XCTAssertEqual(notice.hint, .autoNeeded)
        notice.startAutoPlay()
        XCTAssertTrue(notice.autoPlayPlaying, "only a fresh Play request may start")
    }

    func testRequiredOutcomesAllowExplicitSilentStartWithoutWaitingForOtherFiles() {
        var notice = SoundPreparationNotice(), state = pending()
        notice.require(["/sounds/0.wav", "/sounds/1.wav"])
        notice.openAutoPlay()
        state.set(.ready, for: "/sounds/0.wav")
        state.set(.failed(.tooLarge), for: "/sounds/1.wav")
        notice.update(state)
        XCTAssertTrue(notice.autoPlaySettled)
        XCTAssertTrue(notice.progressVisible)
        XCTAssertFalse(notice.autoPlayPlaying, "completion never starts autoplay")
        XCTAssertEqual(notice.hint, .autoPartial)
        notice.startAutoPlay()
        XCTAssertEqual(notice.hint, .autoPlayingPartial)
        XCTAssertFalse(notice.neededSoundLost("/sounds/1.wav"), "an exclusion is not unexpected loss")
        XCTAssertFalse(notice.neededSoundLost("/sounds/2.wav"), "nonessential files never stop autoplay")
        XCTAssertTrue(notice.neededSoundLost("/sounds/0.wav"))
        XCTAssertEqual(notice.hint, .autoStopped)
        state.set(.ready, for: "/sounds/2.wav")
        notice.update(state)
        XCTAssertEqual(notice.hint, .autoStopped, "a late completion cannot cover the stop reason")
    }

    func testEveryFailureAndLightOnlyPackHaveDifferentHints() {
        var notice = SoundPreparationNotice(), state = pending()
        notice.require(Set(state.files.map(\.identity)))
        notice.openAutoPlay()
        for file in state.files { state.set(.failed(.unreadable), for: file.identity) }
        notice.update(state)
        XCTAssertTrue(notice.allSoundsFailed)
        XCTAssertEqual(notice.hint, .autoSilent)
        notice.startAutoPlay()
        XCTAssertEqual(notice.hint, .autoPlayingSilent)
        var lightOnly = SoundPreparationNotice()
        lightOnly.openAutoPlay()
        XCTAssertEqual(lightOnly.hint, .autoReady)
        XCTAssertFalse(lightOnly.allSoundsFailed)
    }

    func testOutputFailureOutlivesAutoPlayCloseUntilOutputRecovers() {
        var notice = SoundPreparationNotice()
        notice.update(pending())
        notice.loadingPress(owner: UUID(), identity: "/sounds/0.wav", now: 0)
        notice.outputFailed()
        notice.closeAutoPlay()
        XCTAssertEqual(notice.hint, .outputStopped)
        XCTAssertNil(notice.pressDeadline)
        notice.outputRecovered()
        XCTAssertNil(notice.hint)
    }

    func testStalePreparationSnapshotDoesNotUndoCurrentOutcomes() {
        var notice = SoundPreparationNotice(), state = pending()
        let old = state
        state.set(.ready, for: "/sounds/0.wav")
        notice.update(state)
        notice.update(old)
        XCTAssertEqual(notice.preparation.successful, 1)
    }
}
