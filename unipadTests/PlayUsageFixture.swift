import Foundation
import Testing
@testable import unipad

/// Each scenario records the production analytics calls in its own sink, without parsing the
/// process-wide log or touching Firebase. The common parent suite also serializes pack-loading
/// tests, whose readiness callbacks install a receiver on the same MidiManager.
@MainActor
final class PlayUsageScenario {
    let sink = UsageAnalyticsTests.RecordingAnalytics()
    let crashlytics = PlayCrashKeysTests.RecordingCrashlytics()
    let vm: PlayViewModel
    private let packFolder: URL
    private var restoresMidiDriver = false

    nonisolated static let defaultKeySound = "1 1 1 a.wav\n1 1 2 a.wav\n1 1 3 a.wav\n"
    nonisolated static let defaultAutoPlay = "on 1 1\ndelay 400\non 1 2\ndelay 400\non 1 3\n"

    /// `keyLed` maps a keyLED file name ("1 1 1") to its text.
    init(
        keySound: String = defaultKeySound, autoPlay: String = defaultAutoPlay, keyLed: [String: String] = [:],
        grid: PackGrid = PackGrid(), reviewRequests: ReviewRequestCoordinator? = nil
    ) throws {
        vm = PlayViewModel(usageAnalytics: UsageAnalytics(sink: sink), reviewRequests: reviewRequests ?? ReviewRequestCoordinator(nil),
                           crashKeys: PlayCrashKeys(crashlytics: crashlytics))
        packFolder = FileManager.default.temporaryDirectory.appendingPathComponent("PlayUsage-\(UUID().uuidString)")
        try Self.writePack(to: packFolder, keySound: keySound, autoPlay: autoPlay, keyLed: keyLed, grid: grid)
    }

    static func run(
        keySound: String = defaultKeySound,
        autoPlay: String = defaultAutoPlay,
        keyLed: [String: String] = [:],
        grid: PackGrid = PackGrid(),
        reviewRequests: ReviewRequestCoordinator? = nil,
        _ body: (PlayUsageScenario) async throws -> Void
    ) async throws {
        let s = try PlayUsageScenario(keySound: keySound, autoPlay: autoPlay, keyLed: keyLed, grid: grid,
                                     reviewRequests: reviewRequests)
        defer { s.finish() }
        try await body(s)
    }

    func load() async throws { try await vm.loadUnipack(path: packFolder.path) }

    func ready() async throws {
        try await waitWhile(timeout: 15) { !vm.startReady || !vm.soundOutputPrepared || vm.soundLoadingActive }
        try #require(vm.startReady, "pack never became ready")
        try #require(vm.soundOutputPrepared, "audio output setup never completed")
        try #require(!vm.soundLoadingActive, "sound decoding never completed")
        let loaded = try #require(sink.events(named: "pack_load").first, "load event missing")
        #expect(loaded.parameters["result"] == "success")
    }

    func loadReady() async throws { try await load(); try await ready() }

    func autoplayEnded() async throws {
        try await waitWhile { vm.isAutoPlayPlaying }
        try #require(!vm.isAutoPlayPlaying, "autoplay never ended")
    }

    /// Puts the screen's autoplay on a song clock only the test moves. A guide lights only until its
    /// note's song time, so on real time a busy machine can run past it between two polls.
    func useManualSongClock() throws -> TestManualClock {
        let runner = try #require(vm.autoPlayRunner)
        let clock = TestManualClock()
        runner.clock = { clock.read() }
        return clock
    }

    /// Every poll moves the song on, so a run that has not read its start time yet still ends.
    func autoplayEnded(advancing clock: TestManualClock) async throws {
        try await waitWhile {
            clock.advance(100)
            return vm.isAutoPlayPlaying
        }
        try #require(!vm.isAutoPlayPlaying, "autoplay never ended")
    }

    func waitWhile(timeout: TimeInterval = 10, _ condition: () -> Bool) async throws {
        try await Self.waitWhile(timeout: timeout, condition)
    }

    /// Polls until `condition` is false or `timeout` passes; the caller checks which.
    static func waitWhile(timeout: TimeInterval = 10, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while condition() && Date() < deadline { try await Task.sleep(for: .milliseconds(10)) }
    }

    func packFile(_ name: String) -> URL { packFolder.appending(path: name) }
    func removePackFile(_ name: String) throws { try FileManager.default.removeItem(at: packFolder.appending(path: name)) }

    func press(_ x: Int = 0, _ y: Int = 0) { vm.padTouch(x: x, y: y, isDown: true, trigger: .pad(.screen)) }
    func release(_ x: Int = 0, _ y: Int = 0) { vm.padTouch(x: x, y: y, isDown: false, trigger: .pad(.screen)) }
    var starts: [String?] { sink.events(named: "play_start").map { $0.parameters["trigger"] } }
    var firstInputs: [String?] { sink.events(named: "play_first_input").map { $0.parameters["trigger"] } }
    var firstInputSources: [String?] { sink.events(named: "play_first_input").map { $0.parameters["input_source"] } }

    /// Each event's window layout as "orientation short_side window_mode".
    func layouts(of name: String) -> [String] {
        sink.events(named: name).map { event in
            ["orientation", "screen_short_side", "window_mode"].map { event.parameters[$0] ?? "-" }.joined(separator: " ")
        }
    }

    func midi(cmd: Int, note: Int, velocity: Int) async throws {
        if !restoresMidiDriver {
            MidiManager.shared.overrideDriver(LaunchpadMK2Driver())
            restoresMidiDriver = true
        }
        MidiManager.shared.driver.getSignal(cmd: cmd, sig: cmd == 9 ? -112 : -80, note: note, velocity: velocity)
        // The message reaches the screen in two main-actor steps: MidiManager's receive adapter,
        // then the screen's controller adapter. A fixed sleep lost the press whenever another
        // suite's main-thread work queued ahead of the first step outlasted it, because the
        // second step was then queued behind this test's resumption. A main-queue turn runs after
        // every job queued before it, so after one turn per step both steps have run.
        for _ in 0..<Self.midiDeliverySteps { await Self.nextMainQueueTurn() }
    }

    /// The main-actor steps between a driver's message and the screen; see `midi(cmd:note:velocity:)`.
    private static let midiDeliverySteps = 2

    private static func nextMainQueueTurn() async {
        await withCheckedContinuation { (turn: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async { turn.resume() }
        }
    }

    func finish() {
        vm.cleanup()
        if restoresMidiDriver { MidiManager.shared.overrideDriver(NotingDriver()) }
        try? FileManager.default.removeItem(at: packFolder)
    }

    /// The pack's `buttonX`, `buttonY` and `chain` lines.
    struct PackGrid {
        var buttonX = 8
        var buttonY = 8
        var chain = 1
        var squareButton = true
    }

    static func writePack(
        to folder: URL, keySound: String = defaultKeySound, autoPlay: String = defaultAutoPlay,
        keyLed: [String: String] = [:], grid: PackGrid = PackGrid()
    ) throws {
        let info = "title=PlayUsage\nproducerName=Tester\nbuttonX=\(grid.buttonX)\nbuttonY=\(grid.buttonY)\nchain=\(grid.chain)\nsquareButton=\(grid.squareButton)\n"
        let files: [(String, Data)] = [
            ("info", Data(info.utf8)),
            ("keySound", Data(keySound.utf8)),
            ("autoPlay", Data(autoPlay.utf8)),
            ("sounds/a.wav", silentWav(milliseconds: 60)),
        ] + keyLed.map { ("keyLED/\($0.key)", Data($0.value.utf8)) }
        for (name, data) in files {
            let url = folder.appending(path: name)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
        }
    }

    static func silentWav(milliseconds: Int) -> Data {
        let sampleRate = 44100
        let dataSize = sampleRate * milliseconds / 1000 * 2
        var wav = Data()
        func append32(_ value: Int) { withUnsafeBytes(of: UInt32(value).littleEndian) { wav.append(contentsOf: $0) } }
        func append16(_ value: Int) { withUnsafeBytes(of: UInt16(value).littleEndian) { wav.append(contentsOf: $0) } }
        wav.append(contentsOf: Array("RIFF".utf8)); append32(36 + dataSize)
        wav.append(contentsOf: Array("WAVEfmt ".utf8)); append32(16)
        append16(1); append16(1); append32(sampleRate); append32(sampleRate * 2); append16(2); append16(16)
        wav.append(contentsOf: Array("data".utf8)); append32(dataSize)
        wav.append(Data(count: dataSize))
        return wav
    }
}
