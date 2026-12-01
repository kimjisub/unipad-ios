import Foundation

/// Judges one visit to the play screen for the App Store review request, apart from the usage events.
///
/// A performance succeeds when a person's pad press started it after the pack was ready, no autoplay
/// was turned on at any point, the play screen was in front for more than the minimum time since that
/// press, and the person left with the quit control. Leaving in any other way is not a success.
final class ReviewPlaySession {
    private let coordinator: ReviewRequestCoordinator
    private let minimumTime: TimeInterval
    private let uptime: () -> TimeInterval

    private var isOpen = false
    private var isReady = false
    private var startedByHuman = false
    private var usedAutoPlay = false
    private var isFinished = false
    private var isInFront = true
    /// Time in front so far, up to `countingSince`.
    private var countedTime: TimeInterval = 0
    private var countingSince: TimeInterval?

    init(coordinator: ReviewRequestCoordinator, minimumTime: TimeInterval, uptime: @escaping () -> TimeInterval) {
        self.coordinator = coordinator
        self.minimumTime = minimumTime
        self.uptime = uptime
    }

    func opened() {
        guard !isOpen, !isFinished else { return }
        isOpen = true
        coordinator.playOpened()
    }

    func ready() { isReady = true }

    /// The pack or its sounds could not be opened. A later try starts its time from its own press.
    func failed() {
        isReady = false
        startedByHuman = false
        countedTime = 0
        countingSince = nil
        coordinator.packFailed()
    }

    func triggered(_ trigger: PlayTrigger) {
        switch trigger {
        case .autoplay:
            usedAutoPlay = true
        case .pad:
            guard isReady, !usedAutoPlay, !startedByHuman, !isFinished else { return }
            startedByHuman = true
            if isInFront { countingSince = uptime() }
        }
    }

    func autoPlayTurnedOn() { usedAutoPlay = true }

    /// Time with the app away or another screen on top does not count.
    func setInFront(_ inFront: Bool) {
        guard inFront != isInFront else { return }
        isInFront = inFront
        if inFront {
            if startedByHuman { countingSince = uptime() }
        } else {
            pauseCounting()
        }
    }

    /// The person left with the quit control, on the screen or on the controller.
    func quitByPerson() {
        guard isOpen, !isFinished else { return }
        isFinished = true
        pauseCounting()
        if startedByHuman, !usedAutoPlay, isInFront, countedTime > minimumTime {
            coordinator.playSucceeded()
        }
    }

    /// The play screen finished leaving, so the screen under it is in full view.
    func screenLeft() { coordinator.playScreenLeft() }

    /// The play screen is gone, however it was left.
    func closed() {
        isFinished = true
        guard isOpen else { return }
        isOpen = false
        coordinator.playClosed()
    }

    private func pauseCounting() {
        guard let since = countingSince else { return }
        countedTime += max(0, uptime() - since)
        countingSince = nil
    }
}
