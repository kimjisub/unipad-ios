import Foundation
import Observation
import os

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "UniPad", category: "ReviewRequest")

/// Asks for an App Store review after enough successful performances, while the person rests on the
/// pack list. Off unless Remote Config says otherwise, and never allowed to get in the way: whatever
/// is missing, stale or failing means not asking. Nor is anything asked at an accessibility text size.
///
/// A successful performance that meets every condition gives one chance. It becomes a wait once the
/// pack list is in view with nothing over it, and is dropped for good by any touch, scroll, other
/// screen or loss of focus; only the next successful performance gives another.
@Observable
final class ReviewRequestCoordinator {
    static let remoteKey = "ios_review_request_enabled"
    static let remoteLifetime: TimeInterval = 24 * 60 * 60
    static let restOnList: Duration = .seconds(2)

    struct Dependencies {
        var now: () -> Date = { Date() }
        var uptime: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
        var timeZone: () -> TimeZone = { .autoupdatingCurrent }
        var sleep: (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
        var minimumPlayTime: TimeInterval = 120
        /// Whether the system text size is one of the accessibility sizes. The system draws the prompt
        /// at that size, out of the app's reach, and at the largest ones its buttons can end up off the
        /// screen with no other way to close it, so nothing is asked then.
        var usesAccessibilityTextSize: () -> Bool = { false }
        var version: String
        var remoteConfig: RemoteConfigServiceProtocol
        var store: ReviewRequestHistoryStore
        /// The call that asks, or nil when there is nowhere to ask now.
        var makeRequest: () -> (() -> Void)?
        /// Records that the request was made.
        var recordRequest: () -> Void
    }

    enum Chance {
        case none
        /// The play screen is closing.
        case returning
        /// The pack list is in view and the rest is being timed.
        case resting
    }

    /// Who sees something that keeps the list from being a place to rest.
    enum Blocker {
        case app
        case list
    }

    private(set) var chance = Chance.none

    @ObservationIgnored private let dependencies: Dependencies?
    @ObservationIgnored private var blockers: Set<Blocker> = []
    @ObservationIgnored private var transfers = 0
    @ObservationIgnored private var openPlays = 0
    @ObservationIgnored private var storageFailed = false
    @ObservationIgnored private var rest: Task<Void, Never>?

    /// Without dependencies nothing is recorded and nothing is asked: iPad, Mac and unit tests.
    init(_ dependencies: Dependencies?) {
        self.dependencies = dependencies
    }

    func makePlaySession() -> ReviewPlaySession {
        ReviewPlaySession(
            coordinator: self,
            minimumTime: dependencies?.minimumPlayTime ?? .infinity,
            uptime: dependencies?.uptime ?? { 0 }
        )
    }

    // MARK: - App

    func appLaunched(afterCrash: Bool) {
        update { $0.recovered(afterCrash: afterCrash, on: $1) }
    }

    /// No Remote Config traffic while playing; the value already received expires on its own.
    func appBecameActive(isPlaying: Bool) {
        guard let dependencies else { return }
        update { _, _ in }
        guard !isPlaying else { return }
        Task { await dependencies.remoteConfig.refresh() }
    }

    // MARK: - Packs

    func packFailed() {
        drop()
        update { $0.packFailed(on: $1) }
    }

    /// A download or import runs; no request while any does.
    func transferring<T>(_ work: () async throws -> T) async rethrows -> T {
        transfers += 1
        drop()
        defer { transfers -= 1 }
        return try await work()
    }

    // MARK: - Performances

    func playOpened() {
        drop()
        openPlays += 1
        update { history, _ in history.playOpened() }
    }

    func playSucceeded() {
        guard let dependencies else { return }
        var mayAsk = false
        let saved = update { history, today in
            mayAsk = history.recordSuccess(on: today, in: dependencies.timeZone()) && allowsRequest(history, dependencies)
        }
        guard saved, mayAsk else { return }
        chance = .returning
    }

    func playClosed() {
        openPlays -= 1
        guard openPlays == 0 else { return }
        update { history, _ in history.playClosed() }
    }

    // MARK: - Pack list

    /// The play screen finished leaving, so the screen under it is in full view.
    func playScreenLeft() {
        guard let dependencies, chance == .returning else { return }
        guard blockers.isEmpty, transfers == 0 else { return drop() }
        chance = .resting
        rest = Task { [weak self] in
            do { try await dependencies.sleep(Self.restOnList) } catch { return }
            guard !Task.isCancelled else { return }
            self?.rested(dependencies)
        }
    }

    func setBlocked(_ blocker: Blocker, _ blocked: Bool) {
        if blocked {
            // The play screen itself blocks until it starts closing; only what comes up later drops.
            if blockers.insert(blocker).inserted { drop() }
        } else {
            blockers.remove(blocker)
        }
    }

    /// The person did something other than rest.
    func interacted() { drop() }

    /// The list moved: by the person once it is in view, before that only by being laid out.
    func listScrolled() {
        if chance == .resting { drop() }
    }

    private func drop() {
        guard chance != .none else { return }
        chance = .none
        rest?.cancel()
        rest = nil
    }

    private func rested(_ dependencies: Dependencies) {
        guard chance == .resting else { return }
        drop()
        guard let request = dependencies.makeRequest() else { return }
        // Decided again on the history as it is now, with a time zone changed during the wait noted.
        // Saved first, and waited for: a request that cannot be remembered could be repeated.
        var asks = false
        guard update(durably: true, { history, _ in
            guard allowsRequest(history, dependencies) else { return }
            history.requested(at: dependencies.now(), version: dependencies.version)
            asks = true
        }), asks else { return }
        request()
        dependencies.recordRequest()
    }

    // MARK: - Conditions

    /// `history` must already have this moment's time zone noted, as `update` does.
    private func allowsRequest(_ history: ReviewRequestHistory, _ dependencies: Dependencies) -> Bool {
        guard !storageFailed, isRemotelyOn(dependencies), !dependencies.usesAccessibilityTextSize() else { return false }
        return history.mayRequest(at: dependencies.now(), in: dependencies.timeZone(), version: dependencies.version)
    }

    private func isRemotelyOn(_ dependencies: Dependencies) -> Bool {
        guard let received = dependencies.remoteConfig.receivedSwitch(Self.remoteKey), received.isOn else { return false }
        return (0...Self.remoteLifetime).contains(dependencies.now().timeIntervalSince(received.receivedAt))
    }

    /// False when the change could not be stored; nothing is asked for the rest of this run then.
    @discardableResult
    private func update(durably: Bool = false, _ change: (inout ReviewRequestHistory, LocalDay) -> Void) -> Bool {
        guard let dependencies else { return false }
        do {
            let stored = try dependencies.store.load()
            var history = stored
            let timeZone = dependencies.timeZone()
            let today = LocalDay(dependencies.now(), in: timeZone)
            history.noteTimeZone(timeZone.identifier, today: today)
            change(&history, today)
            if history != stored { try dependencies.store.save(history, durably: durably) }
            return true
        } catch {
            storageFailed = true
            logger.error("history not stored: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }
}
