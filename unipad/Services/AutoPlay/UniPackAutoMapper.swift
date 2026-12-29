import Foundation
import AVFoundation

/// The length of a sound in milliseconds, or nil when it cannot be read.
typealias SoundLengthReader = @Sendable (URL) -> Double?

/// Fits an autoplay to its sounds: each wait between presses lasts as long as the sound pressed before
/// it. It reads sound lengths off the main actor and writes no file; cancelling stops it at the next press.
nonisolated enum UniPackAutoMapper {
    private enum Step {
        case chain(Int)
        case delay(Int, preservingSwitches: Bool)
        case press(x: Int, y: Int, sound: URL?)
    }

    /// The fitted autoPlay text. `soundAt` gives the sound a press plays: chain, x, y and the press's turn.
    /// `progress` hears how many of the presses are done, on the main actor.
    @concurrent static func fit(
        _ autoPlay: AutoPlay,
        soundAt: @Sendable (Int, Int, Int, Int) -> Sound?,
        soundLength: SoundLengthReader = playableLengthMs,
        progress: @escaping @Sendable @MainActor (_ done: Int, _ total: Int) -> Void = { _, _ in }
    ) async throws -> String {
        // Keep waits before pending sound switches so rereading the rewritten file selects
        // the same page and queue. Derived switches must not become explicit chain commands.
        let steps = steps(of: autoPlay.sourceElements ?? autoPlay.elements, soundAt: soundAt)
        let total = steps.count(where: { if case .press = $0 { return true }; return false })
        // Packs press the same sound many times; a file is read once.
        var lengths: [URL: Int?] = [:]
        var writer = AutoPlayWriter()
        var pressed = 0
        for step in steps {
            try Task.checkCancellation()
            switch step {
            case .chain(let c):
                writer.chain(c)
            case .delay(let d, let preservingSwitches):
                writer.wait(d, preservingSwitches: preservingSwitches)
            case .press(let x, let y, let sound):
                var length: Int?
                if let sound {
                    length = lengths[sound] ?? soundLength(sound).flatMap(wholeMilliseconds)
                    lengths[sound] = .some(length)
                }
                writer.press(x: x, y: y, lengthMs: length)
                pressed += 1
                await progress(pressed, total)
            }
        }
        try Task.checkCancellation()
        return writer.finished()
    }

    private static func steps(of elements: [AutoPlay.Element], soundAt: (Int, Int, Int, Int) -> Sound?) -> [Step] {
        var result: [Step] = []
        var songTime: Int64 = 0
        // Keeping time through the last pending move also keeps every earlier move in place.
        var pendingUntil: Int64?
        for element in elements {
            if let deadline = pendingUntil, deadline <= songTime { pendingUntil = nil }
            switch element {
            case .chain(let c):
                pendingUntil = nil
                result.append(.chain(c))
            case .delay(let d):
                let end = songTime + Int64(d)
                if let deadline = pendingUntil {
                    let keptEnd = min(deadline, end)
                    if keptEnd > songTime {
                        result.append(.delay(Int(keptEnd - songTime), preservingSwitches: true))
                        songTime = keptEnd
                    }
                    if deadline <= end { pendingUntil = nil }
                }
                if songTime != end || d == 0 {
                    result.append(.delay(Int(end - songTime), preservingSwitches: pendingUntil != nil))
                }
                songTime = end
            case .on(let x, let y, let chain, let num):
                let sound = soundAt(chain, x, y, num)
                result.append(.press(x: x, y: y, sound: sound?.file))
                if let sound, sound.wormhole != Sound.noWormhole {
                    pendingUntil = max(pendingUntil ?? songTime, songTime + 100)
                }
            case .off: break
            }
        }
        return result
    }

    /// An exact half rounds up. A length that is not a real length counts as unknown.
    private static func wholeMilliseconds(_ milliseconds: Double) -> Int? {
        guard milliseconds.isFinite, milliseconds >= 0, milliseconds < Double(Int.max) else { return nil }
        return Int(milliseconds.rounded(.toNearestOrAwayFromZero))
    }

    /// Use the same source limits as playback, so a sound playback skips has no length.
    static let playableLengthMs: SoundLengthReader = { url in
        guard let (length, format) = try? soundLength(url),
              let frameCount = try? SoundFileLimits.sourceFrameCount(length, sampleRate: format.sampleRate, channels: format.channelCount)
        else { return nil }
        return Double(frameCount) * 1000 / format.sampleRate
    }

    /// Playback opens Ogg Vorbis and Opus on systems without native support; their length
    /// comes from the stream without decoding the audio.
    private static func soundLength(_ url: URL) throws -> (frames: AVAudioFramePosition, format: AVAudioFormat) {
        do {
            let audioFile = try AVAudioFile(forReading: url)
            return (audioFile.length, audioFile.processingFormat)
        } catch _ where OggVorbisDecoder.isOgg(url) {
            return try OggAudioDecoder.length(of: url)
        }
    }
}

/// Builds the mapped autoPlay text from the pack's commands in order.
///
/// Everything between two presses is held until the next press shows there is one: a wait after
/// the last press is dropped. Those waits count as one, replaced by the length of the sound pressed
/// before them and written where the first of them stood, so a chain change after it still moves
/// at the end of the wait. When that length is unknown the waits stay as they were, each on its
/// side of any chain change. The first press is always preceded by `firstWaitMs`, after any chain
/// change that comes before it. Presses with no wait between them stay at the same time.
/// Waits while sound switches are pending keep their original length. Only the remainder after
/// those switches can be replaced, subtracting the time already kept since the previous press.
nonisolated struct AutoPlayWriter {
    static let firstWaitMs = 1000

    private enum Held {
        case chain(Int)
        case wait(Int, preservingSwitches: Bool)
    }

    private var lines: [String] = []
    private var held: [Held] = []
    private var pressed = false
    private var lastLengthMs: Int?
    mutating func chain(_ c: Int) {
        held.append(.chain(c))
    }

    mutating func wait(_ milliseconds: Int, preservingSwitches: Bool = false) {
        held.append(.wait(milliseconds, preservingSwitches: preservingSwitches))
    }

    mutating func press(x: Int, y: Int, lengthMs: Int?) {
        lines += pressed ? heldLinesBeforePress() : leadIn()
        held = []
        lines.append("t \(x + 1) \(y + 1)")
        pressed = true
        lastLengthMs = lengthMs
    }

    func finished() -> String {
        let trailingChains = held.compactMap { item -> String? in
            if case .chain(let c) = item { return Self.chainLine(c) }
            return nil
        }
        return (lines + trailingChains).map { $0 + "\n" }.joined()
    }

    private func leadIn() -> [String] {
        held.compactMap { item -> String? in
            if case .chain(let c) = item { return Self.chainLine(c) }
            return nil
        } + Self.delayLines(Self.firstWaitMs)
    }

    private func heldLinesBeforePress() -> [String] {
        var result: [String] = []
        var waitOfThisStretch: Int?
        var replaced = false
        var keptSincePress = 0
        func flushWait() {
            if let waitOfThisStretch { result += Self.delayLines(waitOfThisStretch) }
            waitOfThisStretch = nil
        }
        for item in held {
            switch item {
            case .chain(let c):
                flushWait()
                result.append(Self.chainLine(c))
            case .wait(let milliseconds, let preservingSwitches):
                if preservingSwitches {
                    flushWait()
                    // A negative wait rewinds song time while the move is pending too.
                    // Keep its sign so later presses stay on the same side of the deadline.
                    result += milliseconds < 0 ? ["d \(milliseconds)"] : Self.delayLines(milliseconds)
                    keptSincePress += milliseconds
                } else if let lastLengthMs {
                    if !replaced { result += Self.delayLines(max(0, lastLengthMs - keptSincePress)) }
                    replaced = true
                } else {
                    waitOfThisStretch = (waitOfThisStretch ?? 0) + milliseconds
                }
            }
        }
        flushWait()
        return result
    }

    private static func chainLine(_ c: Int) -> String { "c \(c + 1)" }

    /// The pack reader takes a delay only up to Int32.max, so a longer wait is written as several
    /// `d` lines adding up to it. A wait of 0 or less writes nothing.
    private static func delayLines(_ milliseconds: Int) -> [String] {
        let longest = Int(Int32.max)
        return stride(from: 0, to: milliseconds, by: longest).map { "d \(min(longest, milliseconds - $0))" }
    }
}

/// The single previous version of a pack's autoPlay, kept next to it as `<name>_previous`, the name the
/// other apps use.
nonisolated enum AutoPlayBackup {
    static func name(of autoPlayFile: URL) -> String { autoPlayFile.lastPathComponent + "_previous" }

    /// The previous version, or nil when the pack has none.
    static func file(of autoPlayFile: URL) -> URL? {
        let folder = autoPlayFile.deletingLastPathComponent()
        let previous = folder.appendingPathComponent(name(of: autoPlayFile))
        if FileManager.default.fileExists(atPath: previous.path) { return isFile(previous) ? previous : nil }
        // Older releases of both apps kept one for every mapping, named by the time it was made. The
        // oldest is the pack's own autoPlay. Its name tells the order: renaming kept the file's own date.
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let oldest = names.compactMap { name in dated(name).map { (name: name, date: $0) } }
            .filter { isFile(folder.appendingPathComponent($0.name)) }
            .min { ($0.date, $0.name) < ($1.date, $1.name) }
        return oldest.map { folder.appendingPathComponent($0.name) }
    }

    /// The digits of `autoPlay_yyyy_MM_dd-HH_mm_ss`, written in the digits of the device's language, and
    /// of the number Android added to a second one made in the same second.
    private static func dated(_ name: String) -> String? {
        guard let match = name.wholeMatch(of: /autoPlay_(\d{4})_(\d{2})_(\d{2})-(\d{2})_(\d{2})_(\d{2})(?:-(\d{1,9}))?/) else { return nil }
        func digits(_ text: Substring) -> String { text.compactMap(\.wholeNumberValue).map(String.init).joined() }
        let parts = match.output
        let sequence = Int(parts.7.map(digits) ?? "1") ?? 1
        return [parts.1, parts.2, parts.3, parts.4, parts.5, parts.6].map(digits).joined() + String(format: "%09d", sequence)
    }

    private static func isFile(_ url: URL) -> Bool {
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) && !isFolder.boolValue
    }
}
