import Foundation
@testable import unipad

/// A coordinator on a clock, time zone, store, remote value and request the test controls.
@MainActor
final class ReviewRequestFixture {
    final class Store: ReviewRequestHistoryStore {
        struct Failure: Error {}

        var history = ReviewRequestHistory()
        var loadFails = false
        var saveFails = false
        private(set) var saves = 0
        private(set) var durableSaves = 0

        func load() throws -> ReviewRequestHistory {
            if loadFails { throw Failure() }
            return history
        }

        func save(_ history: ReviewRequestHistory, durably: Bool) throws {
            if saveFails { throw Failure() }
            saves += 1
            if durably { durableSaves += 1 }
            self.history = history
        }
    }

    final class Remote: RemoteConfigServiceProtocol, @unchecked Sendable {
        var received: ReceivedSwitch?
        var refreshes = 0

        func configureForAppLaunch() async {}
        func refresh() async { refreshes += 1 }
        func getString(_ key: String) -> String { "" }
        func receivedSwitch(_ key: String) -> ReceivedSwitch? {
            key == "ios_review_request_enabled" ? received : nil
        }
    }

    /// The two seconds on the list, which end only when the test says so.
    final class Rest {
        private(set) var waits: [Duration] = []
        private var ends: [CheckedContinuation<Void, any Error>] = []

        func sleep(_ duration: Duration) async throws {
            waits.append(duration)
            try await withCheckedThrowingContinuation { ends.append($0) }
        }

        func end() {
            ends.forEach { $0.resume() }
            ends = []
        }
    }

    static let seoul = TimeZone(identifier: "Asia/Seoul")!
    /// 2026-12-01 12:00 in Seoul.
    static let firstNoon = Date(timeIntervalSince1970: 1_796_094_000)
    static let day: TimeInterval = 86_400

    let store: Store
    let remote = Remote()
    let rest = Rest()
    let analytics = UsageAnalyticsTests.RecordingAnalytics()
    var now = ReviewRequestFixture.firstNoon
    var uptime: TimeInterval = 1_000
    var timeZone = ReviewRequestFixture.seoul
    var canRequest = true
    /// The system text size is one of the accessibility sizes.
    var accessibilityText = false
    private(set) var requests = 0
    /// What was stored when the request was made.
    private(set) var historyAtRequest: ReviewRequestHistory?
    private(set) var coordinator: ReviewRequestCoordinator!

    init(store: Store? = nil, version: String = "4.4.1") {
        self.store = store ?? Store()
        launch(version: version)
        turnOn()
    }

    /// The app starts again on the same stored history.
    func launch(version: String = "4.4.1", afterCrash: Bool = false) {
        let usage = UsageAnalytics(sink: analytics)
        coordinator = ReviewRequestCoordinator(.init(
            now: { [unowned self] in now },
            uptime: { [unowned self] in uptime },
            timeZone: { [unowned self] in timeZone },
            sleep: { [unowned self] in try await rest.sleep($0) },
            usesAccessibilityTextSize: { [unowned self] in accessibilityText },
            version: version,
            remoteConfig: remote,
            store: store,
            makeRequest: { [unowned self] in
                guard canRequest else { return nil }
                return { [unowned self] in
                    requests += 1
                    historyAtRequest = store.history
                }
            },
            recordRequest: { usage.reviewRequested() }
        ))
        coordinator.appLaunched(afterCrash: afterCrash)
    }

    func turnOn() { remote.received = ReceivedSwitch(isOn: true, receivedAt: now) }

    /// The app is on the list again after the next days' noon; the remote value is received then.
    func nextDay(_ count: Int = 1) {
        now += Self.day * Double(count)
        turnOn()
    }

    /// Plays from the first press for `seconds` and leaves with the quit control, through to the list.
    func play(for seconds: TimeInterval = 121, trigger: PlayTrigger = .pad(.screen)) {
        let session = coordinator.makePlaySession()
        session.opened()
        session.ready()
        session.triggered(trigger)
        uptime += seconds
        session.quitByPerson()
        session.closed()
    }

    func returnToList() { coordinator.playScreenLeft() }

    /// Plays on `count` days and stays on the last one, with the last performance just closed.
    func playOnDays(_ count: Int) {
        for index in 0..<count {
            if index > 0 { nextDay() }
            play()
        }
    }

    /// Rests on the list to the end.
    func restOnList() async {
        let before = rest.waits.count
        returnToList()
        await settle { rest.waits.count == before + 1 || coordinator.chance == .none }
        rest.end()
        await settle { coordinator.chance == .none }
    }

    /// Lets tasks already on the main actor run until `condition`, or for a bounded number of turns.
    func settle(_ condition: () -> Bool = { false }) async {
        for _ in 0..<100 where !condition() { await Task.yield() }
    }

    var successDays: [Int] { store.history.successDays.map(\.value) }
}
