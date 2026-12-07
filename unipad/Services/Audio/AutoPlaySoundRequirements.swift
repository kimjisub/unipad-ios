import Foundation

/// The parsed timeline already fixes each press's chain and sound ordinal, including derived
/// chain moves. A missing mapping is normal silence. Unknown structure falls back to the whole pack.
nonisolated enum AutoPlaySoundRequirements {
    static func collect(_ pack: UniPack) -> Set<String>? {
        guard let timeline = pack.autoPlayTable else { return nil }
        var identities: Set<String> = []
        for element in timeline.elements {
            guard case .on(let x, let y, let c, let num) = element else { continue }
            guard c >= 0, c < pack.chain, x >= 0, x < pack.buttonX,
                  y >= 0, y < pack.buttonY, num >= 0 else { return nil }
            if let sound = pack.soundGet(c: c, x: x, y: y, num: num) {
                identities.insert(sound.file.standardizedFileURL.path)
            }
        }
        return identities
    }
}
