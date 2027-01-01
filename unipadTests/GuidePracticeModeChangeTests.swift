#if canImport(UIKit)
import Foundation
import Testing
@testable import unipad

extension PlayUsageRecordTests {
    /// Switching into the guide, pausing it in its last wait, and pausing it before the app leaves.
    /// The screen, the pack and the sound engine are the real ones; each runner pass is released by
    /// the test on a clock only the test moves. Times are song times: milliseconds after the start.
    @MainActor
    struct GuidePracticeModeChangeTests {
        typealias Pad = StepReturnAutoplayTests.Pad
        typealias GatedScreen = StepReturnAutoplayTests.GatedScreen

        private static let keySound = "1 1 1 a.wav\n1 1 2 a.wav\n1 2 1 a.wav\n1 2 2 a.wav\n"
        private static let grid = PlayUsageScenario.PackGrid(buttonX: 2, buttonY: 2, chain: 1)

        /// Starts `mode` on a song clock at 0 and waits for the run's first pass.
        private static func start(_ mode: PlayMode, on screen: GatedScreen) async throws -> (Int64) async throws -> Void {
            let origin = screen.clock.read()
            screen.s.vm.switchPlayMode(mode)
            try await screen.s.waitWhile { screen.ticks == 0 }
            try #require(screen.ticks > 0, "the run never passed")
            return { songMs in try await screen.tick(at: origin + songMs) }
        }

        @Test func slowStepInputAfterAWormholeKeepsThePlayedNote() async throws {
            let text = "on 1 1\nd 1\nt 1 2\nd 199\non 1 3\nd 1000\n"
            let mapping = "1 1 1 a.wav 1 2\n1 1 2 a.wav\n2 1 3 a.wav\n"
            try await PlayUsageScenario.run(keySound: mapping, autoPlay: text,
                                            grid: .init(buttonX: 8, buttonY: 8, chain: 2)) { s in
                let screen = GatedScreen(s)
                try await s.loadReady()
                defer { screen.stop() }
                let tick = try await Self.start(.stepPractice, on: screen)
                try #require(screen.isGuided(Pad(x: 0, y: 0)))
                try #require(screen.isGuided(Pad(x: 0, y: 1)))
                s.press(0, 0)
                s.release(0, 0)
                try await tick(50)
                try #require(!screen.isGuided(Pad(x: 0, y: 0)))
                // The real sound engine owns this wall-time move, even while the song waits.
                try await s.waitWhile { s.vm.chain.value != 1 }
                try #require(s.vm.chain.value == 1)
                try await tick(100)
                try await Task.sleep(for: .milliseconds(300))
                try await tick(400)
                s.vm.selectChain(0)
                try await tick(400)
                #expect(!screen.isGuided(Pad(x: 0, y: 0)), "the played wormhole input was guided again")
                #expect(screen.isGuided(Pad(x: 0, y: 1)))
                s.press(0, 1)
                s.release(0, 1)
                try await tick(450)
                s.vm.selectChain(1)
                try await tick(450)
                #expect(screen.isGuided(Pad(x: 0, y: 2)), "the next written group was not reached")
            }
        }

        /// Autoplay has played pad (1,1); the guide that starts now begins at the next line.
        @Test func theGuideStartsAtTheNextUnplayedLine() async throws {
            let text = "o 1 1\nf 1 1\nd 1000\no 1 2\nf 1 2\nd 1000\no 2 1\nf 2 1\nd 1000\n"
            try await PlayUsageScenario.run(keySound: Self.keySound, autoPlay: text, grid: Self.grid) { s in
                let screen = GatedScreen(s)
                try await s.loadReady()
                defer { screen.stop() }
                let origin = screen.clock.read()
                let tick = try await Self.start(.autoPlay, on: screen)
                let recorder = try #require(screen.outputs)
                try #require(recorder.inputs.map(\.pad) == [Pad(x: 0, y: 0)], "autoplay did not play the first pad")
                try await tick(300)
                s.vm.switchPlayMode(.guidePlay)
                try #require(s.vm.playMode == .guidePlay)
                for at: Int64 in [300, 1000, 2000] { try await tick(at) }
                #expect(recorder.guides.map(\.pad) == [Pad(x: 0, y: 1), Pad(x: 1, y: 0)],
                        "a pad autoplay already played is guided again")
                #expect(recorder.guides.map { $0.target - origin } == [1000, 2000])
            }
        }

        /// Pausing during the song's final wait keeps what is left of it; the guide ends only after
        /// that remainder has passed once Play is pressed again. Most packs follow the final wait
        /// with off lines, which the run has not read yet while it waits.
        @Test(arguments: [
            (text: "o 1 1\nf 1 1\nd 1000\n", progressInTheWait: 3),
            (text: "o 1 1\nd 1000\nf 1 1\n", progressInTheWait: 2),
            (text: "o 1 1\no 1 2\nd 1000\nf 1 1\nf 1 2\n", progressInTheWait: 3),
        ])
        func pausingTheLastWaitKeepsItsRemainder(text: String, progressInTheWait: Int) async throws {
            try await PlayUsageScenario.run(keySound: Self.keySound, autoPlay: text, grid: Self.grid) { s in
                let screen = GatedScreen(s)
                try await s.loadReady()
                defer { screen.stop() }
                let runner = try #require(s.vm.autoPlayRunner)
                let tick = try await Self.start(.guidePlay, on: screen)
                let recorder = try #require(screen.outputs)
                try await tick(400)
                try #require(runner.progress == progressInTheWait, "the final wait was not reached")
                s.vm.autoPlayPause()
                try await tick(400)
                let redraws = recorder.guideRemovals
                for _ in 0..<50 { try await tick(400) }
                #expect(recorder.guideRemovals == redraws, "the paused last wait redraws the guides on every pass")
                try await tick(5000)
                #expect(recorder.ends == 0, "pausing the last wait ended the guide")
                #expect(runner.active)
                guard runner.active else { return }
                try await screen.resume()
                try #require(s.vm.playMode == .guidePlay)
                try await tick(5000)
                try await tick(5599)
                #expect(recorder.ends == 0, "the guide ended before the remaining 600 ms")
                try await tick(5600)
                #expect(recorder.ends == 1, "the guide did not end after the remaining wait")
                #expect(!runner.active)
            }
        }

        /// Pause the guide, leave the app and come back, then press Play once: the screen is in the
        /// same state as pressing Play once without leaving.
        @Test(arguments: [false, true])
        func playAfterAPausedGuideAndAnAppReturn(leaveTheApp: Bool) async throws {
            let text = "d 1000\no 1 1\nf 1 1\nd 1000\no 1 2\nf 1 2\nd 1000\n"
            try await PlayUsageScenario.run(keySound: Self.keySound, autoPlay: text, grid: Self.grid) { s in
                let screen = GatedScreen(s)
                try await s.loadReady()
                defer { screen.stop() }
                let runner = try #require(s.vm.autoPlayRunner)
                let origin = screen.clock.read()
                let tick = try await Self.start(.guidePlay, on: screen)
                let recorder = try #require(screen.outputs)
                try await tick(500)
                try #require(recorder.guides.map(\.pad) == [Pad(x: 0, y: 0)], "the first guide did not show")
                s.vm.autoPlayPause()
                try await tick(500)
                #expect(s.vm.playMode == .stepPractice)
                if leaveTheApp {
                    s.vm.onPause()
                    try await tick(500)
                    try await tick(3500)
                    s.vm.onResume()
                }
                try await tick(3500)
                let before = recorder.guides.count
                try await screen.resume()
                try await tick(3500)
                #expect(s.vm.playMode == .guidePlay)
                #expect(s.vm.isAutoPlayPlaying)
                #expect(runner.playmode && runner.practiceGuide && !runner.stepMode)
                for at: Int64 in [4000, 5000] { try await tick(at) }
                let resumed = recorder.guides.dropFirst(before)
                // The note paused before its time keeps its place: 500 ms after Play, then the next.
                #expect(resumed.map(\.pad) == [Pad(x: 0, y: 0), Pad(x: 0, y: 1)])
                #expect(resumed.map { $0.target - origin } == [4000, 5000])
                #expect(recorder.inputs.isEmpty)
            }
        }

        /// A guide draws a shrinking dark square from `padGuideTargets` over its light. Each way of
        /// removing every guide takes the squares with it, and the next guide brings both back.
        enum GuideRemoval: String, CaseIterable, Sendable {
            case pause, seekBack, seekForward, autoPlay, noMode, leaveTheApp, soundOutputLost
        }

        @Test(arguments: GuideRemoval.allCases)
        func removingTheGuidesRemovesTheirCountdowns(_ removal: GuideRemoval) async throws {
            // Seeking moves 40 lines, so the third note stands more than 40 lines after the start.
            let text = "d 300\no 1 1\nd 100\no 1 2\n" + String(repeating: "d 100\n", count: 40) + "o 2 1\nd 1000\n"
            try await PlayUsageScenario.run(keySound: Self.keySound, autoPlay: text, grid: Self.grid) { s in
                let screen = GatedScreen(s)
                try await s.loadReady()
                defer { screen.stop() }
                @MainActor func countdowns() -> Set<Pad> {
                    Set((0..<2).flatMap { x in (0..<2).map { Pad(x: x, y: $0) } }.filter { s.vm.padGuideTargets[$0.x][$0.y] > 0 })
                }
                let both: Set = [Pad(x: 0, y: 0), Pad(x: 0, y: 1)]
                let tick = try await Self.start(.guidePlay, on: screen)
                try await tick(100)
                try #require(countdowns() == both, "the guide did not show the first two pads")

                switch removal {
                case .pause:
                    s.vm.autoPlayPause()
                    try await tick(100)
                    // The paused guide offers its first pad as a step, which has no countdown.
                    #expect(screen.isGuided(Pad(x: 0, y: 0)))
                    #expect(!screen.isGuided(Pad(x: 0, y: 1)))
                case .seekBack: s.vm.autoPlayPrev()
                case .seekForward: s.vm.autoPlayNext()
                case .autoPlay:
                    s.vm.switchPlayMode(.autoPlay)
                    try await tick(100)
                case .noMode: s.vm.switchPlayMode(.none)
                case .leaveTheApp: s.vm.onPause()
                case .soundOutputLost: try #require(s.vm.soundEngine).onOutputRecovery?(false)
                }
                #expect(countdowns().isEmpty, "a countdown stayed on a pad whose guide is gone")

                switch removal {
                case .pause: try await screen.resume()
                case .seekBack, .seekForward: break
                case .autoPlay, .noMode: s.vm.switchPlayMode(.guidePlay)
                case .leaveTheApp:
                    s.vm.onResume()
                    try await screen.resume()
                case .soundOutputLost:
                    try #require(s.vm.soundEngine).onOutputRecovery?(true)
                    s.vm.switchPlayMode(.guidePlay)
                }
                for _ in 0..<3 { try await tick(100) }
                let guided = removal == .seekForward ? [Pad(x: 1, y: 0)] : both
                #expect(countdowns() == guided, "the guide did not come back with its countdown")
                for pad in guided { #expect(screen.isGuided(pad)) }
            }
        }
    }
}
#endif
