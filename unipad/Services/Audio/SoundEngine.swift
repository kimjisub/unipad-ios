import AVFoundation
import Foundation
import os
#if canImport(UIKit)
import UIKit
#endif

nonisolated private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "UniPad", category: "SoundEngine")

/// Threads: the session, the engine's start and stop, and attaching or detaching its nodes belong
/// to `AudioSessionWorker.shared`; the main thread never waits for them. One worker serves every
/// engine, so a closed pack's engine has stopped before the next pack configures the session. Pads
/// schedule and play nodes on the main thread, and only while `gate` says the engine runs, which it
/// never says while a recovery of ours is still on the worker. Finite repeats are scheduled on
/// FiniteRepeatScheduler's queue.
///
/// Stopping nodes is the exception: an interruption, a media services reset and `destroy()` stop
/// them from the main thread (through FiniteRepeatScheduler) while the worker may be starting the
/// engine. A player node's `stop()` does not need a rendering engine, and every stop runs inside
/// the Objective-C catcher, so a stop that races a start costs nothing but that voice.
final class SoundEngine {
    // Android's native mixer has 64 voices regardless of the pack; a pool sized to the sound
    // count gave a 5-sound pack 5 voices and the 6th overlapping note cut the first.
    static let maxStreams = 64

    private let engine = AVAudioEngine()
    private let worker = AudioSessionWorker.shared
    // Written by the loader on a utility queue while soundOn reads and destroy() clears it on the
    // main thread; the unguarded dictionary rehashed under the reader.
    private let buffersLock = NSLock()
    private var buffers: [Int: AVAudioPCMBuffer] = [:]
    private var preparation = SoundPreparation(files: [])
    private let identityBySoundID: [Int: String]
    private var preparationDeliveryPending = false
    private var pendingSuccessTicks = 0
    private var destroyed = false
    /// False until the worker has set the engine up, and for good when that failed. Whether the engine
    /// renders is the gate's to say.
    private var isUsable = false
    private var hasStartedOutput = false
    private var observerTokens: [NSObjectProtocol] = []
    private var playerNodes: [AVAudioPlayerNode] = []
    private var nextPlayerIndex = 0
    private let playerCount: Int
    // Per node: whether it holds an infinite loop, and when it was started (for stealing order).
    private var nodeIsLoop: [Bool] = []
    private var nodeStartOrder: [Int] = []
    private var startCounter = 0
    // How many times a recovery has started the engine again, and per node the count it last played
    // under. A node that ran out of buffers before the engine stopped stays silent after the restart
    // until it is stopped. Counted on the worker, read on the main thread.
    private let engineRestarts = OSAllocatedUnfairLock(initialState: 0)
    private var nodeEngineRun: [Int] = []

    // stopID[chain][x][y] tracks a unique play ID (like Android's stream ID) for stopping
    private var stopID: [[[Int]]]
    // Maps each node index to its current play ID (0 = no active play)
    private var nodePlayID: [Int]
    private var nextPlayID = 1

    private enum Input: Hashable {
        case identified(UUID)
        // MIDI has paired pad events without a touch identity.
        case pad(Int, Int)
    }
    /// The endless voices each input started and has not released, on whatever chain they began.
    /// Its release stops all of them: a second press of the same input never orphans the first.
    private var inputPlayback: [Input: [Int]] = [:]
    /// Wormhole chain changes still waiting out their delay, by the press that made them.
    private var pendingWormholes: [Int: Task<Void, Never>] = [:]
    private var nextWormholeID = 0

    private func input(x: Int, y: Int, id: UUID?) -> Input {
        id.map(Input.identified) ?? .pad(x, y)
    }

    private let unipack: UniPack
    private let chain: ChainObserver
    private var loadingListener: LoadingListener?
    /// Decides whether the engine is really rendering, so a pad never starts a node on an engine that
    /// is only nominally running. See AudioSessionGate.
    private let gate: AudioSessionGate

    /// True while an interruption or a failed restart is swallowing pads.
    var isPlaybackSuppressed: Bool { gate.isPlaybackSuppressed }
    var isRecoveringPlayback: Bool { gate.isRecovering }
    /// Whether interruptions, media services resets and route changes reach the gate. A test seam.
    var isObservingSession: Bool { !observerTokens.isEmpty }

    enum Interruption: Equatable {
        /// `whileInterrupted`: the session had not been ours again since an earlier interruption began.
        case began(whileInterrupted: Bool)
        /// `shouldResume`: the system allows playback to resume. `recovered`: the session is ours again.
        /// `whileInFront`: the end came while the app was active.
        case ended(shouldResume: Bool, recovered: Bool, whileInFront: Bool)
        /// The app is in front again. `recovered`: this took back a session that was not ours.
        case appReturned(recovered: Bool)
    }
    /// Told after the engine has handled an interruption or the app's return to the front, so the
    /// screen can release output and wait for an explicit playback request.
    var onInterruption: ((Interruption) -> Void)?
    var onOutputRecovery: ((Bool) -> Void)?
    /// How many pads have reached `play()`. A test seam, and the counter a suppressed pad leaves alone.
    private(set) var playsStarted = 0
    /// How the last pad that reached `play()` was scheduled. A test seam.
    private(set) var lastStartedRepeat: SoundRepeat?
    /// Test observations for finite-loop completion and stale callback cancellation.
    private let repeatScheduler = FiniteRepeatScheduler()
    var repeatedBuffersScheduled: Int { repeatScheduler.buffersScheduled }
    var playerNodesStopped: Int { repeatScheduler.nodesStopped }
    var activeVoiceCount: Int { nodePlayID.filter { $0 != 0 }.count }
    var activePlayIDs: Set<Int> { Set(nodePlayID.filter { $0 != 0 }) }

    /// Tests can deliver real finite-completion callbacks at corpus checkpoints, independently
    /// of how long the simulator stalls the main queue. Normal playback leaves this nil.
    var playbackCompletionDelivery: ((Int, String?, @escaping () -> Void) -> Void)?
    /// Waits out the time between a sound with a wormhole and its chain change. A test seam: tests
    /// hold it open to act inside that window.
    var wormholeDelay: () async -> Void = { try? await Task.sleep(nanoseconds: 100_000_000) }
    /// Takes the session back when playback recovers. A test seam: a simulator always hands the
    /// session back, so tests replace this to make it refuse as another app holding it would.
    var activateSessionForRecovery: () throws -> Void {
        get { gate.hooks.activateSession }
        set { gate.hooks.activateSession = newValue }
    }
    /// Tests can finish a decode after a press captures readiness but before it is resolved.
    var preparationDecisionDelivery: ((String) -> Void)?
    /// The gate's rendering observation. Tests can model hardware reconfiguration stopping I/O.
    var isEngineRunningForRecovery: () -> Bool {
        get { gate.hooks.isEngineRunning }
        set { gate.hooks.isEngineRunning = newValue }
    }
    #if canImport(UIKit)
    /// The outputs the session plays to now. A test seam: a simulator cannot plug or unplug an output.
    var currentOutputPorts: () -> [AVAudioSession.Port] = {
        AVAudioSession.sharedInstance().currentRoute.outputs.map(\.portType)
    }
    /// Whether the app is active. A test seam: the test host stays active, and an interruption can end
    /// while the app is still in the background.
    var isAppInFront: () -> Bool = { UIApplication.shared.applicationState == .active }
    #endif

    /// Optional observations let tests distinguish queue waits from decoding and callback delivery.
    nonisolated enum LoadingEvent: String {
        case setupQueued, setupStarted, setupFinished, setupDelivered
        case loadQueued, loadStarted, soundStarted, soundFinished
        case completionQueued, completionDelivered, completionDiscarded
    }
    /// Lets tests exercise older systems whose file reader does not support Ogg Opus.
    private let openAudioFile: (URL) throws -> AVAudioFile
    /// Reads a file's real length and format before anything is decoded. A test seam.
    private let inspect: (URL) -> AudioAdmission.Inspection
    /// Bytes the app may still allocate before the system ends it, or nil where the system does not
    /// say (the simulator). A test seam.
    private let availableMemory: () -> Int?
    private let observeLoading: (LoadingEvent) -> Void

    protocol LoadingListener: AnyObject {
        func onStart(soundCount: Int)
        func onProgressTick()
        func onPreparationUpdate(_ preparation: SoundPreparation)
        /// Loading finished; `report` names every sound file that will not play and why.
        func onEnd(_ report: SoundLoadReport)
        /// The engine itself could not start. Nothing in the pack can play.
        func onException(_ error: Error)
    }

    /// Every sound is kept as 48 kHz stereo float whatever the output device runs at, so the same
    /// file costs the same memory and is admitted the same way on every route; the mixer converts
    /// to the device as it plays.
    nonisolated static let storageFormat = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!

    /// Room left for the decoder, the converter and the rest of the app beyond a sound's own buffers.
    nonisolated static let memoryHeadroom = 64 * 1_024 * 1_024

    nonisolated static func processAvailableMemory() -> Int? {
        #if os(iOS)
        let available = os_proc_available_memory()
        return available > 0 ? available : nil
        #else
        return nil
        #endif
    }

    /// `activateSession` applies the category and activates the session, on the worker. A test seam: a
    /// simulator always grants the session, and a test makes it refuse as a call in progress would.
    init(
        unipack: UniPack,
        chain: ChainObserver,
        loadingListener: LoadingListener,
        activateSession: @escaping () throws -> Void = SoundEngine.configureSession,
        openAudioFile: @escaping (URL) throws -> AVAudioFile = { try AVAudioFile(forReading: $0) },
        inspect: @escaping (URL) -> AudioAdmission.Inspection = AudioFileInspection.inspect(url:),
        availableMemory: @escaping () -> Int? = SoundEngine.processAvailableMemory,
        observeLoading: @escaping (LoadingEvent) -> Void = { _ in }
    ) {
        self.openAudioFile = openAudioFile
        self.inspect = inspect
        self.availableMemory = availableMemory
        self.observeLoading = observeLoading
        self.unipack = unipack
        self.chain = chain
        self.loadingListener = loadingListener

        // The hooks capture the engine and the worker, never self: the gate is owned by this object
        // and must not keep it alive.
        let engine = self.engine
        let worker = self.worker
        let engineRestarts = self.engineRestarts
        self.gate = AudioSessionGate(hooks: AudioSessionGate.Hooks(
            isEngineRunning: { engine.isRunning },
            activateSession: activateSession,
            startEngine: {
                engineRestarts.withLock { $0 += 1 }
                try engine.start()
            },
            runOffMain: { worker.run($0, then: $1) }
        ))

        let table = unipack.soundTable
        preparation = Self.preparationFiles(table, of: unipack)
        identityBySoundID = Dictionary(uniqueKeysWithValues: preparation.files.flatMap { file in
            file.soundIDs.map { ($0, file.identity) }
        })
        let soundCount = preparation.total

        playerCount = Self.maxStreams
        stopID = Array(
            repeating: Array(
                repeating: Array(repeating: 0, count: unipack.buttonY),
                count: unipack.buttonX
            ),
            count: unipack.chain
        )
        nodePlayID = Array(repeating: 0, count: playerCount)
        nodeIsLoop = Array(repeating: false, count: playerCount)
        nodeStartOrder = Array(repeating: 0, count: playerCount)
        nodeEngineRun = Array(repeating: 0, count: playerCount)
        playerNodes = (0..<playerCount).map { _ in AVAudioPlayerNode() }

        // Before the set-up is handed over: a call or a route change while the worker configures the
        // session must reach the gate, or it would allow pads on an engine that is not rendering.
        observeSession()
        gate.onOutputRecovery = { [weak self] recovered in
            guard let self, !self.isDestroyed(), self.isUsable else { return }
            if recovered {
                self.hasStartedOutput = true
                self.onOutputRecovery?(true)
            } else if self.hasStartedOutput {
                self.onOutputRecovery?(false)
            }
        }

        let nodes = playerNodes
        observeLoading(.setupQueued)
        worker.run({
            observeLoading(.setupStarted)
            defer { observeLoading(.setupFinished) }
            return Self.setUp(engine, nodes: nodes, activateSession: activateSession)
        }, then: { [weak self] result in
            observeLoading(.setupDelivered)
            self?.finishSetUp(result, table: table, soundCount: soundCount)
        })
    }

    private func observeSession() {
        #if canImport(UIKit)
        // Block observers are not removed automatically; one leaked per opened pack before.
        observerTokens.append(NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            self?.handleInterruption(notification)
        })
        // The audio server can die and take the session configuration with it; every node is stale
        // afterwards, so playback stays suppressed until the session and the engine come back.
        observerTokens.append(NotificationCenter.default.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleMediaServicesReset()
        })
        observerTokens.append(NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            self?.handleRouteChange(notification)
        })
        #endif
        // A route change (headphones at 44.1 kHz, unplug) stops the engine; scheduling on a node of
        // a stopped engine raised an uncatchable Objective-C exception on the next pad.
        observerTokens.append(NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: .main
        ) { [weak self] _ in
            self?.handleConfigurationChange()
        })
    }

    nonisolated private struct SetUp {
        /// False when another app held the session (a call in progress): the engine was not started.
        let hasSession: Bool
    }

    /// Runs on the worker. The nodes carry the storage format and the mixer converts it to the
    /// session's. A session that cannot be activated says nothing
    /// about the pack or the device: the nodes are connected anyway and the engine starts when the
    /// session is taken back, as after an interruption.
    nonisolated private static func setUp(
        _ engine: AVAudioEngine, nodes: [AVAudioPlayerNode], activateSession: () throws -> Void
    ) -> Result<SetUp, Error> {
        var hasSession = true
        do {
            try activateSession()
            logger.info("AVAudioSession configured for playback")
        } catch {
            logger.error("Failed to configure AVAudioSession: \(error.localizedDescription)")
            hasSession = false
        }
        let output = engine.mainMixerNode.outputFormat(forBus: 0)
        logger.info("Output format: sampleRate=\(output.sampleRate), channels=\(output.channelCount)")
        let format = storageFormat
        for node in nodes {
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: format)
        }
        engine.prepare()
        guard hasSession else { return .success(SetUp(hasSession: false)) }
        do {
            try engine.start()
            logger.info("AVAudioEngine started successfully with \(nodes.count) player nodes")
        } catch {
            logger.error("Failed to start AVAudioEngine: \(error.localizedDescription)")
            return .failure(error)
        }
        return .success(SetUp(hasSession: true))
    }

    private func finishSetUp(_ result: Result<SetUp, Error>, table: [[[Deque<Sound>?]]]?, soundCount: Int) {
        guard !isDestroyed() else { return }
        switch result {
        case .success(let setUp):
            hasStartedOutput = setUp.hasSession
            if !setUp.hasSession { gate.startedWithoutSession() }
        case .failure(let error):
            // Nothing will play on this engine; a later notification must not start it.
            gate.shutDown()
            loadingListener?.onException(error)
            return
        }
        isUsable = true
        loadingListener?.onStart(soundCount: soundCount)
        loadingListener?.onPreparationUpdate(preparationSnapshot)
        load(table)
    }

    /// Admission is fixed in numeric pack order before decoding. Only the next pending file's
    /// priority follows the selected chain; the current decode and its reservation are never undone.
    private func load(_ table: [[[Deque<Sound>?]]]?) {
        let unipack = self.unipack
        let inspect = self.inspect, openAudioFile = self.openAudioFile, availableMemory = self.availableMemory
        observeLoading(.loadQueued)
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            self.observeLoading(.loadStarted)
            defer {
                if !self.isDestroyed() {
                    let report = self.preparationSnapshot.report
                    self.observeLoading(.completionQueued)
                    DispatchQueue.main.async { [weak self] in
                        guard let self else { return }
                        guard !self.isDestroyed() else {
                            self.observeLoading(.completionDiscarded)
                            return
                        }
                        self.loadingListener?.onEnd(report)
                        self.observeLoading(.completionDelivered)
                    }
                }
            }
            guard let table else { return }
            let (plan, facts) = Self.select(table, of: unipack, inspect: inspect)
            for file in self.preparationSnapshot.files {
                if let failure = plan[file.identity] ?? nil {
                    self.settle(file, state: .failed(failure))
                }
            }
            while !self.isDestroyed() {
                self.buffersLock.lock()
                let file = self.preparation.nextFile(chain: self.chain.value)
                if let file { self.preparation.set(.decoding, for: file.identity) }
                self.buffersLock.unlock()
                guard let file else { break }
                guard let facts = facts[file.identity] else {
                    self.settle(file, state: .failed(.unreadable))
                    continue
                }
                self.observeLoading(.soundStarted)
                do {
                    let buffer = try Self.decode(file.url, facts: facts, opening: openAudioFile,
                                                 availableMemory: availableMemory)
                    self.settle(file, state: .ready, buffer: buffer)
                } catch {
                    logger.error("sound load failed: \(file.url.lastPathComponent): \(error.localizedDescription)")
                    self.settle(file, state: .failed(Self.failure(of: error)))
                }
                self.observeLoading(.soundFinished)
            }
        }
    }

    /// A snapshot and its buffers are committed under one lock: every mapping, including mappings
    /// on a later chain, is playable as soon as its file becomes ready.
    private func settle(_ file: SoundPreparation.File, state: SoundPreparation.State, buffer: AVAudioPCMBuffer? = nil) {
        buffersLock.lock()
        guard !destroyed else { buffersLock.unlock(); return }
        if let buffer { for id in file.soundIDs { buffers[id] = buffer } }
        if case .failed = state { for id in file.soundIDs { buffers.removeValue(forKey: id) } }
        preparation.set(state, for: file.identity)
        if state == .ready { pendingSuccessTicks += 1 }
        let scheduleDelivery = !preparationDeliveryPending
        preparationDeliveryPending = true
        buffersLock.unlock()
        if scheduleDelivery {
            DispatchQueue.main.async { [weak self] in self?.deliverPreparation() }
        }
    }

    /// At most one queued delivery retains the latest state. Thousands of tiny files finishing
    /// while main is busy must not retain thousands of dictionary snapshots.
    private func deliverPreparation() {
        buffersLock.lock()
        guard !destroyed else { buffersLock.unlock(); return }
        let snapshot = preparation
        let ticks = pendingSuccessTicks
        pendingSuccessTicks = 0
        preparationDeliveryPending = false
        buffersLock.unlock()
        loadingListener?.onPreparationUpdate(snapshot)
        for _ in 0..<ticks { loadingListener?.onProgressTick() }
    }

    var preparationSnapshot: SoundPreparation {
        buffersLock.lock()
        defer { buffersLock.unlock() }
        return preparation
    }

    func identity(for sound: Sound) -> String { identityBySoundID[sound.id] ?? Self.identity(of: sound) }

    func hasPreparedSound(_ sound: Sound) -> Bool { buffer(for: sound.id) != nil }

    /// Unexpected buffer loss is one file failure, shared by all of its mappings. Voices that
    /// already scheduled a buffer keep their own lifetime until their input releases them.
    func invalidatePreparedFile(_ identity: String) {
        let snapshot = preparationSnapshot
        guard snapshot.states[identity] == .ready,
              let file = snapshot.files.first(where: { $0.identity == identity }) else { return }
        settle(file, state: .failed(.undecodable))
    }

    /// The source table is a value snapshot made before the player can turn any pad's queue.
    nonisolated private static func preparationFiles(_ table: [[[Deque<Sound>?]]]?, of pack: UniPack) -> SoundPreparation {
        guard let table else { return SoundPreparation(files: []) }
        var order: [String] = [], urls: [String: URL] = [:]
        var ids: [String: Set<Int>] = [:], chains: [String: Set<Int>] = [:]
        for c in 0..<pack.chain {
            for x in 0..<pack.buttonX {
                for y in 0..<pack.buttonY {
                    for sound in table[c][x][y] ?? Deque() {
                        let identity = Self.identity(of: sound)
                        if urls[identity] == nil { order.append(identity); urls[identity] = sound.file }
                        ids[identity, default: []].insert(sound.id)
                        chains[identity, default: []].insert(c)
                    }
                }
            }
        }
        return SoundPreparation(files: order.compactMap { identity in
            urls[identity].map { .init(url: $0, soundIDs: ids[identity] ?? [], chains: chains[identity] ?? []) }
        })
    }

    /// The same file reached through different keySound spellings is one sound.
    nonisolated private static func identity(of sound: Sound) -> String {
        sound.file.standardizedFileURL.path
    }

    /// Per file the pack uses, nil when it was selected or the reason it will not play; and the
    /// inspected facts of the selected ones.
    nonisolated private static func select(
        _ table: [[[Deque<Sound>?]]], of unipack: UniPack, inspect: (URL) -> AudioAdmission.Inspection
    ) -> (plan: [String: SoundLoadReport.Failure?], facts: [String: AudioAdmission.Facts]) {
        var references: [AudioAdmission.Reference] = []
        var urls: [String: URL] = [:]
        for i in 0..<unipack.chain {
            for j in 0..<unipack.buttonX {
                for k in 0..<unipack.buttonY {
                    for (line, sound) in (table[i][j][k] ?? Deque()).enumerated() {
                        let identity = Self.identity(of: sound)
                        urls[identity] = urls[identity] ?? sound.file
                        references.append(.init(chain: i, x: j, y: k, line: line, identity: identity))
                    }
                }
            }
        }
        var facts: [String: AudioAdmission.Facts] = [:]
        let bounds = AudioAdmission.Bounds(chains: unipack.chain, width: unipack.buttonX, height: unipack.buttonY)
        let plan = (try? AudioAdmission.select(references, bounds: bounds) { identity in
            guard let url = urls[identity] else { return .rejected(.readFailure) }
            let inspection = inspect(url)
            facts[identity] = inspection.facts
            return inspection
        }) ?? AudioAdmission.Plan(files: [], reservedCost: 0)
        var result: [String: SoundLoadReport.Failure?] = [:]
        for file in plan.files {
            result[file.identity] = file.exclusion.map(SoundLoadReport.Failure.init)
        }
        return (result, facts)
    }

    nonisolated private static func failure(of error: Error) -> SoundLoadReport.Failure {
        switch error {
        case SoundEngineError.outOfMemory, SoundEngineError.bufferCreationFailed: return .outOfMemory
        default: return .undecodable
        }
    }

    private func isDestroyed() -> Bool {
        buffersLock.lock()
        defer { buffersLock.unlock() }
        return destroyed
    }

    private func buffer(for id: Int) -> AVAudioPCMBuffer? {
        buffersLock.lock()
        defer { buffersLock.unlock() }
        return buffers[id]
    }

    /// Decodes a selected file into the storage format. Its buffers are sized by the frames the
    /// inspector found in the file, never by the length its header claims, and each is refused
    /// before it is allocated when the device has no memory left for it.
    nonisolated static func decode(
        _ url: URL, facts: AudioAdmission.Facts,
        opening openAudioFile: (URL) throws -> AVAudioFile = { try AVAudioFile(forReading: $0) },
        availableMemory: () -> Int? = SoundEngine.processAvailableMemory
    ) throws -> AVAudioPCMBuffer {
        let target = storageFormat
        let source = try decodeAudioBuffer(from: url, holding: facts, opening: openAudioFile, availableMemory: availableMemory) { format, frames in
            // The source buffer and the converted one exist together for a moment.
            let stored = try SoundFileLimits.resampledFrameCount(
                frames, from: format.sampleRate, to: target.sampleRate, channels: target.channelCount)
            let bytes = (Int(frames) * Int(format.channelCount) + Int(stored) * Int(target.channelCount))
                * MemoryLayout<Float>.size
            if let available = availableMemory(), available - memoryHeadroom < bytes {
                throw SoundEngineError.outOfMemory
            }
        }
        let converted = try convertIfNeeded(source, to: target)
        // A converted buffer is already sized by the frames the source holds.
        return converted === source ? try fitted(source) : converted
    }

    /// The decoded sound in a buffer no larger than the frames it holds. `admit` sees the format and
    /// each frame capacity before it is allocated.
    static func loadAudioBuffer(
        from url: URL,
        admitting admit: (AVAudioFormat, AVAudioFrameCount) throws -> Void = { _, _ in }
    ) throws -> AVAudioPCMBuffer {
        try fitted(decodeAudioBuffer(from: url, admitting: admit))
    }

    /// The decoded sound in a buffer sized by the frames `facts` found in the file or, without them,
    /// by the length the file claims, which can be far more than it holds.
    nonisolated private static func decodeAudioBuffer(
        from url: URL,
        holding facts: AudioAdmission.Facts? = nil,
        opening openAudioFile: (URL) throws -> AVAudioFile = { try AVAudioFile(forReading: $0) },
        availableMemory: () -> Int? = SoundEngine.processAvailableMemory,
        admitting admit: (AVAudioFormat, AVAudioFrameCount) throws -> Void
    ) throws -> AVAudioPCMBuffer {
        let audioFile: AVAudioFile
        do {
            audioFile = try openAudioFile(url)
        } catch {
            if OggVorbisDecoder.isOgg(url) { return try OggAudioDecoder.decode(url, admitting: admit) }
            if let buffer = try Mp4OpusDecoder.decodeIfSupported(url, holding: facts, availableMemory: availableMemory, admitting: admit) { return buffer }
            throw error
        }
        let format = audioFile.processingFormat
        let frames = try facts.map { try inspectedFrames($0, at: format.sampleRate) } ?? audioFile.length
        let frameCount = try SoundFileLimits.sourceFrameCount(
            frames, sampleRate: format.sampleRate, channels: format.channelCount)
        try admit(format, frameCount)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else {
            throw SoundEngineError.bufferCreationFailed
        }
        do {
            try audioFile.read(into: buffer)
        } catch {
            if let fallback = try Mp4OpusDecoder.decodeIfSupported(url, holding: facts, availableMemory: availableMemory, admitting: admit) { return fallback }
            throw error
        }
        if buffer.frameLength == 0,
           let fallback = try Mp4OpusDecoder.decodeIfSupported(url, holding: facts, availableMemory: availableMemory, admitting: admit) { return fallback }
        return buffer
    }

    /// The inspected frames at the rate the decoder delivers, which differs for a format such as
    /// HE-AAC whose decoder doubles the rate it was stored at.
    nonisolated private static func inspectedFrames(_ facts: AudioAdmission.Facts, at rate: Double) throws -> AVAudioFramePosition {
        let frames = AVAudioFramePosition(facts.frames)
        guard rate != Double(facts.sampleRate) else { return frames }
        let scaled = (Double(frames) * rate / Double(facts.sampleRate)).rounded(.up)
        guard let count = AVAudioFramePosition(exactly: scaled) else { throw SoundFileLimits.Violation.tooLong }
        return count
    }

    /// A copy of `buffer` no larger than the frames it holds. A compressed file's header can claim far
    /// more than it holds (MP3s cut from a song can keep the whole song's length), and the buffer
    /// sized by that claim is released once the copy is made.
    nonisolated private static func fitted(_ buffer: AVAudioPCMBuffer) throws -> AVAudioPCMBuffer {
        guard buffer.frameLength < buffer.frameCapacity else { return buffer }
        guard let fitted = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: max(buffer.frameLength, 1)) else {
            throw SoundEngineError.bufferCreationFailed
        }
        fitted.frameLength = buffer.frameLength
        let source = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
        let target = UnsafeMutableAudioBufferListPointer(fitted.mutableAudioBufferList)
        for (from, to) in zip(source, target) {
            if let destination = to.mData, let origin = from.mData {
                memcpy(destination, origin, Int(min(from.mDataByteSize, to.mDataByteSize)))
            }
        }
        return fitted
    }

    nonisolated private static func convertIfNeeded(_ input: AVAudioPCMBuffer, to targetFormat: AVAudioFormat) throws -> AVAudioPCMBuffer {
        if input.format.sampleRate == targetFormat.sampleRate &&
            input.format.channelCount == targetFormat.channelCount &&
            input.format.commonFormat == targetFormat.commonFormat &&
            input.format.isInterleaved == targetFormat.isInterleaved {
            return input
        }

        let outCapacity = try SoundFileLimits.resampledFrameCount(
            input.frameLength, from: input.format.sampleRate, to: targetFormat.sampleRate, channels: targetFormat.channelCount)
        guard let converter = AVAudioConverter(from: input.format, to: targetFormat) else {
            throw SoundEngineError.converterCreationFailed
        }
        guard let output = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outCapacity) else {
            throw SoundEngineError.bufferCreationFailed
        }

        var consumed = false
        var convertError: NSError?
        let status = converter.convert(to: output, error: &convertError) { _, outStatus in
            if consumed {
                outStatus.pointee = .endOfStream
                return nil
            } else {
                consumed = true
                outStatus.pointee = .haveData
                return input
            }
        }

        if let convertError {
            throw convertError
        }

        guard status == .haveData || status == .endOfStream else {
            throw SoundEngineError.conversionFailed
        }
        return output
    }

    /// An idle node first; otherwise the oldest one-shot, never an infinite loop while a one-shot
    /// exists (Android AudioEngine's stealing policy). Plain round-robin killed the backing track
    /// after `playerCount` further pad hits.
    ///
    /// An idle node is taken as it is: it was stopped when its play ID was cleared, or it has run out
    /// of buffers, so the next buffer plays at once. Stopping it again would make every pad wait for
    /// the node on the screen's thread. Only a busy node, or an idle one from before an engine
    /// restart, is stopped.
    private func acquirePlayerNode() -> (AVAudioPlayerNode, Int) {
        let run = engineRestarts.withLock { $0 }
        let index = nodePlayID.firstIndex(of: 0) ?? oldestStealableNode()
        if nodePlayID[index] != 0 || nodeEngineRun[index] != run {
            repeatScheduler.stop(playerNodes[index])
            nodePlayID[index] = 0
        }
        nodeEngineRun[index] = run
        return (playerNodes[index], index)
    }

    private func oldestStealableNode() -> Int {
        var victim: Int? = nil
        for i in 0..<playerCount where !nodeIsLoop[i] {
            if victim == nil || nodeStartOrder[i] < nodeStartOrder[victim!] { victim = i }
        }
        if victim == nil {
            victim = (0..<playerCount).min { nodeStartOrder[$0] < nodeStartOrder[$1] }
        }
        return victim ?? 0
    }

    private func stopByPlayID(_ playID: Int) {
        guard playID > 0 else { return }
        if let idx = nodePlayID.firstIndex(of: playID) {
            repeatScheduler.stop(playerNodes[idx])
            nodePlayID[idx] = 0
        }
    }

    #if canImport(UIKit)
    /// Applies the category and the low-latency preferences and activates the session. Idempotent on
    /// purpose: recovery runs it again, and after a media services reset the configuration is gone.
    nonisolated static func configureSession() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .default, options: [])
        try session.setPreferredSampleRate(48_000)
        try session.setPreferredIOBufferDuration(0.005)
        try session.setActive(true)
    }
    #else
    nonisolated static func configureSession() throws {}
    #endif

    #if canImport(UIKit)
    /// Internal rather than private so the tests can drive an interruption, which a simulator cannot
    /// raise on its own.
    func handleInterruption(_ notification: Notification) {
        guard let info = notification.userInfo,
              let typeValue = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeValue) else { return }

        switch type {
        case .ended:
            let optionsValue = (info[AVAudioSessionInterruptionOptionKey] as? UInt) ?? 0
            let shouldResume = AVAudioSession.InterruptionOptions(rawValue: optionsValue).contains(.shouldResume)
            let whileInFront = isAppInFront()
            // Resuming autoplay on a session we could not take back would run it without sound.
            gate.interruptionEnded(shouldResume: shouldResume) { [weak self] recovery in
                // A new interruption overtook this end and reports its own; or the screen is gone.
                guard recovery != .abandoned else { return }
                self?.onInterruption?(.ended(
                    shouldResume: shouldResume, recovered: recovery == .recovered, whileInFront: whileInFront))
            }
        default:
            // `.began`, and any type a later SDK adds: suppressing is the safe side.
            let whileInterrupted = gate.isInterruptionUnresolved
            gate.interruptionBegan()
            releaseAllVoices()
            onInterruption?(.began(whileInterrupted: whileInterrupted))
        }
    }

    func handleMediaServicesReset() {
        stopAllPlayback()
        onInterruption?(.began(whileInterrupted: gate.isInterruptionUnresolved))
        gate.mediaServicesWereReset()
    }

    func handleRouteChange(_ notification: Notification) {
        guard let raw = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              let reason = AVAudioSession.RouteChangeReason(rawValue: raw),
              reason == .oldDeviceUnavailable || reason == .noSuitableRouteForCategory else { return }
        let previous = notification.userInfo?[AVAudioSessionRouteChangePreviousRouteKey] as? AVAudioSessionRouteDescription
        if Self.leavesOnlyTheDeviceOutput(
            reason: reason, previousOutputs: previous?.outputs.map(\.portType), currentOutputs: currentOutputPorts()
        ) {
            stopAllPlayback()
            onInterruption?(.began(whileInterrupted: gate.isInterruptionUnresolved))
        }
        gate.configurationChanged()
    }

    /// Whether a lost output leaves the sound on the device itself: the earphones, Bluetooth or USB
    /// output it played to is gone and nothing external took over. Music apps pause then, so the song
    /// does not carry on out of the speaker. Moving from one external output to another keeps
    /// playing. A previous route the notification did not carry counts as external, as the reason says.
    nonisolated static func leavesOnlyTheDeviceOutput(
        reason: AVAudioSession.RouteChangeReason,
        previousOutputs: [AVAudioSession.Port]?,
        currentOutputs: [AVAudioSession.Port]
    ) -> Bool {
        let deviceOutputs: Set<AVAudioSession.Port> = [.builtInSpeaker, .builtInReceiver]
        func isExternal(_ port: AVAudioSession.Port) -> Bool { !deviceOutputs.contains(port) }
        switch reason {
        case .noSuitableRouteForCategory:
            return true
        case .oldDeviceUnavailable:
            let hadExternal = previousOutputs.map { $0.contains(where: isExternal) } ?? true
            return hadExternal && !currentOutputs.contains(where: isExternal)
        default:
            return false
        }
    }
    #endif

    /// A format change can stop I/O even when a newly connected output remains available.
    /// Route-loss and interruption notifications decide whether the song must pause.
    func handleConfigurationChange() {
        gate.configurationChanged()
    }

    /// Resolve this explicit Play request without queuing it across a future permission notice.
    func requestPlayback(_ completion: @escaping (Bool) -> Void) {
        guard !destroyed, isUsable else { completion(false); return }
        let report: (AudioSessionGate.Recovery) -> Void = { [weak self] recovery in
            completion(self?.destroyed == false && recovery == .recovered)
        }
        if gate.state == .interrupted {
            // An explicit request may recover even if the system never delivered an end notice.
            // Activation fails if another app still holds the session; that resolves this request.
            gate.appBecameActive(completion: report)
        } else {
            gate.configurationChanged(completion: report)
        }
    }

    /// The app is in front again. A call that was answered may never send the end of its
    /// interruption, so this is where the session is taken back in that case.
    func appBecameActive() {
        guard gate.isPlaybackSuppressed else {
            gate.appBecameActive()
            onInterruption?(.appReturned(recovered: false))
            return
        }
        gate.appBecameActive { [weak self] recovery in
            // A new interruption overtook the return and reports its own; or the screen is gone.
            guard recovery != .abandoned else { return }
            self?.onInterruption?(.appReturned(recovered: recovery == .recovered))
        }
    }

    /// A lifecycle boundary ends finite tails as well as held loops and queued chain changes.
    func stopAllPlayback() {
        cancelPendingWormholes()
        releaseAllVoices()
    }

    /// Drops every voice. After an interruption or a media services reset the nodes still carry play
    /// IDs for audio that stopped rendering, and the stealing order would keep honouring them.
    private func releaseAllVoices() {
        inputPlayback.removeAll()
        let nodes = playerNodes
        _ = runCatchingObjCException {
            for node in nodes { repeatScheduler.stop(node) }
        }
        for i in nodePlayID.indices {
            nodePlayID[i] = 0
            nodeIsLoop[i] = false
        }
    }

    enum PressResult: Equatable {
        case silent
        case loading(String)
        case started(String)
    }

    @discardableResult
    func soundOn(x: Int, y: Int, inputID: UUID? = nil, followWormhole: Bool = true) -> PressResult {
        let input = input(x: x, y: y, id: inputID)
        guard !isDestroyed() else { return .silent }
        let c = chain.value
        guard stopID.indices.contains(c), stopID[c].indices.contains(x), stopID[c][x].indices.contains(y) else { return .silent }
        guard let sound = unipack.soundGet(c: c, x: x, y: y) else {
            logger.debug("soundOn(\(x),\(y)): no sound for chain=\(c)")
            return .silent
        }
        // Input consumes the author's sequence even while loading, interrupted, or unable to
        // schedule this voice. Autoplay supplies chain changes through its own parsed timeline.
        defer { advance(past: sound, c: c, x: x, y: y, followWormhole: followWormhole) }
        // An engine that is not rendering makes play() raise "player did not see an IO cycle", which
        // Swift cannot catch. When the gate cannot get it running, the pad is silent instead.
        // Choose once. A decoder completing after this snapshot must not join a press that was
        // silent when accepted, nor make the screen describe a loading press that actually played.
        let identity = self.identity(for: sound)
        buffersLock.lock()
        let preparedBuffer = buffers[sound.id]
        let state = preparation.states[identity]
        buffersLock.unlock()
        let silentResult: PressResult = state.map { $0.isSettled ? .silent : .loading(identity) } ?? .silent
        preparationDecisionDelivery?(identity)
        guard isUsable, gate.ensureEngineRunning() else { return silentResult }

        // Stop previous sound on this pad (using unique play ID, like Android's stream ID)
        stopByPlayID(stopID[c][x][y])

        guard let buffer = preparedBuffer else {
            // A sound that could not be decoded is silent where it stands; the pad still moves on
            // to its next line and the sound's wormhole still applies.
            logger.warning("soundOn(\(x),\(y)): buffer not loaded for sound id=\(sound.id)")
            return silentResult
        }

        let (node, nodeIndex) = acquirePlayerNode()
        let playID = nextPlayID
        nextPlayID += 1
        stopID[c][x][y] = playID
        nodePlayID[nodeIndex] = playID
        let repeats = SoundRepeat(storedLoop: sound.loop)
        nodeIsLoop[nodeIndex] = repeats == .endless
        startCounter += 1
        nodeStartOrder[nodeIndex] = startCounter
        // Frees the node for reuse when a one-shot finishes, so stealing only happens when every
        // node is really busy.
        let release: (String?) -> Void = { [weak self] failure in
            DispatchQueue.main.async {
                guard let self else { return }
                let complete = { [weak self] in
                    guard let self, self.nodePlayID.indices.contains(nodeIndex), self.nodePlayID[nodeIndex] == playID else { return }
                    self.nodePlayID[nodeIndex] = 0
                    if let failure { self.gate.playbackFailed(reason: failure) }
                }
                if let delivery = self.playbackCompletionDelivery {
                    delivery(playID, failure, complete)
                    return
                }
                complete()
            }
        }

        // The gate closes the window it can see, but the session can go away between that check and
        // these calls, and AVAudioEngine.isRunning keeps reading true when it does. AVFoundation
        // raises ("player did not see an IO cycle") rather than throwing, and Swift cannot catch it,
        // so scheduling and play() run inside the Objective-C catcher: what is left of the race costs
        // one silent pad instead of the process.
        var repeatFailure: String?
        let failure = runCatchingObjCException {
            if node.engine == nil {
                engine.attach(node)
                engine.connect(node, to: engine.mainMixerNode, format: buffer.format)
            }

            switch repeats {
            case .endless:
                node.scheduleBuffer(buffer, at: nil, options: .loops)
                node.play()
            case .plays(let total) where total > 1:
                repeatFailure = repeatScheduler.start(buffer, node: node, totalPlays: total, completion: release)
            case .plays:
                node.scheduleBuffer(buffer, at: nil, options: []) { release(nil) }
                node.play()
            }
        }
        if let failure = failure ?? repeatFailure {
            logger.error("play() raised: \(failure, privacy: .public)")
            repeatScheduler.stop(node)
            nodePlayID[nodeIndex] = 0
            stopID[c][x][y] = 0
            gate.playbackFailed(reason: failure)
            return .silent
        }
        playsStarted += 1
        lastStartedRepeat = repeats
        if repeats == .endless {
            // Voices already replaced or stolen are dropped, so repeated presses do not pile up.
            var voices = inputPlayback[input, default: []].filter(nodePlayID.contains)
            voices.append(playID)
            inputPlayback[input] = voices
        }
        return .started(identity)
    }

    /// Moves the pad to its next keySound line and optionally follows `sound`'s wormhole.
    private func advance(past sound: Sound, c: Int, x: Int, y: Int, followWormhole: Bool) {
        unipack.soundPush(c: c, x: x, y: y)

        if followWormhole, sound.wormhole != Sound.noWormhole {
            let wormhole = sound.wormhole
            let delay = wormholeDelay
            let id = nextWormholeID
            nextWormholeID += 1
            pendingWormholes[id] = Task { @MainActor [weak self] in
                await delay()
                guard let self, self.pendingWormholes.removeValue(forKey: id) != nil else { return }
                self.chain.setValue(wormhole)
            }
        }
    }

    /// Drops the wormhole chain changes still waiting out their delay: a chain the player picks
    /// after a press is the one that stays.
    func cancelPendingWormholes() {
        for task in pendingWormholes.values { task.cancel() }
        pendingWormholes.removeAll()
    }

    func soundOff(x: Int, y: Int, inputID: UUID? = nil) {
        // Consume once. Neither a new chain nor the next sound in a pad's sequence can
        // change which voices this input started; a stolen/replaced play ID is harmless.
        for playID in inputPlayback.removeValue(forKey: input(x: x, y: y, id: inputID)) ?? [] {
            stopByPlayID(playID)
        }
    }

    func destroy() {
        inputPlayback.removeAll()
        cancelPendingWormholes()
        // Terminal: a notification that lands after this must not restart the engine we just stopped.
        gate.shutDown()
        for i in nodePlayID.indices { nodePlayID[i] = 0 }
        for token in observerTokens {
            NotificationCenter.default.removeObserver(token)
        }
        observerTokens.removeAll()
        for node in playerNodes { repeatScheduler.stop(node) }
        // After any set-up or recovery still on the worker, so nothing starts the engine again.
        let engine = self.engine
        let nodes = playerNodes
        worker.run {
            engine.stop()
            for node in nodes where node.engine != nil {
                engine.detach(node)
            }
        }
        playerNodes.removeAll()
        buffersLock.lock()
        destroyed = true
        buffers.removeAll()
        buffersLock.unlock()
    }

    enum SoundEngineError: Error {
        case bufferCreationFailed
        case converterCreationFailed
        case conversionFailed
        /// The device has no memory left for the sound's samples.
        case outOfMemory
    }
}

/// How a keySound line's stored loop value (written value minus one) is played, as Android's
/// SoundPool.play(loop: N) plays it N+1 times: -1 endlessly, a positive value that many times
/// plus one, and anything else, including a negative written value, once.
nonisolated enum SoundRepeat: Equatable {
    case endless
    case plays(Int)

    init(storedLoop loop: Int) {
        if loop == -1 { self = .endless }
        else if loop > 0 { self = .plays(loop + 1) }
        else { self = .plays(1) }
    }
}

/// AVFoundation completion handlers only enqueue work and return. The serial queue owns finite
/// repeat scheduling and stopping, so stop() cannot wait for a callback that waits for our queue.
/// A bounded lookahead shares the decoded buffer; even an enormous loop count cannot flood memory
/// or hold the screen while all repeats are scheduled. Supply does not depend on the main actor.
/// `voices`, `scheduled` and each voice's `remaining` are only touched on `queue`.
nonisolated final class FiniteRepeatScheduler: @unchecked Sendable {
    private let queue = DispatchQueue(label: "UniPad.finiteRepeats", qos: .userInteractive)
    private var voices: [ObjectIdentifier: Voice] = [:]
    private var scheduled = 0
    private var stopped = 0
    var buffersScheduled: Int { queue.sync { scheduled } }
    var nodesStopped: Int { queue.sync { stopped } }

    private final class Voice: @unchecked Sendable {
        let node: AVAudioPlayerNode
        let buffer: AVAudioPCMBuffer
        var remaining: Int
        let completion: (String?) -> Void

        init(node: AVAudioPlayerNode, buffer: AVAudioPCMBuffer, totalPlays: Int, completion: @escaping (String?) -> Void) {
            self.node = node
            self.buffer = buffer
            remaining = totalPlays
            self.completion = completion
        }
    }

    func start(_ buffer: AVAudioPCMBuffer, node: AVAudioPlayerNode, totalPlays: Int, completion: @escaping (String?) -> Void) -> String? {
        queue.sync {
            let voice = Voice(node: node, buffer: buffer, totalPlays: totalPlays, completion: completion)
            let key = ObjectIdentifier(node)
            voices[key] = voice
            let seconds = Double(max(1, buffer.frameLength)) / buffer.format.sampleRate
            let lookahead = min(128, max(2, Int(ceil(0.1 / seconds))))
            let failure = runCatchingObjCException {
                for _ in 0..<min(totalPlays, lookahead) { schedule(voice) }
                node.play()
            }
            if failure != nil { voices.removeValue(forKey: key) }
            return failure
        }
    }

    func stop(_ node: AVAudioPlayerNode) {
        queue.sync {
            // Invalidate before stop triggers completion handlers. Already enqueued handlers also
            // check identity, so they cannot schedule or release a replacement voice on this node.
            voices.removeValue(forKey: ObjectIdentifier(node))
            stopped += 1
            _ = runCatchingObjCException { node.stop() }
        }
    }

    private func schedule(_ voice: Voice) {
        voice.remaining -= 1
        let final = voice.remaining == 0
        scheduled += 1
        // Not .dataPlayedBack: that arms a player-node timer, and every later stop() of the node
        // (from the screen's thread when a pad takes it back) waits on a semaphore for the timer's
        // default-QoS thread.
        voice.node.scheduleBuffer(voice.buffer, at: nil, options: [], completionCallbackType: final ? .dataRendered : .dataConsumed) { [weak self, weak voice] _ in
            self?.queue.async { [weak self, weak voice] in
                guard let self, let voice else { return }
                let key = ObjectIdentifier(voice.node)
                guard self.voices[key] === voice else { return }
                if final {
                    self.voices.removeValue(forKey: key)
                    voice.completion(nil)
                } else if voice.remaining > 0 {
                    if let failure = runCatchingObjCException({ self.schedule(voice) }) {
                        self.voices.removeValue(forKey: key)
                        _ = runCatchingObjCException { voice.node.stop() }
                        voice.completion(failure)
                    }
                }
            }
        }
    }
}

/// Existing listeners need only the final report. Interactive play also consumes file snapshots.
extension SoundEngine.LoadingListener {
    func onPreparationUpdate(_ preparation: SoundPreparation) {}
}
