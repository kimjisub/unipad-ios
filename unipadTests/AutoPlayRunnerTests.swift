import XCTest
@testable import unipad

@MainActor
final class AutoPlayRunnerTests: XCTestCase {
    private final class Recorder: AutoPlayRunner.Listener {
        var starts = 0
        var ends = 0
        var onFinish: (() -> Void)?
        var guidePads: [Int] = []
        var guideChains: [Int] = []
        var guideTargets: [Int64] = []
        var pressTimes: [Int64] = []
        var pressedPads: [Int] = []
        var releaseTimes: [Int64] = []
        var inputBoundaries: [Int64?] = []
        /// Guide pads on screen, as the play screen tracks them.
        var litGuides: Set<Int> = []
        func onStart() { starts += 1 }
        func onEnd() { ends += 1; onFinish?() }
        func onPadTouchOn(x: Int, y: Int, inputID: UUID) {}
        func onPadTouchOff(x: Int, y: Int, inputIDs: [UUID]) {}
        func onPadTouchOn(x: Int, y: Int, inputID: UUID, scheduledAtMs: Int64) {
            pressedPads.append(x * 256 + y)
            pressTimes.append(scheduledAtMs)
        }
        func onPadTouchOff(x: Int, y: Int, inputIDs: [UUID], scheduledAtMs: Int64) { releaseTimes.append(scheduledAtMs) }
        func onInputTimeThrough(_ at: Int64?) { inputBoundaries.append(at) }
        func onChainChange(c: Int) {}
        func onGuidePadOn(x: Int, y: Int, targetWallTimeMs: Int64) {
            guidePads.append(x * 256 + y)
            guideTargets.append(targetWallTimeMs)
            litGuides.insert(x * 256 + y)
        }
        func onGuidePadOff(x: Int, y: Int) { litGuides.remove(x * 256 + y) }
        func onGuideLedUpdate(x: Int, y: Int, velocity: Int) {}
        func onGuideChainOn(c: Int) { guideChains.append(c) }
        func onRemoveGuide() { litGuides.removeAll() }
        func chainButsRefresh() {}
        func onProgressUpdate(progress: Int) {}
    }

    private func wait(until finished: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(10)
        while !finished() {
            guard Date() < deadline else {
                XCTFail("Autoplay did not report the expected lifecycle event")
                throw CancellationError()
            }
            await Task.yield()
        }
    }

    func testFinalWaitFinishesAtItsSongTime() async throws {
        for delay in [0, 1, 2000] {
            let pack = UniPack()
            pack.autoPlayTable = AutoPlay(elements: [.on(x: 0, y: 0, currChain: 0, num: 0), .delay(delay: delay)])
            let clock = TestManualClock()
            let recorder = Recorder()
            var endedAt: Int64?
            recorder.onFinish = { endedAt = clock.read() }
            let runner = AutoPlayRunner(unipack: pack, listener: recorder, chain: ChainObserver(),
                clock: { clock.read() }, sleep: { _ in clock.advance(1); await Task.yield() })
            runner.launch()
            try await wait { recorder.ends == 1 }
            XCTAssertEqual(endedAt, 1000 + Int64(delay), "final delay=\(delay)")
            XCTAssertFalse(runner.active)
            runner.stop()
        }
    }

    func testPausingDuringFinalWaitPreservesItsRemainingTime() async throws {
        let pack = UniPack()
        pack.autoPlayTable = AutoPlay(elements: [.delay(delay: 500), .delay(delay: 1500)])
        let clock = TestManualClock()
        let recorder = Recorder()
        let reference = RunnerReference()
        var tick = 0
        var endedAt: Int64?
        recorder.onFinish = { endedAt = clock.read() }
        let runner = AutoPlayRunner(unipack: pack, listener: recorder, chain: ChainObserver(),
            clock: { clock.read() }, sleep: { _ in
                tick += 1
                switch tick {
                case 1: clock.advance(500)
                case 2:
                    clock.advance(500)
                    reference.value.playmode = false
                    clock.advance(10000)
                case 3:
                    XCTAssertEqual(recorder.ends, 0)
                    reference.value.playmode = true
                default: clock.advance(1)
                }
                await Task.yield()
            })
        reference.value = runner
        defer { runner.stop(); reference.value = nil }
        runner.launch()
        try await wait { recorder.ends == 1 }
        XCTAssertEqual(endedAt, 13000)
    }

    func testSuspendingWaitsForAnExplicitResumeWithoutRecreatingOldPresses() async throws {
        let pack = UniPack()
        pack.autoPlayTable = AutoPlay(elements: [.on(x: 0, y: 0, currChain: 0, num: 0),
            .delay(delay: 1000), .on(x: 0, y: 1, currChain: 0, num: 0)])
        let recorder = Recorder()
        let clock = TestManualClock()
        let reference = RunnerReference()
        var tick = 0
        let runner = AutoPlayRunner(unipack: pack, listener: recorder, chain: ChainObserver(),
            clock: { clock.read() }, sleep: { _ in
                tick += 1
                switch tick {
                case 1:
                    clock.advance(500)
                    reference.value.suspend()
                    clock.advance(10000)
                case 2:
                    XCTAssertEqual(recorder.pressTimes, [1000])
                    XCTAssertTrue(reference.value.isSuspended)
                    reference.value.appReturned()
                case 3:
                    XCTAssertEqual(recorder.pressTimes, [1000])
                    reference.value.resumeFromSuspension()
                case 4: clock.advance(499)
                case 5:
                    XCTAssertEqual(recorder.pressTimes, [1000])
                    clock.advance(1)
                default: clock.advance(1)
                }
                await Task.yield()
            })
        reference.value = runner
        defer { runner.stop(); reference.value = nil }
        runner.launch()
        try await wait { recorder.ends == 1 }
        XCTAssertEqual(recorder.pressTimes, [1000, 12000])
    }

    /// The play screen's own tests stay away for one real second. This stays for ten, past the end of
    /// the song, in each play mode: the song neither moves nor ends before the explicit resume.
    func testStayingAwayPastTheSongsEndLeavesEveryModeWhereItWas() async throws {
        for mode in [PlayMode.autoPlay, .guidePlay, .stepPractice] {
            let pack = UniPack()
            pack.autoPlayTable = AutoPlay(elements: [.on(x: 0, y: 0, currChain: 0, num: 0),
                .delay(delay: 1000), .on(x: 0, y: 1, currChain: 0, num: 0)])
            let recorder = Recorder()
            let clock = TestManualClock()
            let reference = RunnerReference()
            var tick = 0
            var progress: Int?
            var endedAt: Int64?
            recorder.onFinish = { endedAt = clock.read() }
            let runner = AutoPlayRunner(unipack: pack, listener: recorder, chain: ChainObserver(),
                clock: { clock.read() }, sleep: { _ in
                    tick += 1
                    switch tick {
                    case 1:
                        clock.advance(500)
                        progress = reference.value.progress
                        reference.value.suspend()
                        reference.value.appWentAway()
                    case 2...11: clock.advance(1000)
                    case 12:
                        XCTAssertEqual(reference.value.progress, progress, "\(mode)")
                        XCTAssertEqual(recorder.ends, 0, "\(mode)")
                        reference.value.appReturned()
                    case 13: reference.value.resumeFromSuspension()
                    default: clock.advance(1)
                    }
                    await Task.yield()
                })
            reference.value = runner
            defer { runner.stop(); reference.value = nil }
            runner.practiceGuide = mode != .autoPlay
            runner.stepMode = mode == .stepPractice
            runner.playmode = mode != .stepPractice
            runner.launch()
            try await wait { recorder.ends == 1 || tick > 1000 }
            if mode == .stepPractice {
                XCTAssertNil(endedAt, "step practice ended without a press")
                XCTAssertEqual(runner.progress, progress)
                XCTAssertEqual(recorder.litGuides, [0])
            } else {
                XCTAssertEqual(endedAt, 12000, "\(mode) must play on from where it stopped")
            }
        }
    }

    func testLateTickKeepsScheduledPressAndReleaseTimes() async throws {
        let pack = UniPack()
        pack.autoPlayTable = AutoPlay(elements: [
            .on(x: 0, y: 0, currChain: 0, num: 0), .delay(delay: 2),
            .on(x: 0, y: 1, currChain: 0, num: 0), .delay(delay: 3),
            .off(x: 0, y: 0, currChain: 0)
        ])
        let clock = TestManualClock()
        let recorder = Recorder()
        let runner = AutoPlayRunner(unipack: pack, listener: recorder, chain: ChainObserver(),
                                    clock: { clock.read() }, sleep: { _ in clock.advance(20); await Task.yield() })
        defer { runner.stop() }
        runner.launch()
        try await wait { recorder.ends == 1 }
        XCTAssertEqual(recorder.pressTimes, [1000, 1002])
        XCTAssertEqual(recorder.releaseTimes, [1005])
        XCTAssertEqual(recorder.inputBoundaries.first!, .min)
        XCTAssertTrue(recorder.inputBoundaries.compactMap { $0 }.contains(1020))
        XCTAssertNil(recorder.inputBoundaries.last!)
    }

    func testCompletedSongBecomesInactiveAndCanLaunchAgain() async throws {
        let pack = UniPack()
        pack.autoPlayTable = AutoPlay(elements: [.delay(delay: 0), .delay(delay: 0)])
        let recorder = Recorder()
        let runner = AutoPlayRunner(unipack: pack, listener: recorder, chain: ChainObserver())
        defer { recorder.onFinish = nil; runner.stop() }
        recorder.onFinish = { XCTAssertFalse(runner.active, "A completed song must be inactive before onEnd") }
        runner.launch()
        runner.launch() // A running song must not be launched twice.
        try await wait { recorder.ends == 1 }
        XCTAssertEqual(recorder.starts, 1)
        XCTAssertEqual(runner.progress, 2)
        runner.launch()
        try await wait { recorder.ends == 2 }
        XCTAssertEqual(recorder.starts, 2)
        XCTAssertEqual(runner.progress, 2)
        XCTAssertFalse(runner.active)
    }

    private func readySoundEngine() async throws -> SoundEngine {
        let (engine, loading) = try await SoundEngineTestSupport.loadedEngine(UniPack())
        if let failure = loading.failure {
            engine.destroy()
            throw failure
        }
        return engine
    }

    /// These runner tests assemble the screen directly, so forward the same preparation
    /// callbacks that a loaded screen receives instead of leaving its output pending.
    private func preparedScreen(runner: AutoPlayRunner, engine: SoundEngine) -> PlayViewModel {
        let vm = PlayViewModel()
        vm.autoPlayRunner = runner
        vm.soundEngine = engine
        let snapshot = engine.preparationSnapshot
        vm.onSoundPreparationStarted(soundCount: snapshot.total)
        vm.onSoundPreparationUpdate(snapshot)
        return vm
    }

    private func twoStepPack() -> UniPack {
        let pack = UniPack()
        pack.autoPlayTable = AutoPlay(elements: [
            .on(x: 0, y: 0, currChain: 0, num: 0), .delay(delay: 100),
            .on(x: 0, y: 1, currChain: 0, num: 0),
        ])
        return pack
    }

    private final class RunnerReference {
        var value: AutoPlayRunner!
    }

    func testPausePreservesTheRemainingDelay() async throws {
        let pack = UniPack()
        pack.autoPlayTable = AutoPlay(elements: [.on(x: 0, y: 0, currChain: 0, num: 0),
            .delay(delay: 1000), .on(x: 0, y: 1, currChain: 0, num: 0)])
        let recorder = Recorder()
        let clock = TestManualClock()
        var tick = 0
        let reference = RunnerReference()
        let runner = AutoPlayRunner(unipack: pack, listener: recorder, chain: ChainObserver(),
            clock: { clock.read() }, sleep: { _ in
                tick += 1
                switch tick {
                case 1: clock.advance(500)
                case 2: reference.value.playmode = false; clock.advance(3000)
                case 3: reference.value.playmode = true
                case 4:
                    XCTAssertEqual(recorder.pressTimes.count, 1, "resume consumed the outstanding delay")
                    clock.advance(499)
                case 5:
                    XCTAssertEqual(recorder.pressTimes.count, 1, "the second pad played before its remaining 500 ms")
                    clock.advance(1)
                default: clock.advance(1000)
                }
                await Task.yield()
            })
        reference.value = runner
        defer { runner.stop(); reference.value = nil }
        runner.launch()
        try await wait { recorder.ends == 1 }
        XCTAssertEqual(recorder.pressTimes, [1000, 5000])
    }

    func testPauseBetweenTicksDoesNotConsumeTheRemainingDelay() async throws {
        for suspended in [false, true] {
            let pack = UniPack()
            pack.autoPlayTable = AutoPlay(elements: [.on(x: 0, y: 0, currChain: 0, num: 0),
                .delay(delay: 1000), .on(x: 0, y: 1, currChain: 0, num: 0)])
            let recorder = Recorder()
            let clock = TestManualClock()
            var tick = 0
            let reference = RunnerReference()
            let runner = AutoPlayRunner(unipack: pack, listener: recorder, chain: ChainObserver(),
                clock: { clock.read() }, sleep: { _ in
                    tick += 1
                    if tick == 1 {
                        clock.advance(500)
                        if suspended { reference.value.appWentAway() }
                        reference.value.playmode = false
                        clock.advance(3000)
                        if suspended { reference.value.appReturned() }
                        reference.value.playmode = true
                    } else if tick == 2 {
                        XCTAssertEqual(recorder.pressTimes.count, 1)
                        clock.advance(499)
                    } else if tick == 3 {
                        XCTAssertEqual(recorder.pressTimes.count, 1)
                        clock.advance(1)
                    }
                    await Task.yield()
                })
            reference.value = runner
            defer { runner.stop(); reference.value = nil }
            runner.launch()
            try await wait { recorder.ends == 1 }
            runner.stop()
            reference.value = nil
            XCTAssertEqual(recorder.pressTimes, [1000, 5000], "suspended=\(suspended)")
        }
    }

    func testPausingAroundAppReturnKeepsBothTimeGaps() async throws {
        for returnBeforePause in [false, true] {
            let pack = UniPack()
            pack.autoPlayTable = AutoPlay(elements: [.on(x: 0, y: 0, currChain: 0, num: 0),
                .delay(delay: 1000), .on(x: 0, y: 1, currChain: 0, num: 0)])
            let recorder = Recorder()
            let clock = TestManualClock()
            let reference = RunnerReference()
            var tick = 0
            let runner = AutoPlayRunner(unipack: pack, listener: recorder, chain: ChainObserver(),
                clock: { clock.read() }, sleep: { _ in
                    tick += 1
                    switch tick {
                    case 1: clock.advance(500)
                    case 2:
                        reference.value.appWentAway()
                        clock.advance(3000)
                        if returnBeforePause { reference.value.appReturned() }
                        reference.value.playmode = false
                        if !returnBeforePause { reference.value.appReturned() }
                        clock.advance(3000)
                        reference.value.playmode = true
                    case 3:
                        XCTAssertEqual(recorder.pressTimes.count, 1)
                        clock.advance(499)
                    case 4:
                        XCTAssertEqual(recorder.pressTimes.count, 1)
                        clock.advance(1)
                    default: break
                    }
                    await Task.yield()
                })
            reference.value = runner
            defer { runner.stop(); reference.value = nil }
            runner.launch()
            try await wait { recorder.ends == 1 }
            XCTAssertEqual(recorder.pressTimes, [1000, 8000])
        }
    }

    private func startStepPractice(_ runner: AutoPlayRunner) {
        runner.practiceGuide = true
        runner.stepMode = true
        runner.playmode = false
        runner.launch()
    }

    func testStepPracticeRejectsSamePadPressedOnAnotherChain() async throws {
        for returnBeforeTick in [false, true] {
            let recorder = Recorder()
            let chain = ChainObserver()
            var ticks = 0
            let runner = AutoPlayRunner(unipack: twoStepPack(), listener: recorder, chain: chain,
                sleep: { _ in ticks += 1; await Task.yield() })
            defer { runner.stop() }
            startStepPractice(runner)
            try await wait { recorder.litGuides == [0] }

            // No actor suspension between changing page, pressing, and optionally returning.
            chain.setValue(1)
            runner.stepPadPressed(x: 0, y: 0)
            if returnBeforeTick { chain.setValue(0) }
            let pressedAt = ticks
            try await wait { ticks >= pressedAt + 3 }
            chain.setValue(0)
            let returnedAt = ticks
            try await wait { ticks >= returnedAt + 3 }
            XCTAssertEqual(recorder.litGuides, [0], "return before tick: \(returnBeforeTick)")
            XCTAssertFalse(recorder.guidePads.contains(1), "The wrong chain consumed the first step")

            runner.stepPadPressed(x: 0, y: 0)
            try await wait { recorder.litGuides == [1] }
            runner.stepPadPressed(x: 0, y: 1)
            try await wait { recorder.ends == 1 }
        }
    }

    func testStepPracticeKeepsCorrectPressWhenChainChangesBeforeTick() async throws {
        let recorder = Recorder()
        let chain = ChainObserver()
        var ticks = 0
        let runner = AutoPlayRunner(unipack: twoStepPack(), listener: recorder, chain: chain,
            sleep: { _ in ticks += 1; await Task.yield() })
        defer { runner.stop() }
        startStepPractice(runner)
        try await wait { recorder.litGuides == [0] }
        runner.stepPadPressed(x: 0, y: 0)
        chain.setValue(1)
        let pressedAt = ticks
        try await wait { ticks >= pressedAt + 3 }
        chain.setValue(0)
        try await wait { recorder.litGuides == [1] }
        runner.stepPadPressed(x: 0, y: 1)
        try await wait { recorder.ends == 1 }
    }

    func testLeavingStepPracticeKeepsChordMembersPressedOnAnotherChain() async throws {
        for soundingAutoplay in [false, true] {
            let pack = UniPack()
            pack.autoPlayTable = AutoPlay(elements: [
                .on(x: 0, y: 0, currChain: 0, num: 0),
                .on(x: 0, y: 1, currChain: 0, num: 0), .delay(delay: 1000),
                .on(x: 1, y: 0, currChain: 0, num: 0),
            ])
            let recorder = Recorder()
            let chain = ChainObserver()
            let clock = TestManualClock()
            var ticks = 0
            let runner = AutoPlayRunner(unipack: pack, listener: recorder, chain: chain,
                clock: { clock.read() }, sleep: { _ in ticks += 1; await Task.yield() })
            defer { runner.stop() }
            startStepPractice(runner)
            try await wait { recorder.litGuides == [0, 1] }
            chain.setValue(1)
            runner.stepPadPressed(x: 0, y: 0)
            chain.setValue(0)
            if soundingAutoplay {
                runner.prepareStepForAutoplay()
                runner.practiceGuide = false
                runner.stepMode = false
                runner.resetStepState(preservingPendingAutoplay: true)
            } else {
                runner.prepareStepForGuide()
            }
            let guidesBefore = recorder.guidePads.count
            runner.playmode = true
            let resumedAt = ticks
            try await wait { ticks >= resumedAt + 3 }
            if soundingAutoplay {
                XCTAssertEqual(recorder.pressedPads, [0, 1])
            } else {
                XCTAssertEqual(Array(recorder.guidePads.dropFirst(guidesBefore)), [0, 1])
            }
        }
    }


    /// The guided chord is still owed until its pads are pressed. Scanning past it must not
    /// discard it when sound-producing autoplay starts, even at the end of the table.
    func testStepToSoundingAutoplayKeepsUnplayedPadsAcrossPauseDurations() async throws {
        let engine = try await readySoundEngine()
        defer { engine.destroy() }
        let pressedPads: [Int?] = [nil, 1, 2]
        for pauseBeforeFirstTick in [false, true] {
            for pausedMs: Int64 in [0, 1, 300, 3_000] {
                for pressedPad in pressedPads {
                    for lastGroup in [false, true] {
                        let label = "pauseBeforeFirstTick=\(pauseBeforeFirstTick), pause=\(pausedMs), pressed=\(String(describing: pressedPad)), final=\(lastGroup)"
                        let pack = UniPack()
                        var elements: [AutoPlay.Element] = [
                            .on(x: 0, y: 0, currChain: 0, num: 0), .delay(delay: 200),
                            .on(x: 0, y: 1, currChain: 0, num: 0),
                            .on(x: 0, y: 2, currChain: 0, num: 0),
                        ]
                        if !lastGroup {
                            elements += [.delay(delay: 250), .on(x: 0, y: 3, currChain: 0, num: 0)]
                        }
                        pack.autoPlayTable = AutoPlay(elements: elements)
                        let clock = TestManualClock()
                        let recorder = Recorder()
                        var ticks = 0
                        let runner = AutoPlayRunner(unipack: pack, listener: recorder, chain: ChainObserver(),
                                                    clock: { clock.read() }, sleep: { _ in
                            ticks += 1
                            await Task.yield()
                        })
                        let vm = preparedScreen(runner: runner, engine: engine)
                        defer { runner.stop() }
                        vm.switchPlayMode(.stepPractice)
                        try await wait { recorder.guidePads == [0] }
                        runner.stepPadPressed(x: 0, y: 0)
                        try await wait { recorder.guidePads == [0, 1, 2] }
                        // Leave this press queued, as a user's press can arrive just before
                        // the mode button in the same tick.
                        if let pressedPad { runner.stepPadPressed(x: 0, y: pressedPad) }
                        clock.advance(pausedMs)
                        if pauseBeforeFirstTick {
                            let pausedTick = ticks + 2
                            try await wait { ticks >= pausedTick }
                        }
                        vm.switchPlayMode(.autoPlay)
                        if pauseBeforeFirstTick {
                            vm.autoPlayPause()
                            clock.advance(pausedMs)
                            let pausedTick = ticks + 2
                            try await wait { ticks >= pausedTick || !runner.active }
                            vm.autoPlayResume()
                            try await wait { runner.playmode }
                        }
                        let resumedAt = clock.read()
                        let nextTick = ticks + 2
                        try await wait { ticks >= nextTick || !runner.active }
                        let pending = [1, 2].filter { $0 != pressedPad }
                        XCTAssertEqual(recorder.pressedPads, pending, label)
                        XCTAssertEqual(recorder.pressTimes, Array(repeating: resumedAt, count: pending.count), label)
                        if !lastGroup {
                            clock.advance(249)
                            let nextTick = ticks + 2
                            try await wait { ticks >= nextTick || !runner.active }
                            XCTAssertEqual(recorder.pressedPads, pending, label)
                            clock.advance(1)
                            let finalTick = ticks + 2
                            try await wait { ticks >= finalTick || !runner.active }
                            XCTAssertEqual(recorder.pressedPads, pending + [3], label)
                            XCTAssertEqual(recorder.pressTimes.last, resumedAt + 250, label)
                        }
                        XCTAssertFalse(runner.active, label)
                    }
                }
            }
        }
    }

    func testTimedGuideAfterStepAutoplayKeepsTheSongPosition() async throws {
        let engine = try await readySoundEngine()
        defer { engine.destroy() }
        for pauseBeforeGuideTick in [false, true] {
            let pack = UniPack()
            pack.autoPlayTable = AutoPlay(elements: [
                .on(x: 0, y: 0, currChain: 0, num: 0), .delay(delay: 5_000),
                .on(x: 0, y: 1, currChain: 0, num: 0), .delay(delay: 5_000),
                .on(x: 0, y: 2, currChain: 0, num: 0), .delay(delay: 5_000),
            ])
            let clock = TestManualClock()
            let recorder = Recorder()
            var ticks = 0
            let runner = AutoPlayRunner(unipack: pack, listener: recorder, chain: ChainObserver(),
                clock: { clock.read() }, sleep: { _ in ticks += 1; await Task.yield() })
            let vm = preparedScreen(runner: runner, engine: engine)
            defer { runner.stop() }
            vm.switchPlayMode(.stepPractice)
            try await wait { recorder.guidePads == [0] }
            runner.stepPadPressed(x: 0, y: 0)
            try await wait { recorder.guidePads == [0, 1] }
            clock.advance(300)
            vm.switchPlayMode(.autoPlay)
            try await wait { recorder.pressedPads == [1] }
            XCTAssertEqual(recorder.pressTimes, [1_300])
            recorder.guidePads.removeAll()
            recorder.guideTargets.removeAll()

            clock.advance(1_000)
            vm.switchPlayMode(.guidePlay)
            if pauseBeforeGuideTick {
                vm.autoPlayPause()
                clock.advance(3_000)
                vm.autoPlayResume()
                try await wait { runner.playmode }
            }
            var nextTick = ticks + 2
            try await wait { ticks >= nextTick }
            XCTAssertEqual(recorder.guidePads, [], "The next note is outside the guide lookahead")
            clock.advance(3_200)
            nextTick = ticks + 2
            try await wait { ticks >= nextTick }
            XCTAssertEqual(recorder.guidePads, [2], "Timed guidance must not repeat the note already played by autoplay")
            XCTAssertEqual(recorder.guideTargets, [pauseBeforeGuideTick ? 9_300 : 6_300],
                           "The next note stays five seconds after the resumed autoplay note, excluding pauses")
        }
    }

    /// Displaying a chord never consumes its unplayed members. Presses queued just before Play
    /// are settled first, including either member of the chord and a chord ending the file.
    func testStepResumeGuidesOnlyUnplayedChordMembersSilently() async throws {
        let engine = try await readySoundEngine()
        defer { engine.destroy() }
        for pausedMs: Int64 in [0, 1, 300, 3_000] {
            for lastGroup in [false, true] {
                for pressedPad in [nil, 1, 2] as [Int?] {
                    let pack = UniPack()
                    var elements: [AutoPlay.Element] = [
                        .on(x: 0, y: 0, currChain: 0, num: 0), .delay(delay: 50), .delay(delay: 150),
                        .on(x: 0, y: 1, currChain: 0, num: 0), .on(x: 0, y: 2, currChain: 0, num: 0),
                    ]
                    if !lastGroup { elements += [.delay(delay: 4_000), .on(x: 0, y: 3, currChain: 0, num: 0)] }
                    pack.autoPlayTable = AutoPlay(elements: elements)
                    let clock = TestManualClock()
                    let recorder = Recorder()
                    var ticks = 0
                    let runner = AutoPlayRunner(unipack: pack, listener: recorder, chain: ChainObserver(),
                                                clock: { clock.read() }, sleep: { _ in
                        ticks += 1
                        await Task.yield()
                    })
                    let vm = preparedScreen(runner: runner, engine: engine)
                    defer { runner.stop() }
                    vm.switchPlayMode(.stepPractice)
                    try await wait { recorder.guidePads == [0] }
                    runner.stepPadPressed(x: 0, y: 0)
                    try await wait { recorder.guidePads == [0, 1, 2] }
                    if let pressedPad { runner.stepPadPressed(x: 0, y: pressedPad) }
                    clock.advance(pausedMs)
                    let shown = recorder.guidePads.count
                    let resumedAt = clock.read()
                    vm.autoPlayResume()
                    try await wait { runner.playmode }
                    let nextTick = ticks + 2
                    try await wait { ticks >= nextTick || !runner.active }
                    let pending = [1, 2].filter { $0 != pressedPad }
                    XCTAssertEqual(vm.playMode, .guidePlay)
                    XCTAssertTrue(runner.practiceGuide)
                    XCTAssertFalse(runner.stepMode)
                    XCTAssertEqual(recorder.pressedPads, [])
                    XCTAssertEqual(Array(recorder.guidePads.dropFirst(shown)), pending)
                    let dueAt = pressedPad == nil ? resumedAt + 200 : resumedAt
                    XCTAssertEqual(Array(recorder.guideTargets.dropFirst(shown)), Array(repeating: dueAt, count: pending.count))
                    XCTAssertEqual(runner.progress, pressedPad == nil ? 3 : (lastGroup ? 5 : 6),
                                   "Only notes whose deadlines have arrived may advance")
                }
            }
        }
    }

    func testReturningToStepPracticeDoesNotReusePreparationAcrossAChainWait() async throws {
        let engine = try await readySoundEngine()
        defer { engine.destroy() }
        let pack = UniPack()
        pack.autoPlayTable = AutoPlay(elements: [
            .on(x: 0, y: 0, currChain: 0, num: 0), .delay(delay: 100),
            .on(x: 0, y: 1, currChain: 1, num: 0),
        ])
        let clock = TestManualClock()
        let recorder = Recorder()
        let runner = AutoPlayRunner(unipack: pack, listener: recorder, chain: ChainObserver(),
                                    clock: { clock.read() }, sleep: { _ in await Task.yield() })
        let vm = preparedScreen(runner: runner, engine: engine)
        defer { runner.stop() }
        vm.switchPlayMode(.stepPractice)
        try await wait { recorder.guidePads == [0] }
        vm.switchPlayMode(.autoPlay)
        // Return before autoplay emits the prepared group. A new practice scan owns it now.
        vm.switchPlayMode(.stepPractice)
        try await wait { recorder.guidePads == [0, 0] }
        runner.stepPadPressed(x: 0, y: 0)
        try await wait { recorder.guideChains == [1] }
        vm.switchPlayMode(.autoPlay)
        try await wait { !runner.active }
        XCTAssertEqual(recorder.pressedPads, [1], "The old group's filter discarded the new chain's first note")
    }

    func testSuspendedStepPracticeDiscardsUnprocessedPresses() async throws {
        for queuedBeforeSuspension in [false, true] {
            let recorder = Recorder()
            var ticks = 0
            let runner = AutoPlayRunner(unipack: twoStepPack(), listener: recorder,
                chain: ChainObserver(), sleep: { _ in ticks += 1; await Task.yield() })
            defer { runner.stop() }
            startStepPractice(runner)
            try await wait { recorder.litGuides == [0] }
            if queuedBeforeSuspension { runner.stepPadPressed(x: 0, y: 0) }
            runner.suspend()
            if !queuedBeforeSuspension { runner.stepPadPressed(x: 0, y: 0) }
            let suspendedProgress = runner.progress
            let suspendedTick = ticks
            try await wait { ticks >= suspendedTick + 3 }
            XCTAssertEqual(runner.progress, suspendedProgress)

            runner.resumeFromSuspension()
            let resumedTick = ticks
            try await wait { ticks >= resumedTick + 3 }
            XCTAssertEqual(recorder.litGuides, [0], "queued before suspension: \(queuedBeforeSuspension)")
            runner.stepPadPressed(x: 0, y: 0)
            try await wait { recorder.litGuides == [1] }
        }
    }

    func testCompletedStepPracticeRelaunchesAtTheFirstPad() async throws {
        let recorder = Recorder()
        let runner = AutoPlayRunner(unipack: twoStepPack(), listener: recorder, chain: ChainObserver())
        defer { runner.stop() }
        startStepPractice(runner)
        try await wait { recorder.guidePads == [0] }
        runner.stepPadPressed(x: 0, y: 0)
        try await wait { recorder.guidePads == [0, 1] }
        runner.stepPadPressed(x: 0, y: 1)
        try await wait { recorder.ends == 1 }
        XCTAssertFalse(runner.active)

        runner.launch()
        try await wait { recorder.guidePads.count >= 3 }
        XCTAssertEqual(recorder.guidePads, [0, 1, 0])
        XCTAssertEqual(recorder.starts, 2)
        runner.stepPadPressed(x: 0, y: 0)
        try await wait { recorder.guidePads.count >= 4 }
        XCTAssertEqual(recorder.guidePads, [0, 1, 0, 1])
        runner.stepPadPressed(x: 0, y: 1)
        try await wait { recorder.ends == 2 }
    }

    func testStepPracticeEndsOnlyAfterTheLastGroupIsPressed() async throws {
        let recorder = Recorder()
        var ticks = 0
        let runner = AutoPlayRunner(unipack: twoStepPack(), listener: recorder, chain: ChainObserver(), sleep: {
            ticks += 1
            try await Task.sleep(nanoseconds: $0)
        })
        defer { runner.stop() }
        startStepPractice(runner)
        try await wait { recorder.guidePads == [0] }
        runner.stepPadPressed(x: 0, y: 0)
        try await wait { recorder.guidePads == [0, 1] }
        let shown = ticks
        try await wait { ticks >= shown + 5 || recorder.ends > 0 }
        XCTAssertEqual(recorder.ends, 0, "The run ended before the last group was played")
        XCTAssertTrue(runner.active)
        XCTAssertEqual(recorder.litGuides, [1])

        runner.stepPadPressed(x: 0, y: 1)
        try await wait { recorder.ends == 1 }
        XCTAssertEqual(recorder.litGuides, [])
        XCTAssertFalse(runner.active)
    }

    func testRunLeavingStepPracticeAtTheLastGroupTurnsItsGuidesOff() async throws {
        let recorder = Recorder()
        let runner = AutoPlayRunner(unipack: twoStepPack(), listener: recorder, chain: ChainObserver())
        defer { runner.stop() }
        startStepPractice(runner)
        try await wait { recorder.guidePads == [0] }
        runner.stepPadPressed(x: 0, y: 0)
        try await wait { recorder.guidePads == [0, 1] }
        runner.stepMode = false
        try await wait { recorder.ends == 1 }
        XCTAssertEqual(recorder.litGuides, [], "A finished run left its last guide lit")
    }

    /// Guide play: autoplay keeps the time and the user plays the pads the guide shows. Skipping ahead
    /// moves the guide to the pads at the new place in the song, not the ones the clock had reached.
    func testSkippingAheadInGuidePlayGuidesThePadsAtTheNewPlace() async throws {
        let pack = UniPack()
        pack.autoPlayTable = AutoPlay(elements: (0..<60).flatMap { pad -> [AutoPlay.Element] in
            [.on(x: pad / 8, y: pad % 8, currChain: 0, num: 0), .delay(delay: 100)]
        })
        let clock = TestManualClock()
        let recorder = Recorder()
        // Time stands still 300 ms into the song, so the guide only moves because of the skip.
        let runner = AutoPlayRunner(unipack: pack, listener: recorder, chain: ChainObserver(), clock: { clock.read() }, sleep: { _ in
            if clock.read() < 1300 { clock.advance(10) }
            await Task.yield()
        })
        defer { runner.stop() }
        runner.practiceGuide = true
        runner.playmode = true
        runner.launch()
        try await wait { clock.read() >= 1300 && !recorder.litGuides.isEmpty }
        let before = recorder.litGuides

        let shownBefore = recorder.guidePads.count
        runner.progressOffset(40)
        let next = (runner.progress + 1) / 2
        let nextKey = (next / 8) * 256 + next % 8
        try await wait { recorder.guidePads.count > shownBefore }

        // The pad at the new place is due at once, so it may already be off again; the ones after it stay.
        XCTAssertEqual(recorder.guidePads.dropFirst(shownBefore).first, nextKey, "the guide did not move to pad \(next) after skipping ahead")
        XCTAssertFalse(recorder.litGuides.isEmpty)
        XCTAssertTrue(recorder.litGuides.isDisjoint(with: before), "the guide kept the pads from before the skip")
    }

    func testMissingAutoplayCanLaunchAfterATableIsLoaded() async throws {
        let pack = UniPack()
        let recorder = Recorder()
        let runner = AutoPlayRunner(unipack: pack, listener: recorder, chain: ChainObserver())
        defer { runner.stop() }
        runner.launch()
        try await wait { recorder.ends == 1 }
        XCTAssertFalse(runner.active)
        pack.autoPlayTable = AutoPlay(elements: [])
        runner.launch()
        try await wait { recorder.ends == 2 }
        XCTAssertEqual(recorder.starts, 2)
        XCTAssertFalse(runner.active)
    }

    func testEndCallbackCanImmediatelyLaunchAnotherSong() async throws {
        let pack = UniPack()
        pack.autoPlayTable = AutoPlay(elements: [])
        let recorder = Recorder()
        let runner = AutoPlayRunner(unipack: pack, listener: recorder, chain: ChainObserver())
        defer { recorder.onFinish = nil; runner.stop() }
        recorder.onFinish = {
            if recorder.ends == 1 { runner.launch() }
        }
        runner.launch()
        try await wait { recorder.ends == 2 }
        XCTAssertEqual(recorder.starts, 2)
        XCTAssertFalse(runner.active)
    }

    func testRestartWaitsForCancelledRunEvenAfterTwoStops() async throws {
        let pack = UniPack()
        pack.autoPlayTable = AutoPlay(elements: [.delay(delay: 1)])
        let recorder = Recorder()
        var suspended: CheckedContinuation<Void, Never>?
        var replacementSuspended: CheckedContinuation<Void, Never>?
        var sleepCalls = 0
        let clock = TestManualClock()
        let runner = AutoPlayRunner(unipack: pack, listener: recorder, chain: ChainObserver(), clock: { clock.read() }, sleep: { _ in
            clock.advance(1)
            sleepCalls += 1
            if sleepCalls == 1 {
                await withCheckedContinuation { suspended = $0 }
            } else {
                await withCheckedContinuation { replacementSuspended = $0 }
            }
        })
        defer { suspended?.resume(); replacementSuspended?.resume(); runner.stop() }
        runner.launch()
        try await wait { suspended != nil }
        runner.stop()
        runner.stop()
        runner.launch()
        XCTAssertTrue(runner.active)
        await Task.yield()
        XCTAssertEqual(recorder.starts, 1, "The replacement must wait for the cancelled run")
        suspended?.resume()
        suspended = nil
        try await wait { replacementSuspended != nil }
        XCTAssertEqual(recorder.starts, 2)
        XCTAssertEqual(recorder.ends, 0, "A cancelled run must not send onEnd")
        XCTAssertTrue(runner.active, "The cancelled run must not clear its replacement")
        runner.launch()
        replacementSuspended?.resume()
        replacementSuspended = nil
        try await wait { recorder.ends == 1 }
        XCTAssertEqual(recorder.starts, 2)
        XCTAssertFalse(runner.active)
    }
}
