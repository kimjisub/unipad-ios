import Foundation
import Testing
@testable import unipad

extension PlayUsageRecordTests {
    /// What the play screen tells the review request: how a performance started, ran and was left.
    @MainActor
    @Suite(.serialized)
    struct ReviewRequestPlayTests {
        private func run(_ f: ReviewRequestFixture, _ body: (PlayUsageScenario) async throws -> Void) async throws {
            try await PlayUsageScenario.run(reviewRequests: f.coordinator, body)
        }

        @Test func aPersonsPerformanceLeftFromTheMenuCounts() async throws {
            let f = ReviewRequestFixture()
            try await run(f) { s in
                try await s.loadReady()
                #expect(f.store.history.hasUnfinishedPlay)
                s.press(); s.release()
                f.uptime += 121
                s.vm.leftByPerson()
                s.vm.leftByPerson()
                s.vm.cleanup()
                #expect(f.successDays.count == 1)
                #expect(!f.store.history.hasUnfinishedPlay)
                #expect(s.sink.events.map(\.name) == ["pack_load", "play_start", "play_first_input", "play_end"],
                        "the usage events changed")
            }
        }

        /// The controller's quit key asks for the screen to close as a person's choice.
        @Test func aControllerPerformanceLeftWithItsQuitKeyCounts() async throws {
            let f = ReviewRequestFixture()
            try await run(f) { s in
                try await s.loadReady()
                try await s.midi(cmd: 9, note: 81, velocity: 100)
                try await s.midi(cmd: 9, note: 81, velocity: 0)
                f.uptime += 121
                s.vm.toggleOptionWindow(true)
                s.vm.handleFunctionKeyTouch(f: 7, upDown: true)
                #expect(s.vm.quitRequested)
                #expect(s.vm.quitIsByPerson)
                s.vm.leftByPerson()
                #expect(f.successDays.count == 1)
            }
        }

        @Test func aScreenThatOnlyGoesAwayDoesNotCount() async throws {
            let f = ReviewRequestFixture()
            try await run(f) { s in
                try await s.loadReady()
                s.press()
                f.uptime += 600
                s.vm.cleanup()
                s.vm.leftByPerson()
                #expect(f.successDays.isEmpty)
                #expect(!f.store.history.hasUnfinishedPlay)
            }
        }

        @Test func autoplayLeavesItOutFromTheMomentItIsTurnedOn() async throws {
            for pressesFirst in [true, false] {
                let f = ReviewRequestFixture()
                try await run(f) { s in
                    try await s.loadReady()
                    if pressesFirst { s.press(); s.release() }
                    s.vm.switchPlayMode(.autoPlay)
                    s.vm.switchPlayMode(.none)
                    s.press(); s.release()
                    f.uptime += 600
                    s.vm.leftByPerson()
                    #expect(f.successDays.isEmpty, "pressed first: \(pressesFirst)")
                }
            }
        }

        @Test(arguments: [PlayMode.guidePlay, .stepPractice])
        func practiceIsAPersonsPerformance(mode: PlayMode) async throws {
            let f = ReviewRequestFixture()
            try await run(f) { s in
                try await s.loadReady()
                s.vm.switchPlayMode(mode)
                s.press(); s.release()
                f.uptime += 121
                s.vm.leftByPerson()
                #expect(f.successDays.count == 1)
            }
        }

        @Test func timeInAnotherAppAndUnderAnotherScreenDoesNotCount() async throws {
            let f = ReviewRequestFixture()
            try await run(f) { s in
                try await s.loadReady()
                s.press(); s.release()
                f.uptime += 40
                s.vm.onPause()
                f.uptime += 600
                s.vm.onResume()
                f.uptime += 40
                s.vm.screenCovered()
                f.uptime += 600
                // The app goes away and comes back while the device screen is on top.
                s.vm.onPause()
                s.vm.onResume()
                f.uptime += 600
                s.vm.screenShown()
                f.uptime += 40
                s.vm.leftByPerson()
                #expect(f.successDays.isEmpty, "120 s in front were counted as more")
            }
        }

        @Test func aPackThatCannotBeOpenedExcludesTheDay() async throws {
            let f = ReviewRequestFixture()
            f.play()
            try await run(f) { s in
                try s.removePackFile("info")
                try await s.load()
                #expect(s.vm.unipackLoadError != nil)
                #expect(f.successDays.isEmpty)
                f.play()
                #expect(f.successDays.isEmpty)
            }
        }

        @Test func soundsThatCannotBePreparedExcludeTheDayAndCloseAsAFailure() async throws {
            let f = ReviewRequestFixture()
            f.play()
            let vm = PlayViewModel(usageAnalytics: UsageAnalytics(sink: UsageAnalyticsTests.RecordingAnalytics()),
                                   reviewRequests: f.coordinator)
            vm.onSoundLoadingFailed()
            #expect(vm.quitRequested)
            #expect(!vm.quitIsByPerson)
            #expect(f.successDays.isEmpty)
            vm.cleanup()
        }

        @Test func allSoundsFailingExcludesTheDay() async throws {
            let f = ReviewRequestFixture()
            f.play()
            let vm = PlayViewModel(usageAnalytics: UsageAnalytics(sink: UsageAnalyticsTests.RecordingAnalytics()),
                                   reviewRequests: f.coordinator)
            var report = SoundLoadReport()
            report.failed(URL(fileURLWithPath: "/a.wav"), .undecodable)
            vm.onSoundLoadingComplete(report)
            #expect(f.successDays.isEmpty)
            vm.cleanup()
        }

        /// One file that cannot be prepared is not a failed pack: the day and its earlier success stay.
        @Test func aPackWithSomeSoundsFailingStillCounts() async throws {
            let f = ReviewRequestFixture()
            f.play()
            try await PlayUsageScenario.run(keySound: "1 1 1 a.wav\n1 1 2 broken.wav\n", reviewRequests: f.coordinator) { s in
                try Data("not audio".utf8).write(to: s.packFile("sounds/broken.wav"))
                try await s.loadReady()
                try #require(s.vm.preparationNotice.preparation.report.entries.count == 1)
                #expect(f.successDays.count == 1)
                s.press(); s.release()
                f.uptime += 121
                s.vm.leftByPerson()
                s.vm.cleanup()
                #expect(f.successDays.count == 1)
                #expect(!f.store.history.hasUnfinishedPlay)
            }
        }

        @Test func aLoadThatThrewExcludesTheDayUnlessItWasCalledOff() async throws {
            for (error, days) in [(CocoaError(.fileReadCorruptFile) as any Error, 0), (CancellationError(), 1)] {
                let f = ReviewRequestFixture()
                f.play()
                let vm = PlayViewModel(usageAnalytics: UsageAnalytics(sink: UsageAnalyticsTests.RecordingAnalytics()),
                                       reviewRequests: f.coordinator)
                vm.onLoadFailed(error)
                #expect(f.successDays.count == days)
                vm.cleanup()
            }
        }

        /// A closed screen's late failure report must not touch the day.
        @Test func aFailureReportedAfterTheScreenClosedIsIgnored() async throws {
            let f = ReviewRequestFixture()
            f.play()
            let vm = PlayViewModel(usageAnalytics: UsageAnalytics(sink: UsageAnalyticsTests.RecordingAnalytics()),
                                   reviewRequests: f.coordinator)
            vm.cleanup()
            vm.onSoundLoadingFailed()
            #expect(f.successDays.count == 1)
        }
    }
}
