#if (DEBUG || UNIPAD_RELEASE_TESTS) && canImport(UIKit)
import Foundation
import Testing
@testable import unipad

/// The fixture gate holds each opened pack's files until the UI test releases them, so a pack
/// opened again after a stop is held too and its preparation can be waited for.
struct ReleaseTestPreparationGateTests {
    nonisolated private final class Returned: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        var value: Int { lock.withLock { count } }
        func add() { lock.withLock { count += 1 } }
    }

    private func gate(token: String) throws -> ReleaseTestPreparationGate {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        defaults.set(token, forKey: "UniPadReleaseTest")
        defaults.set("preparing-sounds", forKey: "UniPadUITestLibrary")
        return try #require(ReleaseTestPreparationGate.configured(defaults: defaults))
    }

    private func release(_ token: String) {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName(rawValue: "unipad.preparation.release.\(token)" as CFString), nil, nil, true)
    }

    @Test func aPackOpenedAgainIsHeldFromItsFirstFile() async throws {
        let token = UUID().uuidString
        let gate = try gate(token: token)
        defer { gate.cancel() }

        let first = gate.holdingFiles()
        let firstReturned = Returned()
        Task.detached { first(.soundStarted); firstReturned.add() }
        try await Task.sleep(for: .milliseconds(300))
        #expect(firstReturned.value == 0, "the first pack's file waits for a release")

        // Closing the pack frees its held file, and its later files pass.
        gate.cancel()
        try await PlayUsageScenario.waitWhile(timeout: 5) { firstReturned.value < 1 }
        #expect(firstReturned.value == 1)
        Task.detached { first(.soundStarted); firstReturned.add() }
        try await PlayUsageScenario.waitWhile(timeout: 5) { firstReturned.value < 2 }
        #expect(firstReturned.value == 2, "a closed pack's file is not held")

        // The pack opened again is held once more, one file per release.
        let second = gate.holdingFiles()
        let secondReturned = Returned()
        for _ in 0..<2 { Task.detached { second(.soundStarted); secondReturned.add() } }
        try await Task.sleep(for: .milliseconds(300))
        #expect(secondReturned.value == 0, "the pack opened again waits for a release")
        release(token)
        try await PlayUsageScenario.waitWhile(timeout: 5) { secondReturned.value < 1 }
        try await Task.sleep(for: .milliseconds(300))
        #expect(secondReturned.value == 1, "one release lets one file through")
        release(token)
        try await PlayUsageScenario.waitWhile(timeout: 5) { secondReturned.value < 2 }
        #expect(secondReturned.value == 2)
    }
}
#endif
