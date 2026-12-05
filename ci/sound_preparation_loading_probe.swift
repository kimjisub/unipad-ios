import AVFoundation
import Foundation

// The test never starts output. The compressed decoder branches are deliberately unavailable;
// only generated PCM WAVs reach the real AVAudioFile reader and the production loader.
func runCatchingObjCException(_ body: () -> Void) -> String? { body(); return nil }
enum OggVorbisDecoder {
    static func isOgg(_ url: URL) -> Bool {
        precondition(url.pathExtension == "wav", "unexpected compressed input")
        return false
    }
}
enum OggAudioDecoder {
    static func decode(_ url: URL, admitting: (AVAudioFormat, AVAudioFrameCount) throws -> Void) throws -> AVAudioPCMBuffer {
        fatalError("unexpected compressed input")
    }
}
enum Mp4OpusDecoder {
    static func decodeIfSupported(_ url: URL, holding: AudioAdmission.Facts?, availableMemory: () -> Int?,
                                 admitting: (AVAudioFormat, AVAudioFrameCount) throws -> Void) throws -> AVAudioPCMBuffer? {
        precondition(url.pathExtension == "wav", "unexpected compressed input")
        return nil
    }
}

final class Pack: UniPack {
    override var id: String { "preparation-probe" }
    init(files: [URL]) {
        super.init()
        buttonX = 1; buttonY = 1; chain = 3
        soundTable = [[files[0], files[1]], [files[2], files[3]], [files[2]]].map { urls in
            var sounds = Deque<Sound>()
            for (index, file) in urls.enumerated() { sounds.append(Sound(file: file, loop: 0, num: index)) }
            return [[sounds]]
        }
    }
}
final class Listener: SoundEngine.LoadingListener {
    var total = -1, ticks = 0
    var report: SoundLoadReport?
    var snapshots: [SoundPreparation] = []
    var error: Error?
    func onStart(soundCount: Int) { total = soundCount }
    func onProgressTick() { ticks += 1 }
    func onPreparationUpdate(_ snapshot: SoundPreparation) { snapshots.append(snapshot) }
    func onEnd(_ report: SoundLoadReport) { self.report = report }
    func onException(_ error: Error) { self.error = error }
}
final class Decoder: @unchecked Sendable {
    private let lock = NSLock()
    private let gate = DispatchSemaphore(value: 0)
    private var opened: [URL] = []
    var files: [URL] { lock.lock(); defer { lock.unlock() }; return opened }
    func release() { gate.signal() }
    func open(_ url: URL) throws -> AVAudioFile {
        lock.lock(); opened.append(url); let held = opened.count <= 2; lock.unlock()
        if held { gate.wait() }
        return try AVAudioFile(forReading: url)
    }
}

final class CompletionMarker: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    var finished: Bool { lock.lock(); defer { lock.unlock() }; return done }
    func observe(_ event: SoundEngine.LoadingEvent) {
        if event == .completionQueued { lock.lock(); done = true; lock.unlock() }
    }
}

final class ClosingCompletion: @unchecked Sendable {
    private let lock = NSLock()
    private let gate = DispatchSemaphore(value: 0)
    private var event: String?
    var lastEvent: String? { lock.lock(); defer { lock.unlock() }; return event }
    func release() { gate.signal() }
    func observe(_ event: SoundEngine.LoadingEvent) {
        lock.lock(); self.event = event.rawValue; lock.unlock()
        if event == .completionQueued { gate.wait() }
    }
}

@main struct Probe {
    static func main() throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1])
        let files = try (0..<4).map { index -> URL in
            let url = folder.appendingPathComponent("\(index).wav")
            var data = Data()
            func word<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
            data.append(contentsOf: "RIFF".utf8); word(UInt32(36 + 19_200)); data.append(contentsOf: "WAVEfmt ".utf8)
            word(UInt32(16)); word(UInt16(1)); word(UInt16(2)); word(UInt32(48_000)); word(UInt32(192_000))
            word(UInt16(4)); word(UInt16(16)); data.append(contentsOf: "data".utf8); word(UInt32(19_200))
            data.append(Data(count: 19_200)); try data.write(to: url)
            return url
        }
        let pack = Pack(files: files), chain = ChainObserver(), listener = Listener(), decoder = Decoder()
        chain.setValue(2)
        enum NoOutput: Error { case disabled }
        let completion = CompletionMarker()
        let engine = SoundEngine(unipack: pack, chain: chain, loadingListener: listener,
                                 activateSession: { throw NoOutput.disabled }, openAudioFile: decoder.open,
                                 observeLoading: completion.observe)
        var failures = 0
        func check(_ condition: Bool, _ label: String) {
            print("\(condition ? "PASS" : "FAIL"): \(label)")
            if !condition { failures += 1 }
        }
        func wait(_ label: String, until condition: () -> Bool) throws {
            let deadline = Date().addingTimeInterval(20)
            while !condition(), Date() < deadline { _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
            guard condition() else { throw NSError(domain: label, code: 1) }
        }
        defer { decoder.release(); decoder.release(); engine.destroy() }
        try wait("first decode") { !decoder.files.isEmpty || listener.error != nil }
        check(listener.error == nil, "setup without starting output")
        check(decoder.files.first == files[2], "visible chain is decoded first")
        engine.preparationDecisionDelivery = { _ in
            chain.setValue(0)
            decoder.release()
            let deadline = Date().addingTimeInterval(20)
            while decoder.files.count < 2, Date() < deadline { Thread.sleep(forTimeInterval: 0.001) }
        }
        let press = engine.soundOn(x: 0, y: 0)
        engine.preparationDecisionDelivery = nil
        check(press == .loading(files[2].path), "a decode finishing during a press cannot turn that silent press into playback")
        try wait("second decode") { decoder.files.count >= 2 }
        check(decoder.files[1] == files[0], "a chain change selects the next file without preempting the current one")
        check(engine.hasPreparedSound(pack.soundGet(c: 1, x: 0, y: 0)!)
              && engine.hasPreparedSound(pack.soundGet(c: 2, x: 0, y: 0)!), "all chains share a file immediately after decode")
        check(engine.preparationSnapshot.percent == 25, "progress is successful unique files while another decode is held")
        decoder.release()
        let deliveryDeadline = Date().addingTimeInterval(20)
        while !completion.finished, Date() < deliveryDeadline { Thread.sleep(forTimeInterval: 0.001) }
        try wait("load completion") { listener.report != nil }
        check(listener.snapshots.count == 2, "preparation snapshots coalesce while main delivery is held")
        check(decoder.files == [files[2], files[0], files[1], files[3]], "each unique file is decoded once in priority order")
        check(listener.total == 4, "the denominator is unique files")
        check(listener.ticks == 4, "each successful file advances progress once")
        check(listener.report?.loadedFiles == 4, "all four physical files were decoded")
        check(engine.playsStarted == 0 && engine.isPlaybackSuppressed, "output stays disabled")
        let requiredPack = Pack(files: files)
        requiredPack.autoPlayTable = AutoPlay(elements: [
            .on(x: 0, y: 0, currChain: 0, num: 1), .chain(c: 2), .on(x: 0, y: 0, currChain: 2, num: 0)
        ])
        requiredPack.soundPush(c: 0, x: 0, y: 0)
        check(AutoPlaySoundRequirements.collect(requiredPack) == [files[1].path, files[2].path],
              "parsed ordinals select required files even after a human turns the live queue")
        requiredPack.autoPlayTable = AutoPlay(elements: [.on(x: 0, y: 0, currChain: 4, num: 0)])
        check(AutoPlaySoundRequirements.collect(requiredPack) == nil, "unknown song structure requests the whole-pack fallback")
        engine.invalidatePreparedFile(files[2].path)
        check(!engine.hasPreparedSound(pack.soundGet(c: 1, x: 0, y: 0)!)
              && !engine.hasPreparedSound(pack.soundGet(c: 2, x: 0, y: 0)!), "a lost shared file invalidates every mapping")
        check(engine.preparationSnapshot.report.entries.count == 1 && engine.preparationSnapshot.report.usedFiles == 4,
              "unexpected loss is one file failure")
        check(engine.hasPreparedSound(pack.soundGet(c: 0, x: 0, y: 0)!), "other prepared files remain available")
        engine.destroy()
        var stopped = false
        AudioSessionWorker.shared.run({ true }, then: { stopped = $0 })
        try wait("engine teardown") { stopped }
        // Preserve pack admission even when an earlier selected decoder fails. Oversized
        // inspected lengths are rejected by the memory hook before any large allocation.
        let limitedListener = Listener()
        var opened: [String] = []
        var memoryReads = 0
        let limited = SoundEngine(unipack: Pack(files: files), chain: chain, loadingListener: limitedListener,
            activateSession: { throw NoOutput.disabled },
            openAudioFile: { url in
                opened.append(url.lastPathComponent)
                if url == files[0] { throw NoOutput.disabled }
                return try AVAudioFile(forReading: url)
            },
            inspect: { url in
                url == files[3] ? AudioFileInspection.inspect(url: url)
                    : .accepted(.init(sampleRate: 48_000, channels: 2, frames: 48_000 * 600))
            }, availableMemory: {
                memoryReads += 1
                return memoryReads == 1 ? SoundEngine.memoryHeadroom : SoundEngine.memoryHeadroom + 1_000_000
            })
        try wait("admission and decoder failures") { limitedListener.report != nil || limitedListener.error != nil }
        let limitedReport = limitedListener.report
        check(limitedReport?.loadedFiles == 1 && limitedReport?.usedFiles == 4, "partial failure still settles every unique file")
        check(limitedReport?.count(.tooLarge) == 1 && !opened.contains("2.wav"), "a failed decoder cannot refund the pack limit")
        check(limitedReport?.count(.undecodable) == 1 && limitedReport?.count(.outOfMemory) == 1,
              "decoder and memory failures remain distinct")
        check(limitedListener.ticks == 1 && limited.preparationSnapshot.percent == 25
              && limited.preparationSnapshot.isSettled, "failures finish progress below 100 percent")
        limited.destroy()
        stopped = false
        AudioSessionWorker.shared.run({ true }, then: { stopped = $0 })
        try wait("limited teardown") { stopped }
        let closing = ClosingCompletion(), closedListener = Listener()
        let closed = SoundEngine(unipack: Pack(files: files), chain: chain, loadingListener: closedListener,
                                 activateSession: { throw NoOutput.disabled }, observeLoading: closing.observe)
        defer { closing.release(); closed.destroy() }
        try wait("completion before close") { closing.lastEvent == "completionQueued" }
        closed.destroy()
        closing.release()
        try wait("completion discarded after close") { closing.lastEvent == "completionDiscarded" }
        check(closedListener.report == nil, "closing a pack discards the queued report without delivering it")
        exit(failures == 0 ? 0 : 1)
    }
}
