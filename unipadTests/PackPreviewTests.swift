import AVFoundation
import Foundation
import Testing
@testable import unipad

/// A preview that ended must stay silent, whatever was still being read for it.
@MainActor
struct PackPreviewTests {
    private final class Output: PackPreviewOutput {
        var played: [PackPreviewPlan.Pad] = []
        var closed = false
        var isSounding = false
        func open() async -> Bool { !closed }
        func play(_ buffer: AVAudioPCMBuffer, pad: PackPreviewPlan.Pad, repeats: SoundRepeat) {
            if !closed { played.append(pad) }
        }
        func release(x: Int, y: Int) {}
        func close() { closed = true }
    }

    private final class Pack: UniPack {
        private let path: String
        init(_ path: String, presses: Int = 1) {
            self.path = path
            super.init()
            let sound = Sound(file: URL(fileURLWithPath: "/\(path).wav"), loop: 0)
            var sounds = Deque<Sound>()
            sounds.append(sound)
            soundTable = [[[sounds]]]
            autoPlayTable = AutoPlay(elements: (0..<presses).map { _ in .on(x: 0, y: 0, currChain: 0, num: 0) })
        }
        override var id: String { path }
        override func getPathString() -> String { path }
        override var autoPlayExist: Bool { true }
    }

    private final class Gate {
        private var waiting: [CheckedContinuation<Void, Never>] = []
        private(set) var arrived = 0
        func wait() async {
            arrived += 1
            await withCheckedContinuation { waiting.append($0) }
        }
        func open() {
            waiting.forEach { $0.resume() }
            waiting = []
        }
    }

    private final class Outputs {
        var all: [Output] = []
    }

    private func preview(_ outputs: Outputs, mayStart: Bool = true) -> PackPreview {
        PackPreview(
            makeOutput: {
                let output = Output()
                outputs.all.append(output)
                return output
            },
            makeSounds: { plan in
                PackPreviewSounds(plan: plan, cost: { _ in 4 }, decode: { _ in
                    AVAudioPCMBuffer(pcmFormat: SoundEngine.storageFormat, frameCapacity: 1)!
                })
            },
            mayStartByItself: { mayStart }
        )
    }

    private func until(_ condition: () -> Bool) async throws {
        for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        #expect(condition())
    }

    @Test func choosingAPackPlaysItAndEnds() async throws {
        let outputs = Outputs()
        let preview = preview(outputs)
        preview.selected(Pack("a")) {}
        #expect(preview.listeningPackID == "a")
        try await until { preview.listeningPackID == nil }
        #expect(outputs.all.count == 1)
        #expect(outputs.all.first?.played.count == 1)
        #expect(outputs.all.first?.closed == true)
    }

    @Test func aReadThatFinishesAfterAnotherPackIsChosenIsSilent() async throws {
        let outputs = Outputs(), gate = Gate()
        let preview = preview(outputs)
        preview.selected(Pack("slow", presses: 3)) { await gate.wait() }
        try await until { gate.arrived == 1 }
        preview.selected(Pack("b")) {}
        try await until { preview.listeningPackID == nil }
        gate.open()
        try await Task.sleep(for: .milliseconds(200))
        #expect(outputs.all.count == 1)
        #expect(outputs.all.first?.played.count == 1)
    }

    @Test func stoppingWhileReadingMakesNoSound() async throws {
        let outputs = Outputs(), gate = Gate()
        let preview = preview(outputs)
        preview.selected(Pack("a")) { await gate.wait() }
        try await until { gate.arrived == 1 }
        preview.stop()
        #expect(preview.listeningPackID == nil)
        gate.open()
        try await Task.sleep(for: .milliseconds(200))
        #expect(outputs.all.isEmpty)
    }

    @Test func nothingStartsByItselfWhenItMayNotButTheButtonDoes() async throws {
        let outputs = Outputs()
        let preview = preview(outputs, mayStart: false)
        let pack = Pack("a")
        preview.selected(pack) {}
        #expect(preview.listeningPackID == nil)
        preview.toggle(pack) {}
        #expect(preview.listeningPackID == "a")
        try await until { outputs.all.first?.played.count == 1 }
    }

    @Test func theButtonStopsWhatItStarted() {
        let preview = preview(Outputs())
        let pack = Pack("a")
        preview.toggle(pack) {}
        preview.toggle(pack) {}
        #expect(preview.listeningPackID == nil)
    }

    @Test func aPackWithNoSoundLosesItsMark() async throws {
        let outputs = Outputs()
        let preview = preview(outputs)
        let pack = Pack("empty", presses: 0)
        preview.selected(pack) {}
        try await until { preview.silentPackIDs.contains("empty") }
        #expect(preview.listeningPackID == nil)
        #expect(outputs.all.isEmpty)
    }

    @Test func passingOverPacksByKeyPlaysOnlyTheLast() async throws {
        let outputs = Outputs()
        let preview = preview(outputs)
        for name in ["a", "b", "c"] { preview.selected(Pack(name), delayMs: 100) {} }
        try await until { preview.listeningPackID == nil }
        #expect(outputs.all.count == 1)
    }
}
