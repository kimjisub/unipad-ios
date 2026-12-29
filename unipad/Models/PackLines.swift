import Foundation

// How one line of a pack's text tables is read. `UniPackFolder` plays packs by these rules and the pack
// editor changes lines by them, so an edited line always means what the play screen will do.

nonisolated enum PackLineRules {
    /// Trimmed from both ends of every line. U+FEFF is included: two files joined into one leave a
    /// byte order mark at the start of a line, and Android and the web read that line.
    private static let trim = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}"))

    /// The part of `line` that is read, as a slice so that its place in the line stays known.
    static func trimmed(_ line: Substring) -> Substring {
        let scalars = line.unicodeScalars
        guard let first = scalars.firstIndex(where: { !trim.contains($0) }),
              let last = scalars.lastIndex(where: { !trim.contains($0) }) else { return line[line.endIndex...] }
        return line[first..<scalars.index(after: last)]
    }

    static func tokens(_ line: Substring) -> [Substring] {
        trimmed(line).split(whereSeparator: \.isWhitespace)
    }

    /// A number field of keySound, keyLED or autoPlay, read as Android's `toInt()` reads it: a signed
    /// decimal that fits in 32 bits. A larger value is a format error rather than a number outside the
    /// pack, and turning it into a 0-based index (`- 1`) cannot overflow.
    static func int(_ token: (some StringProtocol)?) -> Int? {
        token.flatMap { Int32($0) }.map(Int.init)
    }
}

/// A pack's table size: `rows` is `buttonX`, counted from the top, and `columns` is `buttonY`.
nonisolated struct PackGrid: Equatable, Sendable {
    var chains = 0
    var rows = 0
    var columns = 0
}

/// One keySound line. Indexes, loop and wormhole are the stored, 0-based values.
nonisolated enum KeySoundLine {
    /// Blank or too short to say anything; not reported.
    case skipped
    case badFormat
    case mapped(Mapped)

    struct Mapped {
        let chain: Int
        let x: Int
        let y: Int
        let name: String
        let loop: Int
        /// The nearest chain the pack has when the line names one it lacks.
        let wormhole: Int
        let wormholeMoved: Bool
        /// What is wrong with the pad, nil when the pack has it.
        let wrongPlace: String?
    }

    /// Same tolerance as Android: one or two tokens are skipped silently, three tokens are reported, and
    /// a non-numeric loop or wormhole drops the whole line.
    static func read(_ line: Substring, grid: PackGrid) -> KeySoundLine {
        let split = PackLineRules.tokens(line)
        if split.count <= 2 { return .skipped }
        guard split.count > 3, let c = PackLineRules.int(split[0]), let x = PackLineRules.int(split[1]),
              let y = PackLineRules.int(split[2]) else { return .badFormat }
        var loop = 0
        var wormhole = Sound.noWormhole
        if split.count >= 5 {
            guard let written = PackLineRules.int(split[4]) else { return .badFormat }
            loop = written - 1
        }
        if split.count >= 6 {
            guard let written = PackLineRules.int(split[5]) else { return .badFormat }
            wormhole = written - 1
        }
        // The sound still plays and moves to the nearest chain the pack has. A chain it lacks would become
        // autoPlay's current chain, and practice would light that chain's button past the end of the round
        // button table.
        let moved = wormhole != Sound.noWormhole && !(0..<grid.chains).contains(wormhole)
        let wrongPlace = !(0..<grid.chains).contains(c - 1) ? "chain"
            : !(0..<grid.rows).contains(x - 1) ? "x" : !(0..<grid.columns).contains(y - 1) ? "y" : nil
        return .mapped(Mapped(
            chain: c - 1, x: x - 1, y: y - 1, name: String(split[3]), loop: loop,
            wormhole: moved ? min(max(wormhole, 0), grid.chains - 1) : wormhole,
            wormholeMoved: moved, wrongPlace: wrongPlace))
    }
}

/// One autoPlay line, with 0-based indexes inside the pack's grid.
nonisolated enum AutoPlayLine: Equatable, Sendable {
    case blank
    /// Not read; `what` is the part that is incorrect.
    case bad(String)
    /// `on` and `touch`; `release`: the line also lets the pad go.
    case press(x: Int, y: Int, release: Bool)
    case release(x: Int, y: Int)
    case chain(Int)
    case wait(Int)

    static func read(_ line: Substring, grid: PackGrid) -> AutoPlayLine {
        let split = PackLineRules.tokens(line)
        guard let option = split.first else { return .blank }
        switch option {
        case "on", "o", "touch", "t", "off", "f":
            guard let x = PackLineRules.int(split[safe: 1]), let y = PackLineRules.int(split[safe: 2]) else { return .bad("format") }
            guard (0..<grid.rows).contains(x - 1) else { return .bad("x") }
            guard (0..<grid.columns).contains(y - 1) else { return .bad("y") }
            if option == "off" || option == "f" { return .release(x: x - 1, y: y - 1) }
            return .press(x: x - 1, y: y - 1, release: option == "touch" || option == "t")
        case "chain", "c":
            guard let c = PackLineRules.int(split[safe: 1]) else { return .bad("format") }
            return (0..<grid.chains).contains(c - 1) ? .chain(c - 1) : .bad("chain")
        case "delay", "d":
            return PackLineRules.int(split[safe: 1]).map(AutoPlayLine.wait) ?? .bad("format")
        default:
            return .bad("format")
        }
    }
}

/// Turns autoPlay lines into what is played.
///
/// A sound's wormhole moves the chain 100 ms of song time after its press, as a hand press does. Presses
/// before that keep the current chain and continue its queues. A wait is split where a move falls inside
/// it, so the song keeps its length.
nonisolated struct AutoPlayTimeline {
    private static let wormholeDelayMs: Int64 = 100

    private(set) var elements: [AutoPlay.Element] = []
    private var sourceElements: [AutoPlay.Element] = []
    /// The chain the next press lands on.
    private(set) var chain = 0
    private var turns: [[Int]]
    private var songTime: Int64 = 0
    private var pending: [(time: Int64, chain: Int)] = []
    /// The wormhole of the sound a press plays: chain, x, y and the press's turn.
    private let wormholeOf: (Int, Int, Int, Int) -> Int

    init(grid: PackGrid, wormholeOf: @escaping (Int, Int, Int, Int) -> Int) {
        turns = Array(repeating: [Int](repeating: 0, count: grid.columns), count: grid.rows)
        self.wormholeOf = wormholeOf
    }

    var autoPlay: AutoPlay { AutoPlay(elements: elements, sourceElements: sourceElements) }

    /// Returns the place in `elements` of the press the line makes, if it makes one.
    @discardableResult
    mutating func add(_ line: AutoPlayLine) -> Int? {
        switch line {
        case .blank, .bad: return nil
        default: break
        }
        // Only valid commands reach here. Deadlines win ties with file commands; invalid lines
        // cannot bring a switch forward. A touch releases on its press's page.
        applySwitches(through: songTime)
        switch line {
        case .press(let x, let y, let release):
            return press(x: x, y: y, release: release)
        case .release(let x, let y):
            append(.off(x: x, y: y, currChain: chain))
        case .chain(let c):
            pending.removeAll()
            moveToChain(c)
            sourceElements.append(.chain(c: c))
        case .wait(let delay):
            sourceElements.append(.delay(delay: delay))
            let end = songTime + Int64(delay)
            applySwitches(through: end)
            if songTime != end || delay == 0 { elements.append(.delay(delay: Int(end - songTime))) }
            songTime = end
        case .blank, .bad: break
        }
        return nil
    }

    /// Normal EOF settles remaining moves without adding time. Stop cancels the runner before it
    /// reaches these elements, so a stopped song never flushes its outstanding switches.
    mutating func finish() {
        for next in pending { moveToChain(next.chain) }
        pending.removeAll()
    }

    private mutating func append(_ element: AutoPlay.Element) {
        elements.append(element)
        sourceElements.append(element)
    }

    private mutating func press(x: Int, y: Int, release: Bool) -> Int {
        let place = elements.count
        let turn = turns[x][y]
        turns[x][y] += 1
        append(.on(x: x, y: y, currChain: chain, num: turn))
        if release { append(.off(x: x, y: y, currChain: chain)) }
        let wormhole = wormholeOf(chain, x, y, turn)
        if wormhole != Sound.noWormhole {
            let deadline = songTime + Self.wormholeDelayMs
            let index = pending.firstIndex { $0.time > deadline } ?? pending.endIndex
            pending.insert((deadline, wormhole), at: index)
        }
        return place
    }

    private mutating func moveToChain(_ c: Int) {
        chain = c
        elements.append(.chain(c: c))
        for x in turns.indices { turns[x] = [Int](repeating: 0, count: turns[x].count) }
    }

    private mutating func applySwitches(through end: Int64) {
        var applied = 0
        for next in pending {
            guard next.time <= end else { break }
            if next.time > songTime {
                elements.append(.delay(delay: Int(next.time - songTime)))
                songTime = next.time
            }
            moveToChain(next.chain)
            applied += 1
        }
        pending.removeFirst(applied)
    }
}
