import Foundation
import os

nonisolated private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "UniPad", category: "UniPack")

nonisolated class UniPack: Equatable, Hashable {
    private var errors: [String] = []
    var errorDetail: String? {
        errors.isEmpty ? nil : errors.joined(separator: "\n")
    }
    var criticalError = false

    var id: String { fatalError("Subclasses must override id") }

    var title = ""
    /// The name shown for the pack in the list and its detail panel: its folder name when the info
    /// file gives no title, so packs without one can still be told apart.
    var displayTitle: String {
        title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? id : title
    }
    var producerName = ""
    var buttonX = 0
    var buttonY = 0
    var chain = 0
    var squareButton = true
    var website: String?

    /// The page the website button opens. `website` is kept as written; empty means none, a page
    /// written without a scheme (`unipad.io`) is opened over HTTPS, and only HTTP(S) pages are opened.
    var websiteURL: URL? { Self.websiteURL(website) }

    static func websiteURL(_ website: String?) -> URL? {
        guard let written = website?.trimmingCharacters(in: .whitespacesAndNewlines), !written.isEmpty,
              let url = URL(string: written) else { return nil }
        guard let scheme = url.scheme?.lowercased() else {
            return URL(string: "https://" + written).flatMap { $0.host == nil ? nil : $0 }
        }
        return (scheme == "http" || scheme == "https") && url.host != nil ? url : nil
    }

    var soundCount = 0
    var ledTableCount = 0

    // 3D tables: [chain][x][y], each cell is a circular queue (Deque).
    // Rotated (soundPush/ledPush) from the AutoPlay runner thread and read from the main thread
    // and the LED queue at the same time; the copy-on-write arrays are not safe for that, so every
    // access below goes through tableLock. Parsing (which assigns them) runs before play starts.
    let tableLock = NSLock()
    var soundTable: [[[Deque<Sound>?]]]?
    var ledAnimationTable: [[[Deque<LedAnimation>?]]]?
    var autoPlayTable: AutoPlay?

    var keyLedExist: Bool { false }
    var autoPlayExist: Bool { false }

    func lastModified() -> TimeInterval { fatalError("Subclasses must override") }

    var detailLoaded = false
    @discardableResult
    func loadInfo() -> UniPack { fatalError("Subclasses must override") }
    func loadDetail() -> UniPack { fatalError("Subclasses must override") }

    func loadDetailWithProgress(onPhase: (String, Int, Int) -> Void) -> UniPack {
        return loadDetail()
    }

    /// Reads a pack's detail without touching the pack, so it can run on another thread while the
    /// pack stays in use where it lives. Runs once.
    typealias DetailRead = (_ onPhase: (String, Int, Int) -> Void) -> UniPackDetail

    /// Nil when there is nothing to read: the detail is already in, or the pack cannot be read.
    func makeDetailRead() -> DetailRead? { nil }

    /// Takes a finished read in one step, on the thread the pack is used from, so that nothing
    /// there sees half a detail. A pack that already has its detail keeps it.
    func applyDetail(_ detail: UniPackDetail) {
        guard !detailLoaded else { return }
        soundTable = detail.soundTable
        soundCount = detail.soundCount
        ledAnimationTable = detail.ledAnimationTable
        ledTableCount = detail.ledTableCount
        autoPlayTable = detail.autoPlayTable
        errors.append(contentsOf: detail.errors)
        criticalError = criticalError || detail.criticalError
        detailLoaded = true
    }

    /// Everything the detail parsers left in this pack, as the value a detail read hands on.
    var parsedDetail: UniPackDetail {
        UniPackDetail(
            soundTable: soundTable,
            soundCount: soundCount,
            ledAnimationTable: ledAnimationTable,
            ledTableCount: ledTableCount,
            autoPlayTable: autoPlayTable,
            errors: errors,
            criticalError: criticalError
        )
    }

    func checkFile() { fatalError("Subclasses must override") }
    /// Throws when the pack's files could not be removed.
    func delete() throws { fatalError("Subclasses must override") }
    func getPathString() -> String { fatalError("Subclasses must override") }
    func getByteSize() -> Int64 { fatalError("Subclasses must override") }

    private(set) var loaded = false
    @discardableResult
    func load() -> UniPack {
        if !loaded {
            checkFile()
        }
        loadInfo()
        loaded = true
        return self
    }

    // MARK: - Circular Queue Operations

    func soundGet(c: Int, x: Int, y: Int) -> Sound? {
        tableLock.lock()
        defer { tableLock.unlock() }
        guard let sounds = soundTable?[safe: c]?[safe: x]?[safe: y] ?? nil else { return nil }
        return sounds.first
    }

    /// The sound of the pad's press number `num` from the first, wherever presses have turned its queue to.
    func soundGet(c: Int, x: Int, y: Int, num: Int) -> Sound? {
        tableLock.lock()
        defer { tableLock.unlock() }
        guard let sounds = soundTable?[safe: c]?[safe: x]?[safe: y] ?? nil else { return nil }
        guard !sounds.isEmpty else { return nil }
        let targetNum = num % sounds.count
        return sounds.first { $0.num == targetNum }
    }

    func soundPush(c: Int, x: Int, y: Int) {
        tableLock.lock()
        defer { tableLock.unlock() }
        guard var sounds = soundTable?[safe: c]?[safe: x]?[safe: y] ?? nil else { return }
        guard !sounds.isEmpty else { return }
        let item = sounds.removeFirst()
        sounds.append(item)
        soundTable?[c][x][y] = sounds
    }

    func soundPush(c: Int, x: Int, y: Int, num: Int) {
        tableLock.lock()
        defer { tableLock.unlock() }
        guard var sounds = soundTable?[safe: c]?[safe: x]?[safe: y] ?? nil else { return }
        guard !sounds.isEmpty else { return }
        let targetNum = num % sounds.count
        guard sounds.first?.num != targetNum else { return }
        // Bounded by the queue length: an element with targetNum is expected, but a queue that
        // lacks it must not spin the runner thread forever.
        for _ in 0..<sounds.count {
            let item = sounds.removeFirst()
            sounds.append(item)
            if sounds.first?.num == targetNum { break }
        }
        soundTable?[c][x][y] = sounds
    }

    func ledGet(c: Int, x: Int, y: Int) -> LedAnimation? {
        tableLock.lock()
        defer { tableLock.unlock() }
        guard let leds = ledAnimationTable?[safe: c]?[safe: x]?[safe: y] ?? nil else { return nil }
        return leds.first
    }

    func ledPush(c: Int, x: Int, y: Int) {
        tableLock.lock()
        defer { tableLock.unlock() }
        guard var leds = ledAnimationTable?[safe: c]?[safe: x]?[safe: y] ?? nil else { return }
        guard !leds.isEmpty else { return }
        let item = leds.removeFirst()
        leds.append(item)
        ledAnimationTable?[c][x][y] = leds
    }

    func ledPush(c: Int, x: Int, y: Int, num: Int) {
        tableLock.lock()
        defer { tableLock.unlock() }
        guard var leds = ledAnimationTable?[safe: c]?[safe: x]?[safe: y] ?? nil else { return }
        guard !leds.isEmpty else { return }
        let targetNum = num % leds.count
        guard leds.first?.num != targetNum else { return }
        for _ in 0..<leds.count {
            let item = leds.removeFirst()
            leds.append(item)
            if leds.first?.num == targetNum { break }
        }
        ledAnimationTable?[c][x][y] = leds
    }

    // MARK: - Error Management

    func addErr(_ content: String) {
        errors.append(content)
        logger.error("\(content)")
    }

    func infoString() -> String {
        let sizeMB = String(format: "%.2f", Double(getByteSize()) / 1_048_576.0)
        return """
        Title : \(title)
        Producer : \(producerName)
        Pad Size : \(buttonX) x \(buttonY)
        Chain : \(chain)
        File Size : \(sizeMB) MB
        """
    }

    static func == (lhs: UniPack, rhs: UniPack) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    var description: String { "UniPack(id=\(id))" }
}

// MARK: - Detail

/// What reading a pack's detail (keySound, keyLed, autoPlay) produces, kept apart from the pack
/// until the pack takes it with `applyDetail`.
nonisolated struct UniPackDetail: Sendable {
    var soundTable: [[[Deque<Sound>?]]]?
    var soundCount = 0
    var ledAnimationTable: [[[Deque<LedAnimation>?]]]?
    var ledTableCount = 0
    var autoPlayTable: AutoPlay?
    var errors: [String] = []
    var criticalError = false
}

// MARK: - Deque (value-type circular queue backed by Array)

nonisolated struct Deque<Element>: Sequence {
    private var storage: [Element] = []

    var isEmpty: Bool { storage.isEmpty }
    var count: Int { storage.count }
    var first: Element? { storage.first }

    subscript(index: Int) -> Element {
        get { storage[index] }
        set { storage[index] = newValue }
    }

    mutating func append(_ element: Element) {
        storage.append(element)
    }

    @discardableResult
    mutating func removeFirst() -> Element {
        storage.removeFirst()
    }

    func makeIterator() -> IndexingIterator<[Element]> {
        storage.makeIterator()
    }
}

// MARK: - Safe Array Subscript

nonisolated extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
