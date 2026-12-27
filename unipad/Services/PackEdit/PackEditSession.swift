import Foundation

/// Why a draft was not saved. The pack is as it was before, and the draft is kept.
nonisolated enum PackSaveError: Error, Equatable {
    /// The pack's folder cannot be written.
    case readOnly
    case noSpace
    /// A file to be replaced is no longer the one that was opened.
    case changedOutside
    /// Writing failed, or the pack read back differed from the draft.
    case failed
}

/// A pack opened for editing: its files as they were read, and the draft they start as. Everything here
/// reads or writes files, so it is called off the main thread; the values it holds are plain memory.
nonisolated struct PackEditSession: Sendable {
    private struct Opened: Sendable {
        let url: URL
        let data: Data

        init(_ url: URL) throws {
            self.url = url
            data = try Data(contentsOf: url)
        }
    }

    enum OpenError: Error {
        case notAPack
    }

    private static let autoPlayName = "autoPlay"

    private let root: URL
    let grid: PackGrid
    let original: PackDraft
    let sounds: PackSounds
    /// Whether an earlier autoplay is kept beside the current one.
    let hasPreviousAutoPlay: Bool
    private let info: Opened
    private let keySound: Opened
    private let autoPlay: Opened?
    private let soundFolder: String

    /// Throws when the pack cannot be opened at all.
    init(opening root: URL) throws {
        let pack = UniPackFolder(rootFolder: root)
        pack.load()
        guard !pack.criticalError, let infoFile = pack.infoFile, let keySoundFile = pack.keySoundFile else { throw OpenError.notAPack }
        self.root = root
        grid = pack.grid
        info = try Opened(infoFile)
        keySound = try Opened(keySoundFile)
        autoPlay = try pack.autoPlayFile.map(Opened.init)
        hasPreviousAutoPlay = pack.autoPlayFile.flatMap(AutoPlayBackup.file(of:)) != nil
        soundFolder = pack.soundsDir?.lastPathComponent ?? "sounds"
        sounds = PackSounds(folder: pack.soundsDir)
        let grid = pack.grid
        original = PackDraft(
            info: InfoDocument(PackText(reading: info.data)),
            keySound: KeySoundDocument(PackText(reading: keySound.data), grid: grid),
            autoPlay: autoPlay.map { AutoPlayDocument(PackText(reading: $0.data), grid: grid) }
        )
    }

    func reading(of draft: PackDraft) -> DraftReading { DraftReading(draft, sounds: sounds, grid: grid) }

    func isChanged(_ draft: PackDraft) -> Bool {
        isInfoChanged(draft) || isKeySoundChanged(draft) || isAutoPlayChanged(draft)
    }

    private func isInfoChanged(_ draft: PackDraft) -> Bool { !draft.info.text.hasSameContent(as: original.info.text) }
    private func isKeySoundChanged(_ draft: PackDraft) -> Bool { !draft.keySound.text.hasSameContent(as: original.keySound.text) }
    private func isAutoPlayChanged(_ draft: PackDraft) -> Bool {
        draft.autoPlay != nil && !PackDraft.sameAutoPlay(draft.autoPlay, original.autoPlay)
    }

    /// The earlier autoplay, to go back to in the draft; saving then keeps the current one as the earlier.
    func previousAutoPlay() throws -> AutoPlayDocument? {
        guard let file = (autoPlay?.url).flatMap(AutoPlayBackup.file(of:)) else { return nil }
        return AutoPlayDocument(PackText(reading: try Data(contentsOf: file)), grid: grid)
    }

    // MARK: - Saving

    /// Writes the files `draft` changes, all or none, and returns the pack opened again. Added sounds are
    /// copied in only when a pad uses them, and no sound file is ever removed.
    func save(_ draft: PackDraft, transaction: PackFilesTransaction = PackFilesTransaction()) throws(PackSaveError) -> PackEditSession {
        guard isChanged(draft) else { return self }
        do {
            let changes = try changes(for: draft)
            guard FileManager.default.isWritableFile(atPath: root.path) else { throw PackSaveError.readOnly }
            // Space runs out, if it does, while the copies are made and before any file of the pack changes.
            try transaction.run(root, changes) { try verify(draft) }
            return try PackEditSession(opening: root)
        } catch let error as PackSaveError {
            throw error
        } catch {
            throw Self.isOutOfSpace(error) ? .noSpace : .failed
        }
    }

    private func changes(for draft: PackDraft) throws -> [PackFilesTransaction.Change] {
        try PackFilesTransaction.recover(root)
        var changes: [PackFilesTransaction.Change] = []
        func replace(_ opened: Opened, with text: PackText) throws {
            guard (try? Data(contentsOf: opened.url)) == opened.data else { throw PackSaveError.changedOutside }
            changes.append(.data(text.data, at: opened.url.lastPathComponent))
        }
        if isInfoChanged(draft) { try replace(info, with: draft.info.text) }
        if isKeySoundChanged(draft) {
            try replace(keySound, with: draft.keySound.text)
            let used = Set(draft.keySound.byPad.values.joined().map(\.name))
            let present = PackSounds(folder: root.appendingPathComponent(soundFolder))
            for (name, source) in draft.newSounds.sorted(by: { $0.key < $1.key }) where used.contains(name) && present.find(name) == nil {
                changes.append(.copy(of: source, at: "\(soundFolder)/\(name)"))
            }
        }
        if let new = draft.autoPlay, isAutoPlayChanged(draft) {
            if let autoPlay {
                try replace(autoPlay, with: new.text)
                changes.append(.data(autoPlay.data, at: AutoPlayBackup.name(of: autoPlay.url)))
            } else {
                guard !FileManager.default.fileExists(atPath: root.appendingPathComponent(Self.autoPlayName).path) else {
                    throw PackSaveError.changedOutside
                }
                changes.append(.data(new.text.data, at: Self.autoPlayName))
            }
        }
        return changes
    }

    /// Reads the pack as the play screen would and compares it with what the draft says.
    private func verify(_ draft: PackDraft) throws {
        func check(_ condition: Bool) throws { if !condition { throw PackSaveError.failed } }
        let pack = UniPackFolder(rootFolder: root, undoesInterruptedSave: false)
        pack.load()
        pack.loadSoundsAndAutoPlay()
        try check(!pack.criticalError && pack.grid == grid)
        try check(pack.title == draft.info[.title] && pack.producerName == draft.info[.producer])
        let reading = reading(of: draft)
        for chain in 0..<grid.chains {
            for x in 0..<grid.rows {
                for y in 0..<grid.columns {
                    let saved = Array(pack.soundTable?[chain][x][y] ?? Deque())
                    let wanted = reading.sounds(of: PadPlace(chain: chain, x: x, y: y)).filter { $0.file != nil }
                    try check(saved.count == wanted.count && zip(saved, wanted).allSatisfy(Self.isSame))
                }
            }
        }
        try check((pack.autoPlayTable?.elements ?? []) == (reading.autoPlay?.elements ?? []))
    }

    private static func isSame(_ saved: Sound, _ wanted: DraftSound) -> Bool {
        guard let file = wanted.file, saved.loop == wanted.mapped.loop, saved.wormhole == wanted.mapped.wormhole else { return false }
        if saved.file.standardizedFileURL.path == file.standardizedFileURL.path { return true }
        // An added sound was copied in under the name keySound gives it.
        func size(_ url: URL) -> Int? { try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize }
        return saved.file.lastPathComponent == wanted.mapped.name && size(saved.file) == size(file)
    }

    /// Whether writing failed because the storage is full.
    static func isOutOfSpace(_ error: Error) -> Bool {
        var next: NSError? = error as NSError
        while let error = next {
            if error.domain == NSCocoaErrorDomain, error.code == CocoaError.fileWriteOutOfSpace.rawValue { return true }
            if error.domain == NSPOSIXErrorDomain, [ENOSPC, EDQUOT].contains(Int32(error.code)) { return true }
            next = error.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return false
    }
}

extension AutoPlayFit {
    /// Fits the draft's waits to the lengths of its sounds as `UniPackAutoMapper` does, and gives the
    /// result as an edit of the document: every press comes when the mapper's would, and the lines the
    /// mapper drops stay.
    @concurrent nonisolated static func make(
        _ document: AutoPlayDocument, reading: DraftReading,
        soundLength: SoundLengthReader = UniPackAutoMapper.playableLengthMs,
        progress: @escaping @Sendable @MainActor (_ done: Int, _ total: Int) -> Void = { _, _ in }
    ) async throws -> AutoPlayFit {
        let autoPlay = reading.autoPlay ?? AutoPlayReading()
        let fitted = try await UniPackAutoMapper.fit(autoPlay.autoPlay, soundAt: { chain, x, y, turn in
            guard let sound = reading.sound(at: PadPlace(chain: chain, x: x, y: y), turn: turn), let file = sound.file else { return nil }
            return Sound(file: file, loop: sound.mapped.loop, wormhole: sound.mapped.wormhole)
        }, soundLength: soundLength, progress: progress)
        // The waits before each press of the result; the presses are the document's own, in its order.
        var before: [Int] = []
        var waits = 0
        for line in PackText(fitted).lines {
            switch AutoPlayLine.read(line.text[...], grid: document.grid) {
            case .wait(let ms): waits += ms
            case .press:
                before.append(waits)
                waits = 0
            default: break
            }
        }
        let steps = autoPlay.steps
        guard before.count == steps.count else { throw PackSaveError.failed }
        let gaps = Dictionary(uniqueKeysWithValues: zip(steps.dropLast(), before.dropFirst()).map { ($0.id, $1) })
        return AutoPlayFit(
            before: document,
            after: document.withGaps(gaps, lead: before.first),
            oldGaps: Dictionary(uniqueKeysWithValues: steps.compactMap { step in
                step.gapMs.flatMap { $0 == gaps[step.id] ? nil : (step.id, $0) }
            })
        )
    }
}
