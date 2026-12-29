import AVFoundation
import Observation
import os
#if canImport(UIKit)
import UIKit
#endif

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "UniPad", category: "PackPreview")

/// Plays the start of the selected pack's autoplay on the home screen.
///
/// Every way a preview ends goes through `stop()`. It moves to a new generation, so a detail read, a
/// decode or an output that finishes late finds it is no longer wanted and makes no sound.
@Observable
final class PackPreview {
    nonisolated deinit {}

    /// The pack being listened to: from the request until the end, so the mark does not flicker
    /// while the first sounds are read.
    private(set) var listeningPackID: String?
    /// The packs found to have nothing to hear. They get no mark.
    private(set) var silentPackIDs: Set<String> = []

    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var run: Task<Void, Never>?
    @ObservationIgnored private var output: PackPreviewOutput?
    @ObservationIgnored private var buffers: [URL: AVAudioPCMBuffer] = [:]
    @ObservationIgnored private var reading: Task<Void, Never>?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    /// When the current preview was asked for, to log how long its first sound took.
    @ObservationIgnored private var requestedAt: Int64 = 0

    @ObservationIgnored private let makeOutput: () -> PackPreviewOutput
    @ObservationIgnored private let makeSounds: (PackPreviewPlan) -> PackPreviewSounds
    @ObservationIgnored private let mayStartByItself: () -> Bool
    @ObservationIgnored private let now: () -> Int64
    @ObservationIgnored private let sleep: @MainActor (Int64) async throws -> Void

    init(
        makeOutput: @escaping () -> PackPreviewOutput = { PackPreviewEngine() },
        makeSounds: @escaping (PackPreviewPlan) -> PackPreviewSounds = { PackPreviewSounds(plan: $0) },
        mayStartByItself: @escaping () -> Bool = { PackPreview.mayStartByItself() },
        now: @escaping () -> Int64 = { Int64(CACurrentMediaTime() * 1000) },
        sleep: @escaping @MainActor (Int64) async throws -> Void = { try await Task.sleep(for: .milliseconds($0)) }
    ) {
        self.makeOutput = makeOutput
        self.makeSounds = makeSounds
        self.mayStartByItself = mayStartByItself
        self.now = now
        self.sleep = sleep
        observeAudio()
    }

    /// Nothing starts by itself over another app's sound, with the volume down, or while VoiceOver
    /// is reading the row that was just chosen. The button in the row still starts it.
    static func mayStartByItself() -> Bool {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        return !session.isOtherAudioPlaying && session.outputVolume > 0 && !UIAccessibility.isVoiceOverRunning
        #else
        return true
        #endif
    }

    /// The pack was chosen. `delayMs` lets a run of key or controller presses pass by unheard.
    func selected(_ pack: UniPack, delayMs: Int64 = 0, detail: @escaping @MainActor () async -> Void) {
        stop()
        guard mayStartByItself() else { return }
        start(pack, delayMs: delayMs, detail: detail)
    }

    /// The button in the row.
    func toggle(_ pack: UniPack, detail: @escaping @MainActor () async -> Void) {
        let wasListening = listeningPackID == pack.getPathString()
        stop()
        if !wasListening { start(pack, delayMs: 0, detail: detail) }
    }

    /// The library was read again: a pack fixed in place may have sounds now.
    func forgetSilentPacks() {
        if !silentPackIDs.isEmpty { silentPackIDs = [] }
    }

    func stop() {
        generation += 1
        listeningPackID = nil
        run?.cancel()
        run = nil
        reading?.cancel()
        reading = nil
        buffers = [:]
        output?.close()
        output = nil
    }

    private func start(_ pack: UniPack, delayMs: Int64, detail: @escaping @MainActor () async -> Void) {
        guard pack.autoPlayExist, !silentPackIDs.contains(pack.getPathString()) else { return }
        listeningPackID = pack.getPathString()
        requestedAt = now()
        let generation = self.generation
        run = Task { [weak self] in
            await self?.play(pack, generation: generation, delayMs: delayMs, detail: detail)
            guard let self, self.generation == generation else { return }
            self.stop()
        }
    }

    private func play(
        _ pack: UniPack, generation: Int, delayMs: Int64, detail: @MainActor () async -> Void
    ) async {
        if delayMs > 0 { try? await sleep(delayMs) }
        guard self.generation == generation else { return }
        await detail()
        guard self.generation == generation else { return }
        let plan = await Task.detached(priority: .userInitiated) { PackPreviewPlan(pack: pack) }.value
        guard self.generation == generation else { return }
        guard let plan else {
            silentPackIDs.insert(pack.getPathString())
            return
        }

        let sounds = PackPreviewReader(makeSounds(plan))
        buffers = await sounds.prepare(from: 0, reach: PackPreviewSounds.firstMs)
        guard self.generation == generation else { return }
        let output = makeOutput()
        self.output = output
        guard await output.open(), self.generation == generation else {
            output.close()
            return
        }

        // Read ahead while playing. The events never wait for it: a sound not ready is skipped.
        let began = now()
        var isFirstSound = true
        var readFrom: Int64 = -PackPreviewSounds.firstMs
        for event in plan.events {
            while true {
                let position = now() - began
                if position - readFrom >= PackPreviewSounds.firstMs, reading == nil {
                    readFrom = position
                    reading = Task { [weak self] in
                        let read = await sounds.prepare(from: position, reach: PackPreviewSounds.aheadMs)
                        guard let self, self.generation == generation else { return }
                        self.buffers = read
                        self.reading = nil
                    }
                }
                let left = event.ms - (now() - began)
                if left <= 0 { break }
                do { try await sleep(min(left, 20)) } catch { return }
                // An output that stopped by itself (a new route, a lost audio server) ends the preview.
                guard self.generation == generation, output.isOpen else { return }
            }
            switch event.action {
            case .start(let pad, let sound):
                if let buffer = buffers[sound.file] {
                    output.play(buffer, pad: pad, repeats: SoundRepeat(storedLoop: sound.loop))
                    if isFirstSound {
                        isFirstSound = false
                        logger.notice("preview first sound scheduled \(self.now() - self.requestedAt, privacy: .public) ms after the request")
                    }
                }
            case .release(let x, let y):
                output.release(x: x, y: y)
            }
        }
        // Let the last sounds end, up to the preview's length.
        while now() - began < PackPreviewPlan.lengthMs, output.isSounding {
            do { try await sleep(50) } catch { return }
            guard self.generation == generation else { return }
        }
    }

    // MARK: - Audio changes

    /// A call, unplugged earphones or a lost audio server ends the preview; it never resumes.
    private func observeAudio() {
        #if canImport(UIKit)
        let center = NotificationCenter.default
        for name in [AVAudioSession.interruptionNotification, AVAudioSession.mediaServicesWereResetNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.stop() }
            })
        }
        observers.append(center.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let raw = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            guard raw == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue else { return }
            MainActor.assumeIsolated { self?.stop() }
        })
        #endif
    }
}

/// Runs a preview's reads one after another off the main actor.
final class PackPreviewReader {
    nonisolated deinit {}

    private let sounds: PackPreviewSounds
    private let queue = DispatchQueue(label: "UniPad.packPreview", qos: .userInitiated)

    init(_ sounds: PackPreviewSounds) { self.sounds = sounds }

    /// A cancelled read returns after the file it is on.
    func prepare(from ms: Int64, reach: Int64) async -> [URL: AVAudioPCMBuffer] {
        let cancelled = OSAllocatedUnfairLock(initialState: false)
        let sounds = self.sounds, queue = self.queue
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                queue.async {
                    continuation.resume(returning: sounds.prepare(from: ms, reach: reach) { cancelled.withLock { $0 } })
                }
            }
        } onCancel: {
            cancelled.withLock { $0 = true }
        }
    }
}

/// What a preview plays through. A test swaps in one that records.
protocol PackPreviewOutput: AnyObject {
    /// False when there is no sound to be had, such as during a call.
    func open() async -> Bool
    func play(_ buffer: AVAudioPCMBuffer, pad: PackPreviewPlan.Pad, repeats: SoundRepeat)
    func release(x: Int, y: Int)
    /// Ends what one pad of one chain plays.
    func stop(_ pad: PackPreviewPlan.Pad)
    func stopAll()
    /// False before `open()` succeeds, after `close()`, and once the output stops by itself.
    var isOpen: Bool { get }
    var isSounding: Bool { get }
    /// Silent at once when open; while `open()` is still under way the engine is never touched here,
    /// it is taken down after the opening on the same worker.
    func close()
}

/// The preview's own small engine. It belongs to one preview and is never the play screen's engine:
/// both hand their session and engine work to `AudioSessionWorker`, so play's set-up runs after this
/// engine has stopped.
///
/// For a preview the category is ambient: the Ring/Silent switch mutes it and it never stops another
/// app's sound. Play sets its own category when it opens. The pack editor plays through this engine too,
/// with play's own session, since there the person asks for each sound.
final class PackPreviewEngine: PackPreviewOutput {
    nonisolated deinit {}

    enum Use {
        case preview, editor

        /// No more repeats than can be heard, however many the pack asks for.
        fileprivate var longestMs: Int64 { self == .preview ? PackPreviewPlan.lengthMs : 600_000 }
        fileprivate var mostRepeats: Int { self == .preview ? 512 : 1_000 }
    }

    private static let voiceCount = 24
    private let use: Use

    init(use: Use = .preview) { self.use = use }

    private struct Voice {
        var playID = 0
        var pad: PackPreviewPlan.Pad?
        var isEndless = false
    }

    private let engine = AVAudioEngine()
    private let nodes = (0..<voiceCount).map { _ in AVAudioPlayerNode() }
    private let worker = AudioSessionWorker.shared
    private var voices = [Voice](repeating: Voice(), count: voiceCount)
    private var nextPlayID = 1
    private(set) var isOpen = false
    private var isClosed = false
    private var configurationObserver: NSObjectProtocol?

    func open() async -> Bool {
        guard !isClosed else { return false }
        let engine = self.engine, nodes = self.nodes, use = self.use
        let started: Bool = await withCheckedContinuation { continuation in
            worker.run({
                do {
                    #if canImport(UIKit)
                    if use == .editor {
                        try SoundEngine.configureSession()
                    } else {
                        let session = AVAudioSession.sharedInstance()
                        try session.setCategory(.ambient, mode: .default, options: [])
                        try session.setActive(true)
                    }
                    #endif
                    for node in nodes {
                        engine.attach(node)
                        engine.connect(node, to: engine.mainMixerNode, format: SoundEngine.storageFormat)
                    }
                    if UserDefaults.standard.bool(forKey: "UniPadPreviewProbe") { Self.logFirstAudibleFrame(of: engine) }
                    try engine.start()
                    logger.notice("preview engine started")
                    return true
                } catch {
                    logger.error("preview could not start: \(error.localizedDescription)")
                    return false
                }
            }, then: { continuation.resume(returning: $0) })
        }
        isOpen = started && !isClosed
        if isOpen {
            // A new output (earphones connected, a changed sample rate) stops the engine. The preview
            // does not restart it: it ends, so the mark does not stay on with nothing to hear.
            configurationObserver = NotificationCenter.default.addObserver(
                forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.isOpen else { return }
                    logger.notice("preview engine stopped by a configuration change")
                    self.isOpen = false
                }
            }
        }
        return isOpen
    }

    func play(_ buffer: AVAudioPCMBuffer, pad: PackPreviewPlan.Pad, repeats: SoundRepeat) {
        guard isOpen, engine.isRunning else { return }
        if let playing = voices.firstIndex(where: { $0.pad == pad }) { stopVoice(playing) }
        let index = voices.firstIndex { $0.pad == nil } ?? oldest()
        if voices[index].pad != nil { stopVoice(index) }
        let playID = nextPlayID
        nextPlayID += 1
        voices[index] = Voice(playID: playID, pad: pad, isEndless: repeats == .endless)
        let node = nodes[index]
        let failure = runCatchingObjCException {
            switch repeats {
            case .endless:
                node.scheduleBuffer(buffer, at: nil, options: .loops)
            case .plays(let total):
                let length = max(Double(buffer.frameLength) / buffer.format.sampleRate, 0.001)
                let fitting = Int((Double(use.longestMs) / 1_000 / length).rounded(.up))
                let count = max(1, min(total, fitting, use.mostRepeats))
                for _ in 1..<count { node.scheduleBuffer(buffer, at: nil, options: []) }
                node.scheduleBuffer(buffer, at: nil, options: [], completionCallbackType: .dataRendered) { [weak self] _ in
                    DispatchQueue.main.async {
                        guard let self, self.voices[index].playID == playID else { return }
                        self.voices[index] = Voice()
                    }
                }
            }
            node.play()
        }
        if let failure {
            logger.error("preview play raised: \(failure, privacy: .public)")
            voices[index] = Voice()
        }
    }

    func release(x: Int, y: Int) {
        for index in voices.indices where voices[index].isEndless && voices[index].pad?.x == x && voices[index].pad?.y == y {
            stopVoice(index)
        }
    }

    func stop(_ pad: PackPreviewPlan.Pad) {
        for index in voices.indices where voices[index].pad == pad { stopVoice(index) }
    }

    func stopAll() {
        for index in voices.indices where voices[index].pad != nil { stopVoice(index) }
    }

    var isSounding: Bool { isOpen && voices.contains { $0.pad != nil } }

    func close() {
        guard !isClosed else { return }
        let wasOpen = isOpen
        isClosed = true
        isOpen = false
        if let configurationObserver { NotificationCenter.default.removeObserver(configurationObserver) }
        configurationObserver = nil
        // Silent now; the engine itself is taken down where blocking holds nothing up. Before `open()`
        // has finished the worker is still building the engine, and nothing has been scheduled to
        // sound, so the main thread leaves it alone.
        if wasOpen { engine.mainMixerNode.outputVolume = 0 }
        let engine = self.engine, nodes = self.nodes
        worker.run {
            for node in nodes where node.engine != nil {
                _ = runCatchingObjCException { node.stop() }
            }
            if UserDefaults.standard.bool(forKey: "UniPadPreviewProbe") {
                _ = runCatchingObjCException { engine.mainMixerNode.removeTap(onBus: 0) }
            }
            engine.stop()
            for node in nodes where node.engine != nil { engine.detach(node) }
            logger.notice("preview engine stopped")
        }
    }

    /// For measuring on a device: logs once when the mixer first carries a sample that is not silent,
    /// which is the engine's own word that the preview reached the output.
    private static func logFirstAudibleFrame(of engine: AVAudioEngine) {
        let heard = OSAllocatedUnfairLock(initialState: false)
        engine.mainMixerNode.installTap(onBus: 0, bufferSize: 512, format: nil) { buffer, _ in
            guard !heard.withLock({ $0 }), let channels = buffer.floatChannelData else { return }
            let frames = Int(buffer.frameLength)
            for channel in 0..<Int(buffer.format.channelCount) {
                for frame in 0..<frames where channels[channel][frame] != 0 {
                    heard.withLock { $0 = true }
                    logger.notice("preview first audible frame")
                    return
                }
            }
        }
    }

    private func oldest() -> Int {
        let shots = voices.indices.filter { !voices[$0].isEndless }
        return (shots.isEmpty ? Array(voices.indices) : shots).min { voices[$0].playID < voices[$1].playID } ?? 0
    }

    private func stopVoice(_ index: Int) {
        voices[index] = Voice()
        _ = runCatchingObjCException { nodes[index].stop() }
    }
}
