#if DEBUG || UNIPAD_RELEASE_TESTS
import Foundation

/// A UUID-scoped fixture gate makes each real decode wait for the UI test. It changes no
/// counters or results and is absent from store builds. Closing the pack always releases it; a
/// pack opened again, as by loading its sounds again, is held from its first file once more.
nonisolated final class ReleaseTestPreparationGate: @unchecked Sendable {
    private let condition = NSCondition()
    /// Which opened pack the gate holds; a closed pack's loading passes freely.
    private var pack = 0
    private var startedFiles = 0
    private var releasedFiles = 0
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

    /// The loading observer for a pack being opened. Releases sent before it count for no pack.
    func holdingFiles() -> @Sendable (SoundEngine.LoadingEvent) -> Void {
        condition.lock()
        defer { condition.unlock() }
        pack += 1
        startedFiles = 0
        releasedFiles = 0
        let held = pack
        return { [self] event in observe(event, pack: held) }
    }

    private func observe(_ event: SoundEngine.LoadingEvent, pack held: Int) {
        guard event == .soundStarted else { return }
        condition.lock()
        defer { condition.unlock() }
        guard held == pack else { return }
        startedFiles += 1
        let file = startedFiles
        while held == pack && releasedFiles < file { condition.wait() }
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
        pack += 1
        condition.broadcast()
    }
}

extension ReleaseTestSupport {
    static let preparationGate = ReleaseTestPreparationGate.configured(defaults: .standard)
}
#endif
