#if canImport(UIKit)
import AVFoundation
import Foundation
import Testing
@testable import unipad

/// The sound engine's report that loading ended reaches the play screen on the main thread, so the
/// screen can close while the report is on its way. By then the main screen holds the launchpad again
/// and has no reason to take it back, so a closed play screen must leave everything as it is.
extension PlayUsageRecordTests {
    @MainActor
    struct PlayLateSoundLoadTests {
        @Test func padsAndLightsAreAvailableWhileSoundDecodingIsHeld() async throws {
            try await PlayUsageScenario.run(keyLed: ["1 1 1": "on 1 1 a 5\n"]) { s in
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
                #expect(s.vm.startReady, "the pads must appear before their sounds finish loading")
                #expect(s.vm.scbLed.checked, "pack lights are independent of sound decoding")
                #expect(s.vm.soundLoadingActive)
                s.press()
                #expect(s.vm.soundEngine?.playsStarted == 0)
                s.release()
                gate.signal()
                try await s.waitWhile(timeout: 20) { s.vm.soundLoadingActive }
                #expect(s.vm.soundEngine?.playsStarted == 0, "completion must never replay a loading press")
            }
        }

        @Test func autoPlayWaitsForRequiredOutcomesWithoutRememberingAnOldPlayRequest() async throws {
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
                _ = try s.useManualSongClock()
                s.vm.switchPlayMode(.autoPlay)
                #expect(!s.vm.isAutoPlayPlaying)
                #expect(s.vm.autoPlayRunner?.active == false, "loading must not advance the song clock")
                gate.signal()
                try await s.waitWhile(timeout: 20) { s.vm.soundLoadingActive }
                #expect(!s.vm.isAutoPlayPlaying, "completion must not fulfil the old Play request")
                #expect(s.vm.autoPlayRunner?.active == false)
                s.vm.autoPlayResume()
                try await s.waitWhile(timeout: 5) { !s.vm.isAutoPlayPlaying }
                #expect(s.vm.isAutoPlayPlaying, "a fresh Play press starts once outcomes are known")
            }
        }

        /// The main screen, holding the launchpad as it does once the play screen has closed.
        private func withMainScreenOnTheLaunchpad(_ body: (MidiController) async throws -> Void) async throws {
            let main = MainViewModel()
            main.setupMidiController()
            defer { main.removeMidiController() }
            try await body(try #require(MidiManager.shared.controller))
        }

        private func expectLeftAlone(by vm: PlayViewModel, _ mainReceiver: MidiController) {
            #expect(MidiManager.shared.controller === mainReceiver, "the closed play screen took the launchpad from the main screen")
            #expect(!vm.isWatchingVolume, "the closed play screen watches the volume again")
            #expect(!vm.startReady, "the closed play screen became ready")
            #expect(!vm.uiLoaded, "the closed play screen was marked as shown")
            #expect(vm.soundLoadFailure == nil, "the closed play screen showed that its sounds failed")
        }

        /// Loads with the engine held just before it sends its report; `meanwhile` runs while the
        /// report waits, which has reached the screen when this returns.
        private func loadWithTheReportHeld(
            _ s: PlayUsageScenario, soundsFail: Bool, meanwhile: () -> Void
        ) async throws {
            let trace = SoundLoadingTrace()
            let report = DispatchSemaphore(value: 0)
            defer { report.signal() }
            s.vm.makeSoundEngine = { pack, chain, listener in
                SoundEngine(
                    unipack: pack, chain: chain, loadingListener: listener,
                    openAudioFile: { url in
                        if soundsFail { throw CocoaError(.fileReadCorruptFile) }
                        return try AVAudioFile(forReading: url)
                    },
                    observeLoading: { event in
                        trace.record(event)
                        if event == .completionQueued { report.wait() }
                    })
            }
            try await s.load()
            try await s.waitWhile(timeout: 20) { trace.lastEvent != .completionQueued }
            try #require(trace.lastEvent == .completionQueued, "the engine never finished: \(trace.summary)")

            meanwhile()
            report.signal()
            let expected: SoundEngine.LoadingEvent = s.vm.enable ? .completionDelivered : .completionDiscarded
            try await s.waitWhile(timeout: 5) { trace.lastEvent != expected }
            try #require(trace.lastEvent == expected, "completion was neither delivered nor discarded: \(trace.summary)")
            try await Task.sleep(for: .milliseconds(100))
        }

        /// The screen closes while the engine's report waits; the report then arrives.
        @Test(arguments: [false, true])
        func aLoadEndingAfterTheScreenClosedChangesNothing(soundsFail: Bool) async throws {
            try await PlayUsageScenario.run(keyLed: ["1 1 1": "on 1 1 a 5\n"]) { s in
                try await withMainScreenOnTheLaunchpad { mainReceiver in
                    try await loadWithTheReportHeld(s, soundsFail: soundsFail) {
                        s.vm.cleanup()
                        // Returning home installs its receiver before the old load report arrives.
                        MidiManager.shared.controller = mainReceiver
                    }

                    expectLeftAlone(by: s.vm, mainReceiver)
                    #expect(!s.vm.scbLed.checked, "the closed play screen applied its start settings")
                    #expect(!s.vm.quitRequested, "the closed play screen asked to close")
                    #expect(s.vm.toastMessage == nil, "the closed play screen showed a message")
                }
            }
        }

        /// The device screen opened from the connection banner is on top when the engine cannot start.
        /// Closing the top screen then would close the device screen and leave this one open without
        /// sound; this screen closes once it is shown again.
        @Test func anEngineFailingUnderTheDeviceScreenClosesThisScreenWhenItIsShownAgain() async throws {
            let vm = PlayViewModel()
            vm.screenCovered()
            let adapter = SoundLoadingAdapter(viewModel: vm)
            adapter.onException(CocoaError(.fileReadCorruptFile))
            try await PlayUsageScenario.waitWhile(timeout: 5) { vm.toastMessage == nil }
            withExtendedLifetime(adapter) {}

            #expect(!vm.quitRequested, "the covered screen asked to close the screen on top")
            #expect(!vm.soundLoadingActive, "the loading screen stayed up")
            #expect(vm.toastMessage == String(localized: "outOfCPU"))

            vm.screenShown()
            #expect(vm.quitRequested, "the screen did not close once it was shown again")
            vm.cleanup()
        }

        /// Every sound fails while the device screen is on top. Nothing closes: the device screen stays,
        /// and this screen says why its sounds cannot play once it is shown again.
        @Test func soundsFailingUnderTheDeviceScreenLeaveItOpenAndTellOnTheReturn() async throws {
            try await PlayUsageScenario.run { s in
                try await loadWithTheReportHeld(s, soundsFail: true) { s.vm.screenCovered() }

                #expect(!s.vm.quitRequested, "the covered screen asked to close the screen on top")
                #expect(!s.vm.soundLoadingActive, "the loading screen stayed up")
                let failure = try #require(s.vm.soundLoadFailure, "the screen never said its sounds failed")
                #expect(failure.count(.undecodable) == failure.entries.count && !failure.entries.isEmpty)

                s.vm.screenShown()
                #expect(!s.vm.quitRequested, "the screen closed instead of saying why its sounds failed")
                #expect(s.vm.soundLoadFailure == failure)
            }
        }

        /// The app went away (another app, the Control Center) before the load ended. The launchpad
        /// was given up when it went away, so its buttons do nothing until the app is back.
        @Test func aLoadEndingWhileTheAppIsAwayLeavesTheLaunchpadUntilTheReturn() async throws {
            try await PlayUsageScenario.run { s in
                try await loadWithTheReportHeld(s, soundsFail: false) { s.vm.onPause() }

                try #require(s.vm.startReady, "the pack never became ready")
                #expect(MidiManager.shared.controller == nil, "the screen took the launchpad while the app was away")
                #expect(!s.vm.isWatchingVolume, "the screen watched the volume while the app was away")

                s.vm.onResume()
                #expect(MidiManager.shared.controller != nil, "the launchpad did not come back with the app")
                #expect(s.vm.isWatchingVolume, "the volume was not watched after the return")
            }
        }

        /// The engine's reports arrived just before the screen closed; their move to the main actor
        /// runs after that.
        @Test func reportsStillOnTheirWayWhenTheScreenClosedChangeNothing() async throws {
            try await withMainScreenOnTheLaunchpad { mainReceiver in
                let vm = PlayViewModel()
                let adapter = SoundLoadingAdapter(viewModel: vm)
                adapter.onStart(soundCount: 5)
                adapter.onProgressTick()
                adapter.onEnd(SoundLoadReport())
                vm.cleanup()
                try await Task.sleep(for: .milliseconds(100))

                expectLeftAlone(by: vm, mainReceiver)
                #expect(vm.soundLoadingMax == 0, "the closed play screen took the sound count")
                #expect(vm.soundLoadingProgress == 0, "the closed play screen moved its progress")
                withExtendedLifetime(vm) {}
            }
        }

        /// A failure on a screen still open has to reach the user: without the failure screen, the
        /// loading screen stays up with no way out.
        @Test func failedSoundFilesKeepTheOpenScreenUsableAndTellTheUser() async throws {
            try await PlayUsageScenario.run { s in
                s.vm.makeSoundEngine = { pack, chain, listener in
                    SoundEngine(
                        unipack: pack, chain: chain, loadingListener: listener,
                        openAudioFile: { _ in throw CocoaError(.fileReadCorruptFile) })
                }
                try await s.load()
                // A settled preparation update can show the failure one main-queue turn before the
                // finish report closes the loading screen, so wait for the finish to be handled too.
                try await s.waitWhile(timeout: 20) { s.vm.soundLoadFailure == nil || s.vm.soundLoadingActive }

                let failure = try #require(s.vm.soundLoadFailure, "the open screen never said its sounds failed")
                #expect(failure.count(.undecodable) == failure.entries.count && !failure.entries.isEmpty)
                #expect(!s.vm.soundLoadingActive, "the loading screen stayed up")
                #expect(s.vm.startReady, "lights and pads remain usable even when every sound fails")
                #expect(s.sink.events(named: "pack_load").first?.parameters["result"] == "success")
            }
        }
    }
}
#endif
