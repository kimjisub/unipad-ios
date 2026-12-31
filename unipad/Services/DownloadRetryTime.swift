import Foundation
import Network

/// The clock and the waits of a download whose connection was lost.
nonisolated struct DownloadRetryTime: Sendable {
    var now: @Sendable () -> ContinuousClock.Instant
    /// Waits before the next try; throws at once when the download is cancelled.
    var wait: @Sendable (Duration) async throws -> Void

    static let system = DownloadRetryTime(
        now: { ContinuousClock.now },
        wait: { try await pause($0, online: networkReports()) }
    )

    /// Waits `duration`, or only until `online` reports a network after having reported none.
    static func pause(_ duration: Duration, online: AsyncStream<Bool>) async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            defer { group.cancelAll() }
            group.addTask { try await Task.sleep(for: duration) }
            group.addTask {
                var wasOffline = false
                for await isOnline in online {
                    if isOnline, wasOffline { return }
                    if !isOnline { wasOffline = true }
                }
                // Without further reports only the time decides.
                try await Task.sleep(for: duration)
            }
            try await group.next()
        }
    }

    /// Whether there is a network, now and at each change, for as long as it is listened to.
    private static func networkReports() -> AsyncStream<Bool> {
        AsyncStream { continuation in
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { continuation.yield($0.status == .satisfied) }
            continuation.onTermination = { _ in monitor.cancel() }
            monitor.start(queue: .global(qos: .utility))
        }
    }
}
