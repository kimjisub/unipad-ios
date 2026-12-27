import Foundation

/// Everything the editor may change, as one value. Nothing of it reaches the pack folder until it is
/// saved; `newSounds` maps the names of added sounds to the copies kept outside the pack meanwhile.
nonisolated struct PackDraft: Equatable, Sendable {
    var info: InfoDocument
    var keySound: KeySoundDocument
    var autoPlay: AutoPlayDocument?
    var newSounds: [String: URL] = [:]
    var fit: AutoPlayFit?

    static func == (a: PackDraft, b: PackDraft) -> Bool {
        a.fit?.id == b.fit?.id && a.newSounds == b.newSounds && a.info.text.hasSameContent(as: b.info.text)
            && a.keySound.text.hasSameContent(as: b.keySound.text) && sameAutoPlay(a.autoPlay, b.autoPlay)
    }

    static func sameAutoPlay(_ a: AutoPlayDocument?, _ b: AutoPlayDocument?) -> Bool {
        switch (a, b) {
        case (nil, nil): true
        case (let a?, let b?): a.text.hasSameContent(as: b.text)
        default: false
        }
    }
}

/// A fitting of the autoplay that has not been saved: the waits it replaced, by step id.
nonisolated struct AutoPlayFit: Sendable {
    let id = UUID()
    let before: AutoPlayDocument
    let after: AutoPlayDocument
    let oldGaps: [Int: Int]
}

/// A pack's sound files by the names keySound can use, read once when the pack is opened.
nonisolated struct PackSounds: Sendable {
    struct File: Equatable, Sendable {
        /// The path below `sounds` as keySound writes it.
        let name: String
        let url: URL
    }

    /// Every sound in the pack, sorted by name.
    let files: [File]
    private let folder: URL?
    private let index: PackFileFinder.Index
    /// Added sounds go to the folder's top level, where both what a file is called and what it is
    /// stored as are taken.
    private let taken: Set<String>

    init(folder: URL?) {
        self.folder = folder
        let entries = folder.map { ImportedSoundPaths.files(in: $0) } ?? []
        let index = PackFileFinder.Index(entries: entries)
        self.index = index
        files = entries
            .filter { entry in
                !(entry.name.split(separator: "/").last?.hasPrefix(".") ?? true) && index.match(entry.name) == entry.stored
            }
            .sorted { $0.name.utf16.lexicographicallyPrecedes($1.name.utf16) }
            .compactMap { entry in folder.map { File(name: entry.name, url: $0.appendingPathComponent(entry.stored)) } }
        let listed = folder.flatMap { try? FileManager.default.contentsOfDirectory(atPath: $0.path) } ?? []
        taken = Set((entries.map(\.name) + listed).map(Self.folded))
    }

    /// The pack's file keySound's `name` plays.
    func find(_ name: String) -> URL? {
        guard let folder, let path = PackFileFinder.normalizedPath(name), let stored = index.match(path) else { return nil }
        return folder.appendingPathComponent(stored)
    }

    private static let longestExtension = 10
    private static let longestNameBytes = 180

    /// Names that differ only in case or Unicode composition are one file on some storage.
    private static func folded(_ name: String) -> String {
        name.precomposedStringWithCanonicalMapping.uppercased().lowercased()
    }

    /// Whether keySound can name the file: its fields are separated by spaces.
    static func canName(_ name: String) -> Bool {
        PackLineRules.tokens(name[...]).count == 1 && PackLineRules.trimmed(name[...]).utf8.count == name.utf8.count
    }

    /// A name for a sound added from `display`: one token for keySound's format, allowed on every
    /// storage, and used by no other sound of the pack or in `used`.
    func newName(for display: String, used: Set<String>) -> String {
        let last = display.split(omittingEmptySubsequences: false) { $0 == "/" || $0 == "\\" }.last ?? ""
        var clean = ""
        var afterSpace = false
        for scalar in String(last).precomposedStringWithCanonicalMapping.unicodeScalars {
            // A run of spaces becomes one underscore.
            if scalar.properties.isWhitespace {
                if !afterSpace { clean += "_" }
                afterSpace = true
                continue
            }
            afterSpace = false
            switch scalar.properties.generalCategory {
            case .format, .unassigned: continue
            case .control: clean += "_"
            default: clean.unicodeScalars.append("\\/:*?\"<>|".unicodeScalars.contains(scalar) ? "_" : scalar)
            }
        }
        clean = String(clean.drop { $0 == "." })
        let dot = clean.lastIndex(of: ".").flatMap { index in
            index > clean.startIndex && clean.distance(from: index, to: clean.endIndex) <= Self.longestExtension ? index : nil
        }
        let suffix = dot.map { String(clean[$0...]) } ?? ""
        var base = "", bytes = 0
        for character in dot.map({ clean[..<$0] }) ?? clean[...] {
            // Cut between characters to what file systems allow (255 bytes), with room for a number.
            bytes += String(character).utf8.count
            if bytes > Self.longestNameBytes { break }
            base.append(character)
        }
        if base.isEmpty { base = "sound" }
        let occupied = taken.union(used.map(Self.folded))
        var number = 1
        while true {
            let name = number == 1 ? base + suffix : "\(base)_\(number)\(suffix)"
            if !occupied.contains(Self.folded(name)) { return name }
            number += 1
        }
    }
}

/// A sound of a pad as it will play: `turn` counts only the sounds whose file exists, as presses do.
nonisolated struct DraftSound: Equatable, Identifiable, Sendable {
    let mapped: MappedSound
    let file: URL?
    let turn: Int
    var id: Int { mapped.id }
}

/// What a draft means: the sounds of each pad and the autoplay they make. Made again for each draft.
nonisolated struct DraftReading: Sendable {
    let grid: PackGrid
    private let pads: [PadPlace: [DraftSound]]
    private let playable: [PadPlace: [DraftSound]]
    let autoPlay: AutoPlayReading?

    init(_ draft: PackDraft, sounds: PackSounds, grid: PackGrid) {
        self.grid = grid
        let pads = draft.keySound.byPad.mapValues { list in
            var turn = 0
            return list.map { mapped -> DraftSound in
                guard let file = sounds.find(mapped.name) ?? draft.newSounds[mapped.name] else {
                    return DraftSound(mapped: mapped, file: nil, turn: -1)
                }
                defer { turn += 1 }
                return DraftSound(mapped: mapped, file: file, turn: turn)
            }
        }
        let playable = pads.mapValues { $0.filter { $0.file != nil } }
        self.pads = pads
        self.playable = playable
        autoPlay = draft.autoPlay?.reading { Self.sound($0, turn: $1, in: playable)?.mapped.wormhole ?? Sound.noWormhole }
    }

    func sounds(of pad: PadPlace) -> [DraftSound] { pads[pad] ?? [] }

    /// The sound the pad's `turn`th press plays.
    func sound(at pad: PadPlace, turn: Int) -> DraftSound? { Self.sound(pad, turn: turn, in: playable) }

    private static func sound(_ pad: PadPlace, turn: Int, in playable: [PadPlace: [DraftSound]]) -> DraftSound? {
        guard let sounds = playable[pad], !sounds.isEmpty else { return nil }
        return sounds[turn % sounds.count]
    }
}
