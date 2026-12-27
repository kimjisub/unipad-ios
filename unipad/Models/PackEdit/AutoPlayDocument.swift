import Foundation

/// One press of the autoplay. `pad` has the chain the press lands on, a sound's own chain move included,
/// and `turn` says which of the pad's sounds it plays. `gapMs` is the wait until the next press, nil for
/// the last one. `element` is the press's place in `AutoPlayReading.elements`.
nonisolated struct AutoPlayStep: Equatable, Identifiable, Sendable {
    let id: Int
    let pad: PadPlace
    let turn: Int
    let gapMs: Int?
    let element: Int
}

/// What the autoplay means with a given sound table.
nonisolated struct AutoPlayReading: Sendable {
    var autoPlay = AutoPlay(elements: [])
    var steps: [AutoPlayStep] = []
    var elements: [AutoPlay.Element] { autoPlay.elements }
}

/// The pack's autoPlay file. Editing a step touches only its own lines: releases, chain lines and lines
/// that are not read keep their place, and a chain moved by a sound is never written down.
nonisolated struct AutoPlayDocument: Sendable {
    let text: PackText
    let grid: PackGrid
    /// What each line of `text` says, in the same order.
    private let read: [AutoPlayLine]

    init(_ text: PackText, grid: PackGrid) {
        self.init(text, grid: grid, read: text.lines.map { AutoPlayLine.read($0.text[...], grid: grid) })
    }

    private init(_ text: PackText, grid: PackGrid, read: [AutoPlayLine]) {
        self.text = text
        self.grid = grid
        self.read = read
    }

    /// Reads the steps; `wormholeOf` answers the chain move of the sound a press plays.
    func reading(wormholeOf: @escaping (PadPlace, Int) -> Int) -> AutoPlayReading {
        var timeline = AutoPlayTimeline(grid: grid) { c, x, y, turn in wormholeOf(PadPlace(chain: c, x: x, y: y), turn) }
        var presses: [(id: Int, element: Int, wait: Int)] = []
        for (line, command) in zip(text.lines, read) {
            if let element = timeline.add(command) {
                presses.append((line.id, element, 0))
            } else if case .wait(let ms) = command, !presses.isEmpty {
                presses[presses.count - 1].wait += ms
            }
        }
        timeline.finish()
        let steps = presses.enumerated().compactMap { index, press -> AutoPlayStep? in
            guard case .on(let x, let y, let chain, let num) = timeline.elements[press.element] else { return nil }
            return AutoPlayStep(id: press.id, pad: PadPlace(chain: chain, x: x, y: y), turn: num,
                                gapMs: index < presses.count - 1 ? press.wait : nil, element: press.element)
        }
        return AutoPlayReading(autoPlay: timeline.autoPlay, steps: steps)
    }

    /// Gives the steps in `gaps` (by id) new waits until their next press, and the first press a new
    /// wait before it with `lead`. The difference goes to the last wait of the stretch, and to the ones
    /// before it when that is not enough, so a release or chain line in it keeps its time after the press.
    func withGaps(_ gaps: [Int: Int], lead: Int? = nil) -> AutoPlayDocument {
        var lines: [PackTextLine] = [], commands: [AutoPlayLine] = []
        lines.reserveCapacity(text.lines.count)
        commands.reserveCapacity(text.lines.count)
        /// Where the lines since the last press begin in the result.
        var stretch = 0
        var target = lead
        for (line, command) in zip(text.lines, read) {
            if case .press = command {
                if let target { retime(&lines, &commands, from: stretch, to: target) }
                target = gaps[line.id]
                stretch = lines.count + 1
            }
            lines.append(line)
            commands.append(command)
        }
        var text = text
        text.lines = lines
        return AutoPlayDocument(text, grid: grid, read: commands)
    }

    private func retime(_ lines: inout [PackTextLine], _ commands: inout [AutoPlayLine], from start: Int, to target: Int) {
        let waits = commands.indices[start...].compactMap { index -> (index: Int, ms: Int)? in
            if case .wait(let ms) = commands[index] { (index, ms) } else { nil }
        }
        var left = target - waits.reduce(0) { $0 + $1.ms }
        if left == 0 { return }
        guard !waits.isEmpty else {
            lines.append(.new("d \(left)", end: text.newline))
            commands.append(.wait(left))
            return
        }
        for wait in waits.reversed() {
            // A wait gives up at most its own length; the first one asked takes all that is added.
            let next = left >= 0 ? wait.ms + left : wait.ms + max(left, -max(wait.ms, 0))
            if next != wait.ms {
                lines[wait.index].text = PackText.replacingToken(1, in: lines[wait.index].text, with: String(next))
                commands[wait.index] = .wait(next)
            }
            left -= next - wait.ms
            if left == 0 { return }
        }
    }

    /// Removes a press. The waits stay, so everything else keeps its time in the song. The release that
    /// answers the press goes with it, unless the pad was already held by an earlier press.
    func removingStep(_ id: Int) -> AutoPlayDocument {
        guard let at = text.lines.firstIndex(where: { $0.id == id }),
              case .press(let x, let y, let release) = read[at] else { return self }
        var removed: Set<Int> = [at]
        if !release, !isHeld(x: x, y: y, before: at) {
            search: for index in (at + 1)..<max(at + 1, read.count) {
                switch read[index] {
                case .press(x, y, _): break search
                case .release(x, y):
                    removed.insert(index)
                    break search
                default: continue
                }
            }
        }
        var text = text
        text.lines = text.lines.indices.filter { !removed.contains($0) }.map { text.lines[$0] }
        return AutoPlayDocument(text, grid: grid, read: read.indices.filter { !removed.contains($0) }.map { read[$0] })
    }

    private func isHeld(x: Int, y: Int, before index: Int) -> Bool {
        for command in read[..<index].reversed() {
            switch command {
            case .release(x, y): return false
            case .press(x, y, let release): return !release
            default: continue
            }
        }
        return false
    }
}
