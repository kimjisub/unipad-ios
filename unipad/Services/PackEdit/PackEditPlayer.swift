import AVFoundation
import Foundation
import os
#if canImport(UIKit)
import UIKit
#endif

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "UniPad", category: "PackEditPlayer")

/// Plays single sounds for the pack editor, whose sounds come and go while it is open.
///
/// Sounds are decoded one at a time in the order `prepare` last asked for, within a budget; a pressed
/// sound goes first and plays as soon as it is ready, unless that takes longer than `lateLimitMs`. When
/// room is needed the sounds furthest down the list make way. Nothing is decoded and the output is
/// closed while the screen is hidden.
final class PackEditPlayer {
    nonisolated deinit {}

    typealias Pad = PackPreviewPlan.Pad

    nonisolated static let lateLimitMs: Int64 = 2_000
    /// Decoded sounds are 32-bit stereo: the same playing time Android keeps in half the bytes.
    nonisolated static let budgetBytes = 192_000_000

    /// How a file is read. A test swaps in its own.
    nonisolated struct Files: Sendable {
        var cost: @Sendable (URL) -> Int? = { PackPreviewSounds.cost($0) }
        var decode: @Sendable (URL) throws -> AVAudioPCMBuffer = { try PackPreviewSounds.decode($0) }
    }

    /// Another app took the sound, or the earphones came off.
    var onSilenced: () -> Void = {}
    /// A sound turned out not to be playable.
    var onUnplayable: (URL) -> Void = { _ in }

    private struct Press {
        let file: URL
        let loop: Int
        let atMs: Int64
    }

    private let makeOutput: () -> PackPreviewOutput
    private let files: Files
    private let budgetBytes: Int
    private let now: () -> Int64

    private var output: PackPreviewOutput?
    private var opening: Task<Void, Never>?
    private var loading: Task<Void, Never>?
    private var isShown = false
    private var wanted: [URL] = []
    private var loaded: [URL: (buffer: AVAudioPCMBuffer, bytes: Int)] = [:]
    private var unplayable: Set<URL> = []
    /// Files of the current list that did not fit beside the more needed ones; tried again with a new list.
    private var tooBig: Set<URL> = []
    /// Presses whose sound is not ready yet.
    private var waiting: [Pad: Press] = [:]
    private var observers: [NSObjectProtocol] = []

    init(
        makeOutput: @escaping () -> PackPreviewOutput = { PackPreviewEngine(use: .editor) },
        files: Files = Files(),
        budgetBytes: Int = PackEditPlayer.budgetBytes,
        now: @escaping () -> Int64 = PackEditPlayer.uptimeMs
    ) {
        self.makeOutput = makeOutput
        self.files = files
        self.budgetBytes = budgetBytes
        self.now = now
    }

    nonisolated static func uptimeMs() -> Int64 { Int64(ProcessInfo.processInfo.systemUptime * 1000) }

    // MARK: - Screen

    func show() {
        guard !isShown else { return }
        isShown = true
        observeAudio()
        openOutput()
        load()
    }

    /// Silent at once, and the output is closed.
    func hide() {
        guard isShown else { return }
        isShown = false
        stopAll()
        closeOutput()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
    }

    /// Gives the memory back; the screen is gone.
    func close() {
        hide()
        loading?.cancel()
        loaded = [:]
        wanted = []
    }

    // MARK: - Sounds

    /// Replaces the list of sounds to have ready, the most needed first.
    func prepare(_ files: [URL]) {
        wanted = files
        tooBig = []
        load()
    }

    /// Whether nothing more can be done for `files`: each is ready, does not play, or found no room.
    func isSettled(_ files: some Sequence<URL>) -> Bool {
        files.allSatisfy { loaded[$0] != nil || unplayable.contains($0) || tooBig.contains($0) }
    }

    /// Stops what `pad` plays and plays `file` with keySound's stored `loop`.
    func press(_ pad: Pad, _ file: URL, loop: Int) {
        waiting[pad] = nil
        guard isShown, !unplayable.contains(file) else { return }
        let press = Press(file: file, loop: loop, atMs: now())
        // An output that stopped by itself (a new route, a lost audio server) is made again.
        if output?.isOpen != true { openOutput() }
        if let sound = loaded[file], let output, output.isOpen {
            output.play(sound.buffer, pad: pad, repeats: SoundRepeat(storedLoop: loop))
        } else {
            output?.stop(pad)
            waiting[pad] = press
            load()
        }
    }

    /// Lets a pad go, on whatever chain it was pressed: a sound that repeats while held stops, others play on.
    func release(x: Int, y: Int) {
        for (pad, press) in waiting where pad.x == x && pad.y == y && SoundRepeat(storedLoop: press.loop) == .endless {
            waiting[pad] = nil
        }
        output?.release(x: x, y: y)
    }

    func stopAll() {
        waiting = [:]
        output?.stopAll()
    }

    private func dropLatePresses() {
        let now = now()
        waiting = waiting.filter { now - $0.value.atMs <= Self.lateLimitMs }
    }

    private func playWaiting() {
        dropLatePresses()
        guard let output, output.isOpen else { return }
        for (pad, press) in waiting {
            guard let sound = loaded[press.file] else { continue }
            waiting[pad] = nil
            output.play(sound.buffer, pad: pad, repeats: SoundRepeat(storedLoop: press.loop))
        }
    }

    // MARK: - Output

    private func openOutput() {
        guard isShown, opening == nil, output?.isOpen != true else { return }
        output?.close()
        let next = makeOutput()
        output = next
        opening = Task { [weak self] in
            let isOpen = await next.open()
            guard let self, self.output === next else { return }
            self.opening = nil
            if !isOpen {
                logger.error("the editor could not open the audio output")
                self.closeOutput()
            }
            self.playWaiting()
        }
    }

    private func closeOutput() {
        opening = nil
        output?.close()
        output = nil
    }

    private func observeAudio() {
        #if canImport(UIKit)
        let center = NotificationCenter.default
        func silence(on name: Notification.Name, when applies: @escaping @Sendable (Notification) -> Bool) {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                guard applies(notification) else { return }
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.onSilenced()
                    self.stopAll()
                    self.closeOutput()
                }
            })
        }
        silence(on: AVAudioSession.interruptionNotification) {
            $0.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt != AVAudioSession.InterruptionType.ended.rawValue
        }
        silence(on: AVAudioSession.mediaServicesWereResetNotification) { _ in true }
        silence(on: AVAudioSession.routeChangeNotification) {
            $0.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue
        }
        #endif
    }

    // MARK: - Loading

    private func load() {
        guard loading == nil, isShown, nextFile() != nil else { return }
        loading = Task { [weak self, files] in
            while let file = self?.nextFile(), !Task.isCancelled {
                let bytes = await Self.offMain { files.cost(file) }
                guard let self else { return }
                guard let bytes else {
                    self.reject(file)
                    continue
                }
                guard self.makeRoom(for: file, bytes: bytes) else { continue }
                let buffer = await Self.offMain { try? files.decode(file) }
                if let buffer {
                    self.loaded[file] = (buffer, bytes)
                    self.playWaiting()
                } else {
                    self.reject(file)
                }
            }
            self?.loading = nil
        }
    }

    @concurrent nonisolated private static func offMain<T>(_ work: @Sendable () -> sending T) async -> sending T { work() }

    /// What is needed, in order: pressed sounds, then the list.
    private var order: [URL] { waiting.values.sorted { $0.atMs < $1.atMs }.map(\.file) + wanted }

    private func nextFile() -> URL? {
        guard isShown else { return nil }
        dropLatePresses()
        let pressed = Set(waiting.values.map(\.file))
        return order.first { loaded[$0] == nil && !unplayable.contains($0) && (!tooBig.contains($0) || pressed.contains($0)) }
    }

    /// Lets go of less needed sounds until `bytes` fit; false when they do not fit beside the more needed ones.
    private func makeRoom(for file: URL, bytes: Int) -> Bool {
        var places: [URL: Int] = [:]
        for (place, file) in order.enumerated() where places[file] == nil { places[file] = place }
        let mine = places[file] ?? .max
        var room = budgetBytes - loaded.values.reduce(0) { $0 + $1.bytes }
        var leaving: [URL] = []
        for other in loaded.keys.filter({ places[$0] ?? .max > mine }).sorted(by: { places[$0] ?? .max > places[$1] ?? .max }) {
            if room >= bytes { break }
            room += loaded[other]?.bytes ?? 0
            leaving.append(other)
        }
        // A pressed sound plays even when it alone is over the budget; the limit of one file still holds.
        if room < bytes, !waiting.values.contains(where: { $0.file == file }) {
            tooBig.insert(file)
            return false
        }
        for file in leaving { loaded[file] = nil }
        return true
    }

    private func reject(_ file: URL) {
        unplayable.insert(file)
        waiting = waiting.filter { $0.value.file != file }
        onUnplayable(file)
    }
}

/// Plays a draft's autoplay from one of its steps. An event comes at the sum of the waits above it, but
/// never before the event above it.
struct PackEditPlayback {
    let reading: DraftReading
    let player: PackEditPlayer
    var now: () -> Int64 = PackEditPlayer.uptimeMs
    var sleep: @MainActor (Int64) async throws -> Void = { try await Task.sleep(for: .milliseconds($0)) }

    private static let openingMs = 1_000
    private static let prepareLimitMs: Int64 = 4_000
    private static let refillSteps = 8
    private static let mostUpcoming = 300
    /// The last sound is let ring this long before playing counts as over.
    private static let tailMs: Int64 = 1_000

    /// Returns when the song ends; cancelling its task ends it at once, and the caller silences the player.
    func play(from fromStep: Int, onStep: (Int) -> Void) async throws {
        guard let autoPlay = reading.autoPlay, let first = autoPlay.steps[safe: fromStep] else { return }
        let files = autoPlay.steps.map { reading.sound(at: $0.pad, turn: $0.turn)?.file }
        player.prepare(upcoming(files, from: fromStep))
        let opening = opening(autoPlay.steps, files, from: fromStep)
        let giveUp = now() + Self.prepareLimitMs
        while !player.isSettled(opening), now() < giveUp { try await sleep(10) }

        let start = now()
        var waits: Int64 = 0, songMs: Int64 = 0
        var step = fromStep
        for element in autoPlay.elements[first.element...] {
            switch element {
            case .delay(let delay):
                waits += Int64(delay)
                songMs = max(songMs, waits)
            case .on(let x, let y, let chain, let turn):
                try await wait(until: start + songMs)
                onStep(step)
                if let sound = reading.sound(at: PadPlace(chain: chain, x: x, y: y), turn: turn), let file = sound.file {
                    player.press(.init(chain: chain, x: x, y: y), file, loop: sound.mapped.loop)
                }
                step += 1
                if step % Self.refillSteps == 0 { player.prepare(upcoming(files, from: step)) }
            case .off(let x, let y, _):
                try await wait(until: start + songMs)
                player.release(x: x, y: y)
            case .chain:
                break
            }
        }
        try await wait(until: start + songMs + Self.tailMs)
    }

    private func wait(until ms: Int64) async throws {
        try Task.checkCancellation()
        while true {
            let left = ms - now()
            if left <= 0 { return }
            try await sleep(left)
        }
    }

    private func upcoming(_ files: [URL?], from: Int) -> [URL] {
        var seen: Set<URL> = [], result: [URL] = []
        for file in files.dropFirst(from) {
            if let file, seen.insert(file).inserted { result.append(file) }
            if result.count == Self.mostUpcoming { break }
        }
        return result
    }

    /// What the first second needs.
    private func opening(_ steps: [AutoPlayStep], _ files: [URL?], from: Int) -> Set<URL> {
        var needed: Set<URL> = []
        var ms = 0
        for index in from..<steps.count {
            if let file = files[index] { needed.insert(file) }
            ms += steps[index].gapMs ?? 0
            if ms > Self.openingMs { break }
        }
        return needed
    }
}
