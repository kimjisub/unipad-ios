#if canImport(UIKit)
import Foundation
import AVFoundation
import Testing
@testable import unipad

extension PlayUsageRecordTests {
    @MainActor
    struct PlayPreparationOwnershipTests {
        @Test func theLastDecodeDoesNotReplayHoldsAndOnlyAFreshPressSounds() async throws {
            try await PlayUsageScenario.run { s in
                let gate = DispatchSemaphore(value: 0)
                let trace = SoundLoadingTrace()
                defer { gate.signal() }
                s.vm.makeSoundEngine = { pack, chain, listener in
                    SoundEngine(unipack: pack, chain: chain, loadingListener: listener,
                                observeLoading: { event in
                                    trace.record(event)
                                    if event == .loadStarted { gate.wait() }
                                })
                }
                try await s.load()
                try await s.waitWhile(timeout: 20) { trace.lastEvent != .loadStarted }
                try #require(trace.lastEvent == .loadStarted)
                let first = UUID(), second = UUID(), unrelated = UUID()
                s.vm.screenPadTouch(0, 0, true, first)
                s.vm.screenPadTouch(0, 0, true, second)
                #expect(s.vm.soundEngine?.playsStarted == 0)
                gate.signal()
                try await s.ready()
                #expect(!s.vm.preparationNotice.progressVisible)
                #expect(s.vm.soundEngine?.playsStarted == 0)
                s.vm.screenPadTouch(0, 1, true, unrelated)
                s.vm.screenPadTouch(0, 1, false, unrelated)
                s.vm.screenPadTouch(0, 0, false, first)
                s.vm.screenPadTouch(0, 0, false, second)
                #expect(s.vm.preparationNotice.hint == nil)
                #expect(s.vm.soundEngine?.playsStarted == 1, "only the fresh prepared press can sound")
            }
        }

        @Test(arguments: [0, 1, 2])
        func requiredOutcomesPermitAFreshStartWhileAnUnneededFileIsStillLoading(outcome: Int) async throws {
            try await PlayUsageScenario.run(keySound: "1 1 1 a.wav\n1 1 2 b.wav\n",
                                            autoPlay: "on 1 1\ndelay 60000\n") { s in
                try PlayUsageScenario.silentWav(milliseconds: 60).write(to: s.packFile("sounds/b.wav"))
                let gate = DispatchSemaphore(value: 0)
                let trace = SoundLoadingTrace()
                defer { gate.signal() }
                s.vm.makeSoundEngine = { pack, chain, listener in
                    SoundEngine(unipack: pack, chain: chain, loadingListener: listener,
                                openAudioFile: { url in
                                    if url.lastPathComponent == "b.wav" {
                                        trace.record(.soundStarted)
                                        gate.wait()
                                        throw CocoaError(.fileReadCorruptFile)
                                    }
                                    if outcome == 1 { throw CocoaError(.fileReadCorruptFile) }
                                    return try AVAudioFile(forReading: url)
                                }, inspect: { url in
                                    if outcome == 2, url.lastPathComponent == "a.wav" {
                                        return .rejected(.singleLimit)
                                    }
                                    return AudioFileInspection.inspect(url: url)
                                })
                }
                try await s.load()
                try await s.waitWhile(timeout: 20) { trace.lastEvent != .soundStarted || !s.vm.canStartAutoPlay }
                try #require(trace.lastEvent == .soundStarted)
                try #require(s.vm.canStartAutoPlay)
                #expect(s.vm.soundLoadingActive)
                #expect(s.vm.preparationNotice.requiredFiles.count == 1)
                #expect(s.vm.preparationNotice.failedRequiredCount == (outcome == 0 ? 0 : 1))
                _ = try s.useManualSongClock()
                s.vm.switchPlayMode(.autoPlay)
                try await s.waitWhile { s.vm.autoPlayRunner?.active != true }
                try #require(s.vm.isAutoPlayPlaying)
                gate.signal()
                try await s.ready()
                #expect(s.vm.isAutoPlayPlaying, "a late failure outside the song must not stop it")
                #expect(s.vm.preparationNotice.failedRequiredCount == (outcome == 0 ? 0 : 1))
            }
        }

        /// The review request and the load notices are decided when the finish is handled, so a
        /// settled snapshot that arrives first must not end loading for the screen or its tests.
        @Test func aSettledSnapshotDoesNotEndLoadingBeforeTheFinishIsHandled() async throws {
            try await PlayUsageScenario.run { s in
                let gate = DispatchSemaphore(value: 0)
                let trace = SoundLoadingTrace()
                defer { gate.signal() }
                s.vm.makeSoundEngine = { pack, chain, listener in
                    SoundEngine(unipack: pack, chain: chain, loadingListener: listener,
                                observeLoading: { event in
                                    trace.record(event)
                                    if event == .completionQueued { gate.wait() }
                                })
                }
                try await s.load()
                try await s.waitWhile(timeout: 20) {
                    trace.lastEvent != .completionQueued || s.vm.preparationNotice.progressVisible
                }
                try #require(trace.lastEvent == .completionQueued)
                try #require(s.vm.soundEngine?.preparationSnapshot.isSettled == true)
                try #require(!s.vm.preparationNotice.progressVisible)
                #expect(s.vm.soundLoadingActive, "loading ended before the finish was handled")
                gate.signal()
                try await s.ready()
                #expect(!s.vm.soundLoadingActive)
            }
        }

        @Test func anOldCompletionReportCannotRestoreAFileLostBeforeDelivery() async throws {
            try await PlayUsageScenario.run { s in
                let gate = DispatchSemaphore(value: 0)
                let trace = SoundLoadingTrace()
                defer { gate.signal() }
                s.vm.makeSoundEngine = { pack, chain, listener in
                    SoundEngine(unipack: pack, chain: chain, loadingListener: listener,
                                observeLoading: { event in
                                    trace.record(event)
                                    if event == .completionQueued { gate.wait() }
                                })
                }
                try await s.load()
                try await s.waitWhile(timeout: 20) { trace.lastEvent != .completionQueued }
                try #require(trace.lastEvent == .completionQueued)
                let engine = try #require(s.vm.soundEngine)
                let identity = try #require(engine.preparationSnapshot.files.first?.identity)
                engine.invalidatePreparedFile(identity)
                s.vm.onSoundPreparationUpdate(engine.preparationSnapshot)
                gate.signal()
                try await s.waitWhile { trace.lastEvent != .completionDelivered }
                try #require(trace.lastEvent == .completionDelivered)
                try await Task.sleep(for: .milliseconds(100))
                #expect(s.vm.preparationNotice.preparation.report.entries.count == 1)
                #expect(s.vm.soundLoadFailure?.entries.count == 1)
                #expect(s.vm.startReady)
            }
        }

        @Test func losingAnEssentialFileStopsOnlyAutoplayAndKeepsAHeldHandVoice() async throws {
            try await PlayUsageScenario.run(keySound: "1 1 1 a.wav 0\n1 1 2 a.wav 0\n",
                                            autoPlay: "on 1 2\ndelay 60000\n") { s in
                try await s.loadReady()
                let engine = try #require(s.vm.soundEngine)
                _ = try s.useManualSongClock()
                s.press(0, 0)
                let handVoices = engine.activePlayIDs
                try #require(handVoices.count == 1)
                s.vm.switchPlayMode(.autoPlay)
                try await s.waitWhile { engine.activeVoiceCount < 2 }
                try #require(engine.activeVoiceCount == 2)
                let identity = try #require(engine.preparationSnapshot.files.first?.identity)
                engine.invalidatePreparedFile(identity)
                s.vm.onSoundPreparationUpdate(engine.preparationSnapshot)
                #expect(!s.vm.isAutoPlayPlaying)
                #expect(s.vm.autoPlayRunner?.active == false)
                #expect(s.vm.preparationNotice.hint == .autoStopped)
                #expect(s.vm.soundProblemSummary == String(localized: "sound_preparation_auto_stopped"),
                        "the menu says why autoplay stopped, not only that a file failed")
                #expect(engine.activePlayIDs == handVoices)
                #expect(s.vm.preparationNotice.preparation.report.entries.count == 1)
                s.release(0, 0)
                #expect(engine.activeVoiceCount == 0)
            }
        }

        @Test func anOutputRestartFailureClearsAllInputsAndRecoveryStartsNothing() async throws {
            try await PlayUsageScenario.run(keySound: "1 1 1 a.wav 0\n1 1 2 a.wav 0\n",
                                            autoPlay: "on 1 2\ndelay 60000\n") { s in
                try await s.loadReady()
                let engine = try #require(s.vm.soundEngine)
                _ = try s.useManualSongClock()
                s.press(0, 0)
                s.vm.switchPlayMode(.autoPlay)
                try await s.waitWhile { engine.activeVoiceCount < 2 }
                try #require(engine.activeVoiceCount == 2)
                let reset = s.vm.inputResetVersion
                engine.onOutputRecovery?(false)
                #expect(engine.activeVoiceCount == 0)
                #expect(!s.vm.isAutoPlayPlaying)
                #expect(s.vm.autoPlayRunner?.active == false)
                #expect(s.vm.inputResetVersion > reset)
                #expect(s.vm.preparationNotice.hint == .outputStopped)
                // No file failed, yet the menu's row and red mark still say why nothing plays.
                #expect(s.vm.preparationNotice.preparation.report.entries.isEmpty)
                #expect(s.vm.soundProblemSummary == String(localized: "sound_preparation_output_stopped"))
                let plays = engine.playsStarted
                engine.onOutputRecovery?(true)
                #expect(!s.vm.isAutoPlayPlaying)
                #expect(engine.playsStarted == plays)
                #expect(s.vm.preparationNotice.hint != .outputStopped)
                #expect(s.vm.soundProblemSummary == nil, "recovered output leaves nothing in the menu")
                s.release(0, 0)
                #expect(engine.activeVoiceCount == 0)
            }
        }

        /// A press retries the stopped output about once a second; each retry that fails again must
        /// leave the silent performance's held pads and lights alone.
        @Test func aRepeatedOutputRestartFailureKeepsWhatIsHeldSinceTheFirst() async throws {
            try await PlayUsageScenario.run(keySound: "1 1 1 a.wav 0\n1 1 2 a.wav 0\n") { s in
                try await s.loadReady()
                let engine = try #require(s.vm.soundEngine)
                engine.onOutputRecovery?(false)
                #expect(s.vm.preparationNotice.hint == .outputStopped)
                s.press(0, 1)
                try #require(s.vm.padItems[0][1]?.channel == .pressed)
                let reset = s.vm.inputResetVersion
                engine.onOutputRecovery?(false)
                #expect(s.vm.inputResetVersion == reset, "a held touch would be dropped")
                #expect(s.vm.padItems[0][1]?.channel == .pressed)
                #expect(s.vm.preparationNotice.hint == .outputStopped)
                s.release(0, 1)
                #expect(s.vm.padItems[0][1]?.channel != .pressed)
            }
        }

        @Test func selectingPracticeFromWaitingAutoplayActuallyStartsItsRunner() async throws {
            try await PlayUsageScenario.run { s in
                let gate = DispatchSemaphore(value: 0)
                defer { gate.signal() }
                s.vm.makeSoundEngine = { pack, chain, listener in
                    SoundEngine(unipack: pack, chain: chain, loadingListener: listener,
                                observeLoading: { if $0 == .loadStarted { gate.wait() } })
                }
                try await s.load()
                _ = try s.useManualSongClock()
                s.vm.switchPlayMode(.autoPlay)
                #expect(s.vm.autoPlayRunner?.active == false)
                s.vm.switchPlayMode(.stepPractice)
                #expect(s.vm.autoPlayRunner?.active == true)
                #expect(s.vm.autoPlayRunner?.stepMode == true)
            }
        }
    }
}
#endif
