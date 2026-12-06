import Foundation
import XCTest
#if canImport(UIKit) || SOUND_LOADING_WAIT_STANDALONE
import Testing
#endif
#if !SOUND_LOADING_STANDALONE
@testable import unipad
#endif

nonisolated final class SoundLoadingTraceTests: XCTestCase {
    func testLoadingBeforeAnyInspectionDoesNotClaimToBeDecoding() {
        let trace = SoundLoadingTrace()
        trace.record(.loadStarted)
        XCTAssertEqual(trace.pendingPhase, "selection or pre-decode work (no inspection observed)")
    }

    func testEachHeldFileIsIdentifiedAndLateCompletionCannotRewriteTheTimeout() throws {
        for heldFile in 0...1 {
            let worker = InspectionWorker(heldFile: heldFile)
            worker.start()
            // Release and join on assertion/throw paths as well as success.
            defer {
                XCTAssertEqual(worker.releaseAndJoin(), .success)
            }
            XCTAssertEqual(worker.entered.wait(timeout: .now() + 5), .success)
            let frozen = worker.trace.snapshot()
            let error = SoundLoadDiagnostics.timeout(trace: worker.trace) { text in
                XCTAssertTrue(text.contains("file inspection #\(heldFile + 1)"))
            }
            XCTAssertEqual(error.phase, "file inspection #\(heldFile + 1) \(worker.files[heldFile].lastPathComponent)")
            XCTAssertFalse(error.trace.contains("/private/"))
            XCTAssertFalse(error.trace.contains("inspectionFinished[#\(heldFile + 1)"))
            let savedDescription = error.description
            _ = try XCTUnwrap(worker.releaseAndJoin() == .success ? true : nil)
            XCTAssertEqual(worker.calls, worker.files)
            XCTAssertEqual(worker.results, [.rejected(.duration), .accepted(InspectionWorker.facts)])
            XCTAssertEqual(error.description, savedDescription)
            XCTAssertEqual(frozen.pendingPhase, error.phase)
            XCTAssertEqual(frozen.summary, error.trace)
            XCTAssertEqual(worker.trace.pendingPhase,
                           "selection or pre-decode work (observed inspections returned; selection completion unobserved)")
            XCTAssertTrue(worker.trace.summary.contains("inspectionFinished[#2"))
            XCTAssertTrue(frozen.entries.allSatisfy { $0.thread > 0 && $0.elapsed >= 0 })
            let inspectionThreads = frozen.entries.compactMap { entry -> UInt64? in
                if case .inspectionStarted = entry.event { return entry.thread }
                return nil
            }
            var mainThread: UInt64 = 0
            pthread_threadid_np(nil, &mainThread)
            XCTAssertFalse(inspectionThreads.contains(mainThread))
        }
    }

    func testWrapperPreservesSelectionResultsCallsAndOrder() throws {
        let trace = SoundLoadingTrace()
        var calls: [String] = []
        let wrapped = trace.inspecting { url in
            calls.append(url.lastPathComponent)
            switch url.lastPathComponent {
            case "large.ogg": return .accepted(.init(sampleRate: 48_000, channels: 2, frames: 600 * 48_000 + 1))
            case "bad.ogg": return .rejected(.invalidFormat)
            default: return .accepted(InspectionWorker.facts)
            }
        }
        let names = ["large.ogg", "next.wav", "bad.ogg", "next.wav"]
        let references = names.enumerated().map { index, file in
            AudioAdmission.Reference(chain: 0, x: 0, y: 0, line: index, identity: file)
        }
        let plan = try AudioAdmission.select(references, bounds: .init(chains: 1, width: 1, height: 1)) { name in
            wrapped(URL(fileURLWithPath: "/private/user/\(name)"))
        }
        XCTAssertEqual(calls, ["large.ogg", "next.wav", "bad.ogg"])
        XCTAssertEqual(plan.files.map(\.identity), calls)
        XCTAssertEqual(plan.files.map(\.exclusion), [.duration, nil, .invalidFormat])
        XCTAssertEqual(plan.reservedCost, AudioAdmission.cost(InspectionWorker.facts).cost)
        XCTAssertTrue(trace.summary.contains("perFileExclusion=DURATION"))
        XCTAssertTrue(trace.summary.contains("rejected=INVALID_FORMAT"))
        XCTAssertFalse(trace.summary.contains("/private/"))
    }

    func testAllReturnedInspectionsDoNotClaimSelectionHasFinished() {
        let trace = SoundLoadingTrace()
        trace.record(.loadStarted)
        let inspect = trace.inspecting { _ in .rejected(.readFailure) }
        _ = inspect(URL(fileURLWithPath: "/private/user/large.ogg"))
        XCTAssertEqual(trace.pendingPhase,
                       "selection or pre-decode work (observed inspections returned; selection completion unobserved)")
        trace.record(.soundStarted)
        XCTAssertEqual(trace.pendingPhase, "decoding")
        trace.record(.soundFinished)
        XCTAssertEqual(trace.pendingPhase, "post-decode work")
        trace.record(.completionQueued)
        XCTAssertEqual(trace.pendingPhase, "completion callback")
        trace.record(.completionDelivered)
        XCTAssertEqual(trace.pendingPhase, "finished")
    }

    func testAttachmentFailureAndCleanupFailurePreserveTheFirstError() {
        enum Injected: Error { case failure }
        let trace = SoundLoadingTrace()
        trace.record(.loadStarted)
        var attached = ""
        let error = SoundLoadDiagnostics.timeout(trace: trace) { text in
            attached = text
            // These calls also prove that attachment/output is outside the trace lock.
            trace.record(.soundStarted)
            throw Injected.failure
        }
        XCTAssertEqual(attached, error.description)
        XCTAssertFalse(error.trace.contains("soundStarted"))
        var cleaned = 0
        let returned = SoundLoadDiagnostics.cleanup(after: error) {
            cleaned += 1
            trace.record(.completionDelivered)
            throw Injected.failure
        }
        XCTAssertEqual(cleaned, 1)
        XCTAssertEqual((returned as? SoundLoadTimeout)?.description, error.description)
        let original = Injected.failure
        XCTAssertTrue(SoundLoadDiagnostics.cleanup(after: original, using: {}) is Injected)
    }

    func testConcurrentSnapshotsDoNotBlockAnInspectorOrLoseEntries() {
        let trace = SoundLoadingTrace()
        DispatchQueue.concurrentPerform(iterations: 20) { index in
            let inspect = trace.inspecting { _ in
                _ = trace.snapshot() // Inspection must run without holding the trace lock.
                return .accepted(InspectionWorker.facts)
            }
            _ = inspect(URL(fileURLWithPath: "/private/user/\(index).wav"))
        }
        let snapshot = trace.snapshot()
        XCTAssertEqual(snapshot.entries.count, 40)
        let starts = snapshot.entries.compactMap { entry -> Int? in
            if case .inspectionStarted(let order, _) = entry.event { return order }
            return nil
        }
        let finishes = snapshot.entries.compactMap { entry -> Int? in
            if case .inspectionFinished(let order, _, let duration) = entry.event {
                XCTAssertGreaterThanOrEqual(duration, 0)
                return order
            }
            return nil
        }
        XCTAssertEqual(starts, Array(1...20))
        XCTAssertEqual(finishes.sorted(), starts)
    }
}

#if canImport(UIKit) || SOUND_LOADING_WAIT_STANDALONE
@MainActor
struct SoundInspectionDeadlineTests {
    @Test(arguments: [0, 1])
    func aDeadlineDuringEitherInspectionKeepsTheRecordBeforeLateCompletion(_ heldFile: Int) async throws {
        let worker = InspectionWorker(heldFile: heldFile)
        let listener = TestSoundLoadListener()
        worker.start()
        defer {
            #expect(worker.releaseAndJoin() == .success)
        }
        let phase = "file inspection #\(heldFile + 1) \(worker.files[heldFile].lastPathComponent)"
        try await PlayUsageScenario.waitWhile(timeout: 20) { worker.trace.pendingPhase != phase }
        #expect(worker.trace.pendingPhase == phase)
        var saved: SoundLoadTimeout?
        do {
            try await SoundEngineTestSupport.waitForLoad(listener, trace: worker.trace, timeout: .zero)
            Issue.record("an unfinished inspection escaped its deadline")
        } catch let error as SoundLoadTimeout {
            saved = error
            #expect(error.phase == phase)
            #expect(!error.trace.contains("inspectionFinished[#\(heldFile + 1)"))
        }
        let joined = worker.releaseAndJoin()
        #expect(joined == .success)
        let error = try #require(saved)
        #expect(error.phase == phase)
        #expect(!error.trace.contains("inspectionFinished[#\(heldFile + 1)"))
        #expect(worker.trace.summary.contains("inspectionFinished[#2"))
    }
}
#endif

/// Each instance owns one worker. Its arrays are read only after the group has joined.
nonisolated private final class InspectionWorker: @unchecked Sendable {
    static var facts: AudioAdmission.Facts { .init(sampleRate: 48_000, channels: 2, frames: 4_800) }
    let trace = SoundLoadingTrace()
    let files = [URL(fileURLWithPath: "/private/user/large.ogg"), URL(fileURLWithPath: "/private/user/next.wav")]
    let entered = DispatchSemaphore(value: 0)
    let release = DispatchSemaphore(value: 0)
    let finished = DispatchGroup()
    let heldFile: Int
    private(set) var calls: [URL] = []
    private(set) var results: [AudioAdmission.Inspection] = []

    init(heldFile: Int) { self.heldFile = heldFile }

    /// After release this worker needs no main-actor work. Bound the synchronous join so even a
    /// throwing async test's defer can confirm cleanup before another test starts.
    func releaseAndJoin() -> DispatchTimeoutResult {
        release.signal()
        return finished.wait(timeout: .now() + 5)
    }

    func start() {
        finished.enter()
        DispatchQueue.global().async {
            defer { self.finished.leave() }
            self.trace.record(.loadStarted)
            let inspect = self.trace.inspecting { url in
                self.calls.append(url)
                if url == self.files[self.heldFile] {
                    self.entered.signal()
                    self.release.wait()
                }
                return url == self.files[0] ? .rejected(.duration) : .accepted(Self.facts)
            }
            self.results = self.files.map(inspect)
        }
    }
}
