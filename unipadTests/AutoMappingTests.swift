import Foundation
import Testing
@testable import unipad

/// Fitting an autoplay to its sounds, on real packs and sound files. What the pack editor does with the
/// result is in `PackEditSessionTests` and `PackEditViewModelTests`.
extension PlayUsageRecordTests {
    @MainActor
    struct AutoMappingTests {
        @Test func autoMappingGivesTheSoundLengthsAndTellsItsProgress() async throws {
            let pack = try MapperPack()
            defer { pack.remove() }
            var progress: [String] = []

            try await pack.map { progress.append("\($0) of \($1)") }

            #expect(progress == ["1 of 3", "2 of 3", "3 of 3"])
            #expect(try pack.autoPlay() == "d 1000\nt 1 1\nd 60\nt 1 2\nd 60\nt 1 3\n")
        }

        /// A header claiming 0 Hz gave an infinite length that trapped; 20 Hz a wait thousands of
        /// times too long. Such a sound gets no length, like one that cannot be opened, and the pack's
        /// own wait stays.
        @Test(arguments: [UInt32(0), 1, 20])
        func aSoundWithAnImplausibleSampleRateGetsNoLength(sampleRate: UInt32) async throws {
            let broken = try SoundEngineTestSupport.writeWav(sampleRate: sampleRate, frames: 4_410)
            defer { try? FileManager.default.removeItem(at: broken) }
            let pack = try MapperPack(keySound: "1 1 1 a.wav\n1 1 2 broken.wav\n1 1 3 a.wav\n", sounds: ["broken.wav": broken])
            defer { pack.remove() }

            try await pack.map()

            #expect(try pack.autoPlay() == "d 1000\nt 1 1\nd 60\nt 1 2\nd 400\nt 1 3\n")
        }

        /// `AVAudioFile` cannot open Ogg Vorbis, which playback decodes itself: the 0.5 s tone
        /// sets the wait after it like a WAV does.
        @Test func anOggVorbisSoundGetsItsLength() async throws {
            let tone = try #require(Bundle(for: OnePadPack.self).url(forResource: "vorbis-tone", withExtension: "ogg"))
            let pack = try MapperPack(keySound: "1 1 1 a.wav\n1 1 2 tone.ogg\n1 1 3 a.wav\n", sounds: ["tone.ogg": tone])
            defer { pack.remove() }

            try await pack.map()

            #expect(try pack.autoPlay() == "d 1000\nt 1 1\nd 60\nt 1 2\nd 500\nt 1 3\n")
        }

        /// Opus trimming gives the same half-second wait that playback actually renders.
        @Test func anOggOpusSoundGetsItsLength() async throws {
            let tone = try #require(Bundle(for: OnePadPack.self).url(forResource: "opus-tone", withExtension: "ogg"))
            let pack = try MapperPack(keySound: "1 1 1 a.wav\n1 1 2 tone.ogg\n1 1 3 a.wav\n", sounds: ["tone.ogg": tone])
            defer { pack.remove() }

            try await pack.map()

            #expect(try pack.autoPlay() == "d 1000\nt 1 1\nd 60\nt 1 2\nd 500\nt 1 3\n")
        }

        /// Playback refuses these Ogg Vorbis sounds, so the pack's wait stays: one declaring 601 s, and
        /// one whose declared length at 192 kHz exceeds the buffer budget.
        @Test(arguments: ["vorbis-overlong", "vorbis-over-budget"])
        func anOggVorbisSoundPlaybackRefusesGetsNoLength(fixture: String) async throws {
            let refused = try #require(Bundle(for: OnePadPack.self).url(forResource: fixture, withExtension: "ogg"))
            let pack = try MapperPack(keySound: "1 1 1 a.wav\n1 1 2 refused.ogg\n1 1 3 a.wav\n", sounds: ["refused.ogg": refused])
            defer { pack.remove() }

            try await pack.map()

            #expect(try pack.autoPlay() == "d 1000\nt 1 1\nd 60\nt 1 2\nd 400\nt 1 3\n")
        }

        @Test func aSoundOverTenMinutesGetsNoLength() async throws {
            let long = try SoundEngineTestSupport.writeWav(sampleRate: 8_000, frames: 8_000 * 601)
            defer { try? FileManager.default.removeItem(at: long) }
            let pack = try MapperPack(keySound: "1 1 1 a.wav\n1 1 2 long.wav\n1 1 3 a.wav\n", sounds: ["long.wav": long])
            defer { pack.remove() }

            try await pack.map()

            #expect(try pack.autoPlay() == "d 1000\nt 1 1\nd 60\nt 1 2\nd 400\nt 1 3\n")
        }

        @Test func aSoundExceedingTheBufferBudgetGetsNoLength() async throws {
            let frames = UInt32(SoundFileLimits.maximumBufferBytes / (2 * 4)) + 1
            let oversized = try SoundEngineTestSupport.writeWav(sampleRate: 384_000, frames: frames, channels: 2)
            defer { try? FileManager.default.removeItem(at: oversized) }
            let pack = try MapperPack(keySound: "1 1 1 a.wav\n1 1 2 oversized.wav\n1 1 3 a.wav\n", sounds: ["oversized.wav": oversized])
            defer { pack.remove() }

            try await pack.map()

            #expect(try pack.autoPlay() == "d 1000\nt 1 1\nd 60\nt 1 2\nd 400\nt 1 3\n")
        }

        /// Waits that stay and add up past Int32.max are written as several lines the pack reader
        /// accepts, so the pack reloads with the whole wait.
        @Test func aWaitLongerThanTheReaderTakesIsSplit() async throws {
            let pack = try MapperPack(keySound: "1 1 3 a.wav\n", autoPlay: "on 1 1\nd 2147483647\nd 2147483647\nd 5\non 1 2\n")
            defer { pack.remove() }
            let totalDelay = { (pack: UniPackFolder) in pack.autoPlayTable?.elements.reduce(0) { sum, element in
                if case .delay(let d) = element { sum + d } else { sum }
            } }
            let before = try #require(totalDelay(pack.unipack))
            let errorsBefore = pack.unipack.errorDetail

            try await pack.map()
            let after = pack.reopened()

            #expect(try pack.autoPlay() == "d 1000\nt 1 1\nd 2147483647\nd 2147483647\nd 5\nt 1 2\n")
            #expect(after.errorDetail == errorsBefore, "the pack reader refused the mapped autoPlay")
            #expect(totalDelay(after) == before + 1000)
        }

        /// The worked example of the mapping rule: pads pressed together stay together, the wait
        /// before the first press is one second and nothing waits after the last press.
        @Test func aWorkedExampleKeepsSimultaneousPresses() async throws {
            let sound = try SoundEngineTestSupport.writeWav(sampleRate: 10_000, frames: 4_000)
            defer { try? FileManager.default.removeItem(at: sound) }
            let pack = try MapperPack(
                keySound: "1 1 1 s.wav\n1 2 1 s.wav\n1 3 1 s.wav\n",
                autoPlay: "d 20\non 1 1\non 2 1\nd 50\non 3 1\nd 99\n",
                sounds: ["s.wav": sound])
            defer { pack.remove() }

            try await pack.map()

            #expect(try pack.autoPlay() == "d 1000\nt 1 1\nt 2 1\nd 400\nt 3 1\n")
        }

        /// The public reference's mapper inputs, with real files of those lengths instead of its
        /// explicit durations (`AutoMapProductTests` runs those). A nil length is an unreadable file.
        @Test(arguments: [
            MappedExample(autoPlay: "d 80\non 1 1\non 2 1\nd 20\nd 30\non 1 1\nd 999", a: 4_004, b: 4_005,
                          mapped: "d 1000\nt 1 1\nt 2 1\nd 401\nt 1 1\n"),
            MappedExample(autoPlay: "on 1 1\nd 30\nd 40\non 2 1\nd 999", a: nil, b: 9_000,
                          mapped: "d 1000\nt 1 1\nd 70\nt 2 1\n"),
            MappedExample(autoPlay: "on 1 1\nd 80\non 2 1", a: 4_004, b: 9_000,
                          mapped: "d 1000\nt 1 1\nd 400\nt 2 1\n"),
            MappedExample(autoPlay: "on 1 1\nd 80\non 2 1", a: 4_005, b: 9_000,
                          mapped: "d 1000\nt 1 1\nd 401\nt 2 1\n"),
            MappedExample(autoPlay: "on 1 1\nd 50\nc 2\non 1 1\nd 50\non 1 1", a: 3_000, b: 5_000,
                          mapped: "d 1000\nt 1 1\nd 300\nc 2\nt 1 1\nd 500\nt 1 1\n"),
        ])
        func sharedExampleMapsAsTheReferenceSays(example: MappedExample) async throws {
            let unreadable = FileManager.default.temporaryDirectory.appending(path: "AutoMapping-\(UUID().uuidString).wav")
            try Data("not a sound".utf8).write(to: unreadable)
            defer { try? FileManager.default.removeItem(at: unreadable) }
            var sounds: [String: URL] = [:]
            for (name, frames) in [("a.wav", example.a), ("b.wav", example.b)] {
                sounds[name] = try frames.map { try SoundEngineTestSupport.writeWav(sampleRate: 10_000, frames: $0) } ?? unreadable
            }
            defer { for url in sounds.values where url != unreadable { try? FileManager.default.removeItem(at: url) } }
            let pack = try MapperPack(
                keySound: "1 1 1 a.wav\n1 2 1 b.wav\n2 1 1 b.wav", autoPlay: example.autoPlay, sounds: sounds,
                grid: PlayUsageScenario.PackGrid(chain: 2))
            defer { pack.remove() }

            try await pack.map()

            #expect(try pack.autoPlay() == example.mapped)
        }

        /// A press before the pending move keeps its original page and 80 ms wait. The sound's
        /// move is derived again on reload, so mapping must not write it as an explicit chain.
        @Test func aPressBeforeTheSoundsChainMoveKeepsItsWait() async throws {
            let pack = try MapperPack(
                keySound: "1 1 1 a.wav 0 2\n2 1 1 a.wav\n", autoPlay: "on 1 1\nd 80\non 1 1\n",
                grid: PlayUsageScenario.PackGrid(chain: 2))
            defer { pack.remove() }

            try await pack.map()

            #expect(try pack.autoPlay() == "d 1000\nt 1 1\nd 80\nt 1 1\n")
        }

        @Test func anExplicitChainMatchingAPendingWormholeIsKept() async throws {
            let pack = try MapperPack(
                keySound: "1 1 1 a.wav 0 2\n2 1 1 a.wav\n", autoPlay: "on 1 1\nc 2\nd 80\non 1 1\n",
                grid: PlayUsageScenario.PackGrid(chain: 2))
            defer { pack.remove() }

            try await pack.map()

            #expect(try pack.autoPlay() == "d 1000\nt 1 1\nc 2\nd 60\nt 1 1\n")
        }

        /// Chain changes keep their place around the wait that replaces the ones before a press.
        @Test func aChainChangeKeepsItsPlaceAroundTheWait() async throws {
            let pack = try MapperPack(
                keySound: "1 1 1 a.wav\n2 1 1 a.wav\n", autoPlay: "c 2\nd 5\nc 1\non 1 1\nc 2\nd 80\nc 1\nd 80\non 1 1\nd 7\nc 2\nd 7\n",
                grid: PlayUsageScenario.PackGrid(chain: 2))
            defer { pack.remove() }

            try await pack.map()

            #expect(try pack.autoPlay() == "c 2\nc 1\nd 1000\nt 1 1\nc 2\nd 60\nc 1\nt 1 1\nc 2\n")
        }

        @Test func aWaitAfterAnUnknownLengthStaysOnItsSideOfAChainChange() async throws {
            let pack = try MapperPack(
                keySound: "2 1 1 a.wav\n", autoPlay: "on 1 1\nd 20\nd 10\nc 2\nd 40\non 1 1\n",
                grid: PlayUsageScenario.PackGrid(chain: 2))
            defer { pack.remove() }

            try await pack.map()

            #expect(try pack.autoPlay() == "d 1000\nt 1 1\nd 30\nc 2\nd 40\nt 1 1\n")
        }

        @Test func aMappedAutoPlayIsWhatTheNextReadSees() async throws {
            let pack = try MapperPack()
            defer { pack.remove() }

            try await pack.map()

            let reopened = pack.reopened()
            #expect(reopened.autoPlayTable?.elements.first.map { "\($0)" } == "delay(delay: 1000)")
            #expect(try pack.autoPlay().hasPrefix("d 1000\nt 1 1\n"))
        }

        /// Nothing is left to loop over after the last press, so only the check after it can stop this.
        @Test func aFitCancelledAtItsLastPressGivesNothing() async throws {
            let pack = try MapperPack()
            defer { pack.remove() }
            var fit: Task<Void, Error>?
            fit = Task { try await pack.map { if $0 == $1 { fit?.cancel() } } }

            await #expect(throws: CancellationError.self) { try await fit?.value }
        }

        /// A notice repeated word for word is still a new notice.
        @Test func aRepeatedNoticeIsANewOne() {
            #expect(PlayToast(message: "x") != PlayToast(message: "x"))
        }
    }
}

struct MappedExample: Sendable {
    let autoPlay: String
    /// Frames of each sound at 10 kHz; nil is a file that cannot be read.
    let a: UInt32?
    let b: UInt32?
    let mapped: String
}

/// The scenario's pack, loaded for the mapper alone.
@MainActor
private struct MapperPack {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("AutoMapping-\(UUID().uuidString)")
    let unipack: UniPackFolder

    init(
        keySound: String = PlayUsageScenario.defaultKeySound,
        autoPlay: String = PlayUsageScenario.defaultAutoPlay,
        sounds: [String: URL] = [:],
        grid: PlayUsageScenario.PackGrid = PlayUsageScenario.PackGrid()
    ) throws {
        try PlayUsageScenario.writePack(to: folder, keySound: keySound, autoPlay: autoPlay, grid: grid)
        for (name, source) in sounds {
            let target = folder.appending(path: "sounds/\(name)")
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.copyItem(at: source, to: target)
        }
        unipack = UniPackFolder(rootFolder: folder)
        unipack.load()
        unipack.loadDetail()
    }

    private var autoPlayFile: URL { folder.appending(path: "autoPlay") }
    func autoPlay() throws -> String { try String(contentsOf: autoPlayFile, encoding: .utf8) }

    /// Fits the pack's autoPlay and writes the result in its place.
    func map(progress: @escaping @MainActor (Int, Int) -> Void = { _, _ in }) async throws {
        try await unipack.fitted(progress: progress).write(to: autoPlayFile, atomically: true, encoding: .utf8)
    }

    /// The pack as a new launch reads it from disk.
    func reopened() -> UniPackFolder {
        let pack = UniPackFolder(rootFolder: folder)
        pack.load()
        pack.loadDetail()
        return pack
    }
    func remove() { try? FileManager.default.removeItem(at: folder) }
}

extension UniPackFolder {
    /// The pack's autoPlay fitted to the sounds its own tables give.
    @MainActor
    func fitted(
        soundLength: @escaping SoundLengthReader = UniPackAutoMapper.playableLengthMs,
        progress: @escaping @MainActor (Int, Int) -> Void = { _, _ in }
    ) async throws -> String {
        nonisolated(unsafe) let pack = self
        return try await UniPackAutoMapper.fit(
            try #require(autoPlayTable), soundAt: { pack.soundGet(c: $0, x: $1, y: $2, num: $3) },
            soundLength: soundLength, progress: progress)
    }
}
