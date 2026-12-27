import AVFoundation
import Foundation
import Testing
@testable import unipad

/// The editor's sounds: heard as soon as they are ready, and nothing after they were stopped.
@MainActor
struct PackEditPlayerTests {
    typealias Pad = PackEditPlayer.Pad

    private func file(_ name: String) -> URL { URL(fileURLWithPath: "/pack/\(name)") }
    private func pad(_ chain: Int, _ y: Int = 0) -> Pad { Pad(chain: chain, x: 0, y: y) }

    @Test func aPressBeforeItsSoundIsReadyPlaysOnceItIs() async throws {
        let sound = EditSound()
        let player = sound.player()
        player.show()
        player.press(pad(0), file("a.wav"), loop: 0)
        #expect(sound.log.isEmpty)
        try await until { sound.log == ["play a.wav"] }
        player.press(pad(0), file("a.wav"), loop: 3)
        #expect(sound.log == ["play a.wav", "play a.wav x4"])
        #expect(sound.decoded == ["a.wav"], "a sound is decoded once")
    }

    @Test func aPressWaitingTooLongIsNotHeardLater() async throws {
        let sound = EditSound()
        sound.isHolding = true
        let player = sound.player()
        player.show()
        player.press(pad(0), file("a.wav"), loop: 0)
        try await until { sound.asked == ["a.wav"] }
        sound.now += PackEditPlayer.lateLimitMs + 1
        sound.isHolding = false
        try await until { player.isSettled([file("a.wav")]) }
        #expect(sound.log.isEmpty)
    }

    @Test func aRepeatingSoundLetGoBeforeItIsReadyStaysSilent() async throws {
        let sound = EditSound()
        sound.isHolding = true
        let player = sound.player()
        player.show()
        player.press(pad(0, 1), file("a.wav"), loop: -1)
        player.press(pad(0, 2), file("b.wav"), loop: 0)
        player.release(x: 0, y: 1)
        player.release(x: 0, y: 2)
        sound.isHolding = false
        try await until { sound.plays == ["play b.wav"] }
        player.prepare([file("a.wav")])
        try await until { player.isSettled([file("a.wav")]) }
        #expect(sound.plays == ["play b.wav"])
    }

    @Test func aSoundThatCannotBeReadIsToldOnce() async throws {
        let sound = EditSound()
        let player = sound.player()
        var unplayable: [String] = []
        player.onUnplayable = { unplayable.append($0.lastPathComponent) }
        player.show()
        let files = ["broken.wav", "huge.wav", "a.wav"].map(file)
        player.prepare(files)
        try await until { player.isSettled(files) }
        player.press(pad(0), file("broken.wav"), loop: 0)
        #expect(unplayable == ["broken.wav", "huge.wav"])
        #expect(sound.plays.isEmpty)
    }

    @Test func lessNeededSoundsMakeRoomForAPressedOne() async throws {
        // A sound costs 10 bytes here.
        let sound = EditSound()
        let player = sound.player(budgetBytes: 20)
        player.show()
        let files = ["a.wav", "b.wav", "c.wav"].map(file)
        player.prepare(files)
        try await until { player.isSettled(files) }
        #expect(sound.decoded == ["a.wav", "b.wav"])
        player.press(pad(0), file("c.wav"), loop: 0)
        try await until { sound.plays == ["play c.wav"] }
        // The first of the list stayed, the last gave way.
        player.press(pad(0, 1), file("a.wav"), loop: 0)
        #expect(sound.plays == ["play c.wav", "play a.wav"])
        player.press(pad(0, 2), file("b.wav"), loop: 0)
        #expect(sound.plays.count == 2)
    }

    @Test func hidingTheScreenClosesTheOutputAndStopsDecoding() async throws {
        let sound = EditSound()
        sound.isHolding = true
        let player = sound.player()
        player.show()
        player.prepare(["a.wav", "b.wav"].map(file))
        try await until { sound.asked == ["a.wav"] && sound.outputs.first?.isOpen == true }
        player.hide()
        #expect(sound.outputs.map(\.isOpen) == [false])
        sound.isHolding = false
        try await Task.sleep(for: .milliseconds(100))
        #expect(sound.asked == ["a.wav"], "nothing more is read while hidden")
        player.press(pad(0), file("a.wav"), loop: 0)
        #expect(sound.plays.isEmpty)
        player.show()
        try await until { player.isSettled(["a.wav", "b.wav"].map(file)) }
        #expect(sound.outputs.count == 2)
    }

    @Test func anOutputThatStoppedByItselfIsMadeAgainByTheNextPress() async throws {
        let sound = EditSound()
        let player = sound.player()
        player.show()
        player.prepare([file("a.wav")])
        try await until { player.isSettled([file("a.wav")]) && sound.outputs.first?.isOpen == true }
        sound.outputs[0].isOpen = false
        player.press(pad(0), file("a.wav"), loop: 0)
        try await until { sound.plays == ["play a.wav"] }
        #expect(sound.outputs.count == 2)
    }

    @Test func anOutputThatDoesNotOpenKeepsTheEditorSilentAndAlive() async throws {
        let sound = EditSound()
        sound.isRefused = true
        let player = sound.player()
        player.show()
        player.press(pad(0), file("a.wav"), loop: 0)
        try await until { player.isSettled([file("a.wav")]) }
        #expect(sound.plays.isEmpty)
    }

    // MARK: - Playback

    private func reading(_ keySound: String, _ autoPlay: String) -> DraftReading {
        let grid = PackGrid(chains: 2, rows: 2, columns: 2)
        let names = Set(keySound.split(separator: "\n").compactMap { $0.split(separator: " ")[safe: 3].map(String.init) })
        return DraftReading(
            PackDraft(info: InfoDocument(PackText("")), keySound: KeySoundDocument(PackText(keySound), grid: grid),
                      autoPlay: AutoPlayDocument(PackText(autoPlay), grid: grid),
                      newSounds: Dictionary(uniqueKeysWithValues: names.map { ($0, file($0)) })),
            sounds: PackSounds(folder: nil), grid: grid)
    }

    /// Plays on a clock that only sleeping moves.
    private func heard(_ reading: DraftReading, from: Int, _ sound: EditSound) async throws -> [Int] {
        let player = sound.player()
        player.show()
        try await until { sound.outputs.first?.isOpen == true }
        var steps: [Int] = []
        try await playback(reading, player, sound).play(from: from) { steps.append($0) }
        return steps
    }

    private func playback(_ reading: DraftReading, _ player: PackEditPlayer, _ sound: EditSound) -> PackEditPlayback {
        PackEditPlayback(reading: reading, player: player, now: { sound.now }, sleep: { ms in
            // Real time passes while sounds are prepared, which the first sleeps wait for.
            try await Task.sleep(for: .milliseconds(1))
            sound.now += min(ms, 10)
        })
    }

    @Test func playingFromAStepPlaysItsTurnOfTheSoundsAndFollowsChainMoves() async throws {
        let sound = EditSound()
        let reading = reading("1 1 1 a.wav\n1 1 1 b.wav 1 2\n2 1 1 c.wav\n", "t 1 1\nd 20\nt 1 1\nd 150\nt 1 1\n")
        #expect(try await heard(reading, from: 1, sound) == [1, 2])
        #expect(sound.plays == ["play b.wav", "play c.wav"])
    }

    @Test func aHeldSoundEndsAtItsReleaseOnWhateverChain() async throws {
        let sound = EditSound()
        _ = try await heard(reading("1 1 1 a.wav 0\n", "o 1 1\nd 10\nc 2\nd 10\nf 1 1\n"), from: 0, sound)
        #expect(sound.log == ["play a.wav endless", "release 0 0"])
    }

    @Test func cancellingEndsTheSongAtOnce() async throws {
        let sound = EditSound()
        let player = sound.player()
        player.show()
        let playback = PackEditPlayback(reading: reading("1 1 1 a.wav\n", "t 1 1\nd 60000\nt 1 1\n"), player: player)
        var steps = 0
        let song = Task { try await playback.play(from: 0) { _ in steps += 1 } }
        try await until { steps == 1 }
        song.cancel()
        await #expect(throws: CancellationError.self) { try await song.value }
        #expect(steps == 1)
    }

    /// Stopping during a chord: the presses of the same moment that are left are not made.
    @Test func nothingIsPressedAfterTheSongWasStopped() async throws {
        let sound = EditSound()
        let player = sound.player()
        player.show()
        let playback = PackEditPlayback(reading: reading("1 1 1 a.wav\n", "t 1 1\nt 1 1\nt 1 1\n"), player: player)
        var steps = 0
        var song: Task<Void, Error>?
        song = Task { try await playback.play(from: 0) { _ in
            steps += 1
            if steps == 2 { song?.cancel() }
        } }
        await #expect(throws: CancellationError.self) { try await song?.value }
        #expect(steps == 2)
    }
}

@MainActor
func until(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
    for _ in 0..<1_000 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
    try #require(condition(), "timed out", sourceLocation: sourceLocation)
}

/// A sound output and files that only write down what happens to them.
@MainActor
final class EditSound {
    final class Output: PackPreviewOutput {
        weak var sound: EditSound?
        var isOpen = false
        private var isClosed = false

        func open() async -> Bool {
            await Task.yield()
            isOpen = !isClosed && sound?.isRefused == false
            return isOpen
        }
        func play(_ buffer: AVAudioPCMBuffer, pad: Pad, repeats: SoundRepeat) {
            let name = sound?.names[ObjectIdentifier(buffer)] ?? "?"
            let suffix = switch repeats {
            case .endless: " endless"
            case .plays(let count): count == 1 ? "" : " x\(count)"
            }
            sound?.log.append("play \(name)\(suffix)")
        }
        func release(x: Int, y: Int) { sound?.log.append("release \(x) \(y)") }
        func stop(_ pad: Pad) {}
        func stopAll() {}
        var isSounding: Bool { false }
        func close() {
            isClosed = true
            isOpen = false
        }
        typealias Pad = PackPreviewPlan.Pad
    }

    var outputs: [Output] = []
    var log: [String] = []
    var plays: [String] { log.filter { $0.hasPrefix("play") } }
    var isRefused = false
    var now: Int64 = 0
    fileprivate var names: [ObjectIdentifier: String] = [:]
    private var buffers: [AVAudioPCMBuffer] = []

    /// Files are read off the main actor.
    private final class Reads: @unchecked Sendable {
        private let condition = NSCondition()
        private var holding = false
        private var askedNames: [String] = []
        private var decodedNames: [String] = []

        var isHolding: Bool {
            get { condition.withLock { holding } }
            set { condition.withLock { holding = newValue; condition.broadcast() } }
        }
        var asked: [String] { condition.withLock { askedNames } }
        var decoded: [String] { condition.withLock { decodedNames } }

        func ask(_ name: String) {
            condition.withLock {
                askedNames.append(name)
                let end = Date().addingTimeInterval(10)
                while holding, condition.wait(until: end) {}
            }
        }
        func decode(_ name: String) { condition.withLock { decodedNames.append(name) } }
    }
    private let reads = Reads()
    /// The next read waits until this is false again.
    var isHolding: Bool { get { reads.isHolding } set { reads.isHolding = newValue } }
    var asked: [String] { reads.asked }
    var decoded: [String] { reads.decoded }

    func player(budgetBytes: Int = PackEditPlayer.budgetBytes) -> PackEditPlayer {
        let reads = self.reads
        // Made here so that the main actor knows each buffer's name.
        nonisolated(unsafe) var made: [String: AVAudioPCMBuffer] = [:]
        for name in ["a.wav", "b.wav", "c.wav"] {
            let buffer = AVAudioPCMBuffer(pcmFormat: SoundEngine.storageFormat, frameCapacity: 1)!
            made[name] = buffer
            names[ObjectIdentifier(buffer)] = name
            buffers.append(buffer)
        }
        let files = made
        nonisolated(unsafe) let shared = files
        return PackEditPlayer(
            makeOutput: { [unowned self] in
                let output = Output()
                output.sound = self
                outputs.append(output)
                return output
            },
            files: .init(
                cost: { url in
                    reads.ask(url.lastPathComponent)
                    return url.lastPathComponent == "broken.wav" ? nil : 10
                },
                decode: { url in
                    // A sound is known by its content's first word where a test copies it under another name.
                    let name = url.lastPathComponent
                    let content = (try? String(contentsOf: url, encoding: .utf8)) ?? name
                    guard let buffer = shared[name] ?? shared[content] else { throw CocoaError(.fileReadCorruptFile) }
                    reads.decode(name)
                    return buffer
                }),
            budgetBytes: budgetBytes, now: { [unowned self] in now })
    }
}
