import Foundation
@testable import unipad

/// What a platform did with a case, or why it could not be observed here.
enum ConformanceActual {
    case value(JSONValue)
    case unverified(String)
    case failed(String)
    case observedFailure(JSONValue, String)

    func classified(for conformanceCase: ConformanceCase) -> (outcome: ConformanceOutcome, actual: JSONValue) {
        switch self {
        case .observedFailure(let actual, let reason):
            return (ConformanceOutcome(status: "fail", unexpected: true, detail: reason), actual)
        case .failed(let reason):
            return (ConformanceOutcome(status: "fail", unexpected: true, detail: reason), .null)
        case .unverified(let reason):
            return (ConformanceOutcome(status: "unverified", unexpected: false, detail: reason), .null)
        case .value(let actual):
            return (conformanceCase.classify(actual), actual)
        }
    }
}

/// The calls under test. The self-checks replace one of them to prove a case fails without it.
struct ConformanceDeps {
    var load: (URL) -> UniPack = { root in
        let pack = UniPackFolder(rootFolder: root)
        pack.load()
        if !pack.criticalError { pack.loadDetailWithProgress { _, _, _ in } }
        return pack
    }
    /// The same setup and attach callback used when MainView becomes the current route again.
    /// Without physical MIDI, invoke the connection callback after installing the controller.
    var returnToMain: @MainActor () -> Void = {
        let screen = MainViewModel()
        screen.setupMidiController()
        if !MidiManager.shared.isConnected { MidiManager.shared.controller?.onAttach() }
        screen.removeMidiController()
    }
    var stopAutoPlay: @MainActor (AutoPlayRunner) -> Void = { $0.stop() }
    var turnOffAutoPlay: @MainActor (PlayViewModel) -> Void = { $0.switchPlayMode(.none) }
    var setupChainObserver: @MainActor (PlayViewModel) -> Void = { $0.setupChainObserver() }
    var soundOff: @MainActor (SoundEngine, Int, Int) -> Void = { $0.soundOff(x: $1, y: $2) }
    var beforeObserve: @MainActor () async throws -> Void = {}
    var soundLoadTimeout: TimeInterval = 20
    var ledEventOn: @MainActor (LedRunner, Int, Int) -> Void = { runner, x, y in runner.eventOn(x: x, y: y) }
    var audioCost: (AudioAdmission.Facts) -> AudioAdmission.Cost = AudioAdmission.cost
    var inspectAudio: (Data) -> AudioAdmission.Inspection = AudioFileInspection.inspect
}

enum ConformanceHarness {
    // MARK: - Normalization

    static func hex8(_ color: Int) -> String {
        String(format: "%08x", UInt32(truncatingIfNeeded: color))
    }

    /// "keySound : [..] format is incorrect" -> "keySound:format".
    static func normalizeError(_ message: String) -> String {
        let section: String
        if let match = message.range(of: #"^[A-Za-z.]+"#, options: .regularExpression) {
            section = String(message[match])
        } else {
            section = "unknown"
        }
        func has(_ pattern: String) -> Bool { message.range(of: pattern, options: .regularExpression) != nil }
        let kind: String
        if has(#"format is (incorrect|not found)"#) { kind = "format" }
        else if has(#"\b(chain|x|y|loop|wormhole|coordinate|delay) is incorrect\b|out of range"#) { kind = "range" }
        else if has(#"was not found|directory not found|doesn't exist"#) { kind = "missing-file" }
        else if has(#"was missing"#) { kind = "missing-field" }
        else { kind = "other(\(message))" }
        return "\(section):\(kind)"
    }

    /// Whether files whose names differ only in letter case are different files where the packs are
    /// written. Where they are not, a parser that opens only the exact name of `info` passes too.
    static let caseSensitiveFileSystem: Bool = {
        let dir = fileSystemRoot.appendingPathComponent("unipad-conformance-case-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        return storesDistinctFiles(named: ("a", "A"), at: dir)
    }()

    static func storesDistinctFiles(named names: (String, String), at dir: URL) -> Bool {
        let lower = dir.appendingPathComponent(names.0)
        let upper = dir.appendingPathComponent(names.1)
        let lowerContents = Data([0x61])
        let upperContents = Data([0x41])
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try lowerContents.write(to: lower)
            try upperContents.write(to: upper)
            // Simulator lookups can distinguish spelling even when storage merges the names.
            return try Data(contentsOf: lower) == lowerContents && Data(contentsOf: upper) == upperContents
        } catch {
            return false
        }
    }

    private static var fileSystemRoot: URL {
        ProcessInfo.processInfo.environment["UNIPACK_CASE_ROOT"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.temporaryDirectory
    }

    private static func soundNames(root: URL) -> (URL) -> String {
        let base = root.resolvingSymlinksInPath().appendingPathComponent("sounds").path + "/"
        let lowercaseBase = base.lowercased()
        let prefixLength = base.count
        return { file in
            let path = file.resolvingSymlinksInPath().path
            // The parser finds the sounds folder whatever its letter case; the name below it is the file's own.
            let name = path.lowercased().hasPrefix(lowercaseBase) ? String(path.dropFirst(prefixLength)) : file.lastPathComponent
            // File URLs give names decomposed (NFD); results carry them composed (NFC), as the corpus writes them.
            // Swift compares the two forms as equal, the other platforms and report.mjs do not.
            return name.precomposedStringWithCanonicalMapping
        }
    }

    static func parseResult(_ pack: UniPack, root: URL) -> JSONValue {
        if pack.criticalError { return ["loaded": false] }

        var info: [String: JSONValue] = [
            "title": .string(pack.title), "producerName": .string(pack.producerName),
            "buttonX": .int(pack.buttonX), "buttonY": .int(pack.buttonY), "chain": .int(pack.chain),
            "squareButton": .bool(pack.squareButton),
        ]
        if let website = pack.website, !website.isEmpty { info["website"] = .string(website) }

        var sounds: [JSONValue] = []
        var leds: [JSONValue] = []
        let soundName = soundNames(root: root)
        for c in 0..<pack.chain {
            for x in 0..<pack.buttonX {
                for y in 0..<pack.buttonY {
                    if let queue = pack.soundTable?[c][x][y], !queue.isEmpty {
                        sounds.append(["c": .int(c), "x": .int(x), "y": .int(y), "queue": .array(queue.map { sound in
                            ["file": .string(soundName(sound.file)), "loop": .int(sound.loop), "wormhole": .int(sound.wormhole)]
                        })])
                    }
                    if let queue = pack.ledAnimationTable?[c][x][y], !queue.isEmpty {
                        leds.append(["c": .int(c), "x": .int(x), "y": .int(y), "queue": .array(queue.map { animation in
                            ["loop": .int(animation.loop), "events": .array(animation.ledEvents.map(ledEvent))]
                        })])
                    }
                }
            }
        }

        var autoPlay: JSONValue = .null
        if let table = pack.autoPlayTable {
            autoPlay = .array(table.elements.map { element in
                switch element {
                case .on(let x, let y, let chain, let num): return ["on", .int(x), .int(y), .int(chain), .int(num)]
                case .off(let x, let y, let chain): return ["off", .int(x), .int(y), .int(chain)]
                case .chain(let c): return ["chain", .int(c)]
                case .delay(let delay): return ["delay", .int(delay)]
                }
            })
        }

        let errors = (pack.errorDetail?.split(separator: "\n").map(String.init) ?? []).map(normalizeError)
        return [
            "loaded": true, "info": .object(info), "sounds": .array(sounds), "keyLedExist": .bool(pack.keyLedExist),
            "leds": .array(leds), "autoPlay": autoPlay, "errors": .array(errors.map(JSONValue.string)),
        ]
    }

    private static func ledEvent(_ event: LedAnimation.LedEvent) -> JSONValue {
        switch event {
        case .on(let x, let y, let color, let velocity): return ["on", .int(x), .int(y), .string(hex8(color)), .int(velocity)]
        case .off(let x, let y): return ["off", .int(x), .int(y)]
        case .delay(let delay): return ["delay", .int(delay)]
        case .chain(let chain): return ["chain", .int(chain)]
        }
    }

    // MARK: - Running a case

    @MainActor
    static func actual(for conformanceCase: ConformanceCase, corpus: ConformanceCorpus, deps: ConformanceDeps = ConformanceDeps(), identityReport: ConformanceReport? = nil) async throws -> ConformanceActual {
        if !conformanceCase.screenInputs && conformanceCase.scenario.contains(where: { $0["input"] != nil }) {
            return .unverified("this runner does not drive distinct screen and MIDI input sources; use the native input tests")
        }
        if let reason = conformanceCase.unobserved[ConformanceCorpus.platform],
           !(conformanceCase.requiresCaseSensitiveFiles && caseSensitiveFileSystem) { return .unverified(reason) }
        if let observed = ConformanceProductObservation.actual(for: conformanceCase, corpus: corpus, deps: deps) {
            return observed
        }
        if conformanceCase.soundIdentity {
            return try await ConformanceSoundIdentity.actual(for: conformanceCase, corpus: corpus, deps: deps, report: identityReport)
        }
        if conformanceCase.layer == "palette" {
            return .value(["argb": .array(LaunchpadColor.argb.map { .string(hex8(Int($0))) })])
        }

        let root = fileSystemRoot
            .appendingPathComponent("unipad-conformance-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent(conformanceCase.id, isDirectory: true)
        let temporary = root.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: temporary) }
        try write(conformanceCase.files, to: root, corpus: corpus)

        let pack = deps.load(root)
        guard conformanceCase.layer == "run", !pack.criticalError else {
            return .value(conformanceCase.layer == "run" ? ["loaded": false] : parseResult(pack, root: root))
        }
        if conformanceCase.observation == "auto-map" {
            return try await autoMapResult(conformanceCase, pack: pack, root: root, corpus: corpus, deps: deps)
        }
        return try await runScenario(conformanceCase, pack: pack, root: root, deps: deps)
    }

    // MARK: - Auto mapping

    private final class AutoMapOutcome: UniPackAutoMapperListener {
        var failure: Error?
        var finished = false
        func onStart() {}
        func onGetWorkSize(_ size: Int) {}
        func onProgress(_ progress: Int) {}
        func onDone() { finished = true }
        func onException(_ error: Error) { failure = error }
    }

    /// Runs the app's mapper with the case's sound lengths in place of reading the audio, then
    /// reads what it saved back from disk the way the next launch does.
    @MainActor
    private static func autoMapResult(_ conformanceCase: ConformanceCase, pack: UniPack, root: URL, corpus: ConformanceCorpus, deps: ConformanceDeps) async throws -> ConformanceActual {
        guard let folder = pack as? UniPackFolder else { throw ConformanceError.harness("the mapper needs a pack folder") }
        guard let operation = conformanceCase.files.first(where: { $0.path == "operation.json" }),
              let input = try JSONSerialization.jsonObject(with: corpus.bytes(of: operation)) as? [String: Any],
              let durations = input["durations"] as? [String: Any]
        else { throw ConformanceError.harness("\(conformanceCase.id) has no sound lengths") }
        let lengths = durations.compactMapValues { $0 as? Double }

        let outcome = AutoMapOutcome()
        await UniPackAutoMapper(unipack: folder, listener: outcome, soundLength: { lengths[$0.lastPathComponent] }).start().value
        if let failure = outcome.failure { return .failed("auto mapping failed: \(failure)") }
        guard outcome.finished else { return .failed("auto mapping never finished") }

        guard let elements = deps.load(root).autoPlayTable?.elements else { return .failed("the mapped autoPlay was not read back") }
        return .value(["events": .array(autoMapEvents(elements))])
    }

    /// `[on,time,chain,x,y,num]`, `[off,time,chain,x,y]`, `[chain,time,chain]` and, for a wait
    /// left after the last command, `[trailingDelay,time]`.
    private static func autoMapEvents(_ elements: [AutoPlay.Element]) -> [JSONValue] {
        var events: [JSONValue] = []
        var time = 0
        var endsInWait = false
        for element in elements {
            endsInWait = false
            switch element {
            case .on(let x, let y, let chain, let num):
                events.append(["on", .int(time), .int(chain), .int(x), .int(y), .int(num)])
            case .off(let x, let y, let chain):
                events.append(["off", .int(time), .int(chain), .int(x), .int(y)])
            case .chain(let chain):
                events.append(["chain", .int(time), .int(chain)])
            case .delay(let delay):
                time += delay
                endsInWait = true
            }
        }
        if endsInWait { events.append(["trailingDelay", .int(time)]) }
        return events
    }

    /// The corpus writes the scheduled repeat in the stored form: -1 endless, 0 once, N for N+1 plays.
    private static func repeatValue(_ repeats: SoundRepeat) -> Int {
        switch repeats {
        case .endless: return -1
        case .plays(let total): return total - 1
        }
    }

    /// Conditions are evaluated before the self-checks, so an unavailable engine is a skipped test.
    @MainActor
    static func audioEngineIsUsable() async throws -> Bool {
        let corpus = try ConformanceCorpus.load()
        guard let sample = corpus.cases.first(where: { $0.id == "RUN-S-001" }) else {
            throw ConformanceError.harness("RUN-S-001 is not in the corpus")
        }
        switch try await actual(for: sample, corpus: corpus) {
        case .unverified(let reason):
            print("UNIPACK-CONFORMANCE-SELF-CHECK-SKIPPED \(reason)")
            return false
        case .failed(let reason): throw ConformanceError.harness(reason)
        case .observedFailure(_, let reason): throw ConformanceError.harness(reason)
        case .value: return true
        }
    }

    private static func write(_ files: [ConformanceFile], to root: URL, corpus: ConformanceCorpus) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for file in files {
            let target = root.appendingPathComponent(file.path)
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try corpus.bytes(of: file).write(to: target)
        }
    }

    /// The runners' output in the order it happened; the LED loop, the chain observer and the
    /// listeners run on different threads.
    private final class EventLog: @unchecked Sendable {
        private let lock = NSLock()
        private var events: [JSONValue] = []
        var recordsChain = true

        func add(_ event: JSONValue) {
            lock.lock()
            events.append(event)
            lock.unlock()
        }

        func drain() -> [JSONValue] {
            lock.lock()
            defer { lock.unlock() }
            defer { events = [] }
            return events
        }
    }

    private final class LedRecorder: LedRunner.Listener {
        let log: EventLog
        let screenLights: ScreenLights
        init(log: EventLog, screenLights: ScreenLights) {
            self.log = log
            self.screenLights = screenLights
        }

        func onLedBatch(_ events: [LedRunner.LedEvent]) {
            for event in events {
                screenLights.record(event)
                switch event {
                case .padOn(let x, let y, let color, let velocity): log.add(["ledOn", .int(x), .int(y), .string(hex8(color)), .int(velocity)])
                case .padOff(let x, let y): log.add(["ledOff", .int(x), .int(y)])
                case .chainOn(let c, let color, let velocity): log.add(["ledOn", -1, .int(c), .string(hex8(color)), .int(velocity)])
                case .chainOff(let c): log.add(["ledOff", -1, .int(c)])
                }
            }
        }
    }

    /// A MIDI boundary spy: remembers the lights emitted during playback and observes a hardware
    /// clear command from the real main-screen adapter. Home-screen watermark/selection lights are
    /// outside the playback trace. This proves the clear call, not physical Launchpad delivery.
    private final class ScreenLights: @unchecked Sendable {
        private let lock = NSLock()
        private struct Light: Hashable {
            let x: Int
            let y: Int
        }
        private var lit: Set<Light> = []
        private let log: EventLog
        init(log: EventLog) { self.log = log }

        func record(_ event: LedRunner.LedEvent) {
            lock.lock()
            defer { lock.unlock() }
            switch event {
            case .padOn(let x, let y, _, _): lit.insert(Light(x: x, y: y))
            case .padOff(let x, let y): lit.remove(Light(x: x, y: y))
            case .chainOn(let c, _, _): lit.insert(Light(x: -1, y: c))
            case .chainOff(let c): lit.remove(Light(x: -1, y: c))
            }
        }

        func clear(record: Bool) {
            lock.lock()
            defer { lock.unlock() }
            if record {
                for light in lit.sorted(by: { ($0.x, $0.y) < ($1.x, $1.y) }) {
                    log.add(["ledOff", .int(light.x), .int(light.y)])
                }
            }
            lit.removeAll()
        }
    }

    private final class ScreenClearDriver: BaseMidiDriver {
        let lights: ScreenLights
        var recordsClears = true
        init(lights: ScreenLights) { self.lights = lights }
        override func sendClearLed() { lights.clear(record: recordsClears) }
    }

    /// Each wake waits for the production task to finish its tick and suspend again. Advancing
    /// time never guesses how many Task.yield calls are enough to deliver an autoplay event.
    @MainActor
    private final class AutoPlayClock {
        var now: Int64 = 1000
        var ended = false
        private var waiting: CheckedContinuation<Void, Never>?

        func sleep() async {
            await withCheckedContinuation { waiting = $0 }
        }

        func settle() async throws {
            let deadline = Date().addingTimeInterval(120)
            while waiting == nil && !ended {
                guard Date() < deadline else { throw ConformanceError.harness("autoplay did not finish its virtual tick within 120 s") }
                await Task.yield()
            }
        }

        func wake() {
            let continuation = waiting
            waiting = nil
            continuation?.resume()
        }

        func tick() async throws {
            if ended { return }
            wake()
            try await settle()
        }
    }

    /// Deadlines are captured at the press, before SoundEngine's main-actor task starts.
    /// Each due wait is acknowledged by the real chain observer (or task cancellation), so
    /// advancing time never guesses how many yields deliver the wormhole's chain change.
    @MainActor
    private final class WormholeClock {
        @MainActor
        private final class Wait {
            let deadline: Int64
            var continuation: CheckedContinuation<Void, Never>?
            var released = false
            var completed = false

            init(deadline: Int64) { self.deadline = deadline }

            func release() {
                released = true
                continuation?.resume()
                continuation = nil
            }
        }

        private let clock: TestManualClock
        private var waits: [Wait] = []
        private var completing: Wait?

        init(clock: TestManualClock) { self.clock = clock }

        func delayFromPress() -> @MainActor () async -> Void {
            let wait = Wait(deadline: clock.read() + 100)
            waits.append(wait)
            return {
                await withCheckedContinuation { continuation in
                    if wait.released { continuation.resume() }
                    else { wait.continuation = continuation }
                }
                if Task.isCancelled { wait.completed = true }
            }
        }

        func chainChanged() { completing?.completed = true }

        func advance() async throws {
            for wait in waits where wait.deadline <= clock.read() {
                let deadline = Date().addingTimeInterval(120)
                while wait.continuation == nil {
                    guard Date() < deadline else { throw ConformanceError.harness("wormhole did not register its virtual delay within 120 s") }
                    await Task.yield()
                }
                completing = wait
                wait.release()
                while !wait.completed {
                    guard Date() < deadline else { throw ConformanceError.harness("wormhole did not finish its virtual tick within 120 s") }
                    await Task.yield()
                }
                completing = nil
            }
            waits.removeAll { $0.completed }
        }

        /// Call after destroying the engine; cancelled tasks must not retain a continuation.
        func cancel() {
            for wait in waits { wait.release() }
            waits.removeAll()
        }
    }

    @MainActor
    private final class AutoRecorder: AutoPlayRunner.Listener {
        let log: EventLog
        let clock: AutoPlayClock
        let chain: ChainObserver
        let forward: (Int, Int, Bool, [UUID]) -> Void
        var recordsEnd = false
        init(log: EventLog, clock: AutoPlayClock, chain: ChainObserver, forward: @escaping (Int, Int, Bool, [UUID]) -> Void) {
            self.log = log
            self.clock = clock
            self.chain = chain
            self.forward = forward
        }
        func onStart() {}
        func onPadTouchOn(x: Int, y: Int, inputID: UUID) {
            log.add(["autoOn", .int(x), .int(y)])
            forward(x, y, true, [inputID])
        }
        func onPadTouchOff(x: Int, y: Int, inputIDs: [UUID]) {
            log.add(["autoOff", .int(x), .int(y)])
            forward(x, y, false, inputIDs)
        }
        // The corpus records scripted off events; input cancellation is cleanup, not a script step.
        func onPadTouchCancel(x: Int, y: Int, inputID: UUID) {
            forward(x, y, false, [inputID])
        }
        func onChainChange(c: Int) {
            log.recordsChain = false
            chain.setValue(c)
            log.recordsChain = true
            log.add(["autoChain", .int(c)])
        }
        func onGuidePadOn(x: Int, y: Int, targetWallTimeMs: Int64) {}
        func onGuidePadOff(x: Int, y: Int) {}
        func onGuideLedUpdate(x: Int, y: Int, velocity: Int) {}
        func onGuideChainOn(c: Int) {}
        func onRemoveGuide() {}
        func chainButsRefresh() {}
        func onProgressUpdate(progress: Int) {}
        func onEnd() {
            if recordsEnd { log.add(["autoEnd"]) }
            clock.ended = true
        }
    }

    /// The sound engine is the real AVAudioEngine-backed one: it has no seam to observe which sound it
    /// started, so a started sound is the queue head the engine reads (`soundGet`) at a press that
    /// bumped `playsStarted`, and the queue rotation and wormhole switch are the engine's own.
    @MainActor
    private static func runScenario(_ conformanceCase: ConformanceCase, pack: UniPack, root: URL, deps: ConformanceDeps) async throws -> ConformanceActual {
        let log = EventLog()
        let soundName = soundNames(root: root)
        // Chain scenarios install the play screen's real queue-reset observer. Autoplay-off cases
        // also use its input/transport path so manual and scripted presses keep separate identities.
        let usesScreenInputs = conformanceCase.screenInputs
            || conformanceCase.scenario.contains { $0["do"]?.string == "autoplayOff" }
        let usesChainSelection = conformanceCase.scenario.contains { $0["do"]?.string == "chain" }
        let screen = usesScreenInputs || usesChainSelection ? PlayViewModel() : nil
        let inputScreen = usesScreenInputs ? screen : nil
        let chain = screen?.chain ?? ChainObserver()
        let clock = TestManualClock()
        let wormholeClock = WormholeClock(clock: clock)
        chain.range = 0...max(pack.chain - 1, 0)
        chain.addObserver { current, _ in
            if log.recordsChain { log.add(["chain", .int(current)]) }
            wormholeClock.chainChanged()
        }

        // LedRunner keeps its listener weakly, so the recorder must be held here.
        let screenLights = ScreenLights(log: log)
        let recorder = LedRecorder(log: log, screenLights: screenLights)
        let led = LedRunner(unipack: pack, listener: recorder, chain: chain, loopDelay: 3600, clock: { clock.read() })
        led.launch()
        let deadline = Date().addingTimeInterval(5)
        while !clock.wasRead {
            guard Date() < deadline else { throw ConformanceError.harness("the LED loop task never ran its first tick") }
            try await Task.sleep(nanoseconds: 1_000_000)
        }

        let loading = TestSoundLoadListener()
        let engine = SoundEngine(unipack: pack, chain: chain, loadingListener: loading)
        screen?.unipack = pack
        screen?.soundEngine = engine
        screen?.ledRunner = led
        if let screen { deps.setupChainObserver(screen) }
        var watchesStops = false
        var voices: [Int: JSONValue] = [:]
        // Only infinite voices are indexed; liveness always comes from the real engine's play IDs.
        var loopingPads: [Int: (x: Int, y: Int)] = [:]
        var manualInputs: [String: UUID] = [:]
        var engineDestroyed = false
        let autoClock = AutoPlayClock()
        var autoPlay: AutoPlayRunner?
        var watchesAutoEnd = false
        var autoRecorder: AutoRecorder?
        /// Cancels the LED loop and destroys the engine, including sounds still repeating.
        func shutDown() async {
            autoPlay?.stop()
            autoClock.ended = true
            autoClock.wake()
            led.stop()
            if !engineDestroyed {
                engineDestroyed = true
                engine.destroy()
            }
            wormholeClock.cancel()
        }

        func recordStops(since previousIDs: Set<Int>) {
            guard watchesStops else { return }
            for id in previousIDs.subtracting(engine.activePlayIDs).sorted() {
                if let voice = voices.removeValue(forKey: id) { log.add(voice) }
            }
        }

        /// `input` is the scenario's player input name: `pointer:n` is one finger on the screen and
        /// `midi:n` a Launchpad note, which reaches the screen without an identity of its own.
        func touch(_ x: Int, _ y: Int, _ down: Bool, inputID: UUID? = nil, input: String? = nil, byAutoPlay: Bool = false) {
            let key = input ?? "\(x),\(y)"
            let identity: UUID?
            var trigger: PlayTrigger = inputID == nil ? .pad(.screen) : .autoplay
            if input?.hasPrefix("midi:") == true {
                identity = nil
                trigger = .pad(.midi)
            } else if inputScreen != nil, inputID == nil {
                if down { manualInputs[key] = UUID() }
                identity = manualInputs[key]
                if !down { manualInputs.removeValue(forKey: key) }
            } else { identity = inputID }
            if down {
                let playing = chain.value
                let head = pack.soundGet(c: playing, x: x, y: y)
                // A stopped engine ignores late presses and never starts their delay.
                if !engineDestroyed, let head, head.wormhole != Sound.noWormhole, !byAutoPlay, trigger != .autoplay {
                    engine.wormholeDelay = wormholeClock.delayFromPress()
                }
                let before = engine.playsStarted
                let previousIDs = engine.activePlayIDs
                if let screen = inputScreen {
                    screen.padTouch(x: x, y: y, isDown: true, trigger: trigger, inputID: identity, ledTimeMs: clock.read())
                } else { engine.soundOn(x: x, y: y, followWormhole: !byAutoPlay) }
                // A replacement's stop precedes the next start. The removed IDs belong to the
                // engine, not the current chain or the pad's already-advanced queue head.
                recordStops(since: previousIDs)
                if engine.playsStarted > before, let head, let repeats = engine.lastStartedRepeat {
                    log.add(["sound", .int(playing), .int(x), .int(y), .string(soundName(head.file)), .int(repeatValue(repeats))])
                    if watchesStops {
                        for id in engine.activePlayIDs.subtracting(previousIDs) {
                            voices[id] = ["soundStop", .int(playing), .int(x), .int(y), .string(soundName(head.file))]
                        }
                    }
                }
                if engine.playsStarted > before, engine.lastStartedRepeat == .endless {
                    for id in engine.activePlayIDs.subtracting(previousIDs) { loopingPads[id] = (x, y) }
                }
                if inputScreen == nil { deps.ledEventOn(led, x, y) }
            } else {
                let previousIDs = engine.activePlayIDs
                if let screen = inputScreen {
                    screen.padTouch(x: x, y: y, isDown: false, trigger: trigger, inputID: identity, ledTimeMs: clock.read())
                } else {
                    deps.soundOff(engine, x, y)
                    led.eventOff(x: x, y: y)
                }
                recordStops(since: previousIDs)
            }
        }

        func play() async throws -> ConformanceActual {
            let loadDeadline = Date().addingTimeInterval(deps.soundLoadTimeout)
            while !loading.finished, Date() < loadDeadline { try await Task.sleep(nanoseconds: 10_000_000) }
            if let failure = loading.engineFailure { return .unverified("the audio engine is not usable here: \(failure.localizedDescription)") }
            if let failure = loading.loadFailure { return .failed("\(conformanceCase.id): no sound of the pack could be loaded: \(failure)") }
            guard loading.finished else { return .failed("sounds did not finish loading within \(deps.soundLoadTimeout) s") }

            // This harness owns the loading listener instead of the screen. Forward its real
            // completed preparation before exercising the screen's transport controls.
            if let screen {
                let snapshot = engine.preparationSnapshot
                screen.onSoundPreparationStarted(soundCount: snapshot.total)
                screen.onSoundPreparationUpdate(snapshot)
            }

            var checkpoints: [JSONValue] = []
            for step in conformanceCase.scenario {
                let x = step["x"]?.int ?? 0
                let y = step["y"]?.int ?? 0
                switch step["do"]?.string {
                case "watchAutoEnd":
                    watchesAutoEnd = true
                    autoRecorder?.recordsEnd = true
                case "autoplayState":
                    guard let autoPlay else { throw ConformanceError.harness("autoplayState requires an autoplay runner") }
                    log.add(["autoActive", .bool(autoPlay.active)])
                case "suspendAuto":
                    guard let autoPlay else { throw ConformanceError.harness("suspendAuto requires an autoplay runner") }
                    autoPlay.suspend()
                case "resumeAuto":
                    guard let autoPlay else { throw ConformanceError.harness("resumeAuto requires an autoplay runner") }
                    autoPlay.resumeFromSuspension()
                case "watchStops":
                    watchesStops = true
                    // These cases have no elapsed-time steps. Keep finite completion delivery
                    // from turning a simulator stall into a natural end between two pad actions.
                    // Scheduling and stop calls remain real; playback failures are still delivered.
                    engine.playbackCompletionDelivery = { _, failure, complete in
                        if failure != nil { complete() }
                    }
                case "press":
                    touch(x, y, true, input: step["input"]?.string)
                case "release":
                    touch(x, y, false, input: step["input"]?.string)
                case "autoplay":
                    let toPads = step["toPads"] == .bool(true)
                    let listener = AutoRecorder(log: log, clock: autoClock, chain: chain) { x, y, down, ids in
                        guard toPads else { return }
                        if inputScreen != nil {
                            for id in ids { touch(x, y, down, inputID: id) }
                        } else { touch(x, y, down, byAutoPlay: true) }
                    }
                    autoRecorder = listener
                    listener.recordsEnd = watchesAutoEnd
                    let runner = AutoPlayRunner(unipack: pack, listener: listener, chain: chain,
                                                clock: { autoClock.now }, sleep: { _ in await autoClock.sleep() })
                    autoPlay = runner
                    if let screen = inputScreen {
                        screen.autoPlayRunner = runner
                        screen.switchPlayMode(.autoPlay)
                    } else { runner.launch() }
                    try await autoClock.settle()
                case "autoplayOff":
                    guard let screen else { throw ConformanceError.harness("autoplayOff requires a play screen") }
                    deps.turnOffAutoPlay(screen)
                    autoClock.wake()
                    if autoPlay?.active == false { autoClock.ended = true }
                case "looping":
                    let active = engine.activePlayIDs
                    let pads = loopingPads.filter { active.contains($0.key) }.map(\.value)
                        .sorted { ($0.x, $0.y) < ($1.x, $1.y) }
                    for pad in pads { log.add(["looping", .int(pad.x), .int(pad.y)]) }
                case "chain":
                    log.recordsChain = false
                    if let screen { screen.selectChain(step["c"]?.int ?? 0) }
                    else { chain.setValue(step["c"]?.int ?? 0) }
                    log.recordsChain = true
                case "advance":
                    let total = step["ms"]?.int ?? 0
                    var remaining = total
                    while remaining > 0 {
                        let tick = min(4, remaining)
                        clock.advance(Int64(tick))
                        try await wormholeClock.advance()
                        autoClock.now += Int64(tick)
                        if autoPlay != nil { try await autoClock.tick() }
                        if led.active { led.loop() }
                        await Task.yield()
                        await Task.yield()
                        remaining -= tick
                    }
                case "observe":
                    try await deps.beforeObserve()
                    await Task.yield()
                    checkpoints.append(.array(log.drain()))
                case "stop":
                    if let autoPlay { deps.stopAutoPlay(autoPlay) }
                    // Release a virtual wait even when stop is deliberately omitted in a self-check.
                    autoClock.wake()
                    if autoPlay?.active == false { autoClock.ended = true }
                    led.stop()
                    if !engineDestroyed { engineDestroyed = true; engine.destroy() }
                    let manager = MidiManager.shared
                    let previousDriver = manager.driver
                    let previousController = manager.controller
                    let screenDriver = ScreenClearDriver(lights: screenLights)
                    manager.overrideDriver(screenDriver)
                    deps.returnToMain()
                    // Driver replacement also clears the old driver. That cleanup is outside the
                    // screen transition under test and must not make an omitted onAttach pass.
                    screenDriver.recordsClears = false
                    manager.overrideDriver(previousDriver)
                    manager.controller = previousController
                default:
                    throw ConformanceError.harness("\(conformanceCase.id): unknown scenario step \(step["do"]?.string ?? "?")")
                }
            }
            return .value(["checkpoints": .array(checkpoints)])
        }

        let result: Result<ConformanceActual, Error>
        do { result = .success(try await play()) } catch { result = .failure(error) }
        await shutDown()
        return try withExtendedLifetime((recorder, autoRecorder)) { try result.get() }
    }

    // MARK: - Reproduction aid

    /// Ends the process when it is not disarmed in time. A main thread stuck inside destroy() cannot
    /// fail a test, so without this a reproduced hang would be a run that never ends.
    private final class Watchdog: @unchecked Sendable {
        private let lock = NSLock()
        private var armed = true

        init(seconds: Double, message: String) {
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { [self] in
                lock.lock()
                let stuck = armed
                lock.unlock()
                if stuck { fatalError(message) }
            }
        }

        func disarm() {
            lock.lock()
            armed = false
            lock.unlock()
        }
    }

    /// Presses pad (0, 0) of a pack whose keySound is `keySound`, destroys the engine `delayNanoseconds`
    /// later and returns how many milliseconds destroy() took; nil when no sound started.
    @MainActor
    static func destroyDuration(keySound: String, delayNanoseconds: UInt64, corpus: ConformanceCorpus, limitSeconds: Double = 20) async throws -> Double? {
        guard let template = corpus.cases.first(where: { $0.id == "KS-001" }) else { throw ConformanceError.harness("KS-001 is not in the corpus") }
        let files = template.files.map { $0.path == "keySound" ? ConformanceFile(path: $0.path, text: keySound, base64: nil, asset: nil) : $0 }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("unipad-conformance-destroy-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try write(files, to: root, corpus: corpus)

        let pack = ConformanceDeps().load(root)
        let chain = ChainObserver()
        chain.range = 0...max(pack.chain - 1, 0)
        let loading = TestSoundLoadListener()
        let engine = SoundEngine(unipack: pack, chain: chain, loadingListener: loading)
        let loadDeadline = Date().addingTimeInterval(20)
        while !loading.finished, Date() < loadDeadline { try await Task.sleep(nanoseconds: 10_000_000) }

        let before = engine.playsStarted
        if loading.finished, loading.engineFailure == nil, loading.loadFailure == nil { engine.soundOn(x: 0, y: 0) }
        let started = engine.playsStarted > before
        if started { try await Task.sleep(nanoseconds: delayNanoseconds) }

        let watchdog = Watchdog(seconds: limitSeconds, message: "UNIPACK-CONFORMANCE-REPRO-DESTROY destroy() did not return within \(limitSeconds) s (keySound \(keySound), \(delayNanoseconds / 1_000_000) ms after the press)")
        let start = DispatchTime.now().uptimeNanoseconds
        engine.destroy()
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
        watchdog.disarm()
        return started ? elapsed : nil
    }

    enum ConformanceError: Error, CustomStringConvertible {
        case harness(String)
        var description: String {
            switch self { case .harness(let reason): return reason }
        }
    }
}
