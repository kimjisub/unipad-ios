import Foundation

/// Presentation lifetimes are independent: settling the final file only removes progress.
nonisolated struct SoundPreparationNotice {
    enum Hint: Equatable {
        case autoLoading, autoReady, autoPartial, autoSilent, autoNeeded
        case autoPlayingPartial, autoPlayingSilent, autoStopped, outputStopped
    }

    private(set) var preparation = SoundPreparation(files: [])
    private(set) var requiredFiles: Set<String> = []
    private(set) var successfulAtStart: Set<String> = []
    private(set) var autoPlayOpen = false
    private(set) var autoPlayPlaying = false
    private var autoPlayStopped = false
    private var outputStopped = false

    var autoPlaySettled: Bool { preparation.allSettled(requiredFiles) }
    var failedRequiredCount: Int {
        requiredFiles.count { if case .failed = preparation.states[$0] { true } else { false } }
    }
    var progressVisible: Bool { preparation.total > 0 && !preparation.isSettled }
    var allSoundsFailed: Bool {
        preparation.total > 0 && preparation.isSettled && preparation.successful == 0
    }

    mutating func update(_ snapshot: SoundPreparation) {
        guard snapshot.revision >= preparation.revision else { return }
        preparation = snapshot
    }

    mutating func require(_ files: Set<String>) { requiredFiles = files }

    mutating func openAutoPlay() {
        autoPlayOpen = true
        autoPlayPlaying = false
        autoPlayStopped = false
        successfulAtStart = []
    }

    @discardableResult
    mutating func startAutoPlay() -> Bool {
        guard autoPlaySettled, !outputStopped else { return false }
        autoPlayOpen = true
        autoPlayPlaying = true
        autoPlayStopped = false
        successfulAtStart = Set(requiredFiles.filter { preparation.states[$0] == .ready })
        return true
    }

    mutating func pauseAutoPlay() { autoPlayPlaying = false }

    mutating func closeAutoPlay() {
        autoPlayOpen = false
        autoPlayPlaying = false
        autoPlayStopped = false
        successfulAtStart = []
    }

    /// Only a sound that succeeded at the explicit start can unexpectedly be lost. Confirmed
    /// failures and exclusions were already silent; they never stop the song.
    mutating func neededSoundLost(_ identity: String) -> Bool {
        guard autoPlayPlaying, successfulAtStart.contains(identity) else { return false }
        autoPlayPlaying = false
        autoPlayStopped = true
        return true
    }

    mutating func outputFailed() {
        outputStopped = true
        autoPlayPlaying = false
        successfulAtStart = []
    }

    mutating func outputRecovered() { outputStopped = false }

    var isOutputStopped: Bool { outputStopped }

    /// What Play is waiting for or why the song stopped; VoiceOver reads it as Play's hint.
    var hint: Hint? {
        if outputStopped { return .outputStopped }
        if autoPlayStopped { return .autoStopped }
        guard autoPlayOpen else { return nil }
        guard autoPlaySettled else { return .autoLoading }
        let failures = failedRequiredCount
        if autoPlayPlaying {
            if failures == 0 { return nil }
            return failures == requiredFiles.count ? .autoPlayingSilent : .autoPlayingPartial
        }
        if failures > 0 { return failures == requiredFiles.count ? .autoSilent : .autoPartial }
        return !preparation.report.entries.isEmpty || !preparation.isSettled ? .autoNeeded : .autoReady
    }
}
