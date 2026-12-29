import Foundation
import os
import CoreFoundation

nonisolated private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "UniPad", category: "UniPackFolder")

nonisolated class UniPackFolder: UniPack {
    private let rootFolder: URL
    /// False only for the read that checks a save before it is closed.
    private let undoesInterruptedSave: Bool

    private(set) var infoFile: URL?
    private(set) var soundsDir: URL?
    private(set) var keySoundFile: URL?
    private var keyLedDir: URL?
    private(set) var autoPlayFile: URL?

    override var id: String { rootFolder.lastPathComponent }
    override var keyLedExist: Bool { keyLedDir != nil }
    override var autoPlayExist: Bool { autoPlayFile != nil }

    init(rootFolder: URL, undoesInterruptedSave: Bool = true) {
        self.rootFolder = rootFolder
        self.undoesInterruptedSave = undoesInterruptedSave
    }

    var grid: PackGrid { PackGrid(chains: chain, rows: buttonX, columns: buttonY) }

    /// A pack to parse `source`'s detail into. It holds the files and the grid the parsers read and
    /// shares nothing else with `source`, so parsing it leaves `source` untouched.
    private init(parsingDetailOf source: UniPackFolder) {
        rootFolder = source.rootFolder
        undoesInterruptedSave = source.undoesInterruptedSave
        super.init()
        soundsDir = source.soundsDir
        keySoundFile = source.keySoundFile
        keyLedDir = source.keyLedDir
        autoPlayFile = source.autoPlayFile
        buttonX = source.buttonX
        buttonY = source.buttonY
        chain = source.chain
    }

    override func lastModified() -> TimeInterval {
        Self.innerFileLastModified(rootFolder)
    }

    @discardableResult
    override func loadInfo() -> UniPack {
        if !criticalError {
            parseInfo()
        }
        return self
    }

    @discardableResult
    override func loadDetail() -> UniPack {
        return loadDetailWithProgress { _, _, _ in }
    }

    @discardableResult
    override func loadDetailWithProgress(onPhase: (String, Int, Int) -> Void) -> UniPack {
        if let read = makeDetailRead() {
            applyDetail(read(onPhase))
        }
        return self
    }

    override func makeDetailRead() -> DetailRead? {
        guard !criticalError && !detailLoaded else { return nil }
        let scratch = UniPackFolder(parsingDetailOf: self)
        return { onPhase in
            let totalPhases = 3
            onPhase("keySound", 0, totalPhases)
            scratch.parseKeySound()
            onPhase("keyLed", 1, totalPhases)
            scratch.parseKeyLed()
            onPhase("autoPlay", 2, totalPhases)
            scratch.parseAutoPlay()
            return scratch.parsedDetail
        }
    }

    /// Reads what the pack editor changes, leaving the lights out.
    func loadSoundsAndAutoPlay() {
        guard !criticalError else { return }
        parseKeySound()
        parseAutoPlay()
    }

    override func checkFile() {
        if undoesInterruptedSave { PackFilesTransaction.recoverQuietly(rootFolder) }
        let fm = FileManager.default
        logger.info("checkFile: rootFolder=\(self.rootFolder.path)")
        guard let contents = try? fm.contentsOfDirectory(at: rootFolder, includingPropertiesForKeys: nil) else {
            addErr("Cannot read directory contents")
            criticalError = true
            return
        }

        logger.info("checkFile: found \(contents.count) items in directory")
        for item in contents {
            let name = item.lastPathComponent.lowercased()
            let isDir = item.hasDirectoryPath
            logger.debug("checkFile: item=\(item.lastPathComponent), lowercased=\(name), isDir=\(isDir)")
            switch name {
            case "info":
                infoFile = item.isFileURL && !isDir ? item : nil
            case "sounds":
                soundsDir = isDir ? item : nil
            case "keysound":
                keySoundFile = item.isFileURL && !isDir ? item : nil
            case "keyled":
                keyLedDir = isDir ? item : nil
            case "autoplay":
                autoPlayFile = item.isFileURL && !isDir ? item : nil
            default:
                break
            }
        }

        logger.info("checkFile: info=\(self.infoFile != nil), keySound=\(self.keySoundFile != nil), sounds=\(self.soundsDir != nil), keyLed=\(self.keyLedDir != nil), autoPlay=\(self.autoPlayFile != nil)")

        if infoFile == nil { addErr("info doesn't exist") }
        if keySoundFile == nil { addErr("keySound doesn't exist") }
        if infoFile == nil && keySoundFile == nil { addErr("It does not seem to be UniPack.") }
        if infoFile == nil || keySoundFile == nil {
            criticalError = true
        }
    }

    override func delete() throws {
        try FileManager.default.removeItem(at: rootFolder)
    }

    override func getPathString() -> String {
        rootFolder.path
    }

    override func getByteSize() -> Int64 {
        Self.folderSize(rootFolder)
    }

    override var description: String { "UniPackFolder(folderName=\(rootFolder.lastPathComponent))" }

    // MARK: - Info Parsing

    private func parseInfo() {
        // Every branch falls through to the validation below: an unreadable info used to return
        // early with chain == 0 and criticalError == false, and PlayViewModel then formed the
        // range 0...(-1) and trapped.
        var hasButtonX = false
        var hasButtonY = false
        if let infoFile {
            guard let data = Self.readTextFile(infoFile) else {
                addErr("info : file could not be decoded")
                criticalError = true
                return
            }

            // A key written twice keeps its last value, so only that value is read (I-11).
            var values: [String: String] = [:]
            for rawLine in Self.lines(of: data) {
                let s = rawLine.trimmingCharacters(in: Self.lineTrim)
                // A line without "=" is skipped without a warning, as on the web (info.mdx).
                guard let separator = s.firstIndex(of: "=") else { continue }
                let key = s[..<separator].trimmingCharacters(in: .whitespacesAndNewlines)
                values[key] = s[s.index(after: separator)...].trimmingCharacters(in: .whitespacesAndNewlines)
            }

            title = values["title"] ?? title
            producerName = values["producerName"] ?? producerName
            if let value = values["buttonX"] { buttonX = gridSize("buttonX", value); hasButtonX = true }
            if let value = values["buttonY"] { buttonY = gridSize("buttonY", value); hasButtonY = true }
            if let value = values["chain"] { chain = Int(value) ?? 0 }
            if let value = values["squareButton"] { squareButton = value == "true" }
            website = values["website"] ?? website
        }

        if title.isEmpty { addErr("info : title was missing") }
        if producerName.isEmpty { addErr("info : producerName was missing") }
        if buttonX == 0 { addErr("info : buttonX was missing") }
        if buttonY == 0 { addErr("info : buttonY was missing") }
        // Without the key the pack has no pads to play; info.mdx marks both as required. A written 0
        // only warns.
        if !hasButtonX || !hasButtonY { criticalError = true }
        if chain == 0 { addErr("info : chain was missing") }
        if !(1...24).contains(chain) {
            addErr("info : chain out of range")
            criticalError = true
        }
        // The grid sizes feed Array(repeating:count:) in loadDetail and PlayViewModel; a negative
        // value trapped and a huge one allocated chain * x * y cells. 0 stays a soft error as before.
        if !(0...Self.maxGridSize).contains(buttonX) || !(0...Self.maxGridSize).contains(buttonY) {
            addErr("info : buttonX/buttonY out of range")
            criticalError = true
        }
    }

    /// A grid size that is not an integer (`buttonX=abc`) refuses the pack (info.mdx); reading it as
    /// 0 opened a pack with no pads.
    private func gridSize(_ key: String, _ value: String) -> Int {
        guard let size = Int(value) else {
            addErr("info : \(key) is not a number")
            criticalError = true
            return 0
        }
        return size
    }

    private static let maxGridSize = 64

    // MARK: - KeySound Parsing

    private func parseKeySound() {
        guard let keySoundFile else {
            logger.warning("parseKeySound: keySoundFile is nil")
            return
        }
        var table = Array(repeating: Array(repeating: [Deque<Sound>?](repeating: nil, count: buttonY), count: buttonX), count: chain)
        soundTable = table
        soundCount = 0

        guard let data = Self.readTextFile(keySoundFile) else {
            // Android (UniPackFolder.kt) treats an unreadable keySound as critical; returning
            // silently opened a pack with zero sounds and no message.
            logger.error("parseKeySound: failed to read keySoundFile at \(keySoundFile.path)")
            addErr("keySound : file could not be read")
            criticalError = true
            return
        }
        logger.info("parseKeySound: parsing file at \(keySoundFile.path)")
        let soundFinder = PackFileFinder()

        for rawLine in Self.lines(of: data) {
            let line: KeySoundLine.Mapped
            switch KeySoundLine.read(rawLine, grid: grid) {
            case .skipped: continue
            case .badFormat:
                addErr("keySound : [\(PackLineRules.trimmed(rawLine))] format is incorrect")
                continue
            case .mapped(let mapped): line = mapped
            }
            let s = PackLineRules.trimmed(rawLine)
            // Reported before the other fields, as on Android and the web, so a line skipped for one of
            // them still reports its wormhole.
            if line.wormholeMoved { addErr("keySound : [\(s)] wormhole is incorrect") }
            if let wrong = line.wrongPlace {
                addErr("keySound : [\(s)] \(wrong) is incorrect"); continue
            }
            let (c, x, y) = (line.chain, line.x, line.y)

            guard let soundsDir else {
                addErr("keySound : [\(s)] sounds directory not found"); continue
            }

            guard let soundFile = soundFinder.file(line.name, in: soundsDir) else {
                addErr("keySound : [\(s)] sound was not found"); continue
            }

            var sound = Sound(file: soundFile, loop: line.loop, wormhole: line.wormhole)

            if table[c][x][y] == nil {
                table[c][x][y] = Deque()
            }
            sound.num = table[c][x][y]?.count ?? 0
            table[c][x][y]?.append(sound)
            soundCount += 1
        }

        soundTable = table
    }

    // MARK: - KeyLed Parsing

    private func parseKeyLed() {
        guard let keyLedDir else { return }
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: keyLedDir, includingPropertiesForKeys: nil) else { return }

        var table = Array(repeating: Array(repeating: [Deque<LedAnimation>?](repeating: nil, count: buttonY), count: buttonX), count: chain)
        ledAnimationTable = table
        ledTableCount = 0

        let sortedFiles = files
            .filter { !$0.hasDirectoryPath }
            .map { (key: Self.keyLedOrderKey($0.lastPathComponent), file: $0) }
            .sorted { $0.key.lexicographicallyPrecedes($1.key) }
            .map(\.file)

        for file in sortedFiles {
            let fileName = file.lastPathComponent.trimmingCharacters(in: .whitespaces)
            let split1 = fileName.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            guard split1.count > 2 else { continue }

            guard let c = Self.packInt(split1[0]).map({ $0 - 1 }),
                  let x = Self.packInt(split1[1]).map({ $0 - 1 }),
                  let y = Self.packInt(split1[2]).map({ $0 - 1 }) else {
                addErr("keyLed : [\(fileName)] format is incorrect"); continue
            }

            var loop = 1
            if split1.count >= 4 {
                guard let loopRaw = Self.packInt(split1[3]) else {
                    addErr("keyLed : [\(fileName)] format is incorrect"); continue
                }
                loop = loopRaw
            }

            guard (0..<chain).contains(c) else {
                addErr("keyLed : [\(fileName)] chain is incorrect"); continue
            }
            guard (0..<buttonX).contains(x) else {
                addErr("keyLed : [\(fileName)] x is incorrect"); continue
            }
            guard (0..<buttonY).contains(y) else {
                addErr("keyLed : [\(fileName)] y is incorrect"); continue
            }
            guard loop >= 0 else {
                addErr("keyLed : [\(fileName)] loop is incorrect"); continue
            }

            guard let data = Self.readTextFile(file) else { continue }
            var ledList: [LedAnimation.LedEvent] = []

            for rawLine in Self.lines(of: data) {
                let s = rawLine.trimmingCharacters(in: Self.lineTrim)
                if s.isEmpty { continue }

                let split2 = s.split(whereSeparator: { $0.isWhitespace }).map(String.init)
                guard let option = split2.first else { continue }
                guard split2.count >= 2 else {
                    addErr("keyLed : [\(fileName)].[\(s)] format is incorrect"); continue
                }

                switch option {
                case "on", "o":
                    let xToken = split2[1]
                    var ledX: Int
                    var ledY: Int
                    var colorToken: String?
                    var autoToken: String?
                    var velToken: String?

                    if xToken == "*" || xToken == "mc" {
                        guard (4...5).contains(split2.count), let py = Self.packInt(split2[2]) else {
                            addErr("keyLed : [\(fileName)].[\(s)] format is incorrect"); continue
                        }
                        // Round LEDs are 1...32; index 32 is reserved for the logo token.
                        guard (1...32).contains(py) else { continue }
                        ledX = -1
                        ledY = py - 1
                        if split2.count == 4 { colorToken = split2[3] }
                        else if split2.count == 5 { autoToken = split2[3]; velToken = split2[4]; colorToken = split2[3] }
                    } else if xToken == "l" {
                        guard (3...5).contains(split2.count) else {
                            addErr("keyLed : [\(fileName)].[\(s)] format is incorrect"); continue
                        }
                        ledX = -1
                        ledY = 32
                        if split2.count == 3 {
                            colorToken = split2[2]
                        } else if split2.count == 4 {
                            if split2[2] == "auto" || split2[2] == "a" {
                                autoToken = split2[2]
                                velToken = split2[3]
                            } else {
                                colorToken = split2[3]
                            }
                        } else if split2.count == 5 {
                            autoToken = split2[3]
                            velToken = split2[4]
                            colorToken = split2[3]
                        }
                    } else {
                        guard (4...5).contains(split2.count), let px = Self.packInt(xToken), let py = Self.packInt(split2[2]) else {
                            addErr("keyLed : [\(fileName)].[\(s)] format is incorrect"); continue
                        }
                        ledX = px - 1
                        ledY = py - 1
                        if split2.count == 4 { colorToken = split2[3] }
                        else if split2.count == 5 { autoToken = split2[3]; velToken = split2[4]; colorToken = split2[3] }
                    }

                    var ledColor = -1
                    var ledVelocity = 4

                    // Once a velocity is supplied it must parse; never fall back to color-only.
                    if let vStr = velToken {
                        guard let velocity = Self.packInt(vStr) else {
                            addErr("keyLed : [\(fileName)].[\(s)] format is incorrect"); continue
                        }
                        ledVelocity = velocity
                    }

                    if let auto = autoToken, auto == "auto" || auto == "a" {
                        // A bad palette index must not be reinterpreted as the short hex color a.
                        guard (0..<LaunchpadColor.argb.count).contains(ledVelocity) else {
                            addErr("keyLed : [\(fileName)].[\(s)] format is incorrect"); continue
                        }
                        ledColor = Int(LaunchpadColor.colorFromCode(ledVelocity))
                    } else if let cStr = colorToken, let hexVal = Self.hexColor(cStr) {
                        ledColor = hexVal | 0xFF000000
                    } else {
                        addErr("keyLed : [\(fileName)].[\(s)] format is incorrect")
                        continue
                    }

                    ledList.append(.on(x: ledX, y: ledY, color: ledColor, velocity: ledVelocity))

                case "off", "f":
                    let xToken = split2[1]
                    var ledX: Int
                    var ledY: Int

                    if xToken == "*" || xToken == "mc" {
                        guard split2.count >= 3, let py = Self.packInt(split2[2]) else {
                            addErr("keyLed : [\(fileName)].[\(s)] format is incorrect"); continue
                        }
                        guard (1...32).contains(py) else { continue }
                        ledX = -1
                        ledY = py - 1
                    } else if xToken == "l" {
                        ledX = -1
                        ledY = 32
                    } else {
                        guard split2.count >= 3, let px = Self.packInt(xToken), let py = Self.packInt(split2[2]) else {
                            addErr("keyLed : [\(fileName)].[\(s)] format is incorrect"); continue
                        }
                        ledX = px - 1
                        ledY = py - 1
                    }

                    ledList.append(.off(x: ledX, y: ledY))

                case "delay", "d":
                    guard let delayValue = Self.packInt(split2[1]) else {
                        addErr("keyLed : [\(fileName)].[\(s)] format is incorrect"); continue
                    }
                    ledList.append(.delay(delay: delayValue))

                case "chain", "c":
                    guard let chainValue = Self.packInt(split2[1]) else {
                        addErr("keyLed : [\(fileName)].[\(s)] format is incorrect"); continue
                    }
                    ledList.append(.chain(chain: chainValue - 1))

                default:
                    addErr("keyLed : [\(fileName)].[\(s)] format is incorrect")
                }
            }

            if table[c][x][y] == nil {
                table[c][x][y] = Deque()
            }
            let animation = LedAnimation(
                ledEvents: ledList,
                loop: loop,
                num: table[c][x][y]?.count ?? 0
            )
            table[c][x][y]?.append(animation)
            ledTableCount += 1
        }

        ledAnimationTable = table
    }

    // MARK: - AutoPlay Parsing

    private func parseAutoPlay() {
        guard let autoPlayFile else { return }
        guard let data = Self.readTextFile(autoPlayFile) else { return }

        var timeline = AutoPlayTimeline(grid: grid) { [self] c, x, y, turn in
            soundGet(c: c, x: x, y: y, num: turn)?.wormhole ?? Sound.noWormhole
        }
        for rawLine in Self.lines(of: data) {
            let line = AutoPlayLine.read(rawLine, grid: grid)
            if case .bad(let what) = line { addErr("autoPlay : [\(PackLineRules.trimmed(rawLine))] \(what) is incorrect") }
            timeline.add(line)
        }
        timeline.finish()
        autoPlayTable = timeline.autoPlay
    }

    // MARK: - Utility

    private static func packInt(_ token: String?) -> Int? { PackLineRules.int(token) }

    /// Where a keyLed file goes in its pad's queue, the order Android and the web use: the name composed
    /// (NFC), lower-cased, as UTF-16 code units. Names in composed and decomposed form then sort alike,
    /// and characters past U+FFFF sort by their surrogates rather than by code point, as `<` would.
    /// Files with equal keys keep the order the folder listed them in.
    private static func keyLedOrderKey(_ fileName: String) -> [UInt16] {
        Array(fileName.precomposedStringWithCanonicalMapping.lowercased().utf16)
    }

    private static func folderSize(_ url: URL) -> Int64 {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }

        if isDir.boolValue {
            guard let children = try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
            return children.reduce(0) { $0 + folderSize($1) }
        } else {
            let attrs = try? fm.attributesOfItem(atPath: url.path)
            return Int64(attrs?[.size] as? UInt64 ?? 0)
        }
    }

    private static func innerFileLastModified(_ url: URL) -> TimeInterval {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }

        if isDir.boolValue {
            guard let children = try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: [.contentModificationDateKey]) else { return 0 }
            return children.reduce(0) { max($0, innerFileLastModified($1)) }
        } else {
            let attrs = try? fm.attributesOfItem(atPath: url.path)
            return (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        }
    }

    /// Nil only when the file cannot be read.
    private static func readTextFile(_ url: URL) -> String? {
        (try? Data(contentsOf: url)).map(PackText.decode)
    }

    /// A line ends at LF, CRLF or a lone CR (T-05). The other Unicode line breaks (VT, FF, NEL,
    /// U+2028, U+2029) stay inside the line, as Android's and the web's line readers leave them.
    private static func lines(of text: String) -> [Substring] {
        text.split(omittingEmptySubsequences: false) { $0 == "\n" || $0 == "\r" || $0 == "\r\n" }
    }

    /// Trimmed from both ends of every line. U+FEFF is included: two files joined into one leave a
    /// byte order mark at the start of a line, and Android and the web read that line.
    private static let lineTrim = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}"))

    /// Accepts one to six unsigned ASCII hexadecimal digits (E-02); rejects signs and other characters.
    private static func hexColor(_ token: String) -> Int? {
        let digits = token.utf8
        guard (1...6).contains(digits.count),
              digits.allSatisfy({ (0x30...0x39).contains($0) || (0x41...0x46).contains($0) || (0x61...0x66).contains($0) })
        else { return nil }
        return Int(token, radix: 16)
    }
}
