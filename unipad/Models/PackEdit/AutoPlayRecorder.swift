import Foundation

/// Writes what a hand plays as autoplay. Times are any millisecond clock that does not go back; the
/// recording starts at the first press.
///
/// A chain moved by a sound is not written, as reading the file moves it again. The hand may still press
/// a moment before the screen has followed such a move, so each press is checked against the chain the
/// file would be on there, and gets a chain line only where the two differ.
nonisolated struct AutoPlayRecorder {
    private let grid: PackGrid
    private var lines: [String] = []
    private var timeline: AutoPlayTimeline
    private var lastMs: Int64 = 0
    private(set) var presses = 0

    init(grid: PackGrid, wormholeOf: @escaping (PadPlace, Int) -> Int) {
        self.grid = grid
        timeline = AutoPlayTimeline(grid: grid) { c, x, y, turn in wormholeOf(PadPlace(chain: c, x: x, y: y), turn) }
    }

    /// `held`: the release is recorded too, as the sound plays for as long as the pad is held.
    mutating func press(_ pad: PadPlace, held: Bool, at ms: Int64) {
        if presses == 0 {
            lastMs = ms
            write(.chain(pad.chain))
        } else {
            wait(until: ms)
            if timeline.chain != pad.chain { write(.chain(pad.chain)) }
        }
        presses += 1
        write(.press(x: pad.x, y: pad.y, release: !held))
    }

    mutating func release(x: Int, y: Int, at ms: Int64) {
        guard presses > 0 else { return }
        wait(until: ms)
        write(.release(x: x, y: y))
    }

    /// The person chose `chain`; a chain chosen before the first press is only where the song starts.
    mutating func choose(chain: Int, at ms: Int64) {
        guard presses > 0 else { return }
        wait(until: ms)
        write(.chain(chain))
    }

    /// The recording, or nil when nothing was pressed.
    func finished() -> AutoPlayDocument? {
        presses == 0 ? nil : AutoPlayDocument(PackText(lines.map { $0 + "\n" }.joined()), grid: grid)
    }

    private mutating func wait(until ms: Int64) {
        let wait = min(max(ms - lastMs, 0), Int64(Int32.max))
        guard wait > 0 else { return }
        lastMs += wait
        write(.wait(Int(wait)))
    }

    private mutating func write(_ line: AutoPlayLine) {
        switch line {
        case .press(let x, let y, let release): lines.append("\(release ? "t" : "o") \(x + 1) \(y + 1)")
        case .release(let x, let y): lines.append("f \(x + 1) \(y + 1)")
        case .chain(let c): lines.append("c \(c + 1)")
        case .wait(let ms): lines.append("d \(ms)")
        case .blank, .bad: return
        }
        timeline.add(line)
    }
}
