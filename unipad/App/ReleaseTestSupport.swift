#if DEBUG || UNIPAD_RELEASE_TESTS
import Foundation
import AVFoundation
import Security
import SwiftData

/// Compiled only in Debug or explicit release checks, never by a store/archive build.
/// Every UI test gets its own library and database. Existing simulator packs are left intact.
nonisolated enum ReleaseTestSupport {
    static var token: String? { UserDefaults.standard.string(forKey: "UniPadReleaseTest") }
    static var root: URL? {
        guard let token, UUID(uuidString: token) != nil else { return nil }
        return WorkspaceManager.documentsDirectory.appendingPathComponent("ReleaseTests/\(token)")
    }
    static var storeURL: URL? { root?.appendingPathComponent("history.sqlite") }
    /// Keep real screen gestures in one runner interval, without delaying the main actor.
    static var practiceTickDelay: TimeInterval? {
        guard root != nil, UserDefaults.standard.string(forKey: "UniPadUITestLibrary") == "step-chain" else { return nil }
        return 20
    }
    /// A guide lookahead longer than UI-test input and capture delays, so a check can act inside a
    /// chain hint's remaining delay and still tell it apart from no delay.
    static var guideLookaheadMs: Int64? {
        guard root != nil else { return nil }
        let ms = UserDefaults.standard.integer(forKey: "UniPadReleaseGuideLookaheadMs")
        return ms > 0 ? Int64(ms) : nil
    }

    static func configure(_ configuration: URLSessionConfiguration) {
        guard root != nil else { return }
        configuration.protocolClasses = [ReleaseURLProtocol.self]
    }

    @MainActor static func prepare() throws {
        guard let root else { return }
        let fm = FileManager.default
        if UserDefaults.standard.bool(forKey: "UniPadReleaseFile"), let token {
            try removeStalePickerFixtures(keeping: token)
        }
        guard !fm.fileExists(atPath: root.path) else {
            try exposePickerArchive(in: root)
            try updateDeleteProtection(in: root)
            return
        }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        // A store file SwiftData cannot open, so the launch runs on the temporary in-memory store.
        if UserDefaults.standard.bool(forKey: "UniPadReleaseBrokenStore"), let storeURL {
            try Data("not a store".utf8).write(to: storeURL)
        }
        if let encoded = UserDefaults.standard.string(forKey: "UniPadReleaseThemeColors"),
           let colors = Data(base64Encoded: encoded) {
            let theme = root.appendingPathComponent("Theme")
            try fm.createDirectory(at: theme, withIntermediateDirectories: true)
            try Data(#"{"name":"Option colors","author":"Tests"}"#.utf8)
                .write(to: theme.appendingPathComponent("theme.json"))
            try colors.write(to: theme.appendingPathComponent("colors.json"))
        }
        let library = root.appendingPathComponent("UniPack")
        try fm.createDirectory(at: library, withIntermediateDirectories: true)
        if let jump = UserDefaults.standard.string(forKey: "UniPadReleaseWormhole"),
           ["2", "40"].contains(jump) {
            let pack = library.appendingPathComponent("Wormhole")
            try makePack(at: pack, title: "Wormhole \(jump)")
            try writeInfo(to: pack, title: "Wormhole \(jump)", chains: 1)
            try "1 1 1 silence.wav 1 \(jump)\n1 1 2 silence.wav\n"
                .write(to: pack.appendingPathComponent("keySound"), atomically: true, encoding: .utf8)
            try "on 1 1\ndelay 1000\non 1 2\n"
                .write(to: pack.appendingPathComponent("autoPlay"), atomically: true, encoding: .utf8)
        }
        if !UserDefaults.standard.bool(forKey: "UniPadReleaseEmpty") {
            let kind = UserDefaults.standard.string(forKey: "UniPadUITestLibrary")
            switch kind {
            case "search":
                for (folder, title, producer) in [("Faded", "Alan Walker - Faded", "Otarygen, 김지섭, K1A2"),
                                                  ("Sunflower", "Sunflower", "Post Malone"),
                                                  ("Spring", "봄날", "방탄소년단")] {
                    try makePack(at: library.appendingPathComponent(folder), title: title, producer: producer)
                }
            case "folders":
                for (title, hasLed, hasAutoPlay) in [
                    ("Pulse Study", true, true), ("Night Session", true, true), ("Warm Up", false, false),
                    ("Quiet Pattern", true, true), ("Morning Loop", true, true), ("Soft Steps", true, true),
                    ("Blue Hour", true, false), ("First Set", false, false),
                ] {
                    let pack = library.appendingPathComponent(title)
                    try makePack(at: pack, title: title, producer: "UniPad")
                    try "on 1 1\ndelay 500\noff 1 1\non 1 2\ndelay 500\noff 1 2\n"
                        .write(to: pack.appendingPathComponent("autoPlay"), atomically: true, encoding: .utf8)
                    if !hasLed { try fm.removeItem(at: pack.appendingPathComponent("keyLed")) }
                    if !hasAutoPlay { try fm.removeItem(at: pack.appendingPathComponent("autoPlay")) }
                }
            case "play-usage":
                let pack = library.appendingPathComponent("PlayUsage")
                try makePack(at: pack, title: "First Input Fixture", producer: "Tester")
                // Match the short, one-chain scenario pack in test-fixtures/PlayUsage.
                for (name, contents) in [
                    ("info", "title=First Input Fixture\nproducerName=Tester\nbuttonX=8\nbuttonY=8\nchain=1\nsquareButton=true\n"),
                    ("keySound", "1 1 1 silence.wav\n1 1 2 silence.wav\n1 1 3 silence.wav\n"),
                    ("autoPlay", "on 1 1\ndelay 400\non 1 2\ndelay 400\non 1 3\n"),
                ] {
                    try contents.write(to: pack.appendingPathComponent(name), atomically: true, encoding: .utf8)
                }
                try fm.removeItem(at: pack.appendingPathComponent("keyLed/1 1 1 1"))
            case "step-chain":
                let pack = library.appendingPathComponent("StepChain")
                try makePack(at: pack, title: "Step Chain Fixture", chains: 2)
                try "1 1 1 silence.wav\n1 1 2 silence.wav\n2 1 1 silence.wav\n"
                    .write(to: pack.appendingPathComponent("keySound"), atomically: true, encoding: .utf8)
                try fm.removeItem(at: pack.appendingPathComponent("keyLed"))
                try "o 1 1\nd 1000\no 1 2\nd 1000\n"
                    .write(to: pack.appendingPathComponent("autoPlay"), atomically: true, encoding: .utf8)
            case "practice-real-pack":
                guard let path = UserDefaults.standard.string(forKey: "UniPadReleasePracticePackPath") else {
                    throw CocoaError(.fileReadNoSuchFile)
                }
                try fm.unzipItem(at: URL(fileURLWithPath: path), to: library.appendingPathComponent("PracticePack"))
            case "step-resume":
                let pack = library.appendingPathComponent("StepResume")
                try makePack(at: pack, title: "Step Resume Fixture", chains: 1)
                try "1 1 1 silence.wav 0\n1 1 2 silence.wav 0\n"
                    .write(to: pack.appendingPathComponent("keySound"), atomically: true, encoding: .utf8)
                // A sustained light makes the sounding autoplay event visible in screenshots.
                try fm.removeItem(at: pack.appendingPathComponent("keyLed"))
                try fm.createDirectory(at: pack.appendingPathComponent("keyLed"), withIntermediateDirectories: true)
                try "on 1 1 a 5\ndelay 10000\noff 1 1\n"
                    .write(to: pack.appendingPathComponent("keyLed/1 1 1 0"), atomically: true, encoding: .utf8)
                try "on 1 1\ndelay 10000\noff 1 1\non 1 2\ndelay 1000\noff 1 2\n"
                    .write(to: pack.appendingPathComponent("autoPlay"), atomically: true, encoding: .utf8)
            case "step-return":
                let pack = library.appendingPathComponent("StepReturn")
                try makePack(at: pack, title: "Step Return Fixture", chains: 1)
                try "1 1 1 silence.wav\n1 1 2 silence.wav\n1 2 1 silence.wav\n"
                    .write(to: pack.appendingPathComponent("keySound"), atomically: true, encoding: .utf8)
                // Each pad keeps its own light long enough to be read after the autoplay ends.
                try fm.removeItem(at: pack.appendingPathComponent("keyLed"))
                try fm.createDirectory(at: pack.appendingPathComponent("keyLed"), withIntermediateDirectories: true)
                for (x, y) in [(1, 1), (1, 2), (2, 1)] {
                    try "on \(x) \(y) a 5\ndelay 60000\noff \(x) \(y)\n"
                        .write(to: pack.appendingPathComponent("keyLed/1 \(x) \(y)"), atomically: true, encoding: .utf8)
                }
                try "o 1 1\nd 1000\no 1 2\no 2 1\n"
                    .write(to: pack.appendingPathComponent("autoPlay"), atomically: true, encoding: .utf8)
            case "timed-step-resume":
                let pack = library.appendingPathComponent("TimedStepResume")
                try makePack(at: pack, title: "Timed Step Resume Fixture", chains: 1)
                try "1 1 1 silence.wav\n1 1 2 silence.wav\n"
                    .write(to: pack.appendingPathComponent("keySound"), atomically: true, encoding: .utf8)
                try fm.removeItem(at: pack.appendingPathComponent("keyLed"))
                try "d 60000\no 1 1\nf 1 1\nd 60000\no 1 2\nf 1 2\nd 60000\no 2 1\nf 2 1\nd 60000\n"
                    .write(to: pack.appendingPathComponent("autoPlay"), atomically: true, encoding: .utf8)
            case "chain-wait":
                let pack = library.appendingPathComponent("ChainWait")
                try makePack(at: pack, title: "Chain Wait Fixture")
                try writeInfo(to: pack, title: "Chain Wait Fixture", chains: 2, square: true)
                // The 5 s before the first note outlast the 4 s guide lookahead the UI check sets, so
                // the chain hint starts 1 s into the song, after the runner has passed the opening delay.
                try "d 5000\nc 2\no 1 1\nf 1 1\nd 500\no 1 1\nf 1 1\nd 500\no 1 1\nf 1 1\nd 10000\n"
                    .write(to: pack.appendingPathComponent("autoPlay"), atomically: true, encoding: .utf8)
                // Each silent sound request also leaves a visible light, including after its off.
                for (number, velocity) in [(1, 5), (2, 21), (3, 45)] {
                    try "on 1 1 a \(velocity)\ndelay 10000\noff 1 1\n"
                        .write(to: pack.appendingPathComponent("keyLed/2 1 1 \(number)"), atomically: true, encoding: .utf8)
                }
            case "wormhole-song-time", "wormhole-mapping":
                let pack = library.appendingPathComponent("WormholeSongTime")
                try makePack(at: pack, title: "Wormhole Song Time Fixture", chains: 2)
                try "1 1 1 silence.wav 1 2\n1 1 2 silence.wav\n2 1 2 silence.wav\n"
                    .write(to: pack.appendingPathComponent("keySound"), atomically: true, encoding: .utf8)
                // A leading wait would split these nearby inputs into separate practice steps.
                let gap = kind == "wormhole-mapping" ? 250 : 1
                try "on 1 1\nd \(gap)\nt 1 2\nd 199\n"
                    .write(to: pack.appendingPathComponent("autoPlay"), atomically: true, encoding: .utf8)
                try fm.removeItem(at: pack.appendingPathComponent("keyLed"))
                try fm.createDirectory(at: pack.appendingPathComponent("keyLed"), withIntermediateDirectories: true)
                // A long silent marker shows which page supplied the early press, after the short
                // transition has finished. Exact deadlines are covered by the parser/runner tests.
                for (page, column, velocity) in [(1, 3, 21), (2, 4, 5)] {
                    try "on 1 \(column) a \(velocity)\nd 60000\nf 1 \(column)\n"
                        .write(to: pack.appendingPathComponent("keyLed/\(page) 1 2 1"), atomically: true, encoding: .utf8)
                }
            case "chain-layout":
                // INF-002 of the public conformance corpus: the smallest grid with the most chains.
                let small = library.appendingPathComponent("Conformance")
                try makePack(at: small, title: "Conformance")
                try "title=Conformance\nproducerName=UniPad Conformance\nbuttonX=4\nbuttonY=3\nchain=24\nsquareButton=true"
                    .write(to: small.appendingPathComponent("info"), atomically: true, encoding: .utf8)
                try "24 1 1 a.wav".write(to: small.appendingPathComponent("keySound"), atomically: true, encoding: .utf8)
                for name in ["a.wav", "b.wav", "c.wav"] {
                    try fm.copyItem(at: small.appendingPathComponent("sounds/silence.wav"),
                                    to: small.appendingPathComponent("sounds/\(name)"))
                }
                for name in ["sounds/silence.wav", "keyLed", "autoPlay"] {
                    try fm.removeItem(at: small.appendingPathComponent(name))
                }
                // The shared Faded sample's grid and chain count, with silent sounds.
                try makePack(at: library.appendingPathComponent("Faded"), title: "Alan Walker - Faded",
                             producer: "Otarygen, 김지섭, K1A2", chains: 6)
            case "preparing-sounds":
                let pack = library.appendingPathComponent("PreparingSounds")
                try makePack(at: pack, title: "Sound Preparation Fixture", chains: 2)
                try removeLightsAndAutoPlay(from: pack)
                for name in ["a.wav", "b.wav", "c.wav"] {
                    try fm.copyItem(at: pack.appendingPathComponent("sounds/silence.wav"),
                                    to: pack.appendingPathComponent("sounds/" + name))
                }
                try "1 1 1 a.wav\n1 1 2 b.wav\n2 1 1 c.wav\n2 1 2 a.wav\n"
                    .write(to: pack.appendingPathComponent("keySound"), atomically: true, encoding: .utf8)
                try "chain 2\non 1 1\ndelay 5000\noff 1 1\n"
                    .write(to: pack.appendingPathComponent("autoPlay"), atomically: true, encoding: .utf8)
            case "preparing-sounds-failure":
                // The preparation gate holds every file. The first released file of the visible chain
                // cannot be read, and autoplay needs a file of chain 2, so progress, a failed file and
                // the autoplay wait can be shown together.
                let pack = library.appendingPathComponent("PreparingSoundsFailure")
                try makePack(at: pack, title: "Sound Preparation Failure Fixture", chains: 2)
                try removeLightsAndAutoPlay(from: pack)
                for name in ["a.wav", "b.wav"] {
                    try fm.copyItem(at: pack.appendingPathComponent("sounds/silence.wav"),
                                    to: pack.appendingPathComponent("sounds/" + name))
                }
                try Data("not audio".utf8).write(to: pack.appendingPathComponent("sounds/broken.wav"))
                try "1 1 1 broken.wav\n1 1 2 a.wav\n2 1 1 b.wav\n"
                    .write(to: pack.appendingPathComponent("keySound"), atomically: true, encoding: .utf8)
                try "chain 2\non 1 1\ndelay 5000\noff 1 1\n"
                    .write(to: pack.appendingPathComponent("autoPlay"), atomically: true, encoding: .utf8)
            case "sound-failure":
                // One unreadable file is enough. The UI test explicitly holds reading until the
                // device screen is open instead of depending on thousands of files taking seconds.
                let pack = library.appendingPathComponent("SoundFailure")
                try makePack(at: pack, title: "Sound Failure Fixture", chains: 1)
                // The default autoplay names chain 2, which a one-chain pack warns about on opening.
                try removeLightsAndAutoPlay(from: pack)
                try fm.removeItem(at: pack.appendingPathComponent("sounds/silence.wav"))
                try Data("not audio".utf8).write(to: pack.appendingPathComponent("sounds/broken.wav"))
                try "1 1 1 broken.wav\n".write(to: pack.appendingPathComponent("keySound"), atomically: true, encoding: .utf8)
            case "play-return":
                // Autoplay sweeps the top row every second and each pad lights briefly, so the lights
                // keep moving while it plays. The bottom-right pad lights for 5 s when pressed.
                let pack = library.appendingPathComponent("PlayReturn")
                try makePack(at: pack, title: "Play Return Fixture")
                try "title=Play Return Fixture\nproducerName=Tests\nbuttonX=8\nbuttonY=8\nchain=1\nsquareButton=true\n"
                    .write(to: pack.appendingPathComponent("info"), atomically: true, encoding: .utf8)
                try ((1...8).map { "1 1 \($0) silence.wav\n" }.joined() + "1 8 8 silence.wav\n")
                    .write(to: pack.appendingPathComponent("keySound"), atomically: true, encoding: .utf8)
                for y in 1...8 {
                    try "on 1 \(y) a 5\ndelay 200\noff 1 \(y)\n"
                        .write(to: pack.appendingPathComponent("keyLed/1 1 \(y) 1"), atomically: true, encoding: .utf8)
                }
                try "on 8 8 a 5\ndelay 5000\noff 8 8\n"
                    .write(to: pack.appendingPathComponent("keyLed/1 8 8 1"), atomically: true, encoding: .utf8)
                try String(repeating: (1...8).map { "on 1 \($0)\ndelay 125\noff 1 \($0)\n" }.joined(), count: 200)
                    .write(to: pack.appendingPathComponent("autoPlay"), atomically: true, encoding: .utf8)
            case "zero-duration-led":
                let pack = library.appendingPathComponent("ZeroDurationLED")
                try fm.createDirectory(at: pack.appendingPathComponent("keyLed"), withIntermediateDirectories: true)
                // Keep the public extreme-repeat fixture unchanged, including its empty sound map.
                for (name, contents) in [
                    ("info", "title=Zero Duration LED Fixture\nproducerName=Tests\nbuttonX=8\nbuttonY=8\nchain=2\n"),
                    ("keySound", ""),
                    ("keyLed/1 1 1 2147483647", "o 1 1 a 5\nf 1 1\n"),
                    ("keyLed/1 1 2 2147483647", "o 1 2 a 9\nd 0\n"),
                    ("keyLed/1 1 3 2147483647", "o 1 3 a 5\nd 10\nf 1 3\nd -20\n")
                ] {
                    try contents.write(to: pack.appendingPathComponent(name), atomically: true, encoding: .utf8)
                }
            case "deletion":
                try makePack(at: library.appendingPathComponent("Deletion"), title: "UI Test Pack")
                // The list, and with it the totals panel, stays after the first pack is deleted.
                try makePack(at: library.appendingPathComponent("Kept"), title: "Kept Test Pack")
            case "warning-sound", "warning-info", "warning-none":
                let pack = library.appendingPathComponent("Warning")
                try makePack(at: pack, title: "Warning Test", producer: "Tester")
                let metadata = kind == "warning-info" ? "" : "title=Warning Test\nproducerName=Tester\n"
                try (metadata + "buttonX=3\nbuttonY=4\nchain=1\nsquareButton=true\n")
                    .write(to: pack.appendingPathComponent("info"), atomically: true, encoding: .utf8)
                try fm.removeItem(at: pack.appendingPathComponent("autoPlay"))
                try (kind == "warning-sound" ? "1 1 1 nope.wav\n" : "1 1 1 silence.wav\n")
                    .write(to: pack.appendingPathComponent("keySound"), atomically: true, encoding: .utf8)
            case "sound-partial", "sound-none":
                // An empty file cannot be read. The partial pack still has a sound that plays on its
                // second pad; the other has no sound left at all.
                let pack = library.appendingPathComponent("SoundFailure")
                try makePack(at: pack, title: kind == "sound-partial" ? "Partial Sound Fixture" : "No Sound Fixture")
                try "title=\(kind == "sound-partial" ? "Partial Sound Fixture" : "No Sound Fixture")\nproducerName=Tests\nbuttonX=3\nbuttonY=4\nchain=1\nsquareButton=true\n"
                    .write(to: pack.appendingPathComponent("info"), atomically: true, encoding: .utf8)
                try fm.removeItem(at: pack.appendingPathComponent("autoPlay"))
                try Data().write(to: pack.appendingPathComponent("sounds/empty.wav"))
                try (kind == "sound-partial" ? "1 1 1 empty.wav\n1 1 2 silence.wav\n" : "1 1 1 empty.wav\n")
                    .write(to: pack.appendingPathComponent("keySound"), atomically: true, encoding: .utf8)
            case "chain-release":
                // The screen check passes the approved archive's exact bytes; staging it is the
                // direct extraction its fixture README requires, not a ZIP import.
                guard let encoded = UserDefaults.standard.string(forKey: "UniPadReleaseArchive"),
                      let archive = Data(base64Encoded: encoded) else {
                    throw CocoaError(.fileReadNoSuchFile)
                }
                let file = root.appendingPathComponent("chain-release.uni")
                try archive.write(to: file)
                try fm.unzipItem(at: file, to: library.appendingPathComponent("ChainRelease"))
            default:
                for (folder, title) in [("Release", "Release Fixture - Tests"),
                                        ("Faded", "Faded - Tests")] {
                    let needsLongVoice = folder == "Release" && UserDefaults.standard.bool(forKey: "UniPadReleaseRepeat")
                    let repeats = needsLongVoice ? 10_000 : 0
                    let loadingLEDLines = folder == "Faded" &&
                        UserDefaults.standard.bool(forKey: "UniPadReleaseThemeLoading") ? 1_000_000 : 0
                    try makePack(at: library.appendingPathComponent(folder), title: title,
                                 firstPadRepeats: repeats, loadingLEDLines: loadingLEDLines)
                }
                try makePlaybackStopPack(at: library.appendingPathComponent("PlaybackStop"))
            }
            if UserDefaults.standard.bool(forKey: "UniPadReleaseInputEdges") {
                try makeInputEdgePacks(in: library)
            }
            if UserDefaults.standard.bool(forKey: "UniPadReleaseChainLayout") {
                try makeChainLayoutPacks(in: library)
            }
        }
        let download = root.appendingPathComponent("download")
        try makePack(at: download, title: "Downloaded Fixture")
        if UserDefaults.standard.bool(forKey: "UniPadReleaseSlowDownload") {
            let megabytes = UserDefaults.standard.integer(forKey: "UniPadReleaseSlowDownloadMB")
            var padding = Data(count: (megabytes > 0 ? megabytes : 4) * 1024 * 1024)
            _ = padding.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, $0.count, $0.baseAddress!) }
            try padding.write(to: download.appendingPathComponent("padding"))
        }
        let archive = root.appendingPathComponent("ReleaseFixture.zip")
        try ZipHelper.zipDirectory(source: download, destination: archive)
        try exposePickerArchive(in: root)
        try updateDeleteProtection(in: root)
    }

    /// Keep picker contents independent of earlier tests on a reused simulator.
    /// Only this explicit test namespace is cleared; user archives stay untouched.
    /// Packs of a new library arrive now, and read "Today". A test of a full date asks for an older one,
    /// in seconds since 1970.
    @MainActor static func datePacks(in container: ModelContainer) {
        let seconds = UserDefaults.standard.double(forKey: "UniPadReleasePackDate")
        guard seconds > 0, let library = root?.appendingPathComponent("UniPack") else { return }
        do {
            let repository = UnipackRepository(modelContainer: container)
            for folder in try FileManager.default.contentsOfDirectory(atPath: library.path) {
                try repository.getOrCreate(id: folder).createdAt = Date(timeIntervalSince1970: seconds)
            }
            try container.mainContext.save()
        } catch {
            fatalError("Release test packs could not be dated: \(error)")
        }
    }

    private static func exposePickerArchive(in root: URL) throws {
        guard UserDefaults.standard.bool(forKey: "UniPadReleaseFile"), let token else { return }
        let fm = FileManager.default
        let folder = WorkspaceManager.documentsDirectory.appendingPathComponent("00-ReleaseTestImports")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appendingPathComponent("ReleaseFixture-\(token).zip")
        for previous in try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
            if previous != destination { try fm.removeItem(at: previous) }
        }
        if !fm.fileExists(atPath: destination.path) {
            try fm.copyItem(at: root.appendingPathComponent("ReleaseFixture.zip"), to: destination)
        }
    }

    /// Packs for the play screen's input edge checks. "Input Edges" loops a silent sample forever
    /// on every pad of both chains and has no LEDs, so each pressed pad shows the feedback light
    /// only while held. "Virtual MIDI" is the same with all 24 chains, for MIDI devices' chain
    /// buttons. The "Grid" packs are one grid size with and without `squareButton`.
    static func makeInputEdgePacks(in library: URL) throws {
        let packs: [(folder: String, title: String, rows: Int, columns: Int, chains: Int, square: Bool)] = [
            ("InputEdges", "Input Edges", 8, 8, 2, true),
            ("VirtualMIDI", "Virtual MIDI", 8, 8, 24, true),
            ("Grid8x8Square", "Grid 8x8 square", 8, 8, 1, true),
            ("Grid8x8Rect", "Grid 8x8 rect", 8, 8, 1, false),
            ("Grid4x3Square", "Grid 4x3 square", 4, 3, 1, true),
            ("Grid4x3Rect", "Grid 4x3 rect", 4, 3, 1, false),
        ]
        for pack in packs {
            let root = library.appendingPathComponent(pack.folder)
            try makePack(at: root, title: pack.title)
            try writeInfo(to: root, title: pack.title, rows: pack.rows, columns: pack.columns,
                          chains: pack.chains, square: pack.square)
            let keySound = (1...pack.chains).flatMap { chain in
                (1...pack.rows).flatMap { x in (1...pack.columns).map { y in "\(chain) \(x) \(y) silence.wav 0\n" } }
            }
            try keySound.joined().write(to: root.appendingPathComponent("keySound"), atomically: true, encoding: .utf8)
            try removeLightsAndAutoPlay(from: root)
        }
    }

    /// Packs for the chain button layout checks, in the shapes those checks were written for.
    /// "Chain Layout 8x8" is shaped like the bundled Faded pack: 8x8, 6 chains, with LEDs and
    /// autoplay. "Chain Layout 4x3" is shaped like conformance case INF-002: 4x3 and 24 chains,
    /// the largest count a pack may have, with one sound on the last chain and no LEDs or autoplay.
    /// "Chain Layout 8x4" is a tall pack, 8 rows by 4 columns with 8 chains, whose top chain row
    /// reaches past the pads toward the logo.
    static func makeChainLayoutPacks(in library: URL) throws {
        let eight = library.appendingPathComponent("ChainLayout8x8")
        try makePack(at: eight, title: "Chain Layout 8x8")
        try writeInfo(to: eight, title: "Chain Layout 8x8", chains: 6, square: true)

        let small = library.appendingPathComponent("ChainLayout4x3")
        try makePack(at: small, title: "Chain Layout 4x3")
        try writeInfo(to: small, title: "Chain Layout 4x3", rows: 4, columns: 3, chains: 24, square: true)
        try "24 1 1 silence.wav\n".write(to: small.appendingPathComponent("keySound"), atomically: true, encoding: .utf8)
        try removeLightsAndAutoPlay(from: small)

        let tall = library.appendingPathComponent("ChainLayout8x4")
        try makePack(at: tall, title: "Chain Layout 8x4")
        try writeInfo(to: tall, title: "Chain Layout 8x4", rows: 8, columns: 4, chains: 8, square: true)
        try removeLightsAndAutoPlay(from: tall)
    }

    private static func writeInfo(to root: URL, title: String, producer: String = "Tests", rows: Int = 8,
                                  columns: Int = 8, chains: Int, square: Bool? = nil) throws {
        var info = "title=\(title)\nproducerName=\(producer)\nbuttonX=\(rows)\nbuttonY=\(columns)\nchain=\(chains)\n"
        if let square { info += "squareButton=\(square)\n" }
        try info.write(to: root.appendingPathComponent("info"), atomically: true, encoding: .utf8)
    }

    private static func removeLightsAndAutoPlay(from root: URL) throws {
        for name in ["keyLed", "autoPlay"] {
            try FileManager.default.removeItem(at: root.appendingPathComponent(name))
        }
    }

    private static func removeStalePickerFixtures(keeping token: String) throws {
        let fm = FileManager.default
        let prefix = "ReleaseFixture-"
        let currentName = "\(prefix)\(token).zip"
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey]
        for url in try fm.contentsOfDirectory(at: WorkspaceManager.documentsDirectory,
                                              includingPropertiesForKeys: Array(keys)) {
            let name = url.lastPathComponent
            guard name != currentName, name.hasPrefix(prefix), url.pathExtension == "zip",
                  UUID(uuidString: String(url.deletingPathExtension().lastPathComponent.dropFirst(prefix.count))) != nil else { continue }
            let values = try url.resourceValues(forKeys: keys)
            guard values.isRegularFile == true, values.isSymbolicLink != true else { continue }
            try fm.removeItem(at: url)
        }
    }

    /// Locks the whole isolated deletion fixture, directories after their contents, so the
    /// app's delete fails. A later launch with NO unlocks the directories before their contents.
    private static func updateDeleteProtection(in root: URL) throws {
        guard UserDefaults.standard.string(forKey: "UniPadUITestLibrary") == "deletion" else { return }
        let pack = root.appendingPathComponent("UniPack/Deletion")
        let fm = FileManager.default
        guard fm.fileExists(atPath: pack.path) else { return }
        let contents = try fm.subpathsOfDirectory(atPath: pack.path)
        var paths = [pack] + contents.map { pack.appendingPathComponent($0) }
        let protect = UserDefaults.standard.bool(forKey: "UniPadUITestDeleteFailure")
        if protect { paths.reverse() }
        for path in paths {
            try fm.setAttributes([.immutable: protect], ofItemAtPath: path.path)
        }
    }

    static func makePack(at root: URL, title: String, producer: String = "Tests", chains: Int = 2,
                         firstPadRepeats: Int = 0, loadingLEDLines: Int = 0) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: root.appendingPathComponent("sounds"), withIntermediateDirectories: true)
        try fm.createDirectory(at: root.appendingPathComponent("keyLed"), withIntermediateDirectories: true)
        try writeInfo(to: root, title: title, producer: producer, chains: chains)
        try "1 1 1 silence.wav \(firstPadRepeats)\n1 1 2 silence.wav 0\n2 1 1 silence.wav 0\n"
            .write(to: root.appendingPathComponent("keySound"), atomically: true, encoding: .utf8)
        // Real parser work keeps the loading screen observable without sleeping in app code.
        // Only the two theme-opening checks request this larger, silent fixture.
        let loadingLED = String(repeating: "delay 1\n", count: loadingLEDLines)
        try (loadingLED + "on 1 1 a 5\ndelay 1000\noff 1 1\n")
            .write(to: root.appendingPathComponent("keyLed/1 1 1 1"), atomically: true, encoding: .utf8)
        try "on 1 1\non 1 2\ndelay 60000\noff 1 1\noff 1 2\nchain 2\non 1 1\ndelay 60000\noff 1 1\n"
            .write(to: root.appendingPathComponent("autoPlay"), atomically: true, encoding: .utf8)
        try writeSilence(to: root.appendingPathComponent("sounds/silence.wav"))
    }

    /// The same pack as unipadUITests/Fixtures/PlaybackStop, which checks outside the release
    /// suite read from the shared library: one chain, three single-pad groups along the top row.
    /// The first pad repeats its sound for about 100 s, so a check that taps it and then leaves
    /// still exits while the sound is playing.
    static let playbackStopFiles = [
        "info": "title=Playback Stop Fixture\nproducerName=Test\nbuttonX=8\nbuttonY=8\nchain=1\n",
        "keySound": "1 1 1 a.wav 10000\n1 1 2 a.wav 3\n",
        "autoPlay": "on 1 1\noff 1 1\ndelay 10000\non 1 2\noff 1 2\ndelay 10000\non 1 3\noff 1 3\n",
    ]

    static func makePlaybackStopPack(at root: URL) throws {
        try FileManager.default.createDirectory(at: root.appendingPathComponent("sounds"), withIntermediateDirectories: true)
        for (name, contents) in playbackStopFiles {
            try contents.write(to: root.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        try writeSilence(to: root.appendingPathComponent("sounds/a.wav"))
    }

    /// 10 ms of silence, so fixture packs never make sound.
    private static func writeSilence(to url: URL) throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 480)!
        buffer.frameLength = 480
        for channel in 0..<Int(format.channelCount) {
            for frame in 0..<Int(buffer.frameLength) { buffer.floatChannelData![channel][frame] = 0 }
        }
        try file.write(from: buffer)
    }
}

/// Fail closed: an unexpected request fails the test instead of reaching a live server.
private final class ReleaseURLProtocol: URLProtocol, @unchecked Sendable {
    private let deliveryLock = NSLock()
    private var delivery: Task<Void, Never>?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            guard let url = request.url, let root = ReleaseTestSupport.root else {
                throw URLError(.badURL)
            }
            let zip = try Data(contentsOf: root.appendingPathComponent("ReleaseFixture.zip"))
            var status = 200
            let body: Data
            let contentType: String
            switch (url.host, url.path) {
            case ("release.invalid", "/pack.zip"):
                body = zip
                contentType = "application/zip"
            case ("release.invalid", "/missing.zip"):
                // A store entry whose file is gone from the server.
                status = 404
                body = Data()
                contentType = "text/html"
            default: throw URLError(.unsupportedURL)
            }
            if url.host == "release.invalid", url.path == "/pack.zip",
               UserDefaults.standard.bool(forKey: "UniPadReleaseSlowDownload") {
                deliverSlowly(body, url: url)
                return
            }
            if status == 404, UserDefaults.standard.bool(forKey: "UniPadReleaseLateFailure") {
                // Fails after the user has had time to leave the store.
                deliverLate(status: status, url: url)
                return
            }
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                           headerFields: ["Content-Type": contentType, "Content-Length": String(body.count)])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            if request.httpMethod != "HEAD" { client?.urlProtocol(self, didLoad: body) }
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }
    private func deliverLate(status: Int, url: URL) {
        deliveryLock.withLock {
            delivery = Task { [self] in
                do {
                    try await Task.sleep(for: .seconds(3))
                    try Task.checkCancellation()
                    let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                                   headerFields: ["Content-Type": "text/html", "Content-Length": "0"])!
                    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                    client?.urlProtocolDidFinishLoading(self)
                } catch { /* Cancellation must stop the answer. */ }
            }
        }
    }

    private func deliverSlowly(_ body: Data, url: URL) {
        let offset = request.value(forHTTPHeaderField: "Range")
            .flatMap { Int($0.dropFirst("bytes=".count).dropLast()) } ?? 0
        var headers = ["Content-Type": "application/zip", "Accept-Ranges": "bytes", "ETag": "\"fixture\"",
                       "Content-Length": String(body.count - offset),
                       "Content-Range": "bytes \(offset)-\(body.count - 1)/\(body.count)"]
        if offset == 0, UserDefaults.standard.bool(forKey: "UniPadReleaseUnknownSize") {
            // A server that does not say how big the file is.
            headers["Content-Length"] = nil
            headers["Content-Range"] = nil
        }
        let response = HTTPURLResponse(url: url, statusCode: offset > 0 ? 206 : 200,
                                       httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        deliveryLock.withLock {
            delivery = Task { [self] in
                do {
                    var position = offset
                    while position < body.count {
                        try await Task.sleep(for: .milliseconds(400))
                        try Task.checkCancellation()
                        let end = min(position + 128 * 1024, body.count)
                        client?.urlProtocol(self, didLoad: body.subdata(in: position..<end))
                        position = end
                        if offset == 0, position >= body.count / 2,
                           UserDefaults.standard.bool(forKey: "UniPadReleaseInterruptDownload") {
                            client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
                            return
                        }
                    }
                    client?.urlProtocolDidFinishLoading(self)
                } catch { /* Cancellation must stop delivering bytes. */ }
            }
        }
    }

    override func stopLoading() {
        deliveryLock.withLock { delivery?.cancel(); delivery = nil }
    }
}

nonisolated struct ReleaseStore: FirestoreServiceProtocol {
    func fetchStoreItems() async throws -> [FirestoreStoreItem] {
        (0..<40).map { index in
            FirestoreStoreItem(id: index == 0 ? "release-test" : "release-test-\(index)",
                               title: index == 0 ? "Downloaded Fixture" : index == 1 ? "Missing Fixture" : "Store Fixture \(index)",
                               producer: "Tests",
                               downloadURL: index == 1 ? "https://release.invalid/missing.zip" : "https://release.invalid/pack.zip",
                               fileSize: 0, downloadCount: 0, isLED: true, isAutoPlay: true, timestamp: nil)
        }
    }
    func fetchStoreItemCount() async throws -> Int { 40 }
    func incrementDownloadCount(for itemId: String) async throws {}
}
#endif
