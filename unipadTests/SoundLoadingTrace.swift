import Foundation
#if !SOUND_LOADING_STANDALONE
@testable import unipad
#endif

/// Test-only observations. An inspector returning does not establish that selection has ended.
nonisolated final class SoundLoadingTrace: @unchecked Sendable {
    enum Event {
        case engine(SoundEngine.LoadingEvent)
        case inspectionStarted(Int, String)
        case inspectionFinished(Int, AudioAdmission.Inspection, Double)
    }

    struct Entry {
        let event: Event
        let elapsed: Double
        let thread: UInt64
    }

    struct Snapshot {
        let entries: [Entry]

        var lastEvent: SoundEngine.LoadingEvent? {
            entries.reversed().compactMap { entry in
                if case .engine(let event) = entry.event { return event }
                return nil
            }.first
        }

        var pendingPhase: String {
            switch lastEvent {
            case .none: return "engine creation"
            case .setupQueued: return "session queue"
            case .setupStarted: return "session setup"
            case .setupFinished: return "session callback"
            case .setupDelivered, .loadQueued: return "load queue"
            case .loadStarted:
                var active: [Int: String] = [:]
                var observed = false
                for entry in entries {
                    switch entry.event {
                    case .inspectionStarted(let order, let file):
                        active[order] = file
                        observed = true
                    case .inspectionFinished(let order, _, _): active.removeValue(forKey: order)
                    case .engine: break
                    }
                }
                if let order = active.keys.min(), let file = active[order] {
                    return "file inspection #\(order) \(file)"
                }
                return observed
                    ? "selection or pre-decode work (observed inspections returned; selection completion unobserved)"
                    : "selection or pre-decode work (no inspection observed)"
            case .soundStarted: return "decoding"
            case .soundFinished: return "post-decode work"
            case .completionQueued: return "completion callback"
            case .completionDelivered: return "finished"
            case .completionDiscarded: return "closed"
            }
        }

        var summary: String {
            entries.map { entry in
                let event: String
                switch entry.event {
                case .engine(let value): event = value.rawValue
                case .inspectionStarted(let order, let file):
                    event = "inspectionStarted[#\(order) \(file)]"
                case .inspectionFinished(let order, let result, let duration):
                    // Admission applies pack-wide reservations later; they are not visible here.
                    let detail: String
                    switch result {
                    case .rejected(let reason):
                        detail = "rejected=\(reason.rawValue)"
                    case .accepted(let facts):
                        let exclusion = AudioAdmission.cost(facts).exclusion?.rawValue ?? "none"
                        detail = "accepted rate=\(facts.sampleRate) channels=\(facts.channels) frames=\(facts.frames) perFileExclusion=\(exclusion)"
                    }
                    event = "inspectionFinished[#\(order) \(detail) duration=\(String(format: "%.3f", duration))s]"
                }
                return "\(event)=\(String(format: "%.3f", entry.elapsed))s thread=\(entry.thread)"
            }.joined(separator: ", ")
        }
    }

    private let lock = NSLock()
    private let start = DispatchTime.now().uptimeNanoseconds
    private var entries: [Entry] = []
    private var inspectionCount = 0

    private func timing() -> (elapsed: Double, thread: UInt64) {
        var thread: UInt64 = 0
        pthread_threadid_np(nil, &thread)
        return (Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000, thread)
    }

    private func entry(_ event: Event) -> Entry {
        let time = timing()
        return Entry(event: event, elapsed: time.elapsed, thread: time.thread)
    }

    func record(_ event: SoundEngine.LoadingEvent) {
        let value = entry(.engine(event))
        lock.lock()
        entries.append(value)
        lock.unlock()
    }

    func inspecting(_ inspect: @escaping (URL) -> AudioAdmission.Inspection) -> (URL) -> AudioAdmission.Inspection {
        { url in
            // Capture only the basename, never a user's full directory path.
            let file = url.lastPathComponent
            let timing = self.timing()
            self.lock.lock()
            self.inspectionCount += 1
            let order = self.inspectionCount
            self.entries.append(Entry(event: .inspectionStarted(order, file), elapsed: timing.elapsed, thread: timing.thread))
            self.lock.unlock()

            let result = inspect(url)

            let end = self.timing()
            let finished = Entry(event: .inspectionFinished(order, result, end.elapsed - timing.elapsed),
                                 elapsed: end.elapsed, thread: end.thread)
            self.lock.lock()
            self.entries.append(finished)
            self.lock.unlock()
            return result
        }
    }

    func snapshot() -> Snapshot {
        lock.lock()
        let copy = entries
        lock.unlock()
        return Snapshot(entries: copy)
    }

    var lastEvent: SoundEngine.LoadingEvent? { snapshot().lastEvent }
    var pendingPhase: String { snapshot().pendingPhase }
    var summary: String { snapshot().summary }
}

nonisolated struct SoundLoadTimeout: Error, CustomStringConvertible {
    let phase: String
    let trace: String

    var description: String { "pack loading deadline expired during \(phase); \(trace)" }
}

/// Diagnostic and cleanup failures must not replace the original loading error.
nonisolated enum SoundLoadDiagnostics {
    static func timeout(trace: SoundLoadingTrace, attach: (String) throws -> Void) -> SoundLoadTimeout {
        let snapshot = trace.snapshot()
        let error = SoundLoadTimeout(phase: snapshot.pendingPhase, trace: snapshot.summary)
        print("SOUND-LOAD-TIMEOUT \(error)")
        do { try attach(error.description) }
        catch { print("SOUND-LOAD timeout attachment failed") }
        return error
    }

    static func cleanup(after error: any Error, using cleanup: () throws -> Void) -> any Error {
        do { try cleanup() }
        catch { print("SOUND-LOAD cleanup failed; preserving the loading error") }
        return error
    }
}
