#if DEBUG || UNIPAD_RELEASE_TESTS
import Foundation

/// A UUID-scoped fixture gate makes each real decode wait for the UI test. It changes no
/// counters or results and is absent from store builds. Closing the pack always releases it.
nonisolated final class ReleaseTestPreparationGate: @unchecked Sendable {
    private let condition = NSCondition()
    private var startedFiles = 0
    private var releasedFiles = 0
    private var cancelled = false
    private let notification: String

    static func configured(defaults: UserDefaults) -> ReleaseTestPreparationGate? {
        guard let token = defaults.string(forKey: "UniPadReleaseTest"), UUID(uuidString: token) != nil,
              defaults.string(forKey: "UniPadUITestLibrary")?.hasPrefix("preparing-sounds") == true else { return nil }
        return ReleaseTestPreparationGate(token: token)
    }

    private init(token: String) {
        notification = "unipad.preparation.release.\(token)"
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
            Unmanaged.passUnretained(self).toOpaque(), { _, observer, _, _, _ in
                guard let observer else { return }
                Unmanaged<ReleaseTestPreparationGate>.fromOpaque(observer).takeUnretainedValue().releaseOne()
            }, notification as CFString, nil, .deliverImmediately)
    }

    deinit {
        CFNotificationCenterRemoveObserver(CFNotificationCenterGetDarwinNotifyCenter(),
            Unmanaged.passUnretained(self).toOpaque(), CFNotificationName(rawValue: notification as CFString), nil)
    }

    func observe(_ event: SoundEngine.LoadingEvent) {
        guard event == .soundStarted else { return }
        condition.lock()
        defer { condition.unlock() }
        startedFiles += 1
        let file = startedFiles
        while !cancelled && releasedFiles < file { condition.wait() }
    }

    private func releaseOne() {
        condition.lock()
        defer { condition.unlock() }
        releasedFiles += 1
        condition.broadcast()
    }

    func cancel() {
        condition.lock()
        defer { condition.unlock() }
        cancelled = true
        condition.broadcast()
    }
}

extension ReleaseTestSupport {
    static let preparationGate = ReleaseTestPreparationGate.configured(defaults: .standard)
}
#endif
