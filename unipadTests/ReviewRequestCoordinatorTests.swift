import Foundation
import UIKit
import Testing
@testable import unipad

/// When the App Store review request is made, against a clock, store, remote value and request the
/// test controls. The play screen's side is in `ReviewRequestPlayTests`.
@MainActor
struct ReviewRequestCoordinatorTests {
    // MARK: - What counts as a success

    @Test(arguments: [(119, 0), (120, 0), (120.001, 1), (121, 1)])
    func onlyMoreThanTwoMinutesCounts(seconds: TimeInterval, days: Int) {
        let f = ReviewRequestFixture()
        f.play(for: seconds)
        #expect(f.successDays.count == days)
    }

    @Test(arguments: [PlayTrigger.pad(.screen), .pad(.midi)])
    func theScreenAndAControllerCountTheSame(trigger: PlayTrigger) async {
        let f = ReviewRequestFixture()
        f.play(for: 120, trigger: trigger)
        #expect(f.successDays.isEmpty)
        for _ in 0..<3 {
            f.play(for: 121, trigger: trigger)
            f.nextDay()
        }
        #expect(f.successDays.count == 3)
    }

    @Test func stayingWithoutAPressDoesNotCount() {
        let f = ReviewRequestFixture()
        let session = f.coordinator.makePlaySession()
        session.opened()
        session.ready()
        f.uptime += 600
        session.quitByPerson()
        session.closed()
        #expect(f.successDays.isEmpty)
    }

    @Test func aPressBeforeThePackIsReadyDoesNotStartIt() {
        let f = ReviewRequestFixture()
        let session = f.coordinator.makePlaySession()
        session.opened()
        session.triggered(.pad(.screen))
        session.ready()
        f.uptime += 600
        session.quitByPerson()
        #expect(f.successDays.isEmpty)
    }

    enum AutoPlayUse: CaseIterable { case only, thenPresses, afterAPress, modeBeforeAPress, modeAfterAPress }

    @Test(arguments: AutoPlayUse.allCases)
    func anyAutoplayLeavesThePerformanceOut(use: AutoPlayUse) {
        let f = ReviewRequestFixture()
        f.playOnDays(2)
        f.nextDay()
        let session = f.coordinator.makePlaySession()
        session.opened()
        session.ready()
        switch use {
        case .only: session.triggered(.autoplay)
        case .thenPresses: session.triggered(.autoplay); session.triggered(.pad(.screen))
        case .afterAPress: session.triggered(.pad(.screen)); f.uptime += 200; session.triggered(.autoplay)
        case .modeBeforeAPress: session.autoPlayTurnedOn(); session.triggered(.pad(.midi))
        case .modeAfterAPress: session.triggered(.pad(.midi)); f.uptime += 200; session.autoPlayTurnedOn()
        }
        f.uptime += 200
        session.quitByPerson()
        session.closed()
        #expect(f.successDays.count == 2)
        #expect(f.coordinator.chance == .none)
    }

    @Test func leavingWithoutTheQuitControlDoesNotCount() {
        let f = ReviewRequestFixture()
        let session = f.coordinator.makePlaySession()
        session.opened()
        session.ready()
        session.triggered(.pad(.screen))
        f.uptime += 600
        session.closed()
        session.quitByPerson()
        #expect(f.successDays.isEmpty)
        #expect(!f.store.history.hasUnfinishedPlay)
    }

    @Test func timeAwayIsLeftOutAndTimeInFrontAddsUp() {
        for (afterReturn, days) in [(60.0, 0), (61.0, 1)] {
            let f = ReviewRequestFixture()
            let session = f.coordinator.makePlaySession()
            session.opened()
            session.ready()
            session.triggered(.pad(.screen))
            f.uptime += 60
            session.setInFront(false)
            f.uptime += 3_600
            session.setInFront(true)
            #expect(f.coordinator.chance == .none, "coming back gave a chance")
            f.uptime += afterReturn
            session.quitByPerson()
            session.closed()
            #expect(f.successDays.count == days, "\(afterReturn) s after the return")
        }
    }

    @Test func timeAwayBeforeTheFirstPressStartsNothing() {
        let f = ReviewRequestFixture()
        let session = f.coordinator.makePlaySession()
        session.opened()
        session.ready()
        session.setInFront(false)
        f.uptime += 600
        session.setInFront(true)
        session.triggered(.pad(.screen))
        f.uptime += 120
        session.quitByPerson()
        #expect(f.successDays.isEmpty)
    }

    // MARK: - Days

    @Test func threeOnOneDayAreOneDay() {
        let f = ReviewRequestFixture()
        f.play(); f.play(); f.play()
        #expect(f.successDays == [20_261_201])
        #expect(f.coordinator.chance == .none)
    }

    @Test func theThirdDayGivesTheFirstChanceAndDaysNeedNotFollowEachOther() {
        let f = ReviewRequestFixture()
        f.play()
        f.nextDay(3)
        f.play()
        #expect(f.coordinator.chance == .none)
        f.nextDay(9)
        f.play()
        #expect(f.successDays == [20_261_201, 20_261_204, 20_261_213])
        #expect(f.coordinator.chance == .returning)
    }

    @Test func daysSurviveARelaunchAndAnUpdate() async {
        let f = ReviewRequestFixture()
        f.playOnDays(2)
        f.launch(version: "4.5")
        #expect(f.successDays.count == 2)
        f.nextDay()
        f.play()
        await f.restOnList()
        #expect(f.requests == 1)
        #expect(f.store.history.lastRequest?.version == "4.5")
    }

    @Test func aClockThatWentBackAddsNoDayAndAsksNothing() {
        let f = ReviewRequestFixture()
        f.playOnDays(2)
        f.now -= 5 * ReviewRequestFixture.day
        f.turnOn()
        f.play()
        #expect(f.successDays == [20_261_201, 20_261_202])
        f.now += 5 * ReviewRequestFixture.day
        f.nextDay()
        f.play()
        #expect(f.coordinator.chance == .returning)
        f.now -= 2 * ReviewRequestFixture.day
        f.turnOn()
        f.play()
        #expect(f.coordinator.chance == .none)
        #expect(f.successDays == [20_261_201, 20_261_202, 20_261_203])
    }

    @Test func thePlayCountsForTheDayItEndsOn() {
        let f = ReviewRequestFixture()
        f.now += 12 * 3_600 - 60 // 23:59
        let session = f.coordinator.makePlaySession()
        session.opened()
        session.ready()
        session.triggered(.pad(.screen))
        f.now += 180
        f.uptime += 180
        session.quitByPerson()
        session.closed()
        f.play()
        #expect(f.successDays == [20_261_202])
    }

    @Test func theDayTheTimeZoneChangesCountsNothingAndAsksNothing() {
        let f = ReviewRequestFixture()
        f.playOnDays(2)
        // 23:00 in Seoul is already the next day in Auckland.
        f.now += 11 * 3_600
        f.turnOn()
        f.timeZone = TimeZone(identifier: "Pacific/Auckland")!
        f.play()
        #expect(f.successDays == [20_261_201, 20_261_202], "a day was counted twice")
        #expect(f.coordinator.chance == .none)
        f.launch()
        f.play()
        #expect(f.successDays.count == 2, "a relaunch forgot the change")
        f.nextDay()
        f.play()
        #expect(f.successDays.count == 3)
        #expect(f.coordinator.chance == .returning)
    }

    @Test func aTimeZoneChangedWhileWaitingStopsTheRequestAndKeepsTheDays() async {
        let f = ReviewRequestFixture()
        f.playOnDays(3)
        f.returnToList()
        await f.settle { f.rest.waits.count == 1 }
        f.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        f.coordinator.appBecameActive(isPlaying: false)
        f.rest.end()
        await f.settle { f.coordinator.chance == .none }
        #expect(f.requests == 0)
        #expect(f.successDays.count == 3)
    }

    /// The app stays in front, so nothing but the end of the wait sees the new time zone.
    @Test func aTimeZoneChangedWhileWaitingInFrontStopsTheRequest() async {
        let f = ReviewRequestFixture()
        f.playOnDays(3)
        f.returnToList()
        await f.settle { f.rest.waits.count == 1 }
        f.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        f.rest.end()
        await f.settle { f.coordinator.chance == .none }
        #expect(f.requests == 0)
        #expect(f.store.history.lastRequest == nil)
        #expect(f.store.history.timeZoneIdentifier == "Asia/Tokyo")
        #expect(f.successDays.count == 3)
        f.nextDay()
        f.play()
        await f.restOnList()
        #expect(f.requests == 1)
    }

    // MARK: - Failures and recovery

    @Test func aFailureTakesTheDaySuccessAndItsRequestAlsoAfterARelaunch() async {
        let f = ReviewRequestFixture()
        f.playOnDays(3)
        #expect(f.coordinator.chance == .returning)
        f.coordinator.packFailed()
        #expect(f.coordinator.chance == .none)
        #expect(f.successDays == [20_261_201, 20_261_202])
        f.launch()
        f.play()
        #expect(f.successDays.count == 2)
        await f.restOnList()
        #expect(f.requests == 0)
        f.nextDay()
        f.play()
        #expect(f.successDays == [20_261_201, 20_261_202, 20_261_204])
        await f.restOnList()
        #expect(f.requests == 1)
    }

    @Test func aFailureAfterTheThirdDayKeepsTheThreeDays() async {
        let f = ReviewRequestFixture()
        f.playOnDays(4)
        f.coordinator.packFailed()
        #expect(f.successDays == [20_261_201, 20_261_202, 20_261_203])
        f.play()
        #expect(f.coordinator.chance == .none)
        f.nextDay()
        f.play()
        await f.restOnList()
        #expect(f.requests == 1)
    }

    /// 23:58: 100 s with a moment away, then the sounds fail; after midnight a new try lasts 30 s.
    @Test(arguments: [false, true])
    func timeBeforeAFailureDoesNotCountForTheNextTry(awayAfterTheFailure: Bool) {
        let f = ReviewRequestFixture()
        f.now += 11 * 3_600 + 58 * 60
        f.turnOn()
        let session = f.coordinator.makePlaySession()
        session.opened()
        session.ready()
        session.triggered(.pad(.screen))
        f.uptime += 100
        if awayAfterTheFailure { session.failed() }
        session.setInFront(false)
        session.setInFront(true)
        if !awayAfterTheFailure { session.failed() }
        f.now += 3 * 60
        f.uptime += 3 * 60
        session.ready()
        session.triggered(.pad(.screen))
        f.uptime += 30
        session.quitByPerson()
        session.closed()
        #expect(f.successDays.isEmpty)
    }

    @Test func aFailureWhileWaitingStopsTheRequest() async {
        let f = ReviewRequestFixture()
        f.playOnDays(3)
        f.returnToList()
        await f.settle { f.rest.waits.count == 1 }
        f.coordinator.packFailed()
        f.rest.end()
        await f.settle()
        #expect(f.requests == 0)
    }

    @Test(arguments: [URLError(.notConnectedToInternet) as Error, CocoaError(.fileReadNoPermission),
                      UniPackImporter.ImportError.emptyZip, UniPackDownloader.DownloadError.httpError(statusCode: 500)])
    func aFailedDownloadOrImportIsAFailure(error: Error) {
        var failures = 0
        let usage = UsageAnalytics(sink: UsageAnalyticsTests.RecordingAnalytics(), onImportFailure: { failures += 1 })
        usage.packImportFailed(source: .store, error: error)
        #expect(failures == 1)
    }

    @Test(arguments: [CancellationError() as Error, URLError(.cancelled), CocoaError(.userCancelled),
                      UniPackDownloader.DownloadError.cancelled])
    func callingItOffIsNotAFailure(error: Error) {
        var failures = 0
        let usage = UsageAnalytics(sink: UsageAnalyticsTests.RecordingAnalytics(), onImportFailure: { failures += 1 })
        usage.packImportFailed(source: .file, error: error)
        #expect(failures == 0)
    }

    @Test(arguments: [true, false])
    func theDayOfARecoveryAsksNothing(afterCrash: Bool) async {
        let f = ReviewRequestFixture()
        f.playOnDays(2)
        f.nextDay()
        // The app ends on the list by a crash, or with the play screen open.
        if !afterCrash { f.coordinator.makePlaySession().opened() }
        f.launch(afterCrash: afterCrash)
        f.play()
        #expect(f.successDays.count == 2)
        f.launch()
        f.play()
        #expect(f.successDays.count == 2, "a relaunch forgot the recovery")
        await f.restOnList()
        #expect(f.requests == 0)
        f.nextDay()
        f.play()
        await f.restOnList()
        #expect(f.requests == 1)
    }

    @Test func aRecoveryKeepsASuccessCountedEarlierThatDay() {
        let f = ReviewRequestFixture()
        f.play()
        f.launch(afterCrash: true)
        #expect(f.successDays == [20_261_201])
    }

    @Test func aPlayScreenThatClosedLeavesNothingUnfinished() {
        let f = ReviewRequestFixture()
        let under = f.coordinator.makePlaySession()
        let top = f.coordinator.makePlaySession()
        under.opened(); under.opened()
        top.opened()
        top.closed(); top.closed()
        #expect(f.store.history.hasUnfinishedPlay, "the play screen underneath is still open")
        under.closed()
        #expect(!f.store.history.hasUnfinishedPlay)
        f.launch()
        f.play()
        #expect(f.successDays.count == 1)
    }

    // MARK: - On the list

    @Test func restingTwoSecondsAsksOnce() async {
        let f = ReviewRequestFixture()
        f.playOnDays(3)
        await f.restOnList()
        #expect(f.rest.waits == [.seconds(2)])
        #expect(f.requests == 1)
        // Shown, hidden by the system or closed: the app cannot tell, and nothing asks again.
        f.returnToList()
        await f.settle()
        f.play()
        await f.restOnList()
        f.nextDay()
        f.play()
        await f.restOnList()
        #expect(f.requests == 1)
    }

    @Test func theRequestIsStoredBeforeItIsMade() async {
        let f = ReviewRequestFixture()
        f.playOnDays(3)
        await f.restOnList()
        #expect(f.historyAtRequest?.lastRequest == .init(at: f.now, version: "4.4.1"))
        #expect(f.historyAtRequest?.successDays.isEmpty == true)
    }

    enum Interruption: CaseIterable {
        case touch, scroll, otherScreenOrAppAway, dialog, transfer, anotherPack
    }

    @Test(arguments: Interruption.allCases)
    func anythingDuringTheRestDropsTheChance(interruption: Interruption) async {
        let f = ReviewRequestFixture()
        f.playOnDays(3)
        f.returnToList()
        await f.settle { f.rest.waits.count == 1 }
        #expect(f.coordinator.chance == .resting)
        switch interruption {
        case .touch: f.coordinator.interacted()
        case .scroll: f.coordinator.listScrolled()
        case .otherScreenOrAppAway: f.coordinator.setBlocked(.app, true); f.coordinator.setBlocked(.app, false)
        case .dialog: f.coordinator.setBlocked(.list, true); f.coordinator.setBlocked(.list, false)
        case .transfer: await f.coordinator.transferring {}
        case .anotherPack: f.coordinator.playOpened(); f.coordinator.playClosed()
        }
        #expect(f.coordinator.chance == .none)
        f.rest.end()
        await f.settle()
        // Nothing resumes: not on the list, not on the next launch.
        f.returnToList()
        await f.settle()
        f.launch()
        f.returnToList()
        await f.settle()
        #expect(f.requests == 0)
        #expect(f.successDays.count == 3)
        // The next performance decides again.
        f.play()
        await f.restOnList()
        #expect(f.requests == 1)
    }

    @Test func touchingWhileThePlayScreenLeavesDropsTheChance() async {
        let f = ReviewRequestFixture()
        f.playOnDays(3)
        f.coordinator.interacted()
        await f.restOnList()
        #expect(f.requests == 0)
    }

    @Test func layingOutTheListWhileThePlayScreenLeavesIsNoScroll() async {
        let f = ReviewRequestFixture()
        f.playOnDays(3)
        f.coordinator.listScrolled()
        await f.restOnList()
        #expect(f.requests == 1)
    }

    @Test(arguments: [ReviewRequestCoordinator.Blocker.app, .list])
    func aListNotInViewStartsNoRest(blocker: ReviewRequestCoordinator.Blocker) async {
        let f = ReviewRequestFixture()
        f.coordinator.setBlocked(blocker, true)
        f.playOnDays(3)
        #expect(f.coordinator.chance == .returning)
        await f.restOnList()
        f.coordinator.setBlocked(blocker, false)
        await f.restOnList()
        #expect(f.requests == 0)
        #expect(f.rest.waits.isEmpty)
    }

    @Test func aDownloadGoingOnStartsNoRest() async {
        let f = ReviewRequestFixture()
        f.playOnDays(2)
        f.nextDay()
        let (finish, finished) = AsyncStream.makeStream(of: Void.self)
        let transfer = Task { await f.coordinator.transferring { for await _ in finish {} } }
        await f.settle()
        f.play()
        await f.restOnList()
        finished.finish()
        await transfer.value
        #expect(f.requests == 0)
    }

    @Test func nowhereToAskKeepsTheChanceForAnotherPerformance() async {
        let f = ReviewRequestFixture()
        f.playOnDays(3)
        f.canRequest = false
        await f.restOnList()
        #expect(f.requests == 0)
        #expect(f.store.history.lastRequest == nil)
        f.canRequest = true
        f.play()
        await f.restOnList()
        #expect(f.requests == 1)
    }

    // MARK: - Asking again

    /// The request was on 2026-12-03; `days` after it, three new days are complete.
    @Test(arguments: [
        (119, "4.5", false), (120, "4.5", true), (400, "4.5", true),
        (120, "4.4.1", false), (120, "4.4.1.0", false), (120, "4.4.0", false), (120, "4.10", true),
        (120, "4.5-beta", false), (120, "", false),
    ])
    func askingAgainNeedsTheIntervalAndANewerVersion(days: Int, version: String, asks: Bool) async {
        let f = ReviewRequestFixture()
        f.playOnDays(3)
        await f.restOnList()
        #expect(f.requests == 1)
        f.launch(version: version)
        f.nextDay(days - 2)
        f.play()
        f.nextDay(); f.play()
        f.nextDay(); f.play()
        #expect(f.successDays.count == 3)
        await f.restOnList()
        #expect(f.requests == (asks ? 2 : 1))
    }

    @Test func theLastSecondOfTheIntervalStillWaits() async {
        let f = ReviewRequestFixture()
        f.playOnDays(3)
        await f.restOnList()
        f.launch(version: "4.5")
        f.nextDay(118); f.play()
        f.nextDay(); f.play()
        f.nextDay()
        f.now -= 1
        f.play()
        await f.restOnList()
        #expect(f.requests == 1)
        f.now += 1
        f.play()
        await f.restOnList()
        #expect(f.requests == 2)
    }

    @Test func askingAgainNeedsThreeNewDays() async {
        let f = ReviewRequestFixture()
        f.playOnDays(3)
        await f.restOnList()
        f.play()
        #expect(f.successDays.isEmpty, "the day of the request counted again")
        f.launch(version: "4.5")
        f.nextDay(200); f.play()
        f.nextDay(); f.play()
        await f.restOnList()
        #expect(f.requests == 1)
    }

    /// Any part of the history that says the first request is not the first stays after going back.
    @Test func goingBackToAnOlderVersionDoesNotAskAgain() async {
        let f = ReviewRequestFixture(version: "4.5")
        f.playOnDays(3)
        await f.restOnList()
        f.launch(version: "4.4.1")
        f.nextDay(200); f.play()
        f.nextDay(); f.play()
        f.nextDay(); f.play()
        await f.restOnList()
        #expect(f.requests == 1)
    }

    @Test func aVersionThatCannotBeReadNeverAsks() async {
        let f = ReviewRequestFixture(version: "dev")
        f.playOnDays(3)
        await f.restOnList()
        #expect(f.requests == 0)
    }

    // MARK: - Remote value

    enum RemoteState: CaseIterable { case off, missingOrFailed, expired, receivedInTheFuture }

    private func set(_ state: RemoteState, _ f: ReviewRequestFixture) {
        switch state {
        case .off: f.remote.received = ReceivedSwitch(isOn: false, receivedAt: f.now)
        case .missingOrFailed: f.remote.received = nil
        case .expired: f.remote.received = ReceivedSwitch(isOn: true, receivedAt: f.now - 86_401)
        case .receivedInTheFuture: f.remote.received = ReceivedSwitch(isOn: true, receivedAt: f.now + 1)
        }
    }

    @Test(arguments: RemoteState.allCases)
    func withoutAFreshOnValueThereIsNoChance(state: RemoteState) async {
        let f = ReviewRequestFixture()
        f.playOnDays(2)
        f.nextDay()
        set(state, f)
        f.play()
        #expect(f.coordinator.chance == .none)
        await f.restOnList()
        #expect(f.requests == 0)
        #expect(f.rest.waits.isEmpty)
        #expect(f.analytics.events.isEmpty)
        #expect(f.successDays.count == 3, "the days themselves are kept")
    }

    @Test(arguments: RemoteState.allCases)
    func aValueThatStopsBeingOnDuringTheRestDropsTheChance(state: RemoteState) async {
        let f = ReviewRequestFixture()
        f.playOnDays(3)
        f.returnToList()
        await f.settle { f.rest.waits.count == 1 }
        set(state, f)
        f.rest.end()
        await f.settle { f.coordinator.chance == .none }
        #expect(f.requests == 0)
        #expect(f.store.history.lastRequest == nil)
        f.turnOn()
        await f.restOnList()
        #expect(f.requests == 0, "the dropped chance came back")
    }

    @Test func theLastMomentOfTheLifetimeIsStillOn() async {
        let f = ReviewRequestFixture()
        f.playOnDays(3)
        f.remote.received = ReceivedSwitch(isOn: true, receivedAt: f.now - 86_400)
        await f.restOnList()
        #expect(f.requests == 1)
    }

    @Test func comingToTheFrontRefreshesUnlessPlaying() async {
        let f = ReviewRequestFixture()
        f.coordinator.appBecameActive(isPlaying: true)
        await f.settle()
        #expect(f.remote.refreshes == 0)
        f.coordinator.appBecameActive(isPlaying: false)
        await f.settle { f.remote.refreshes > 0 }
        #expect(f.remote.refreshes == 1)
    }

    // MARK: - Text size

    /// At the largest sizes the system's prompt can have its buttons off the screen and no other way
    /// to close it, so an accessibility size gives no chance; the days still count.
    @Test func anAccessibilityTextSizeAsksNothingAndKeepsTheDays() async {
        let f = ReviewRequestFixture()
        f.accessibilityText = true
        f.playOnDays(3)
        #expect(f.coordinator.chance == .none)
        await f.restOnList()
        #expect(f.requests == 0)
        #expect(f.rest.waits.isEmpty)
        #expect(f.analytics.events.isEmpty)
        #expect(f.store.history.lastRequest == nil)
        #expect(f.successDays.count == 3)
        // Back at a smaller size, the next successful performance asks as usual.
        f.accessibilityText = false
        f.nextDay()
        f.play()
        await f.restOnList()
        #expect(f.requests == 1)
    }

    @Test func anAccessibilityTextSizeSetDuringTheRestStopsTheRequest() async {
        let f = ReviewRequestFixture()
        f.playOnDays(3)
        f.returnToList()
        await f.settle { f.rest.waits.count == 1 }
        f.accessibilityText = true
        f.rest.end()
        await f.settle { f.coordinator.chance == .none }
        #expect(f.requests == 0)
        #expect(f.store.history.lastRequest == nil)
        #expect(f.analytics.events.isEmpty)
    }

    /// Every size the app draws smaller than set is a size that never asks, and no size it draws as set does.
    @Test(arguments: [
        UIContentSizeCategory.extraSmall, .small, .medium, .large, .extraLarge, .extraExtraLarge,
        .extraExtraExtraLarge, .accessibilityMedium, .accessibilityLarge, .accessibilityExtraLarge,
        .accessibilityExtraExtraLarge, .accessibilityExtraExtraExtraLarge,
    ])
    func theSizesThatNeverAskAreTheSizesTheAppCaps(size: UIContentSizeCategory) {
        #expect(size.isAccessibilityCategory == (TextSizeCap.override(for: size) != nil))
    }

    // MARK: - Storage and analytics

    @Test func aRequestThatCannotBeStoredIsNotMade() async {
        let f = ReviewRequestFixture()
        f.playOnDays(3)
        f.returnToList()
        await f.settle { f.rest.waits.count == 1 }
        f.store.saveFails = true
        f.rest.end()
        await f.settle { f.coordinator.chance == .none }
        #expect(f.requests == 0)
        f.store.saveFails = false
        f.play()
        await f.restOnList()
        #expect(f.requests == 0, "nothing is asked for the rest of this run")
        f.launch()
        f.play()
        await f.restOnList()
        #expect(f.requests == 1)
    }

    @Test func aDayThatCannotBeStoredGivesNoChance() {
        let f = ReviewRequestFixture()
        f.playOnDays(2)
        f.nextDay()
        f.store.saveFails = true
        f.play()
        #expect(f.coordinator.chance == .none)
    }

    @Test func aFailureThatCannotBeStoredStillStopsThisRun() async {
        let f = ReviewRequestFixture()
        f.playOnDays(3)
        f.store.saveFails = true
        f.coordinator.packFailed()
        f.store.saveFails = false
        f.play()
        await f.restOnList()
        #expect(f.requests == 0)
    }

    /// Opening and closing the play screen does not wait for the disk; only the request does.
    @Test func onlyTheRequestWaitsForItsSave() async {
        let f = ReviewRequestFixture()
        f.playOnDays(3)
        #expect(f.store.saves > 0)
        #expect(f.store.durableSaves == 0)
        await f.restOnList()
        #expect(f.requests == 1)
        #expect(f.store.durableSaves == 1)
        #expect(f.historyAtRequest?.lastRequest != nil)
    }

    @Test func aHistoryThatCannotBeReadIsNeitherUsedNorReplaced() async {
        let f = ReviewRequestFixture()
        f.store.loadFails = true
        let saves = f.store.saves
        f.playOnDays(3)
        await f.restOnList()
        #expect(f.requests == 0)
        #expect(f.store.saves == saves)
    }

    @Test func aDoubledEndCountsAndAsksOnce() async {
        let f = ReviewRequestFixture()
        f.playOnDays(2)
        f.nextDay()
        let session = f.coordinator.makePlaySession()
        session.opened()
        session.ready()
        session.triggered(.pad(.screen))
        f.uptime += 121
        session.quitByPerson(); session.quitByPerson()
        session.closed(); session.closed()
        f.returnToList(); f.returnToList()
        await f.settle { f.rest.waits.count == 1 }
        f.rest.end()
        await f.settle { f.coordinator.chance == .none }
        #expect(f.rest.waits.count == 1)
        #expect(f.requests == 1)
        #expect(f.analytics.events.count == 1)
    }

    /// The analytics service gives no answer, so a lost event cannot lead to another request.
    @Test func theRequestIsRecordedByNameOnly() async {
        let f = ReviewRequestFixture()
        f.playOnDays(3)
        #expect(f.analytics.events.isEmpty)
        await f.restOnList()
        #expect(f.analytics.events.map(\.name) == ["review_request"])
        #expect(f.analytics.events.first?.parameters.isEmpty == true)
        #expect(f.store.history.lastRequest != nil)
    }

    // MARK: - iPad, Mac and unit tests

    @Test func withoutDependenciesNothingHappens() async {
        let coordinator = ReviewRequestCoordinator(nil)
        coordinator.appLaunched(afterCrash: true)
        for _ in 0..<3 {
            let session = coordinator.makePlaySession()
            session.opened(); session.ready(); session.triggered(.pad(.screen))
            session.quitByPerson(); session.closed()
            #expect(coordinator.chance == .none)
        }
        coordinator.playScreenLeft()
        coordinator.appBecameActive(isPlaying: false)
        #expect(coordinator.chance == .none)
    }

    @Test func theAppUnderTestNeverAsks() {
        let shared = ReviewRequestCoordinator.shared
        let stored = UserDefaults.standard.object(forKey: PreferenceManager.Keys.reviewRequestHistory) as? Data
        shared.packFailed()
        shared.playOpened()
        shared.playClosed()
        #expect(UserDefaults.standard.object(forKey: PreferenceManager.Keys.reviewRequestHistory) as? Data == stored)
    }

    @Test(arguments: [
        (UIUserInterfaceIdiom.phone, false, true), (.phone, true, false),
        (.pad, false, false), (.pad, true, false), (.mac, false, false), (.vision, false, false),
    ])
    func onlyAniPhoneAsks(idiom: UIUserInterfaceIdiom, onMac: Bool, asks: Bool) {
        #expect(ReviewRequestCoordinator.isSupported(idiom: idiom, runsOnMac: onMac) == asks)
    }
}
