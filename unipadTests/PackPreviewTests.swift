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
        var isOpen = false
        var isSounding = false
        func open() async -> Bool {
            isOpen = !closed
            return isOpen
        }
        func play(_ buffer: AVAudioPCMBuffer, pad: PackPreviewPlan.Pad, repeats: SoundRepeat) {
            if !closed { played.append(pad) }
        }
        func release(x: Int, y: Int) {}
        func stop(_ pad: PackPreviewPlan.Pad) {}
        func stopAll() {}
        func close() {
            closed = true
            isOpen = false
        }
    }

    private final class Pack: UniPack {
        private let path: String
        init(_ path: String, presses: Int = 1, apartMs: Int = 0) {
            self.path = path
            super.init()
            let sound = Sound(file: URL(fileURLWithPath: "/\(path).wav"), loop: 0)
            var sounds = Deque<Sound>()
            sounds.append(sound)
            soundTable = [[[sounds]]]
            autoPlayTable = AutoPlay(elements: (0..<presses).flatMap { index -> [AutoPlay.Element] in
                let press = AutoPlay.Element.on(x: 0, y: 0, currChain: 0, num: 0)
                return index == 0 || apartMs == 0 ? [press] : [.delay(delay: apartMs), press]
            })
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

    @Test(arguments: [true, false])
    func pausingMainStopsPreviewEvenWhenAnotherTabCoversTheLibrary(listInView: Bool) {
        let main = MainViewModel()
        main.preview.selected(Pack("pausing", presses: 2, apartMs: 20_000)) {}
        #expect(main.preview.listeningPackID == "pausing")
        main.onPause(listInView: listInView)
        #expect(main.preview.listeningPackID == nil)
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

    @Test func anOutputThatStopsByItselfEndsThePreview() async throws {
        let outputs = Outputs()
        let preview = preview(outputs)
        preview.selected(Pack("long", presses: 2, apartMs: 20_000)) {}
        try await until { outputs.all.first?.played.count == 1 }
        // As a new route stops the engine: the next sound is 20 s away, the mark must not wait for it.
        outputs.all.first?.isOpen = false
        try await until { preview.listeningPackID == nil }
        #expect(outputs.all.first?.played.count == 1)
    }

    @Test func libraryReadAgainForgetsSilentPacks() async throws {
        let preview = preview(Outputs())
        preview.selected(Pack("empty", presses: 0)) {}
        try await until { preview.silentPackIDs.contains("empty") }
        preview.forgetSilentPacks()
        #expect(preview.silentPackIDs.isEmpty)
    }

    /// Closing while the worker is still building the engine leaves the engine to the worker.
    @Test func theEngineClosedWhileOpeningStaysClosed() async {
        for yields in 0..<10 {
            let engine = PackPreviewEngine()
            let opening = Task { await engine.open() }
            // A different moment of the opening each round, from before it starts to deep inside it.
            for _ in 0..<yields { await Task.yield() }
            engine.close()
            #expect(await opening.value == false)
            #expect(!engine.isOpen)
        }
    }

    @Test func passingOverPacksByKeyPlaysOnlyTheLast() async throws {
        let outputs = Outputs()
        let preview = preview(outputs)
        for name in ["a", "b", "c"] { preview.selected(Pack(name), delayMs: 100) {} }
        try await until { preview.listeningPackID == nil }
        #expect(outputs.all.count == 1)
    }
}
