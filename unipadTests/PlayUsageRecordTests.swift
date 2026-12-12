import Foundation
import Testing
@testable import unipad

/// All Swift Testing cases that install a PlayViewModel MIDI receiver share this serialized scope,
/// including the nested pack-loading suite. Assertions remain ordinary failures.
@MainActor
@Suite(.serialized)
struct PlayUsageRecordTests {
    @Test func menuOnlyRecordsNoPlay() async throws {
        try await PlayUsageScenario.run { s in
            try await s.loadReady()
            s.vm.toggleOptionWindow(true)
            s.vm.toggleOptionWindow(false)
            s.vm.cleanup()
            #expect(s.sink.events.map(\.name) == ["pack_load"])
        }
    }

    @Test func screenPressRecordsOneFirstInputAndOneEnd() async throws {
        try await PlayUsageScenario.run { s in
            try await s.loadReady()
            s.press(); s.release(); s.press(0, 1); s.release(0, 1)
            s.vm.cleanup(); s.vm.cleanup(); s.press()
            #expect(s.starts == ["pad"])
            #expect(s.firstInputs == ["pad"])
            #expect(s.firstInputSources == ["screen"])
            #expect(s.sink.events.map(\.name) == ["pack_load", "play_start", "play_first_input", "play_end"])
        }
    }

    @Test func beforeEngineSetupReleaseAndInvalidPadsDoNotCount() async throws {
        try await PlayUsageScenario.run { s in
            let setupGate = DispatchSemaphore(value: 0)
            defer { setupGate.signal() }
            s.vm.makeSoundEngine = { pack, chain, listener in
                SoundEngine(unipack: pack, chain: chain, loadingListener: listener,
                            observeLoading: { if $0 == .setupStarted { setupGate.wait() } })
            }
            try await s.load()
            try #require(!s.vm.soundOutputPrepared, "engine setup must still be pending")
            s.press()
            setupGate.signal()
            try await s.ready()
            s.release(); s.press(-1, 0); s.press(8, 0); s.press(0, 8)
            #expect(s.starts.isEmpty)
            #expect(s.firstInputs.isEmpty)
            s.press(7, 7)
            #expect(s.starts == ["pad"])
            #expect(s.firstInputs == ["pad"])
            #expect(s.firstInputSources == ["screen"])
        }
    }

    @Test func midiPadCountsButMenuAndChainDoNot() async throws {
        try await PlayUsageScenario.run { s in
            try await s.loadReady()
            s.vm.toggleOptionWindow(true)
            try await s.midi(cmd: 9, note: 81, velocity: 100)
            #expect(s.starts.isEmpty)
            s.vm.toggleOptionWindow(false)
            try await s.midi(cmd: 9, note: 89, velocity: 100) // Chain key, not a pad.
            #expect(s.firstInputs.isEmpty)
            try await s.midi(cmd: 9, note: 81, velocity: 100)
            try await s.midi(cmd: 9, note: 81, velocity: 0)
            try await s.midi(cmd: 9, note: 82, velocity: 100)
            #expect(s.starts == ["pad"])
            #expect(s.firstInputs == ["pad"])
            #expect(s.firstInputSources == ["midi"])
        }
    }

    @Test(arguments: [PlayMode.stepPractice, PlayMode.guidePlay])
    func practiceSelectionAndLeavingDoNotCount(mode: PlayMode) async throws {
        try await PlayUsageScenario.run { s in
            try await s.loadReady()
            s.vm.switchPlayMode(mode)
            try await Task.sleep(for: .milliseconds(100))
            s.vm.cleanup()
            #expect(s.sink.events.map(\.name) == ["pack_load"])
        }
    }

    @Test(arguments: [PlayMode.stepPractice, PlayMode.guidePlay])
    func firstHumanPressInPracticeCounts(mode: PlayMode) async throws {
        try await PlayUsageScenario.run { s in
            try await s.loadReady()
            s.vm.switchPlayMode(mode)
            s.press(); s.release(); s.press(0, 1)
            #expect(s.starts == ["pad"])
            #expect(s.firstInputs == ["pad"])
            #expect(s.firstInputSources == ["screen"])
        }
    }

    @Test func autoplayCountsOnItsFirstTouchAndNeverAsHuman() async throws {
        try await PlayUsageScenario.run { s in
            try await s.loadReady()
            s.vm.switchPlayMode(.autoPlay)
            #expect(s.starts.isEmpty, "mode selection is not a pad input")
            try await s.autoplayEnded()
            s.vm.cleanup()
            #expect(s.starts == ["autoplay"])
            #expect(s.firstInputs.isEmpty)
            #expect(s.sink.events(named: "play_end").count == 1)
        }
    }

    @Test func autoplayChosenBeforeEngineSetupRequiresANewPressAndNeverCountsAsHuman() async throws {
        try await PlayUsageScenario.run { s in
            // Hold loading so selecting autoplay is unambiguously before readiness.
            let setupGate = DispatchSemaphore(value: 0)
            defer { setupGate.signal() }
            s.vm.makeSoundEngine = { pack, chain, listener in
                SoundEngine(unipack: pack, chain: chain, loadingListener: listener,
                            observeLoading: { if $0 == .setupStarted { setupGate.wait() } })
            }
            try await s.load()
            try #require(!s.vm.soundOutputPrepared, "engine setup must still be pending")
            // A loading Play request must leave the song clock untouched and must not be
            // remembered when loading ends.
            let clock = try s.useManualSongClock()
            s.vm.switchPlayMode(.autoPlay)
            #expect(!clock.wasRead)
            #expect(!s.vm.isAutoPlayPlaying)
            #expect(s.vm.autoPlayRunner?.active == false)
            #expect(s.starts.isEmpty)
            setupGate.signal()
            try await s.ready()
            #expect(!s.vm.isAutoPlayPlaying)
            s.vm.autoPlayResume()
            try await s.waitWhile { !s.vm.isAutoPlayPlaying }
            try #require(s.vm.isAutoPlayPlaying)
            try await s.autoplayEnded(advancing: clock)
            #expect(s.starts == ["autoplay"])
            #expect(s.firstInputs.isEmpty)
        }
    }

    @Test func switchingFromStepRecordsOnlyWhenAutomaticTouchArrives() async throws {
        try await PlayUsageScenario.run { s in
            try await s.loadReady()
            s.vm.switchPlayMode(.stepPractice)
            try await Task.sleep(for: .milliseconds(50))
            #expect(s.starts.isEmpty)
            s.vm.switchPlayMode(.autoPlay)
            try await s.autoplayEnded()
            #expect(s.starts == ["autoplay"])
            #expect(s.firstInputs.isEmpty)
        }
    }

    @Test func firstHumanAfterAutoplayIsNotLostOrDuplicated() async throws {
        try await PlayUsageScenario.run { s in
            try await s.loadReady()
            s.vm.switchPlayMode(.autoPlay)
            try await s.autoplayEnded()
            #expect(s.firstInputs.isEmpty)
            s.press(5, 5); s.release(5, 5); s.press(5, 6)
            #expect(s.starts == ["autoplay"])
            #expect(s.firstInputs == ["pad"])
            #expect(s.firstInputSources == ["screen"])
        }
    }

    @Test func firstMidiAfterAutoplayIsNotLost() async throws {
        try await PlayUsageScenario.run { s in
            try await s.loadReady()
            s.vm.switchPlayMode(.autoPlay)
            try await s.autoplayEnded()
            try await s.midi(cmd: 9, note: 81, velocity: 100)
            #expect(s.starts == ["autoplay"])
            #expect(s.firstInputs == ["pad"])
            #expect(s.firstInputSources == ["midi"])
        }
    }

    /// Other suites share the main thread. A job of theirs queued ahead of the controller's press
    /// must hold back the check, not let it run before the press reaches the screen.
    @Test func midiPressIsCheckedOnlyAfterItReachesTheScreen() async throws {
        try await PlayUsageScenario.run { s in
            try await s.loadReady()
            DispatchQueue.main.async { Thread.sleep(forTimeInterval: 0.05) }
            try await s.midi(cmd: 9, note: 81, velocity: 100)
            #expect(s.firstInputs == ["pad"])
            #expect(s.firstInputSources == ["midi"])
        }
    }

    @Test func humanThenAutoplayKeepsOriginalStart() async throws {
        try await PlayUsageScenario.run { s in
            try await s.loadReady()
            s.press()
            s.vm.switchPlayMode(.autoPlay)
            try await s.autoplayEnded()
            #expect(s.starts == ["pad"])
            #expect(s.firstInputs == ["pad"])
            #expect(s.firstInputSources == ["screen"])
        }
    }

    @Test func onlyTheFirstHumanInputNamesItsSource() async throws {
        try await PlayUsageScenario.run { s in
            try await s.loadReady()
            try await s.midi(cmd: 9, note: 81, velocity: 100)
            try await s.midi(cmd: 9, note: 81, velocity: 0)
            s.press(); s.release()
            #expect(s.firstInputSources == ["midi"])
        }
        try await PlayUsageScenario.run { s in
            try await s.loadReady()
            s.press(); s.release()
            try await s.midi(cmd: 9, note: 81, velocity: 100)
            #expect(s.firstInputSources == ["screen"])
        }
    }

    @Test func playStartAndEndCarryThePlayScreenWindowLayout() async throws {
        try await PlayUsageScenario.run { s in
            let screen = CGSize(width: 1376, height: 1032)
            s.vm.screenLayoutChanged(ScreenLayout(windowSize: screen, screenSize: screen))
            try await s.loadReady()
            s.press()
            s.vm.screenLayoutChanged(ScreenLayout(windowSize: CGSize(width: 684, height: 1032), screenSize: screen))
            s.vm.cleanup()
            #expect(s.layouts(of: "play_start") == ["landscape 840dp_plus full_screen"])
            #expect(s.layouts(of: "play_end") == ["portrait 600dp_839dp multi_window"])
        }
    }

    @Test func crashKeysFollowThePlayScreenWindowUntilItCloses() async throws {
        try await PlayUsageScenario.run { s in
            let screen = CGSize(width: 1376, height: 1032)
            s.vm.screenLayoutChanged(ScreenLayout(windowSize: screen, screenSize: screen))
            #expect(s.crashlytics.keys == [
                "play_orientation": "landscape", "play_screen_short_side": "840dp_plus", "play_window_mode": "full_screen",
            ])
            s.vm.screenCovered()
            #expect(s.crashlytics.keys.isEmpty)
            s.vm.screenShown()
            #expect(s.crashlytics.keys["play_screen_short_side"] == "840dp_plus")
            s.vm.cleanup()
            #expect(s.crashlytics.keys.isEmpty)
            s.vm.screenLayoutChanged(ScreenLayout(windowSize: screen, screenSize: screen))
            #expect(s.crashlytics.keys.isEmpty)
        }
    }

    /// `chain.clearObservers()` is the last teardown step, so an observer that can still fire when
    /// a key goes means the keys left before the teardown ended.
    @Test func crashKeysOutlastThePlayScreenTeardown() async throws {
        try await PlayUsageScenario.run { s in
            let screen = CGSize(width: 1376, height: 1032)
            s.vm.screenLayoutChanged(ScreenLayout(windowSize: screen, screenSize: screen))
            var keyRemovedDuringTeardown = false
            s.vm.chain.addObserver { _, _ in keyRemovedDuringTeardown = true }
            s.crashlytics.onWrite = { [chain = s.vm.chain] in chain.refresh() }

            s.vm.cleanup()

            #expect(s.crashlytics.keys.isEmpty)
            #expect(!keyRemovedDuringTeardown)
        }
    }

    @Test func midiModeKeyDoesNotCountAsHuman() async throws {
        try await PlayUsageScenario.run { s in
            try await s.loadReady()
            try await s.midi(cmd: 11, note: 106, velocity: 127)
            try await s.autoplayEnded()
            #expect(s.starts == ["autoplay"])
            #expect(s.firstInputs.isEmpty)
        }
    }
}
