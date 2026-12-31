import Foundation
import os
@testable import unipad

/// A clock that moves only when a download waits before its next try, by exactly that wait, or
/// when a test moves it.
final class FakeRetryTime: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: (now: ContinuousClock.now, waits: [Duration]()))
    private let holds: Bool

    /// With `holds`, a wait lasts until the download is cancelled.
    init(holds: Bool = false) { self.holds = holds }

    var waits: [Duration] { state.withLock { $0.waits } }

    func advance(by duration: Duration) { state.withLock { $0.now += duration } }

    var time: DownloadRetryTime {
        DownloadRetryTime(
            now: { [state] in state.withLock { $0.now } },
            wait: { [state, holds] duration in
                try Task.checkCancellation()
                state.withLock { $0.waits.append(duration) }
                if holds { try await Task.sleep(for: .seconds(3600)) }
                state.withLock { $0.now += duration }
            }
        )
    }

    /// The waits of a connection that stays lost for the whole window of 60 seconds.
    static let wholeWindow: [Duration] = [.seconds(1), .seconds(2), .seconds(4)]
        + Array(repeating: .seconds(5), count: 10) + [.seconds(3)]
}
