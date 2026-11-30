#if canImport(UIKit)
import Foundation
import Testing
@testable import unipad

/// The timed guide where the song moves to another chain. A note's guide stays until its own song
/// time, the chain is asked for after that, and the next chain's first note keeps the notice it had.
/// Every time is milliseconds of the test's clock since the guide started.
@MainActor
struct GuideChainChangeTests {
    nonisolated struct Pad: Hashable, Sendable {
        let x: Int
        let y: Int
    }

    /// One showing of a guide, from the pass that lit it to the pass that put it out.
    struct Cue {
        let pad: Pad
        let on: Int64
        let target: Int64
        var off: Int64?
    }

    nonisolated private static let first = Pad(x: 0, y: 0)
    nonisolated private static let second = Pad(x: 1, y: 1)
    /// Two passes of the 1 ms run, and the one that notices the choice.
    nonisolated private static let tolerance: Int64 = 3

    private static func near(_ value: Int64?, _ expected: Int64) -> Bool {
        value.map { abs($0 - expected) <= tolerance } ?? false
    }

    private nonisolated static func script(gap: Int, tail: String = "") -> String {
        "d 2000\non 1 1\nd \(gap)\nchain 2\non 2 2\n\(tail)"
    }
    nonisolated private static let basic = script(gap: 300, tail: "d 2000\n")

    /// Runs a pack file's guide, one pass per millisecond unless an action moves the clock itself.
    @MainActor
    final class Run: AutoPlayRunner.Listener {
        struct Action {
            let at: Int64
            let perform: (Run) -> Void
        }

        private static let origin: Int64 = 1000
        let clock = TestManualClock()
        let chain = ChainObserver()
        private(set) var runner: AutoPlayRunner!
        private(set) var cues: [Cue] = []
        private(set) var hints: [(chain: Int, at: Int64)] = []
        private(set) var endedAt: Int64?
        private var actions: [Action]
        private var passes = 0

        var now: Int64 { clock.read() - Self.origin }

        init(_ text: String, actions: [Action] = []) throws {
            self.actions = actions
            runner = AutoPlayRunner(unipack: try Self.load(text), listener: self, chain: chain,
                clock: { [clock] in clock.read() }, sleep: { [weak self] _ in
                    self?.pass()
                    await Task.yield()
                })
            runner.practiceGuide = true
        }

        static func choose(_ chain: Int, at: Int64) -> Action {
            Action(at: at) { $0.chain.setValue(chain) }
        }

        private func pass() {
            passes += 1
            clock.advance(1)
            while let action = actions.first, action.at <= now {
                actions.removeFirst()
                action.perform(self)
            }
        }

        func finish() async throws {
            defer { runner.stop() }
            runner.launch()
            while endedAt == nil && passes < 12_000 { await Task.yield() }
            try #require(endedAt != nil, "the guide never ended")
        }

        func cues(of pad: Pad) -> [Cue] { cues.filter { $0.pad == pad } }

        private static func load(_ text: String) throws -> UniPackFolder {
            let root = FileManager.default.temporaryDirectory
                .appending(path: "GuideChainChangeTests-\(UUID().uuidString)", directoryHint: .isDirectory)
            defer { try? FileManager.default.removeItem(at: root) }
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try "title=Chain change\nproducerName=UniPad\nbuttonX=8\nbuttonY=8\nchain=2\n"
                .write(to: root.appending(path: "info"), atomically: true, encoding: .utf8)
            try "".write(to: root.appending(path: "keySound"), atomically: true, encoding: .utf8)
            try text.write(to: root.appending(path: "autoPlay"), atomically: true, encoding: .utf8)
            let pack = UniPackFolder(rootFolder: root)
            pack.checkFile()
            pack.loadInfo()
            pack.loadDetail()
            try #require(!pack.criticalError)
            try #require(pack.autoPlayTable != nil)
            return pack
        }

        private func putOut(where matches: (Pad) -> Bool) {
            for index in cues.indices where cues[index].off == nil && matches(cues[index].pad) {
                cues[index].off = now
            }
        }

        func onGuidePadOn(x: Int, y: Int, targetWallTimeMs: Int64) {
            let pad = Pad(x: x, y: y)
            putOut { $0 == pad }
            cues.append(Cue(pad: pad, on: now, target: targetWallTimeMs - Self.origin, off: nil))
        }
        func onGuidePadOff(x: Int, y: Int) { putOut { $0 == Pad(x: x, y: y) } }
        func onRemoveGuide() { putOut { _ in true } }
        func onGuideChainOn(c: Int) { hints.append((c, now)) }
        func onEnd() { endedAt = now }
        func onStart() {}
        func onPadTouchOn(x: Int, y: Int, inputID: UUID) {}
        func onPadTouchOff(x: Int, y: Int, inputIDs: [UUID]) {}
        func onChainChange(c: Int) {}
        func onGuideLedUpdate(x: Int, y: Int, velocity: Int) {}
        func chainButsRefresh() {}
        func onProgressUpdate(progress: Int) {}
    }

    private func expect(_ cue: Cue?, on: Int64, off: Int64, _ comment: Comment) {
        guard let cue else { Issue.record(comment); return }
        let shown: Comment = "\(comment): lit at \(cue.on), out at \(cue.off ?? -1), due \(cue.target)"
        #expect(Self.near(cue.on, on), shown)
        #expect(Self.near(cue.off, off), shown)
    }

    // MARK: - The chain is chosen when it is asked for

    @Test func theLitGuideStaysUntilItsTimeAndTheNextChainKeepsItsNotice() async throws {
        let run = try Run(Self.basic, actions: [Run.choose(1, at: 3000)])
        try await run.finish()
        #expect(run.cues.map(\.pad) == [Self.first, Self.second], "a guide was shown twice or not at all")
        expect(run.cues.first, on: 1200, off: 2000, "the first chain's guide left before its time")
        #expect(run.hints.map(\.chain) == [1])
        #expect(Self.near(run.hints.first?.at, 2000) && run.hints[0].at >= 2000)
        expect(run.cues.last, on: 3000, off: 3800, "the next chain's note lost its notice")
        #expect(Self.near(run.cues.last?.target, 3800))
        #expect(Self.near(run.endedAt, 5800))
    }

    @Test(arguments: [0, 1, 2, 3, 799, 800, 801])
    func everyGapToTheNextChainKeepsTheSameNotice(gap: Int) async throws {
        let run = try Run(Self.script(gap: gap), actions: [Run.choose(1, at: 3000)])
        try await run.finish()
        #expect(run.cues.map(\.pad) == [Self.first, Self.second], "gap \(gap)")
        expect(run.cues.first, on: 1200, off: 2000, "gap \(gap)")
        #expect(run.hints.map(\.chain) == [1], "gap \(gap)")
        #expect(run.hints.allSatisfy { $0.at >= 2000 }, "gap \(gap)")
        #expect(run.cues.last.map { $0.on >= 3000 } == true, "gap \(gap)")
        #expect(Self.near(run.cues.last?.off, 3800), "gap \(gap)")
        #expect(run.endedAt.map { $0 >= 3798 } == true, "gap \(gap)")
    }

    @Test func severalNotesFinishBeforeEachChainAndTheSongComesBack() async throws {
        let text = "d 2000\non 1 1\nd 100\non 1 2\nd 100\nchain 2\non 2 2\nd 100\nchain 1\non 1 1\n"
        let run = try Run(text, actions: [Run.choose(1, at: 3000), Run.choose(0, at: 5000)])
        try await run.finish()
        #expect(run.cues.map(\.pad) == [Self.first, Pad(x: 0, y: 1), Self.second, Self.first])
        try #require(run.cues.count == 4)
        expect(run.cues[0], on: 1200, off: 2000, "the first note")
        expect(run.cues[1], on: 1300, off: 2100, "the second note")
        expect(run.cues[2], on: 3000, off: 3800, "the second chain's note")
        expect(run.cues[3], on: 5000, off: 5800, "the first chain's last note")
        #expect(run.hints.map(\.chain) == [1, 0])
        #expect(run.hints.last.map { $0.at >= 3800 } == true)
    }

    @Test func theSamePadOnBothChainsIsGuidedTwice() async throws {
        let run = try Run("d 2000\non 1 1\nd 300\nchain 2\non 1 1\n", actions: [Run.choose(1, at: 3000)])
        try await run.finish()
        #expect(run.cues.map(\.pad) == [Self.first, Self.first])
        expect(run.cues.first, on: 1200, off: 2000, "the first chain's guide")
        expect(run.cues.last, on: 3000, off: 3800, "the second chain's guide")
    }

    // MARK: - The chain is chosen before it is asked for

    @Test func choosingTheChainEarlyShowsBothGuidesAndWaitsForNothing() async throws {
        let run = try Run(Self.script(gap: 300), actions: [Run.choose(1, at: 1700)])
        try await run.finish()
        #expect(run.hints.isEmpty)
        #expect(run.cues.map(\.pad) == [Self.first, Self.second])
        expect(run.cues.first, on: 1200, off: 2000, "the first chain's guide")
        expect(run.cues.last, on: 1700, off: 2300, "the second chain's guide")
        #expect(run.cues.last?.target == 2300)
    }

    // MARK: - Pausing and leaving

    @Test func pausingBeforeTheChainIsAskedForKeepsTheSongPlace() async throws {
        let run = try Run(Self.basic, actions: [
            .init(at: 1600) { $0.runner.playmode = false },
            .init(at: 2600) { $0.runner.playmode = true },
            Run.choose(1, at: 4000),
        ])
        try await run.finish()
        #expect(Self.near(run.cues(of: Self.first).last?.off, 3000))
        #expect(run.cues(of: Self.second).count == 1)
        expect(run.cues(of: Self.second).last, on: 4000, off: 4800, "the next chain's note lost its notice")
    }

    /// The chain may be chosen while the guide is paused; the song still goes on from the kept place.
    @Test(arguments: [2800, 4200] as [Int64])
    func pausingWhileTheChainIsAskedForKeepsTheSongPlace(chosenAt: Int64) async throws {
        let run = try Run(Self.basic, actions: [
            .init(at: 2500) { $0.runner.playmode = false },
            .init(at: 3500) { $0.runner.playmode = true },
            Run.choose(1, at: chosenAt),
        ].sorted { $0.at < $1.at })
        try await run.finish()
        #expect(run.cues.map(\.pad) == [Self.first, Self.second])
        let shown = max(chosenAt, 3500)
        expect(run.cues.last, on: shown, off: shown + 800, "the next chain's note lost its notice")
    }

    @Test func leavingAfterTheChoiceDoesNotGuideTheFirstChainAgain() async throws {
        let run = try Run(Self.basic, actions: [
            Run.choose(1, at: 3000),
            .init(at: 3100) { $0.runner.suspend(); $0.runner.appWentAway() },
            .init(at: 4100) { $0.runner.appReturned(); $0.runner.resumeFromSuspension() },
        ])
        try await run.finish()
        #expect(run.cues(of: Self.first).count == 1, "a note already guided was guided again")
        #expect(run.hints.map(\.chain) == [1])
        #expect(Self.near(run.cues(of: Self.second).last?.off, 4800))
    }

    /// The process was suspended without the run being paused: one pass finds a long gap.
    @Test func aSuspendedRunDoesNotGuideTheFirstChainAgain() async throws {
        let run = try Run(Self.basic, actions: [
            Run.choose(1, at: 3000),
            .init(at: 3100) { $0.runner.appWentAway(); $0.clock.advance(1000); $0.runner.appReturned() },
        ])
        try await run.finish()
        #expect(run.cues(of: Self.first).count == 1, "a note already guided was guided again")
        #expect(run.hints.map(\.chain) == [1])
        #expect(Self.near(run.cues(of: Self.second).last?.off, 4800))
    }

    // MARK: - A busy run

    /// One long pass reaches the chain change at, or after, the next chain's note. The note is still
    /// shown, and the note after it keeps the written gap.
    @Test(arguments: [2300, 2600] as [Int64])
    func aNoteAlreadyDueWhenItsChainIsChosenIsStillShown(lateUntil: Int64) async throws {
        let run = try Run(Self.script(gap: 300, tail: "d 1500\non 3 3\n"), actions: [
            .init(at: 1100) { $0.clock.advance(lateUntil - $0.now) },
            Run.choose(1, at: 4000),
        ])
        try await run.finish()
        #expect(run.cues.map(\.pad) == [Self.first, Self.second, Pad(x: 2, y: 2)])
        expect(run.cues[1], on: 4000, off: 4050, "the due note was not shown")
        #expect(Self.near(run.cues.last?.off, 4000 + 3800 - lateUntil))
    }

    // MARK: - Leaving the wait without choosing the chain

    @Test func seekingForgetsTheKeptPlace() async throws {
        let run = try Run(Self.basic, actions: [
            .init(at: 2500) { $0.runner.progressOffset(-1) },
            Run.choose(1, at: 3000),
        ])
        try await run.finish()
        // The line before the next chain is its written 300 ms gap.
        #expect(Self.near(run.cues(of: Self.second).last?.target, 3300))
    }

    @Test func turningTheGuideOffAndOnForgetsTheKeptPlace() async throws {
        let run = try Run(Self.basic, actions: [
            .init(at: 2500) { $0.runner.practiceGuide = false; $0.runner.practiceGuide = true },
            Run.choose(1, at: 3000),
        ])
        try await run.finish()
        #expect(run.cues(of: Self.first).count == 1)
        #expect(Self.near(run.cues(of: Self.second).last?.target, 3300))
    }

    @Test func aStepPlayedByHandForgetsTheKeptPlace() async throws {
        let run = try Run(Self.basic, actions: [
            .init(at: 1600) { $0.runner.playmode = false; $0.runner.stepMode = true },
            .init(at: 1700) { $0.runner.stepPadPressed(x: 0, y: 0) },
            .init(at: 2600) { $0.runner.prepareStepForGuide(); $0.runner.playmode = true },
            Run.choose(1, at: 3000),
        ])
        try await run.finish()
        // The played step's song time is 2000, so its written 300 ms gap is what is left.
        #expect(run.cues(of: Self.second).last.map { abs($0.target - 3300) <= Self.tolerance } == true)
    }

    /// Choosing the chain early in the next run must not be taken for the answer to the stopped wait.
    @Test func stoppingForgetsTheKeptPlace() async throws {
        let run = try Run(Self.basic, actions: [
            .init(at: 2500) { $0.runner.stop(); $0.runner.launch() },
            Run.choose(1, at: 2500 + 1700),
        ])
        try await run.finish()
        #expect(run.cues.map(\.pad) == [Self.first, Self.first, Self.second])
        expect(run.cues[1], on: 2500 + 1200, off: 2500 + 2000, "the first chain's guide")
        expect(run.cues.last, on: 2500 + 1700, off: 2500 + 2300, "the second chain's guide")
    }
}

extension PlayUsageRecordTests {
    /// The same chain change through the play screen's own pause, leave and mode buttons.
    @MainActor
    struct GuideChainChangeScreenTests {
        typealias Pad = StepReturnAutoplayTests.Pad
        typealias GatedScreen = StepReturnAutoplayTests.GatedScreen

        private static let text = "d 2000\non 1 1\nd 300\nchain 2\non 2 2\nd 2000\n"
        private static let keySound = "1 1 1 a.wav\n2 2 2 a.wav\n"
        private static let grid = PlayUsageScenario.PackGrid(buttonX: 8, buttonY: 8, chain: 2)
        private static let first = Pad(x: 0, y: 0)
        private static let second = Pad(x: 1, y: 1)

        private static func run(
            _ body: (GatedScreen, _ origin: Int64, _ tick: (Int64) async throws -> Void) async throws -> Void
        ) async throws {
            try await PlayUsageScenario.run(keySound: keySound, autoPlay: text, grid: grid) { s in
                let screen = GatedScreen(s)
                try await s.loadReady()
                defer { screen.stop() }
                let origin = screen.clock.read()
                s.vm.switchPlayMode(.guidePlay)
                try await s.waitWhile { screen.ticks == 0 }
                try #require(screen.ticks > 0, "the run never passed")
                let tick: (Int64) async throws -> Void = { try await screen.tick(at: origin + $0) }
                for at: Int64 in [1200, 1500] { try await tick(at) }
                try await body(screen, origin, tick)
            }
        }

        private static func isAsked(_ screen: GatedScreen, forChain chain: Int) -> Bool {
            screen.s.vm.channelManager?.get(x: -1, y: PlayViewModel.chainIndexOffset + chain, channel: .guide) != nil
        }

        @Test func theLitGuideStaysThenTheChainIsAskedForThenItsNoteIsShown() async throws {
            try await Self.run { screen, origin, tick in
                for at: Int64 in [1500, 1999] {
                    try await tick(at)
                    #expect(screen.isGuided(Self.first), "the guide left before its time")
                    #expect(!Self.isAsked(screen, forChain: 1))
                }
                for at: Int64 in [2000, 2001] { try await tick(at) }
                #expect(!screen.isGuided(Self.first))
                #expect(Self.isAsked(screen, forChain: 1))
                try await tick(3000)
                screen.s.vm.selectChain(1)
                for at: Int64 in [3000, 3000, 3799] { try await tick(at) }
                #expect(screen.isGuided(Self.second))
                #expect(!screen.isGuided(Self.first))
                try await tick(3800)
                #expect(!screen.isGuided(Self.second))
                let recorder = try #require(screen.outputs)
                #expect(recorder.guides.map(\.pad) == [Self.first, Self.second])
                #expect(recorder.guides.map { $0.target - origin } == [2000, 3800])
                #expect(recorder.ends == 0)
            }
        }

        /// The pause button also lets the player step by hand; none played, the song place is kept.
        @Test func thePauseButtonKeepsTheNextChainsNotice() async throws {
            try await Self.run { screen, origin, tick in
                try await tick(1600)
                screen.s.vm.autoPlayPause()
                for at: Int64 in [1600, 2600] { try await tick(at) }
                try await screen.resume()
                for at: Int64 in [2600, 2999] { try await tick(at) }
                #expect(screen.isGuided(Self.first))
                for at: Int64 in [3000, 3001] { try await tick(at) }
                #expect(!screen.isGuided(Self.first))
                #expect(Self.isAsked(screen, forChain: 1))
                screen.s.vm.selectChain(1)
                for at: Int64 in [4000, 4000] { try await tick(at) }
                let recorder = try #require(screen.outputs)
                let last = try #require(recorder.guides.last)
                #expect(last.pad == Self.second)
                #expect(last.target - origin == 4800)
            }
        }

        /// Choosing step practice from the menu is a change of mode, so the wait starts over.
        @Test func choosingStepPracticeForgetsTheKeptPlace() async throws {
            try await Self.run { screen, origin, tick in
                for at: Int64 in [2000, 2001] { try await tick(at) }
                #expect(Self.isAsked(screen, forChain: 1))
                screen.s.vm.switchPlayMode(.stepPractice)
                try await tick(2500)
                screen.s.vm.switchPlayMode(.guidePlay)
                try await tick(2500)
                #expect(Self.isAsked(screen, forChain: 1))
                screen.s.vm.selectChain(1)
                for at: Int64 in [3000, 3000] { try await tick(at) }
                let last = try #require(screen.outputs?.guides.last)
                #expect(last.pad == Self.second)
                #expect(abs(last.target - origin - 3300) <= 2)
            }
        }

        @Test func leavingAfterTheChoiceShowsOnlyTheNextChainsNoteAgain() async throws {
            try await Self.run { screen, origin, tick in
                for at: Int64 in [2000, 2001, 3000] { try await tick(at) }
                screen.s.vm.selectChain(1)
                for at: Int64 in [3000, 3000, 3100] { try await tick(at) }
                #expect(screen.isGuided(Self.second))
                let before = try #require(screen.outputs).guides.count
                screen.s.vm.onPause()
                for at: Int64 in [3100, 4100] { try await tick(at) }
                screen.s.vm.onResume()
                try await tick(4100)
                try await screen.resume()
                try await tick(4100)
                #expect(!screen.isGuided(Self.first))
                #expect(screen.isGuided(Self.second))
                let again = try #require(screen.outputs).guides.dropFirst(before)
                #expect(again.map(\.pad) == [Self.second])
                #expect(again.map { $0.target - origin } == [4800])
                #expect(!Self.isAsked(screen, forChain: 0))
            }
        }
    }
}
#endif
