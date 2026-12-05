#if canImport(UIKit)
import Foundation
import Testing
@testable import unipad

struct AutoPlaySoundRequirementsTests {
    @Test func parsedOrdinalsAndChainsSelectOnlyTheSoundsTheSongUses() {
        let a = URL(fileURLWithPath: "/sounds/a.wav"), b = URL(fileURLWithPath: "/sounds/b.wav")
        let unused = URL(fileURLWithPath: "/sounds/unused.wav")
        let pack = OnePadPack(chains: [
            [Sound(file: a, loop: 0), Sound(file: unused, loop: 0), Sound(file: b, loop: 0)],
            [Sound(file: a, loop: 0)]
        ])
        pack.autoPlayTable = AutoPlay(elements: [
            .on(x: 0, y: 0, currChain: 0, num: 2), .delay(delay: 100),
            .off(x: 0, y: 0, currChain: 0), .chain(c: 1),
            .on(x: 0, y: 0, currChain: 1, num: 0), .on(x: 0, y: 0, currChain: 0, num: 0)
        ])
        // Human presses can turn the live queue without changing the parsed song's ordinals.
        pack.soundPush(c: 0, x: 0, y: 0)
        #expect(AutoPlaySoundRequirements.collect(pack) == [a.path, b.path])
    }

    @Test func unmappedPressIsNormalSilenceAndUnknownStructureUsesTheFallback() {
        let pack = OnePadPack(chains: [[]])
        pack.autoPlayTable = AutoPlay(elements: [.on(x: 0, y: 0, currChain: 0, num: 0)])
        #expect(AutoPlaySoundRequirements.collect(pack) == [])
        pack.autoPlayTable = AutoPlay(elements: [.on(x: 0, y: 0, currChain: 3, num: 0)])
        #expect(AutoPlaySoundRequirements.collect(pack) == nil)
        pack.autoPlayTable = nil
        #expect(AutoPlaySoundRequirements.collect(pack) == nil)
    }
}
#endif
