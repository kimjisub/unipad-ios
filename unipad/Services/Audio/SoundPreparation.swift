import Foundation

/// One preparation result per resolved file, shared by every mapping and independent of the
/// currently selected chain. Admission owns the budget; this value only chooses decode order.
nonisolated struct SoundPreparation: Equatable {
    struct File: Equatable {
        let url: URL
        let soundIDs: Set<Int>
        let chains: Set<Int>
        let identity: String

        init(url: URL, soundIDs: Set<Int>, chains: Set<Int>) {
            self.url = url
            self.soundIDs = soundIDs
            self.chains = chains
            identity = url.standardizedFileURL.path
        }
    }

    enum State: Equatable {
        case pending, decoding, ready
        case failed(SoundLoadReport.Failure)

        var isSettled: Bool {
            switch self {
            case .pending, .decoding: false
            case .ready, .failed: true
            }
        }
    }

    let files: [File]
    private(set) var states: [String: State]
    private(set) var revision = 0

    init(files: [File]) {
        self.files = files
        states = Dictionary(uniqueKeysWithValues: files.map { ($0.identity, .pending) })
    }

    /// The ongoing file is never preempted. The caller reads the latest chain between files.
    func nextFile(chain: Int) -> File? {
        var fallback: File?
        for file in files where states[file.identity] == .pending {
            if file.chains.contains(chain) { return file }
            if fallback == nil { fallback = file }
        }
        return fallback
    }

    mutating func set(_ state: State, for identity: String) {
        guard states[identity] != nil, states[identity] != state else { return }
        states[identity] = state
        revision += 1
    }

    var total: Int { files.count }
    var successful: Int { states.values.count { $0 == .ready } }
    var isSettled: Bool { states.values.allSatisfy(\.isSettled) }
    var percent: Int { total == 0 ? 0 : successful * 100 / total }

    enum ChainState: Equatable { case noSounds, preparing, ready, failed }

    func state(chain: Int) -> ChainState {
        let used = files.filter { $0.chains.contains(chain) }
        guard !used.isEmpty else { return .noSounds }
        guard used.allSatisfy({ states[$0.identity]?.isSettled == true }) else { return .preparing }
        return used.allSatisfy { states[$0.identity] == .ready } ? .ready : .failed
    }

    func percent(chain: Int) -> Int {
        let files = files.filter { $0.chains.contains(chain) }
        guard !files.isEmpty else { return 100 }
        return files.count { states[$0.identity] == .ready } * 100 / files.count
    }

    var report: SoundLoadReport {
        var result = SoundLoadReport()
        for file in files {
            switch states[file.identity] {
            case .ready: result.loaded()
            case .failed(let failure): result.failed(file.url, failure)
            default: break
            }
        }
        return result
    }

    func allSettled(_ identities: Set<String>) -> Bool {
        identities.allSatisfy { states[$0]?.isSettled == true }
    }
}
