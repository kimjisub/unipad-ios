#if canImport(UIKit)
import Foundation
import AVFoundation
import Testing
@testable import unipad

/// Which sound files the real engine decodes, and what a pad does with one it cannot decode.
@MainActor
struct SoundEngineDecodingTests {
    @Test func currentChainTakesPriorityWithoutDecodingSharedFilesTwice() async throws {
        let files = try (0..<4).map { _ in try SoundEngineTestSupport.writeSilentSound() }
        defer { for file in files { try? FileManager.default.removeItem(at: file) } }
        let pack = OnePadPack(chains: [
            files[0...1].map { Sound(file: $0, loop: 0) },
            files[2...3].map { Sound(file: $0, loop: 0) },
            [Sound(file: files[2], loop: 0)]
        ])
        let chain = ChainObserver()
        chain.setValue(2)
        let decoder = ControlledSoundDecoder(holds: [1, 2])
        let listener = TestSoundLoadListener()
        let trace = SoundLoadingTrace()
        let engine = SoundEngine(unipack: pack, chain: chain, loadingListener: listener,
                                 openAudioFile: decoder.open, observeLoading: trace.record)
        defer { decoder.release(); engine.destroy() }
        try await PlayUsageScenario.waitWhile(timeout: 20) { decoder.files.isEmpty }
        try #require(!decoder.files.isEmpty, "the first decode did not start within 20 s: \(trace.summary)")
        #expect(decoder.files.first == files[2], "decode the visible chain first")
        // A chain move cannot preempt the file already decoding. The next file comes from
        // the newly selected chain, while the pack-wide admission stays unchanged.
        chain.setValue(0)
        decoder.release()
        try await PlayUsageScenario.waitWhile(timeout: 20) { decoder.files.count < 2 }
        try #require(decoder.files.count >= 2, "the next decode did not start within 20 s: \(trace.summary)")
        // The shared file is already playable on a chain whose own decode pass has not run.
        chain.setValue(1)
        engine.soundOn(x: 0, y: 0)
        #expect(engine.playsStarted == 1, "publish the ready buffer to every chain immediately")
        chain.setValue(2)
        engine.soundOn(x: 0, y: 0)
        #expect(engine.playsStarted == 2)
        chain.setValue(0)
        decoder.release()
        try await SoundEngineTestSupport.waitForLoad(listener, trace: trace)
        #expect(decoder.files == [files[2], files[0], files[1], files[3]])
        #expect(listener.soundCount == 4, "the denominator counts unique files")
        #expect(listener.progressTicks == 4, "shared mappings count as one successful file")
        #expect(listener.report?.loadedFiles == 4)
        chain.setValue(1)
        engine.soundOn(x: 0, y: 0)
        #expect(engine.playsStarted == 3, "all references share the decoded buffer")
        chain.setValue(2)
        engine.soundOn(x: 0, y: 0)
        #expect(engine.playsStarted == 4)
    }

    private func fixture(_ name: String, _ ext: String) throws -> URL {
        try #require(Bundle(for: OnePadPack.self).url(forResource: name, withExtension: ext))
    }

    private func undecodableSound() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appending(path: "SoundEngineDecodingTests-\(UUID().uuidString).wav")
        try Data("not a wav file".utf8).write(to: url)
        return url
    }

    /// A sound that cannot be decoded is silent where it stands, and the pad's next press plays the
    /// next keySound line instead of trying the same sound for ever.
    @Test func anUndecodableSoundStillAdvancesThePadToItsNextSound() async throws {
        let good = try SoundEngineTestSupport.writeSilentSound()
        let pack = OnePadPack(chains: [[Sound(file: try undecodableSound(), loop: 0), Sound(file: good, loop: 0)]])
        let (engine, listener) = try await SoundEngineTestSupport.loadedEngine(pack)
        defer { engine.destroy() }
        #expect(listener.failure == nil, "one decodable sound is enough to open the pack")

        engine.soundOn(x: 0, y: 0)
        #expect(engine.playsStarted == 0)
        engine.soundOn(x: 0, y: 0)
        #expect(engine.playsStarted == 1, "the pad stayed on the sound it cannot decode")
        engine.soundOn(x: 0, y: 0)
        engine.soundOn(x: 0, y: 0)
        #expect(engine.playsStarted == 2)
    }

    @Test func anUndecodableSoundStillMovesToItsWormholeChain() async throws {
        let good = try SoundEngineTestSupport.writeSilentSound()
        let pack = OnePadPack(chains: [
            [Sound(file: try undecodableSound(), loop: 0, wormhole: 1)],
            [Sound(file: good, loop: 0)],
        ])
        let chain = ChainObserver()
        let (engine, listener) = try await SoundEngineTestSupport.loadedEngine(pack, chain: chain)
        defer { engine.destroy() }
        #expect(listener.failure == nil)

        engine.soundOn(x: 0, y: 0)
        try await PlayUsageScenario.waitWhile(timeout: 2) { chain.value == 0 }
        #expect(chain.value == 1, "the wormhole of a sound that cannot be decoded was dropped")
        engine.soundOn(x: 0, y: 0)
        #expect(engine.playsStarted == 1)
    }

    /// A header that claims 20 Hz made a short sound resample into gigabytes at the device rate and
    /// the app run out of memory; that sound is now skipped like any other it cannot decode.
    @Test func aSoundWithAnImplausibleSampleRateIsSkippedAndTheNextOnePlays() async throws {
        let implausible = try SoundEngineTestSupport.writeWav(sampleRate: 20, frames: 4_410)
        let good = try SoundEngineTestSupport.writeWav(sampleRate: 44_100, frames: 4_410)
        let pack = OnePadPack(chains: [[Sound(file: implausible, loop: 0), Sound(file: good, loop: 0)]])
        let (engine, listener) = try await SoundEngineTestSupport.loadedEngine(pack)
        defer { engine.destroy() }
        #expect(listener.failure == nil, "one decodable sound is enough to open the pack")

        engine.soundOn(x: 0, y: 0)
        #expect(engine.playsStarted == 0, "the 20 Hz sound was resampled and played")
        engine.soundOn(x: 0, y: 0)
        #expect(engine.playsStarted == 1)
    }

    @Test func aSoundOverTenMinutesIsSkippedAndTheNextOnePlays() async throws {
        let long = try SoundEngineTestSupport.writeWav(sampleRate: 8_000, frames: 8_000 * 601)
        let good = try SoundEngineTestSupport.writeWav(sampleRate: 48_000, frames: 4_800)
        defer {
            try? FileManager.default.removeItem(at: long)
            try? FileManager.default.removeItem(at: good)
        }
        let pack = OnePadPack(chains: [[Sound(file: long, loop: 0), Sound(file: good, loop: 0)]])
        let (engine, listener) = try await SoundEngineTestSupport.loadedEngine(pack)
        defer { engine.destroy() }
        #expect(listener.failure == nil)
        engine.soundOn(x: 0, y: 0)
        #expect(engine.playsStarted == 0)
        engine.soundOn(x: 0, y: 0)
        #expect(engine.playsStarted == 1)
    }

    @Test func anOversizedBufferIsSkippedAndTheNextSoundPlays() async throws {
        let frames = UInt32(SoundFileLimits.maximumBufferBytes / (2 * 4)) + 1
        let oversized = try SoundEngineTestSupport.writeWav(sampleRate: 384_000, frames: frames, channels: 2)
        let good = try SoundEngineTestSupport.writeWav(sampleRate: 48_000, frames: 4_800)
        defer {
            try? FileManager.default.removeItem(at: oversized)
            try? FileManager.default.removeItem(at: good)
        }
        let pack = OnePadPack(chains: [[Sound(file: oversized, loop: 0), Sound(file: good, loop: 0)]])
        let (engine, listener) = try await SoundEngineTestSupport.loadedEngine(pack)
        defer { engine.destroy() }
        #expect(listener.failure == nil)
        engine.soundOn(x: 0, y: 0)
        #expect(engine.playsStarted == 0)
        engine.soundOn(x: 0, y: 0)
        #expect(engine.playsStarted == 1)
    }

    @Test(arguments: [UInt32(44_100), 48_000])
    func aPlainWavPlays(sampleRate: UInt32) async throws {
        try await expectPlays(try SoundEngineTestSupport.writeWav(sampleRate: sampleRate, frames: sampleRate / 10), requiresSignal: false)
    }

    /// M4A (AAC) sounds are used by real packs although the format guide does not list them.
    @Test func anM4ASoundPlays() async throws {
        try await expectPlays(try fixture("aac-tone", "m4a"))
    }

    /// Two official packs ship MP3 data in files named `.wav`; the content decides how it is decoded.
    @Test func mp3DataInAFileNamedWavPlays() async throws {
        try await expectPlays(try fixture("mp3-tone-named-wav", "wav"))
    }

    /// The format guide recommends Ogg Vorbis, which AVAudioFile cannot open.
    @Test func anOggVorbisSoundPlays() async throws {
        try await expectPlays(try fixture("vorbis-tone", "ogg"))
    }

    @Test func aVorbisSoundTrimmedAcrossFinalShortBlocksPlays() async throws {
        let url = FileManager.default.temporaryDirectory
            .appending(path: "SoundEngineDecodingTests-short-tail-\(UUID().uuidString).ogg")
        try oggWithFinalGranule(8168, at: fixture("vorbis-short-tail", "ogg")).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        try await expectPlays(url, recordMix: true)
    }

    @Test func anOggOpusSoundPlays() async throws {
        try await expectPlays(try fixture("opus-tone", "ogg"), recordMix: true)
    }

    /// The current OS can decode Opus itself; force the refusal older systems return so this
    /// check still exercises the app's fallback on a modern simulator.
    @Test func anOggOpusSoundPlaysWithoutNativeSupport() async throws {
        try await expectPlays(try fixture("opus-tone", "ogg"), recordMix: true) { url in
            if OggVorbisDecoder.isOgg(url) { throw CocoaError(.fileReadUnknown) }
            return try AVAudioFile(forReading: url)
        }
    }

    @Test(arguments: ["vorbis-overlong", "vorbis-over-budget", "opus-overlong"])
    func anOversizedOggIsSilentAndAdvancesToTheNextSound(_ name: String) async throws {
        let good = try SoundEngineTestSupport.writeSilentSound()
        let pack = OnePadPack(chains: [[
            Sound(file: try fixture(name, "ogg"), loop: 0),
            Sound(file: good, loop: 0),
        ]])
        let (engine, listener) = try await SoundEngineTestSupport.loadedEngine(pack)
        defer { engine.destroy() }
        #expect(listener.failure == nil)
        engine.soundOn(x: 0, y: 0)
        #expect(engine.playsStarted == 0)
        engine.soundOn(x: 0, y: 0)
        #expect(engine.playsStarted == 1)
    }

    /// A damaged Ogg Vorbis file is silent where it stands, like any sound that cannot be decoded,
    /// and the pad's next press plays its next sound.
    @Test(arguments: OggDamage.allCases)
    func aDamagedOggSoundStillAdvancesThePadToItsNextSound(_ damage: OggDamage) async throws {
        let good = try SoundEngineTestSupport.writeSilentSound()
        let damaged = try damage.write(from: try fixture("vorbis-tone", "ogg"))
        let pack = OnePadPack(chains: [[Sound(file: damaged, loop: 0), Sound(file: good, loop: 0)]])
        let (engine, listener) = try await SoundEngineTestSupport.loadedEngine(pack)
        defer { engine.destroy() }
        #expect(listener.failure == nil)

        engine.soundOn(x: 0, y: 0)
        #expect(engine.playsStarted == 0)
        engine.soundOn(x: 0, y: 0)
        #expect(engine.playsStarted == 1)
    }

    @Test(arguments: ["libopus-48000-1", "libopus-48000-6"])
    func opusInMp4RendersThroughTheRealMixer(_ name: String) async throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appending(path: "Fixtures/AudioSafety/\(name).m4a")
        try await expectPlays(url, recordMix: true)
    }

    private func expectPlays(
        _ file: URL, requiresSignal: Bool = true, recordMix: Bool = false,
        openAudioFile: @escaping (URL) throws -> AVAudioFile = { try AVAudioFile(forReading: $0) }
    ) async throws {
        let pack: OnePadPack
        if recordMix {
            // Keep the pre-fix mixer running so an unsupported sound records silence.
            let silence = try SoundEngineTestSupport.writeSilentSound()
            pack = OnePadPack(chains: [[Sound(file: file, loop: 0), Sound(file: silence, loop: 0)]])
        } else {
            pack = OnePadPack(soundFile: file)
        }
        let (engine, listener) = try await SoundEngineTestSupport.loadedEngine(pack, openAudioFile: openAudioFile)
        defer { engine.destroy() }
        #expect(listener.failure == nil, "\(file.lastPathComponent) could not be decoded: \(String(describing: listener.failure))")
        guard requiresSignal else {
            engine.soundOn(x: 0, y: 0)
            #expect(engine.playsStarted == 1)
            return
        }
        // Inspect the existing engine only in tests, without adding a product audio hook. This
        // deliberately fails if that field changes: a missing observation is never a pass.
        let audio = try #require(Mirror(reflecting: engine).children.first { $0.label == "engine" }?.value as? AVAudioEngine)
        let output = RenderedAudio(capturesAudio: recordMix)
        await withCheckedContinuation { continuation in
            AudioSessionWorker.shared.run {
                audio.mainMixerNode.installTap(onBus: 0, bufferSize: 1024, format: nil) { buffer, _ in
                    output.record(buffer)
                }
            } then: { _ in continuation.resume() }
        }
        do {
            engine.soundOn(x: 0, y: 0)
            #expect(engine.playsStarted == 1)
            let deadline = Date().addingTimeInterval(5)
            while !output.hasSignal, Date() < deadline { try await Task.sleep(for: .milliseconds(10)) }
            #expect(output.hasSignal, "\(file.lastPathComponent): the real mixer never rendered nonzero PCM samples")
        } catch {
            await removeMixerTap(from: audio)
            throw error
        }
        if recordMix { try await Task.sleep(for: .milliseconds(600)) }
        await removeMixerTap(from: audio)
        if recordMix { try output.attachRecording() }
    }

    private func removeMixerTap(from audio: AVAudioEngine) async {
        await withCheckedContinuation { continuation in
            AudioSessionWorker.shared.run {
                audio.mainMixerNode.removeTap(onBus: 0)
            } then: { _ in continuation.resume() }
        }
    }
}

private final class RenderedAudio: @unchecked Sendable {
    private let lock = NSLock()
    private var signal = false
    private let capturesAudio: Bool
    private var samples: [Float] = []
    private var sampleRate = 48_000.0
    init(capturesAudio: Bool = false) { self.capturesAudio = capturesAudio }

    func attachRecording() throws {
        lock.lock()
        let samples = samples
        let rate = sampleRate
        lock.unlock()
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!
        let frames = max(1, samples.count / 2)
        let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
        pcm.frameLength = AVAudioFrameCount(frames)
        for frame in 0..<frames {
            pcm.floatChannelData![0][frame] = samples.isEmpty ? 0 : samples[frame * 2]
            pcm.floatChannelData![1][frame] = samples.isEmpty ? 0 : samples[frame * 2 + 1]
        }
        let url = FileManager.default.temporaryDirectory.appending(path: "opus-mixer-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        var settings = format.settings
        settings[AVLinearPCMIsNonInterleaved] = false
        try AVAudioFile(forWriting: url, settings: settings).write(from: pcm)
        Attachment.record(try Data(contentsOf: url), named: "opus-mixer.wav")
    }
    var hasSignal: Bool { lock.lock(); defer { lock.unlock() }; return signal }
    func record(_ buffer: AVAudioPCMBuffer) {
        guard let channels = buffer.floatChannelData else { return }
        var audible = false
        for channel in 0..<Int(buffer.format.channelCount) {
            for frame in 0..<Int(buffer.frameLength) where abs(channels[channel][frame]) > 0.0001 {
                audible = true
                break
            }
        }
        lock.lock()
        signal = signal || audible
        if capturesAudio {
            sampleRate = buffer.format.sampleRate
            let frames = min(Int(buffer.frameLength), max(0, Int(sampleRate) - samples.count / 2))
            for frame in 0..<frames {
                samples.append(channels[0][frame])
                samples.append(channels[min(1, Int(buffer.format.channelCount) - 1)][frame])
            }
        }
        lock.unlock()
    }
}

/// Ways an Ogg Vorbis file can be broken before its audio starts, so nothing in it can be played.
enum OggDamage: CaseIterable, CustomTestStringConvertible {
    case onlyTheCapturePattern
    case identificationHeaderOverwritten
    case cutInsideTheHeaders

    var testDescription: String { "\(self)" }

    func write(from fixture: URL) throws -> URL {
        var bytes = try Data(contentsOf: fixture)
        switch self {
        case .onlyTheCapturePattern:
            bytes = Data("OggS".utf8) + Data(repeating: 0xA5, count: 512)
        case .identificationHeaderOverwritten:
            // The "vorbis" signature and stream parameters follow the first page header (28 bytes).
            bytes.replaceSubrange(28..<58, with: Data(repeating: 0xFF, count: 30))
        case .cutInsideTheHeaders:
            bytes = bytes.prefix(100)
        }
        let url = FileManager.default.temporaryDirectory
            .appending(path: "OggDamage-\(self)-\(UUID().uuidString).ogg")
        try bytes.write(to: url)
        return url
    }
}

/// Holds selected decodes without blocking the main actor that switches the chain.
nonisolated private final class ControlledSoundDecoder: @unchecked Sendable {
    private let lock = NSLock()
    private let gate = DispatchSemaphore(value: 0)
    private var opened: [URL] = []
    private let holds: Set<Int>
    init(holds: Set<Int>) { self.holds = holds }
    var files: [URL] { lock.lock(); defer { lock.unlock() }; return opened }
    func release() { gate.signal() }
    func open(_ url: URL) throws -> AVAudioFile {
        lock.lock()
        opened.append(url)
        let held = holds.contains(opened.count)
        lock.unlock()
        if held { gate.wait() }
        return try AVAudioFile(forReading: url)
    }
}

#endif
