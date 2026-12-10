#if DEBUG || UNIPAD_RELEASE_TESTS
import Foundation

/// Lets a UI test put the play screen into a stopped state a simulator cannot produce on demand:
/// the audio output failing to restart, or autoplay losing a sound it started with. The test
/// posts a Darwin notification scoped to its own UUID; the play model then takes the same path a
/// real stop takes. Absent from store builds.
nonisolated final class ReleaseTestSoundStop: @unchecked Sendable {
    enum Kind: String, CaseIterable, Sendable { case output, autoplay }

    private let names: [String: Kind]
    private let handler: @Sendable (Kind) -> Void

    static func notification(_ kind: Kind, token: String) -> String { "unipad.sound.stop.\(kind.rawValue).\(token)" }

    static func configured(defaults: UserDefaults = .standard,
                           handler: @escaping @Sendable (Kind) -> Void) -> ReleaseTestSoundStop? {
        guard let token = defaults.string(forKey: "UniPadReleaseTest"), UUID(uuidString: token) != nil else { return nil }
        return ReleaseTestSoundStop(token: token, handler: handler)
    }

    private init(token: String, handler: @escaping @Sendable (Kind) -> Void) {
        names = Dictionary(uniqueKeysWithValues: Kind.allCases.map { (Self.notification($0, token: token), $0) })
        self.handler = handler
        for name in names.keys {
            CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                Unmanaged.passUnretained(self).toOpaque(), { _, observer, name, _, _ in
                    guard let observer, let name else { return }
                    Unmanaged<ReleaseTestSoundStop>.fromOpaque(observer).takeUnretainedValue()
                        .received(name.rawValue as String)
                }, name as CFString, nil, .deliverImmediately)
        }
    }

    deinit {
        CFNotificationCenterRemoveEveryObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                                Unmanaged.passUnretained(self).toOpaque())
    }

    private func received(_ name: String) {
        guard let kind = names[name] else { return }
        handler(kind)
    }
}
#endif
