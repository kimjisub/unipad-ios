import Foundation
import Observation
import os
#if canImport(UIKit)
import UIKit
#endif

nonisolated private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "UniPad", category: "PackEdit")

/// The pack editor's state. It holds the draft: the pack folder is read when the editor opens and
/// written only by `save()`.
@Observable
final class PackEditViewModel {
    enum Phase { case loading, failed, ready }
    enum Tab: String, CaseIterable { case sound, autoPlay, info }
    enum Message { case saved, readOnly, noSpace, changedOutside, saveFailed, soundUnreadable }
    enum Question { case leave, replaceAutoPlay }

    /// A message on screen; the same one again is a new notice.
    struct Notice: Equatable {
        let message: Message
        let id = UUID()
    }

    /// A sound to add: its name where it comes from, and how to copy it. The copy runs off the main actor.
    struct SoundSource: Sendable {
        let name: String
        let copy: @Sendable (URL) throws -> Void

        init(name: String, copy: @escaping @Sendable (URL) throws -> Void) {
            self.name = name
            self.copy = copy
        }

        /// A file the person picked outside the app, which is readable only between these two calls.
        init(picked url: URL) {
            self.init(name: url.lastPathComponent) { target in
                let isGranted = url.startAccessingSecurityScopedResource()
                defer { if isGranted { url.stopAccessingSecurityScopedResource() } }
                try FileManager.default.copyItem(at: url, to: target)
            }
        }
    }

    static let longestGapMs = 600_000
    /// How many steps after the chosen one are shown on the grid.
    static let nearSteps = 4
    private static let wormholeDelayMs: Int64 = 100
    private static let listenPad = PackEditPlayer.Pad(chain: -1, x: -1, y: -1)

    private(set) var phase = Phase.loading
    private(set) var tab = Tab.sound
    /// The chain the grid shows, 0-based.
    private(set) var chain = 0
    private var place = (x: 0, y: 0)
    /// The pad whose sounds the panel shows.
    var pad: PadPlace { PadPlace(chain: chain, x: place.x, y: place.y) }
    private(set) var soundID: Int?
    private(set) var stepID: Int?

    /// The draft with what it means, replaced together so the screen never mixes two of them.
    private struct Current {
        let draft: PackDraft
        let reading: DraftReading
        let isChanged: Bool
        let canUndo: Bool
        let canRedo: Bool
    }
    private var session: PackEditSession?
    private var current: Current?
    @ObservationIgnored private var history: EditHistory<PackDraft>?

    var grid: PackGrid { session?.grid ?? PackGrid() }
    var draft: PackDraft? { current?.draft }
    var isChanged: Bool { current?.isChanged == true }
    var canUndo: Bool { current?.canUndo == true && !isBusy }
    var canRedo: Bool { current?.canRedo == true && !isBusy }
    var steps: [AutoPlayStep] { current?.reading.autoPlay?.steps ?? [] }
    var hasPreviousAutoPlay: Bool { session?.hasPreviousAutoPlay == true }
    var packSounds: [PackSounds.File] { session?.sounds.files ?? [] }

    /// Lengths of sounds in milliseconds; nil once one could not be read.
    private(set) var durations: [URL: Int?] = [:]
    /// Sounds that turned out not to play.
    private(set) var unplayable: Set<URL> = []

    private(set) var isPlaying = false
    private(set) var isRecording = false
    private(set) var recordedPresses = 0
    /// How far fitting the autoplay has come, 0 to 1; nil while none runs.
    private(set) var fitting: Double?
    private(set) var isSaving = false
    private(set) var question: Question?
    var notice: Notice?
    /// Grows when pads held on the screen must be let go: the finger up will not come or no longer counts.
    private(set) var inputResetVersion = 0

    /// Something runs that the draft must hold still for.
    var isBusy: Bool { isSaving || isRecording || fitting != nil }

    @ObservationIgnored private let root: URL
    @ObservationIgnored private let staging: URL
    @ObservationIgnored private let player: PackEditPlayer
    @ObservationIgnored private let soundLength: SoundLengthReader
    @ObservationIgnored private let canPlay: @Sendable (URL) -> Bool
    @ObservationIgnored private let sleep: @MainActor (Int64) async throws -> Void
    @ObservationIgnored private var turns: [PadPlace: Int] = [:]
    @ObservationIgnored private var chainMoves: [Task<Void, Never>] = []
    @ObservationIgnored private var playing: Task<Void, Never>?
    @ObservationIgnored private var fit: Task<Void, Never>?
    @ObservationIgnored private var recorder: AutoPlayRecorder?
    @ObservationIgnored private var heldInRecording: Set<PadPlace> = []
    @ObservationIgnored private var usedNames: Set<String> = []
    @ObservationIgnored private var stagedFiles = 0
    /// The files whose lengths are being read or known.
    @ObservationIgnored private var measured: Set<URL> = []

    init(
        root: URL,
        stagingRoot: URL = PackEditViewModel.defaultStagingRoot,
        player: PackEditPlayer? = nil,
        soundLength: @escaping SoundLengthReader = UniPackAutoMapper.playableLengthMs,
        canPlay: @escaping @Sendable (URL) -> Bool = { PackPreviewSounds.cost($0) != nil },
        sleep: @escaping @MainActor (Int64) async throws -> Void = { try await Task.sleep(for: .milliseconds($0)) }
    ) {
        self.root = root
        staging = stagingRoot.appendingPathComponent(UUID().uuidString)
        self.player = player ?? PackEditPlayer()
        self.soundLength = soundLength
        self.canPlay = canPlay
        self.sleep = sleep
        self.player.onUnplayable = { [weak self] in self?.unplayable.insert($0) }
        self.player.onSilenced = { [weak self] in self?.silenced() }
    }

    /// Where added sounds wait until they are saved. Nothing in it outlives the editor, so what an app
    /// that was ended left behind is cleared when the next one opens.
    static let defaultStagingRoot = FileManager.default.temporaryDirectory.appendingPathComponent("PackEdit", isDirectory: true)

    func load() async {
        guard phase == .loading, session == nil else { return }
        let root = self.root, stagingRoot = staging.deletingLastPathComponent()
        let opened = await Task.detached(priority: .userInitiated) { () -> PackEditSession? in
            try? FileManager.default.removeItem(at: stagingRoot)
            do {
                return try PackEditSession(opening: root)
            } catch {
                logger.error("the pack could not be opened for editing: \(error.localizedDescription)")
                return nil
            }
        }.value
        guard phase == .loading else { return }
        guard let opened else {
            phase = .failed
            return
        }
        session = opened
        history = EditHistory(opened.original)
        refresh()
        if let first = firstPad() { place = (first.x, first.y) }
        soundID = sounds(of: pad).first?.id
        stepID = steps.first?.id
        phase = .ready
        readDurations()
        prepareSounds()
    }

    /// The first pad of the first chain that has a sound.
    private func firstPad() -> PadPlace? {
        for x in 0..<grid.rows {
            for y in 0..<grid.columns where !sounds(of: PadPlace(chain: 0, x: x, y: y)).isEmpty {
                return PadPlace(chain: 0, x: x, y: y)
            }
        }
        return nil
    }

    func sounds(of pad: PadPlace) -> [DraftSound] { current?.reading.sounds(of: pad) ?? [] }

    /// The wait a step had before the autoplay was fitted, while that is not saved.
    func oldGap(of step: AutoPlayStep) -> Int? {
        draft?.fit?.oldGaps[step.id].flatMap { $0 == step.gapMs ? nil : $0 }
    }

    // MARK: - Editing

    private func edit(merge: String? = nil, _ change: (inout PackDraft) -> Void) {
        guard var next = history?.current, !isBusy else { return }
        stopPlaying()
        change(&next)
        history?.edit(next, merge: merge)
        refresh()
        prepareSounds()
    }

    func undo() { step { $0.undo() } }
    func redo() { step { $0.redo() } }

    private func step(_ move: (inout EditHistory<PackDraft>) -> Bool) {
        guard !isBusy, var next = history else { return }
        stopPlaying()
        guard move(&next) else { return }
        history = next
        refresh()
        prepareSounds()
    }

    /// Reads the current draft again and keeps the choices on something that still exists.
    private func refresh() {
        guard let session, let history else { return }
        let stepIndex = steps.firstIndex { $0.id == stepID }
        let soundIndex = sounds(of: pad).firstIndex { $0.id == soundID }
        let draft = history.current
        current = Current(draft: draft, reading: session.reading(of: draft), isChanged: session.isChanged(draft),
                          canUndo: history.canUndo, canRedo: history.canRedo)
        let steps = self.steps
        if !steps.contains(where: { $0.id == stepID }) {
            stepID = (stepIndex.map { steps[safe: $0] ?? steps.last } ?? steps.first)?.id
        }
        let sounds = sounds(of: pad)
        if !sounds.contains(where: { $0.id == soundID }) {
            soundID = (soundIndex.flatMap { sounds[safe: $0] } ?? sounds.last)?.id
        }
        readDurations()
    }

    func setInfo(_ field: InfoField, _ value: String) {
        edit(merge: field.rawValue) { $0.info = $0.info.with(field, value) }
    }

    /// Whether the value the person changed can be saved. Values the pack came with are left alone.
    func accepts(_ field: InfoField) -> Bool {
        guard let value = draft?.info[field], value != session?.original.info[field] else { return true }
        return field == .website ? InfoDocument.accepts(website: value) : !value.isEmpty
    }

    func moveSound(from: Int, to: Int) {
        let pad = self.pad
        edit { $0.keySound = $0.keySound.moving(pad, from: from, to: to) }
    }

    func removeSound(_ id: Int) { edit { $0.keySound = $0.keySound.removing(id) } }

    func setLoop(_ loop: Int, of id: Int) { edit { $0.keySound = $0.keySound.withLoop(loop, of: id) } }

    /// `chain` is 0-based, or `Sound.noWormhole`.
    func setWormhole(_ chain: Int, of id: Int) { edit { $0.keySound = $0.keySound.withWormhole(chain, of: id) } }

    func setGap(_ ms: Int, of id: Int) {
        edit(merge: "gap \(id)") { $0.autoPlay = $0.autoPlay?.withGaps([id: min(max(ms, 0), Self.longestGapMs)]) }
    }

    func removeStep(_ id: Int) { edit { $0.autoPlay = $0.autoPlay?.removingStep(id) } }

    // MARK: - Adding sounds

    /// Copies `sources` out of reach of their owners and gives them to `target`, the pad the picker was
    /// opened for.
    func addSounds(_ sources: [SoundSource], to target: PadPlace) async {
        guard let session else { return }
        var added: [(name: String, file: URL)] = []
        for source in sources {
            stagedFiles += 1
            // The decoders look at the content, but some system readers want the usual extension.
            let suffix = (source.name as NSString).pathExtension.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
            let file = staging.appendingPathComponent("\(stagedFiles)" + (suffix.isEmpty ? "" : ".\(suffix)"))
            if let failure = await Self.stage(source, at: file, canPlay: canPlay) {
                show(failure)
                continue
            }
            let name = session.sounds.newName(for: source.name, used: usedNames)
            usedNames.insert(name)
            added.append((name, file))
        }
        while isBusy { try? await sleep(50) }
        guard !added.isEmpty, phase == .ready else { return }
        addNames(added.map(\.name), files: Dictionary(uniqueKeysWithValues: added.map { ($0.name, $0.file) }), to: target)
    }

    /// Adds a sound the pack already has; one keySound cannot name is added as a copy with a name it can.
    func addPackSound(_ sound: PackSounds.File) async {
        if PackSounds.canName(sound.name) {
            addNames([sound.name], files: [:], to: pad)
        } else {
            let source = sound.url
            await addSounds([SoundSource(name: sound.name) { try FileManager.default.copyItem(at: source, to: $0) }], to: pad)
        }
    }

    @concurrent nonisolated private static func stage(
        _ source: SoundSource, at file: URL, canPlay: @Sendable (URL) -> Bool
    ) async -> Message? {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try source.copy(file)
            if canPlay(file) { return nil }
        } catch {
            try? FileManager.default.removeItem(at: file)
            return PackEditSession.isOutOfSpace(error) ? .noSpace : .soundUnreadable
        }
        try? FileManager.default.removeItem(at: file)
        return .soundUnreadable
    }

    private func addNames(_ names: [String], files: [String: URL], to target: PadPlace) {
        edit {
            $0.keySound = $0.keySound.adding(names, to: target)
            $0.newSounds.merge(files) { $1 }
        }
        if target == pad { soundID = sounds(of: target).last?.id }
    }

    // MARK: - Choosing

    func choose(_ next: Tab) {
        guard !isRecording, tab != next else { return }
        stopPlaying()
        fit?.cancel()
        tab = next
        if next == .autoPlay, let step = steps.first(where: { $0.id == stepID }) { show(chain: step.pad.chain) }
        prepareSounds()
    }

    /// The person chose a chain; in a recording that is part of the song.
    func choose(chain next: Int) {
        guard (0..<grid.chains).contains(next) else { return }
        cancelChainMoves()
        recorder?.choose(chain: next, at: PackEditPlayer.uptimeMs())
        stopPlaying()
        show(chain: next)
        prepareSounds()
    }

    private func show(chain next: Int) {
        // A pad's sounds start over on a chain change, as they do while playing.
        turns = [:]
        guard chain != next else { return }
        chain = next
        soundID = sounds(of: pad).first?.id
        readDurations()
    }

    func choose(sound id: Int) { soundID = id }

    func choose(step id: Int) {
        guard let step = steps.first(where: { $0.id == id }) else { return }
        stopPlaying()
        stepID = id
        show(chain: step.pad.chain)
        prepareSounds()
    }

    /// The pads of the chosen step and the few after it on the shown chain, with their index.
    var nearSteps: [PadPlace: Int] {
        let steps = self.steps
        guard let at = steps.firstIndex(where: { $0.id == stepID }) else { return [:] }
        var near: [PadPlace: Int] = [:]
        for index in at...min(at + Self.nearSteps, steps.count - 1) where steps[index].pad.chain == chain && near[steps[index].pad] == nil {
            near[steps[index].pad] = index
        }
        return near
    }

    // MARK: - Pads

    /// `ms` is on the clock of `PackEditPlayer.uptimeMs`.
    func padDown(x: Int, y: Int, at ms: Int64 = PackEditPlayer.uptimeMs()) {
        guard phase == .ready, !isSaving else { return }
        stopPlaying()
        let pressed = PadPlace(chain: chain, x: x, y: y)
        switch tab {
        case .sound:
            if place != (x, y) {
                place = (x, y)
                turns = [:]
                soundID = sounds(of: pressed).first?.id
                readDurations()
            }
        case .autoPlay:
            if !isRecording, let near = nearSteps[pressed] { stepID = steps[near].id }
        case .info: break
        }
        let turn = turns[pressed, default: 0]
        turns[pressed] = turn + 1
        let sound = current?.reading.sound(at: pressed, turn: turn)
        if isRecording {
            let held = sound.map { SoundRepeat(storedLoop: $0.mapped.loop) == .endless } ?? false
            recorder?.press(pressed, held: held, at: ms)
            if held { heldInRecording.insert(PadPlace(chain: 0, x: x, y: y)) }
            recordedPresses = recorder?.presses ?? 0
            if let sound, sound.mapped.wormhole != Sound.noWormhole { moveChainLater(to: sound.mapped.wormhole) }
        }
        guard let sound, let file = sound.file else { return }
        if tab == .sound { soundID = sound.id }
        player.press(.init(chain: chain, x: x, y: y), file, loop: sound.mapped.loop)
    }

    func padUp(x: Int, y: Int, at ms: Int64 = PackEditPlayer.uptimeMs()) {
        if heldInRecording.remove(PadPlace(chain: 0, x: x, y: y)) != nil { recorder?.release(x: x, y: y, at: ms) }
        player.release(x: x, y: y)
    }

    /// Plays one sound from its beginning; one that repeats for ever plays once.
    func listen(to file: URL) {
        stopPlaying()
        player.press(Self.listenPad, file, loop: 0)
    }

    private func moveChainLater(to next: Int) {
        chainMoves.append(Task { [weak self, sleep] in
            try? await sleep(Self.wormholeDelayMs)
            guard let self, !Task.isCancelled else { return }
            self.show(chain: next)
            self.prepareSounds()
        })
    }

    private func cancelChainMoves() {
        chainMoves.forEach { $0.cancel() }
        chainMoves = []
    }

    // MARK: - Autoplay

    func playFromStep() {
        guard let reading = current?.reading, let from = steps.firstIndex(where: { $0.id == stepID }), !isBusy, !isPlaying else { return }
        player.stopAll()
        isPlaying = true
        let steps = self.steps
        let playback = PackEditPlayback(reading: reading, player: player, sleep: sleep)
        playing = Task { [weak self] in
            do {
                try await playback.play(from: from) { index in
                    self?.stepID = steps[index].id
                    self?.show(chain: steps[index].pad.chain)
                }
            } catch { return } // Stopped: whoever stopped it has put things in order.
            guard let self, !Task.isCancelled else { return }
            self.playing = nil
            self.isPlaying = false
            self.prepareSounds()
        }
    }

    func stopPlaying() {
        guard isPlaying else { return }
        isPlaying = false
        playing?.cancel()
        playing = nil
        player.stopAll()
    }

    /// Fits the waits to the sounds in the draft, or takes a fitting that is not saved back.
    func toggleFit() {
        if let fit {
            fit.cancel()
            return
        }
        guard let draft, let document = draft.autoPlay, let reading = current?.reading, !isBusy, !steps.isEmpty else { return }
        if let old = draft.fit {
            edit {
                $0.autoPlay = PackDraft.sameAutoPlay(document, old.after) ? old.before : document.withGaps(old.oldGaps)
                $0.fit = nil
            }
            return
        }
        stopPlaying()
        fitting = 0
        fit = Task { [weak self, soundLength] in
            let made = try? await AutoPlayFit.make(document, reading: reading, soundLength: soundLength) { done, total in
                if self?.fitting != nil { self?.fitting = Double(done) / Double(max(1, total)) }
            }
            guard let self else { return }
            self.fitting = nil
            self.fit = nil
            guard let made, !Task.isCancelled else { return }
            self.edit {
                $0.autoPlay = made.after
                $0.fit = made
            }
        }
    }

    func askToRecord() {
        guard !isBusy, phase == .ready else { return }
        stopPlaying()
        if steps.isEmpty { startRecording() } else { question = .replaceAutoPlay }
    }

    func startRecording() {
        question = nil
        guard let reading = current?.reading, !isBusy else { return }
        turns = [:]
        heldInRecording = []
        recordedPresses = 0
        recorder = AutoPlayRecorder(grid: grid) { reading.sound(at: $0, turn: $1)?.mapped.wormhole ?? Sound.noWormhole }
        isRecording = true
        prepareSounds()
    }

    /// Ends the recording and puts it in the draft; one without a press changes nothing.
    func stopRecording() {
        guard var recorder else { return }
        let now = PackEditPlayer.uptimeMs()
        for held in heldInRecording { recorder.release(x: held.x, y: held.y, at: now) }
        heldInRecording = []
        cancelChainMoves()
        self.recorder = nil
        isRecording = false
        inputResetVersion += 1
        player.stopAll()
        guard let recorded = recorder.finished() else { return }
        edit {
            $0.autoPlay = recorded
            $0.fit = nil
        }
        if let first = steps.first { choose(step: first.id) }
    }

    /// Puts the autoplay kept from before the last change into the draft.
    func restorePreviousAutoPlay() async {
        guard let session, !isBusy else { return }
        stopPlaying()
        let previous = await Task.detached { try? session.previousAutoPlay() }.value
        guard let previous else { return }
        edit {
            $0.autoPlay = previous
            $0.fit = nil
        }
    }

    // MARK: - Saving and leaving

    func save() async {
        guard isChanged, !isBusy, let session, let draft else { return }
        guard InfoField.allCases.allSatisfy(accepts) else {
            choose(.info)
            return
        }
        stopPlaying()
        isSaving = true
        let result = await Task.detached(priority: .userInitiated) { () -> Result<PackEditSession, PackSaveError> in
            Result { () throws(PackSaveError) in try session.save(draft) }
        }.value
        isSaving = false
        switch result {
        case .success(let saved):
            self.session = saved
            var kept = draft
            kept.fit = nil
            history?.amend(kept)
            show(.saved)
        case .failure(let error):
            logger.error("the pack was not saved: \(String(describing: error), privacy: .public)")
            switch error {
            case .readOnly: show(.readOnly)
            case .noSpace: show(.noSpace)
            case .changedOutside: show(.changedOutside)
            case .failed: show(.saveFailed)
            }
        }
        refresh()
    }

    /// Back was pressed: true when the screen may close now. Otherwise it asks, or ends what is running first.
    func leave() -> Bool {
        if isSaving { return false }
        if isRecording {
            stopRecording()
            return false
        }
        if !isChanged { return true }
        stopPlaying()
        question = .leave
        return false
    }

    func dismissQuestion() { question = nil }

    private func show(_ message: Message) { notice = Notice(message: message) }

    // MARK: - Screen and sound output

    func shown() { player.show() }

    func hidden() {
        silenced()
        player.hide()
    }

    /// The screen is gone for good.
    func closed() {
        hidden()
        fit?.cancel()
        player.close()
        let staging = self.staging
        Task.detached(priority: .utility) { try? FileManager.default.removeItem(at: staging) }
    }

    /// The sound went away under the hands: pads held now will never be let go on this screen.
    private func silenced() {
        stopRecording()
        stopPlaying()
        inputResetVersion += 1
    }

    /// Has the sounds ready that can be pressed next: the chosen pad's, its chain's, then the others'.
    private func prepareSounds() {
        guard !isPlaying else { return }
        var seen: Set<URL> = [], files: [URL] = []
        func add(_ pad: PadPlace) {
            for sound in sounds(of: pad) {
                if let file = sound.file, seen.insert(file).inserted { files.append(file) }
            }
        }
        add(pad)
        for chain in [chain] + (0..<grid.chains).filter({ $0 != chain }) {
            for x in 0..<grid.rows {
                for y in 0..<grid.columns { add(PadPlace(chain: chain, x: x, y: y)) }
            }
        }
        player.prepare(files)
    }

    private func readDurations() {
        let files = sounds(of: pad).compactMap(\.file).filter { measured.insert($0).inserted }
        guard !files.isEmpty else { return }
        Task { [weak self, soundLength] in
            for file in files {
                let ms = await Task.detached { soundLength(file) }.value
                self?.durations[file] = .some(ms.map { Int($0.rounded()) })
            }
        }
    }
}
