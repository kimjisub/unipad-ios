import Foundation

/// A pad on a chain, 0-based: `x` is the row from the top and `y` the column from the left.
nonisolated struct PadPlace: Hashable, Sendable {
    var chain: Int
    var x: Int
    var y: Int
}

/// A sound mapped to a pad. `loop` and `wormhole` are the stored values, as in `Sound`.
nonisolated struct MappedSound: Equatable, Identifiable, Sendable {
    let id: Int
    let pad: PadPlace
    let name: String
    let loop: Int
    let wormhole: Int
}

/// The pack's keySound file. A pad plays its lines in file order, one for each press, so changing the
/// order only exchanges those lines and leaves the lines of other pads where they are. Lines that are
/// not read (comments, pads the pack lacks) always stay.
nonisolated struct KeySoundDocument: Sendable {
    let text: PackText
    private let grid: PackGrid
    /// Each pad's sounds in the order presses play them, those whose file is missing included.
    let byPad: [PadPlace: [MappedSound]]

    init(_ text: PackText, grid: PackGrid) {
        self.text = text
        self.grid = grid
        byPad = Dictionary(grouping: text.lines.compactMap { Self.read($0, grid: grid) }, by: \.pad)
    }

    func sounds(of pad: PadPlace) -> [MappedSound] { byPad[pad] ?? [] }

    /// Adds `names` as the pad's last sounds, right under its other lines.
    func adding(_ names: [String], to pad: PadPlace) -> KeySoundDocument {
        let last = sounds(of: pad).last?.id
        let index = last.flatMap { id in text.lines.firstIndex { $0.id == id } }.map { $0 + 1 } ?? text.lines.count
        return changed { $0.insert(names.map { "\(pad.chain + 1) \(pad.x + 1) \(pad.y + 1) \($0)" }, at: index) }
    }

    func removing(_ id: Int) -> KeySoundDocument {
        changed { $0.lines.removeAll { $0.id == id } }
    }

    /// Moves the pad's `from`th sound to be its `to`th.
    func moving(_ pad: PadPlace, from: Int, to: Int) -> KeySoundDocument {
        let sounds = sounds(of: pad)
        guard sounds.indices.contains(from), sounds.indices.contains(to), from != to else { return self }
        let ids = Set(sounds.map(\.id))
        let places = text.lines.indices.filter { ids.contains(text.lines[$0].id) }
        var order = places.map { text.lines[$0] }
        order.insert(order.remove(at: from), at: to)
        return changed { text in
            for (place, line) in zip(places, order) {
                text.lines[place] = PackTextLine(id: line.id, text: line.text, end: text.lines[place].end)
            }
        }
    }

    // Tokens of `chain x y sound loop wormhole`.
    private static let loopToken = 4
    private static let wormholeToken = 5

    func withLoop(_ loop: Int, of id: Int) -> KeySoundDocument {
        changing(id) { PackText.replacingToken(Self.loopToken, in: $0, with: String(loop + 1)) }
    }

    /// `chain` is 0-based, or `Sound.noWormhole` to stay on the chain.
    func withWormhole(_ chain: Int, of id: Int) -> KeySoundDocument {
        guard let sound = byPad.values.joined().first(where: { $0.id == id }), sound.wormhole != chain else { return self }
        return changing(id) {
            PackText.replacingToken(Self.wormholeToken, in: $0, with: String(chain + 1), defaults: [Self.loopToken: "1"])
        }
    }

    private func changing(_ id: Int, _ edit: (String) -> String) -> KeySoundDocument {
        guard let index = text.lines.firstIndex(where: { $0.id == id }) else { return self }
        return changed { $0.lines[index].text = edit($0.lines[index].text) }
    }

    private func changed(_ change: (inout PackText) -> Void) -> KeySoundDocument {
        var text = text
        change(&text)
        return KeySoundDocument(text, grid: grid)
    }

    private static func read(_ line: PackTextLine, grid: PackGrid) -> MappedSound? {
        guard case .mapped(let read) = KeySoundLine.read(line.text[...], grid: grid), read.wrongPlace == nil else { return nil }
        return MappedSound(id: line.id, pad: PadPlace(chain: read.chain, x: read.x, y: read.y),
                           name: read.name, loop: read.loop, wormhole: read.wormhole)
    }
}
