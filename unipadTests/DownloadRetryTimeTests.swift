import Foundation
import Testing
@testable import unipad

/// The wait between two tries of a lost connection.
struct DownloadRetryTimeTests {
    @Test func endsAtOnceWhenTheNetworkComesBack() async throws {
        let (reports, report) = AsyncStream.makeStream(of: Bool.self)
        report.yield(false)
        report.yield(true)
        let started = ContinuousClock.now
        try await DownloadRetryTime.pause(.seconds(3600), online: reports)
        #expect(started.duration(to: .now) < .seconds(60))
        report.finish()
    }

    @Test(arguments: [([true, true], false), ([false], false), ([], true)] as [([Bool], Bool)])
    func lastsItsTimeOtherwise(values: [Bool], ends: Bool) async throws {
        let (reports, report) = AsyncStream.makeStream(of: Bool.self)
        values.forEach { report.yield($0) }
        if ends { report.finish() }
        let started = ContinuousClock.now
        try await DownloadRetryTime.pause(.milliseconds(200), online: reports)
        #expect(started.duration(to: .now) >= .milliseconds(200))
        report.finish()
    }

    @Test func systemWaitEndsWhenCancelled() async throws {
        let started = ContinuousClock.now
        let task = Task { try await DownloadRetryTime.system.wait(.seconds(3600)) }
        try await Task.sleep(for: .milliseconds(100))
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(started.duration(to: .now) < .seconds(60))
    }
}
