import AVFoundation
import Foundation
import Testing
@testable import unipad

struct PackPreviewPlanTests {
    private func sound(_ name: String) -> Sound { Sound(file: URL(fileURLWithPath: "/\(name).wav"), loop: 0) }

    private func plan(_ elements: [AutoPlay.Element], silentChains: Set<Int> = []) -> PackPreviewPlan? {
        PackPreviewPlan(autoPlay: AutoPlay(elements: elements)) { pad, num in
            silentChains.contains(pad.chain) ? nil : sound("\(pad.chain)-\(pad.x)-\(pad.y)-\(num)")
        }
    }

    @Test func startsAtTheFirstPressWithASound() throws {
        let plan = try #require(plan([
            .on(x: 0, y: 0, currChain: 1, num: 0), .delay(delay: 4_000),
            .on(x: 0, y: 1, currChain: 0, num: 2), .delay(delay: 250),
            .off(x: 0, y: 1, currChain: 0),
        ], silentChains: [1]))
        #expect(plan.events.map(\.ms) == [0, 250])
        #expect(plan.files(in: 0..<1).map(\.lastPathComponent) == ["0-0-1-2.wav"])
    }

    @Test func aPackWithNothingToHearHasNoPlan() {
        #expect(PackPreviewPlan(autoPlay: nil) { _, _ in nil } == nil)
        #expect(plan([.on(x: 0, y: 0, currChain: 1, num: 0), .delay(delay: 10)], silentChains: [1]) == nil)
        #expect(plan([.chain(c: 1), .delay(delay: 10), .off(x: 0, y: 0, currChain: 0)]) == nil)
    }

    @Test func endsAtThirtySeconds() throws {
        let plan = try #require(plan([
            .on(x: 0, y: 0, currChain: 0, num: 0), .delay(delay: 29_999),
            .on(x: 0, y: 1, currChain: 0, num: 0), .delay(delay: 1),
            .on(x: 0, y: 2, currChain: 0, num: 0),
        ]))
        #expect(plan.events.map(\.ms) == [0, 29_999])
    }

    @Test func anEnormousDelayDoesNotOverflow() throws {
        let plan = try #require(plan([
            .on(x: 0, y: 0, currChain: 0, num: 0), .delay(delay: .max), .delay(delay: .max),
            .on(x: 0, y: 1, currChain: 0, num: 0),
        ]))
        #expect(plan.events.count == 1)
    }

    // MARK: - Reading

    private func buffer() -> AVAudioPCMBuffer {
        AVAudioPCMBuffer(pcmFormat: SoundEngine.storageFormat, frameCapacity: 1)!
    }

    private func threePresses() throws -> PackPreviewPlan {
        try #require(plan([
            .on(x: 0, y: 0, currChain: 0, num: 0), .delay(delay: 400),
            .on(x: 0, y: 1, currChain: 0, num: 0), .delay(delay: 5_000),
            .on(x: 0, y: 2, currChain: 0, num: 0),
        ]))
    }

    @Test func readsOnlyWhatIsSoonAndLetsGoOfTheRest() throws {
        var read: [String] = []
        let sounds = PackPreviewSounds(plan: try threePresses(), cost: { _ in 4 }, decode: {
            read.append($0.lastPathComponent)
            return buffer()
        })
        #expect(sounds.prepare(from: 0, reach: 500) { false }.count == 2)
        #expect(read == ["0-0-0-0.wav", "0-0-1-0.wav"])
        #expect(sounds.prepare(from: 500, reach: 5_000) { false }.keys.map(\.lastPathComponent) == ["0-0-2-0.wav"])
        #expect(sounds.heldBytes == 4)
    }

    @Test func aFileTooLargeIsNeverDecodedAndABrokenOneIsSkipped() throws {
        var read: [String] = []
        let sounds = PackPreviewSounds(plan: try threePresses(), byteLimit: 8, cost: {
            $0.lastPathComponent.hasPrefix("0-0-0") ? 9 : 4
        }, decode: {
            read.append($0.lastPathComponent)
            throw CocoaError(.fileReadCorruptFile)
        })
        #expect(sounds.prepare(from: 0, reach: 500) { false }.isEmpty)
        #expect(sounds.prepare(from: 0, reach: 500) { false }.isEmpty)
        #expect(read == ["0-0-1-0.wav"])
        #expect(sounds.heldBytes == 0)
    }

    @Test func holdsNoMoreThanTheLimit() throws {
        let sounds = PackPreviewSounds(plan: try threePresses(), byteLimit: 6, cost: { _ in 4 }, decode: { _ in buffer() })
        #expect(sounds.prepare(from: 0, reach: 500) { false }.count == 1)
        #expect(sounds.heldBytes == 4)
    }

    @Test func aCancelledReadDecodesNothingMore() throws {
        var decoded = 0
        let sounds = PackPreviewSounds(plan: try threePresses(), cost: { _ in 4 }, decode: { _ in
            decoded += 1
            return buffer()
        })
        _ = sounds.prepare(from: 0, reach: 500) { decoded == 1 }
        #expect(decoded == 1)
    }
}
