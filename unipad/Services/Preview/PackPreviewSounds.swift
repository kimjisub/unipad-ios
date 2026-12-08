import AVFoundation

/// The decoded sounds a preview holds. Only `PackPreviewReader`'s queue touches it, so it crosses to that
/// queue unchecked.
///
/// The sounds of the first half second are read before anything plays; the rest are read up to five
/// seconds ahead and let go once nothing within that reach needs them. A sound that cannot be read,
/// or that does not fit beside what is still needed, is skipped: the rest of the preview goes on.
nonisolated final class PackPreviewSounds: @unchecked Sendable {
    static let firstMs: Int64 = 500
    static let aheadMs: Int64 = 5_000
    static let byteLimit = 10 * 1_024 * 1_024

    typealias Decode = (URL) throws -> AVAudioPCMBuffer

    private let plan: PackPreviewPlan
    private let byteLimit: Int
    private let cost: (URL) -> Int?
    private let decode: Decode
    private var held: [URL: (buffer: AVAudioPCMBuffer, bytes: Int)] = [:]
    private var skipped = Set<URL>()
    private(set) var heldBytes = 0

    init(
        plan: PackPreviewPlan,
        byteLimit: Int = PackPreviewSounds.byteLimit,
        cost: @escaping (URL) -> Int? = PackPreviewSounds.cost,
        decode: @escaping Decode = PackPreviewSounds.decode
    ) {
        self.plan = plan
        self.byteLimit = byteLimit
        self.cost = cost
        self.decode = decode
    }

    /// Reads what the next stretch from `ms` needs. `isCancelled` is asked before each file, so a
    /// preview that ended reads at most the file it was on.
    func prepare(from ms: Int64, reach: Int64, isCancelled: () -> Bool) -> [URL: AVAudioPCMBuffer] {
        let needed = plan.files(in: ms..<(ms + reach))
        let neededSet = Set(needed)
        for (file, entry) in held where !neededSet.contains(file) {
            held[file] = nil
            heldBytes -= entry.bytes
        }
        for file in needed where held[file] == nil && !skipped.contains(file) {
            if isCancelled() { break }
            // Judged before decoding, so a file too large to hold is never decoded.
            guard let bytes = cost(file), bytes <= byteLimit else {
                skipped.insert(file)
                continue
            }
            guard bytes <= byteLimit - heldBytes else { continue }
            guard let buffer = try? decode(file) else {
                skipped.insert(file)
                continue
            }
            held[file] = (buffer, bytes)
            heldBytes += bytes
        }
        return held.mapValues(\.buffer)
    }

    /// The bytes the file takes once decoded, from its structure. Nil for a file play refuses too.
    static func cost(_ file: URL) -> Int? {
        guard let facts = AudioFileInspection.inspect(url: file).facts else { return nil }
        let cost = AudioAdmission.cost(facts)
        guard cost.exclusion == nil else { return nil }
        return cost.cost * MemoryLayout<Float>.size
    }

    static func decode(_ file: URL) throws -> AVAudioPCMBuffer {
        guard let facts = AudioFileInspection.inspect(url: file).facts else { throw SoundEngine.SoundEngineError.conversionFailed }
        return try SoundEngine.decode(file, facts: facts)
    }
}
