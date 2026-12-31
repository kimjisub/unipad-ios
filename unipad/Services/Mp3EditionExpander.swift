import AVFoundation

/// Turns an unpacked store pack received as its MP3 edition back into the pack people always got:
/// every MP3 under `sounds` is decoded once into a 16-bit PCM WAV of the same name, and the
/// keySound lines naming it name that file instead. Opening and exporting the pack then work
/// exactly as with the original.
///
/// Any doubt fails the whole pack: a sound the decoder cannot read to its end, a file that already
/// has a decoded sound's name, a keySound that is not UTF-8, or a rewritten line that no longer
/// finds its sound. The caller then discards the folder and receives the original.
nonisolated struct Mp3EditionExpander: Sendable {
    enum Failure: Error, Equatable {
        case ambiguousLayout
        case nameTaken(String)
        case unreadableNames
        case soundNotFound(String)
        case undecodable(String)
    }

    /// Writes the sound in the first file to the second as a WAV.
    typealias Decode = @Sendable (URL, URL) async throws -> Void

    static let maximumParallelism = 4

    /// Files decoded at once. Each is streamed, so memory does not grow with a sound's length.
    var parallelism = min(maximumParallelism, ProcessInfo.processInfo.activeProcessorCount)
    var decode: Decode = { try Mp3WaveWriter.write($0, to: $1) }

    /// Decodes the pack in `root` and returns how many sounds that took. `beforeEachFile` may hold
    /// up the next file or throw to stop; `onProgress` hears the finished and total file counts.
    @concurrent
    @discardableResult
    func expand(
        _ root: URL,
        beforeEachFile: @escaping @Sendable () async throws -> Void = {},
        onProgress: @Sendable (_ done: Int, _ total: Int) async -> Void = { _, _ in }
    ) async throws -> Int {
        guard let plan = try Plan(root: root) else { return 0 }
        let sounds = plan.sounds
        await onProgress(0, sounds.count)

        try await withThrowingTaskGroup(of: Void.self) { group in
            var waiting = sounds.makeIterator()
            func startNext() {
                guard let sound = waiting.next() else { return }
                group.addTask { [decode] in
                    try await beforeEachFile()
                    try Task.checkCancellation()
                    try await decode(sound.mp3, sound.wav)
                    // Freed at once, so decoding needs little more space than the finished pack.
                    try FileManager.default.removeItem(at: sound.mp3)
                }
            }
            for _ in 0..<max(1, min(parallelism, Self.maximumParallelism)) { startNext() }
            var done = 0
            while try await group.next() != nil {
                done += 1
                await onProgress(done, sounds.count)
                startNext()
            }
        }

        try Task.checkCancellation()
        try plan.renameSounds()
        return sounds.count
    }
}

/// Everything that is to change, worked out before any file does.
private nonisolated struct Plan {
    struct Sound {
        /// Path below the sounds folder.
        let stored: String
        let mp3: URL
        let wav: URL
    }

    let sounds: [Sound]
    private let soundsFolder: URL
    private let catalogs: [(folder: URL, entries: [ImportedSoundPaths.Entry])]
    private let keySound: (file: URL, text: String, names: [(name: String, wav: URL)])?

    /// Nil for a pack without MP3 sounds, which is left as it is.
    init?(root: URL) throws {
        let children = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        func named(_ name: String, isFolder: Bool) throws -> URL? {
            let matches = children.filter { $0.lastPathComponent.lowercased() == name && $0.hasDirectoryPath == isFolder }
            guard matches.count <= 1 else { throw Mp3EditionExpander.Failure.ambiguousLayout }
            return matches.first
        }
        guard let folder = try named("sounds", isFolder: true) else { return nil }

        let files = ImportedSoundPaths.files(in: folder)
        let sounds = files.compactMap { file -> Sound? in
            guard let wav = Self.wavName(file.stored) else { return nil }
            return Sound(stored: file.stored, mp3: folder.appendingPathComponent(file.stored),
                         wav: folder.appendingPathComponent(wav))
        }
        guard !sounds.isEmpty else { return nil }

        // Without regard to case, as the pack is also read on disks that ignore it.
        var taken = Set(files.map { $0.stored.lowercased() })
        for sound in sounds {
            let name = sound.wav.lastPathComponent
            guard let wav = Self.wavName(sound.stored), taken.insert(wav.lowercased()).inserted else {
                throw Mp3EditionExpander.Failure.nameTaken(name)
            }
        }

        self.sounds = sounds
        soundsFolder = folder
        catalogs = try Self.renamedCatalogs(in: folder)
        if let file = try named("keysound", isFolder: false) {
            let renamed = try Self.renamed(keySound: file, sounds: sounds, in: folder)
            keySound = (file, renamed.text, renamed.names)
        } else {
            keySound = nil
        }
    }

    /// Points the catalogs and keySound at the decoded files, then checks that each rewritten name
    /// is found the way the pack reader looks for it.
    func renameSounds() throws {
        for catalog in catalogs {
            try ImportedSoundPaths.write(catalog.entries, in: catalog.folder)
        }
        guard let keySound else { return }
        try Data(keySound.text.utf8).write(to: keySound.file, options: .atomic)
        let finder = PackFileFinder()
        for (name, wav) in keySound.names where finder.file(name, in: soundsFolder)?.path != wav.path {
            throw Mp3EditionExpander.Failure.soundNotFound(name)
        }
    }

    /// `name` with `.wav` in place of its `.mp3`, or nil when it does not end in `.mp3`.
    private static func wavName(_ name: String) -> String? {
        name.lowercased().hasSuffix(".mp3") ? name.dropLast(4) + ".wav" : nil
    }

    private static func renamedCatalogs(in folder: URL) throws -> [(folder: URL, entries: [ImportedSoundPaths.Entry])] {
        try FileManager.default.subpathsOfDirectory(atPath: folder.path)
            .filter { ($0 as NSString).lastPathComponent == ImportedSoundPaths.fileName }
            .map { path in
                let parent = folder.appendingPathComponent(path).deletingLastPathComponent()
                guard let entries = ImportedSoundPaths.read(in: parent) else {
                    throw Mp3EditionExpander.Failure.unreadableNames
                }
                return (parent, try entries.map { entry in
                    guard let stored = wavName(entry.stored) else { return entry }
                    guard let name = wavName(entry.name) else { throw Mp3EditionExpander.Failure.unreadableNames }
                    return .init(name: name, stored: stored, archiveEntry: entry.archiveEntry.map { wavName($0) ?? $0 })
                })
            }
    }

    /// keySound with the sound column of each line naming a decoded file changed from `.mp3` to
    /// `.wav` and everything else as it was, and the new names with the file each must find.
    private static func renamed(
        keySound: URL, sounds: [Sound], in folder: URL
    ) throws -> (text: String, names: [(name: String, wav: URL)]) {
        let data = try Data(contentsOf: keySound)
        let text = String(decoding: data, as: UTF8.self)
        guard Data(text.utf8) == data else { throw Mp3EditionExpander.Failure.unreadableNames }

        let wavByMp3 = Dictionary(uniqueKeysWithValues: sounds.map { ($0.mp3.path, $0.wav) })
        let finder = PackFileFinder()
        var names: [(name: String, wav: URL)] = []
        var result = ""
        var rest = text[...]
        while !rest.isEmpty {
            let line = rest.prefix { !UniPackFolder.isLineEnd($0) }
            let column = soundColumn(of: line)
            if let column, let mp3 = finder.file(String(column), in: folder), let wav = wavByMp3[mp3.path] {
                guard let name = wavName(String(column)) else {
                    throw Mp3EditionExpander.Failure.soundNotFound(String(column))
                }
                names.append((name, wav))
                result += line[..<column.startIndex] + name + line[column.endIndex...]
            } else {
                result += line
            }
            rest = rest[line.endIndex...]
            if let end = rest.popFirst() { result.append(end) }
        }
        return (result, names)
    }

    /// The fourth column, split as the pack reader splits a line.
    private static func soundColumn(of line: Substring) -> Substring? {
        func isTrimmed(_ character: Character) -> Bool {
            character.unicodeScalars.allSatisfy(UniPackFolder.lineTrim.contains)
        }
        var trimmed = line.drop(while: isTrimmed)
        while let last = trimmed.last, isTrimmed(last) { trimmed.removeLast() }
        let columns = trimmed.split(maxSplits: 4, whereSeparator: \.isWhitespace)
        return columns.count > 3 ? columns[3] : nil
    }
}

/// Decodes a sound with the system decoder, which drops the delay and padding an MP3 encoder adds
/// as its LAME header records them, so the WAV starts and ends where the encoded sound did.
nonisolated enum Mp3WaveWriter {
    private static let headerSize = 44
    private static let framesPerRead: AVAudioFrameCount = 16_384

    static func write(_ source: URL, to destination: URL) throws {
        let undecodable = Mp3EditionExpander.Failure.undecodable(source.lastPathComponent)
        let file: AVAudioFile
        do {
            file = try AVAudioFile(forReading: source, commonFormat: .pcmFormatInt16, interleaved: true)
        } catch {
            throw undecodable
        }
        let format = file.processingFormat
        let frames = try SoundFileLimits.sourceFrameCount(file.length, sampleRate: format.sampleRate, channels: format.channelCount)
        guard frames > 0, format.channelCount <= 2,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: framesPerRead) else { throw undecodable }
        let bytesPerFrame = Int(format.channelCount) * MemoryLayout<Int16>.size

        try header(frames: Int(frames), bytesPerFrame: bytesPerFrame, format: format).write(to: destination, options: .withoutOverwriting)
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }
        try output.seekToEnd()

        var remaining = frames
        while remaining > 0 {
            try Task.checkCancellation()
            do {
                try file.read(into: buffer, frameCount: min(framesPerRead, remaining))
            } catch {
                throw undecodable
            }
            // The data ends before the length the file states: a cut file, not a shorter sound.
            guard buffer.frameLength > 0, let samples = buffer.int16ChannelData else { throw undecodable }
            // Samples are little-endian in memory on every Apple device, as a WAV stores them.
            try output.write(contentsOf: Data(bytesNoCopy: samples[0], count: Int(buffer.frameLength) * bytesPerFrame,
                                              deallocator: .none))
            remaining -= buffer.frameLength
        }
        try output.close()
    }

    private static func header(frames: Int, bytesPerFrame: Int, format: AVAudioFormat) -> Data {
        func le16(_ value: Int) -> Data { withUnsafeBytes(of: UInt16(value).littleEndian) { Data($0) } }
        func le32(_ value: Int) -> Data { withUnsafeBytes(of: UInt32(value).littleEndian) { Data($0) } }
        let rate = Int(format.sampleRate), bytes = frames * bytesPerFrame
        var data = Data("RIFF".utf8) + le32(headerSize - 8 + bytes) + Data("WAVEfmt ".utf8)
        data += le32(16) + le16(1) + le16(Int(format.channelCount))
        data += le32(rate) + le32(rate * bytesPerFrame) + le16(bytesPerFrame) + le16(16)
        data += Data("data".utf8) + le32(bytes)
        return data
    }
}
