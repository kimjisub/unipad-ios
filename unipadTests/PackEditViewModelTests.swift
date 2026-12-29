import Foundation
import Testing
@testable import unipad

/// What the editor's controls do to the draft, and that only saving reaches the pack.
@MainActor
struct PackEditViewModelTests {
    private let folder: TemporaryFolder
    private let sound = EditSound()

    init() throws { folder = try TemporaryFolder() }

    private struct Opened {
        let vm: PackEditViewModel
        let root: URL
        @MainActor func names(_ pad: PadPlace? = nil) -> [String] { vm.sounds(of: pad ?? vm.pad).map(\.mapped.name) }
        @MainActor func tap(_ x: Int, _ y: Int, at ms: Int64 = 0) {
            vm.padDown(x: x, y: y, at: ms)
            vm.padUp(x: x, y: y, at: ms)
        }
    }

    private func open(autoPlay: String? = "t 1 1\nd 100\nt 1 2\nd 30\nt 1 1\n", chains: Int = 3) async throws -> Opened {
        let root = try folder.make()
        try root.write("info", "title=Test\nproducerName=Tester\nbuttonX=4\nbuttonY=5\nchain=\(chains)\n")
        try root.write("keySound", "1 1 1 a.wav\n1 1 1 b.wav 0 2\n1 1 2 b.wav\n2 1 1 b.wav\n")
        for name in ["a.wav", "b.wav", "with space.wav"] { try root.write("sounds/\(name)", name) }
        if let autoPlay { try root.write("autoPlay", autoPlay) }
        let vm = PackEditViewModel(
            root: root, stagingRoot: try folder.make(), player: sound.player(),
            soundLength: { ["a.wav": 400.0, "b.wav": 250.0][$0.lastPathComponent] },
            canPlay: { (try? String(contentsOf: $0, encoding: .utf8)) != "broken" })
        await vm.load()
        try #require(vm.phase == .ready)
        vm.shown()
        return Opened(vm: vm, root: root)
    }

    private func source(_ name: String, _ content: String) -> PackEditViewModel.SoundSource {
        .init(name: name) { try Data(content.utf8).write(to: $0) }
    }

    private let first = PadPlace(chain: 0, x: 0, y: 0)

    @Test func opensOnTheFirstPadWithASoundAndChangesNothing() async throws {
        let pack = try await open()
        let before = try pack.root.contents()
        #expect(pack.vm.pad == first)
        #expect(pack.names() == ["a.wav", "b.wav"])
        try await until { pack.vm.durations.values.contains(400) }
        #expect(!pack.vm.isChanged && !pack.vm.canUndo && !pack.vm.canRedo)
        #expect(pack.vm.leave())
        #expect(try pack.root.contents() == before)
    }

    @Test func aFolderThatIsNoPackSaysSo() async throws {
        let vm = PackEditViewModel(root: try folder.make(), stagingRoot: try folder.make(), player: sound.player())
        await vm.load()
        #expect(vm.phase == .failed)
        #expect(vm.leave())
    }

    @Test func aPadIsChosenAndPlaysItsSoundsInTurn() async throws {
        let pack = try await open()
        // Each is heard before the next: a pad pressed again before its sound is ready plays the later press only.
        for (index, y) in [1, 0, 0, 0].enumerated() {
            pack.tap(0, y)
            try await until { sound.plays.count == index + 1 }
            if index == 0 { #expect(pack.vm.pad == PadPlace(chain: 0, x: 0, y: 1)) }
        }
        #expect(sound.plays == ["play b.wav", "play a.wav", "play b.wav endless", "play a.wav"])
        #expect(pack.vm.soundID == pack.vm.sounds(of: pack.vm.pad)[0].id)
        pack.vm.choose(chain: 1)
        #expect(pack.vm.pad == PadPlace(chain: 1, x: 0, y: 0))
        #expect(pack.names() == ["b.wav"])
    }

    @Test func soundsAreMovedRemovedAndSetAndEachStepIsUndone() async throws {
        let pack = try await open()
        let vm = pack.vm
        let original = try pack.root.contents()
        let (a, b) = (vm.sounds(of: first)[0].id, vm.sounds(of: first)[1].id)
        vm.moveSound(from: 0, to: 1)
        #expect(pack.names() == ["b.wav", "a.wav"])
        vm.setLoop(3, of: a)
        vm.setWormhole(Sound.noWormhole, of: b)
        vm.removeSound(b)
        #expect(pack.names() == ["a.wav"])
        #expect(vm.soundID == a)
        #expect(vm.sounds(of: first).first?.mapped.loop == 3)
        for _ in 0..<4 {
            #expect(vm.canUndo)
            vm.undo()
        }
        #expect(!vm.isChanged && !vm.canUndo)
        #expect(pack.names() == ["a.wav", "b.wav"])
        for _ in 0..<4 { vm.redo() }
        #expect(pack.names() == ["a.wav"])
        #expect(try pack.root.contents() == original, "nothing is written before a save")
    }

    @Test func addedSoundsWaitOutsideThePackUntilTheSave() async throws {
        let pack = try await open()
        let vm = pack.vm
        let before = try pack.root.contents()
        vm.choose(chain: 2)
        await vm.addSounds([source("my kick.wav", "kick"), source("broken.wav", "broken"), source("a.wav", "another a")], to: vm.pad)
        #expect(vm.notice?.message == .soundUnreadable)
        #expect(pack.names() == ["my_kick.wav", "a_2.wav"])
        #expect(vm.soundID == vm.sounds(of: vm.pad).last?.id, "the last added sound is chosen")
        #expect(try pack.root.contents() == before)
        await vm.save()
        #expect(vm.notice?.message == .saved)
        #expect(!vm.isChanged)
        #expect(try pack.root.text("sounds/a_2.wav") == "another a")
        #expect(try pack.root.text("sounds/a.wav") == "a.wav")
        #expect(!pack.root.has("sounds/broken.wav"))
        #expect(vm.packSounds.contains { $0.name == "my_kick.wav" })
        // Undo reaches back past the save.
        vm.undo()
        #expect(vm.isChanged)
        #expect(pack.names().isEmpty)
    }

    /// The pad may change while the picked files are copied.
    @Test func pickedSoundsGoToThePadThePickerWasOpenedFor() async throws {
        let pack = try await open()
        let target = PadPlace(chain: 2, x: 3, y: 4)
        await pack.vm.addSounds([source("x.wav", "x")], to: target)
        #expect(pack.vm.pad == first && pack.names(target) == ["x.wav"])
    }

    @Test func aPackSoundIsNamedDirectlyOrCopiedWhenItsNameHasSpaces() async throws {
        let pack = try await open()
        pack.vm.choose(chain: 2)
        for sound in pack.vm.packSounds { await pack.vm.addPackSound(sound) }
        #expect(pack.names() == ["a.wav", "b.wav", "with_space.wav"])
        await pack.vm.save()
        let saved = UniPackFolder(rootFolder: pack.root)
        saved.load()
        saved.loadDetail()
        #expect(saved.soundTable?[2][0][0]?.count == 3)
    }

    @Test func leavingWithChangesAsksAndDiscardingKeepsEveryByte() async throws {
        let pack = try await open()
        let before = try pack.root.contents()
        pack.vm.setInfo(.title, "New")
        #expect(!pack.vm.leave())
        #expect(pack.vm.question == .leave)
        pack.vm.dismissQuestion()
        #expect(pack.vm.draft?.info[.title] == "New")
        pack.vm.closed()
        #expect(try pack.root.contents() == before)
    }

    @Test func typingUndoesAsOneAndValuesThatCannotBeSavedAreHeldBack() async throws {
        let pack = try await open()
        let vm = pack.vm
        for typed in ["a", "ab", "abc"] { vm.setInfo(.title, typed) }
        vm.undo()
        #expect(!vm.isChanged)
        vm.setInfo(.website, "javascript:x")
        #expect(!vm.accepts(.website))
        await vm.save()
        #expect(vm.tab == .info, "the field in question is shown")
        #expect(vm.isChanged)
        vm.setInfo(.website, "unipad.io")
        vm.setInfo(.title, "")
        #expect(!vm.accepts(.title))
        vm.setInfo(.title, "T")
        await vm.save()
        #expect(try pack.root.text("info").contains("website=unipad.io"))
    }

    @Test func aFailedSaveKeepsTheDraft() async throws {
        let pack = try await open()
        pack.vm.setInfo(.title, "New")
        try pack.root.write("info", try pack.root.text("info") + "# elsewhere\n")
        await pack.vm.save()
        #expect(pack.vm.notice?.message == .changedOutside)
        #expect(pack.vm.isChanged && !pack.vm.isSaving)
        #expect(pack.vm.draft?.info[.title] == "New")
    }

    // MARK: - Autoplay

    @Test func stepsAreChosenRetimedAndRemoved() async throws {
        let vm = try await open().vm
        vm.choose(.autoPlay)
        #expect(vm.steps.map(\.gapMs) == [100, 30, nil])
        #expect(vm.nearSteps == [first: 0, PadPlace(chain: 0, x: 0, y: 1): 1])
        let second = vm.steps[1]
        vm.choose(step: second.id)
        vm.setGap(40, of: second.id)
        vm.setGap(50, of: second.id)
        #expect(vm.steps[1].gapMs == 50)
        vm.undo()
        #expect(vm.steps[1].gapMs == 30, "presses on one wait undo as one")
        vm.removeStep(second.id)
        #expect(vm.steps.map(\.gapMs) == [130, nil])
        #expect(vm.stepID == vm.steps[1].id, "the next step is chosen")
    }

    @Test func aFitShowsTheOldWaitsUntilItIsSavedOrTakenBack() async throws {
        let pack = try await open()
        let vm = pack.vm
        vm.choose(.autoPlay)
        let before = try pack.root.contents()
        func fit() async throws {
            vm.toggleFit()
            #expect(vm.fitting != nil && vm.isBusy)
            try await until { vm.draft?.fit != nil && vm.fitting == nil }
        }
        try await fit()
        #expect(vm.steps.map(\.gapMs) == [400, 250, nil])
        #expect(vm.steps.map(vm.oldGap) == [100, 30, nil])
        #expect(try pack.root.contents() == before)
        vm.toggleFit()
        #expect(!vm.isChanged)
        try await fit()
        vm.setGap(777, of: vm.steps[0].id)
        vm.toggleFit()
        #expect(vm.steps.map(\.gapMs) == [100, 30, nil], "waits set after the fit go back too")
        try await fit()
        await vm.save()
        #expect(!vm.isChanged)
        #expect(vm.oldGap(of: vm.steps[0]) == nil)
        #expect(vm.hasPreviousAutoPlay)
        await vm.restorePreviousAutoPlay()
        #expect(vm.steps.map(\.gapMs) == [100, 30, nil])
        #expect(vm.isChanged)
    }

    @Test func aFitCanBeStoppedAndChangesNothing() async throws {
        let vm = try await open().vm
        vm.choose(.autoPlay)
        vm.toggleFit()
        vm.toggleFit()
        try await until { vm.fitting == nil }
        #expect(!vm.isChanged && !vm.canUndo)
    }

    @Test func recordingAsksBeforeReplacingAndWritesWhatWasPlayed() async throws {
        let pack = try await open(autoPlay: "t 4 5\n")
        let vm = pack.vm
        vm.choose(.autoPlay)
        vm.askToRecord()
        #expect(vm.question == .replaceAutoPlay && !vm.isRecording)
        vm.startRecording()
        #expect(vm.isRecording && !vm.canUndo)
        pack.tap(0, 1, at: 1000)
        vm.padDown(x: 0, y: 0, at: 1200) // a.wav
        vm.padUp(x: 0, y: 0, at: 1210)
        vm.padDown(x: 0, y: 0, at: 1300) // b.wav repeats while held
        vm.padUp(x: 0, y: 0, at: 1350)
        #expect(vm.recordedPresses == 3)
        #expect(!vm.leave(), "back ends the recording first")
        #expect(!vm.isRecording)
        #expect(vm.steps.map(\.gapMs) == [200, 100, nil])
        #expect(vm.stepID == vm.steps.first?.id)
        await vm.save()
        #expect(vm.notice?.message == .saved)
        #expect(try pack.root.text("autoPlay") == "c 1\nt 1 2\nd 200\nt 1 1\nd 100\no 1 1\nd 50\nf 1 1\n")
        #expect(try pack.root.text("autoPlay_previous") == "t 4 5\n")
    }

    @Test func aPackWithoutAutoPlayRecordsAtOnceAndAnEmptyRecordingChangesNothing() async throws {
        let pack = try await open(autoPlay: nil)
        let vm = pack.vm
        vm.choose(.autoPlay)
        vm.askToRecord()
        #expect(vm.isRecording)
        vm.stopRecording()
        #expect(!vm.isChanged)
        vm.askToRecord()
        pack.tap(0, 0, at: 5)
        vm.hidden()
        #expect(!vm.isRecording, "leaving the screen ends the recording")
        #expect(vm.steps.count == 1)
        await vm.save()
        #expect(try pack.root.text("autoPlay") == "c 1\nt 1 1\n")
    }

    /// The sound's chain move shows on the screen 100 ms after its press; a chain picked first stays.
    @Test func theScreenFollowsASoundsChainMoveWhileRecording() async throws {
        let pack = try await open(autoPlay: nil)
        let vm = pack.vm
        vm.choose(.autoPlay)
        vm.askToRecord()
        pack.tap(0, 0)
        pack.tap(0, 0)
        #expect(vm.chain == 0)
        try await until { vm.chain == 1 }
        vm.choose(chain: 0)
        pack.tap(0, 0)
        pack.tap(0, 0)
        vm.choose(chain: 2)
        try await Task.sleep(for: .milliseconds(200))
        #expect(vm.chain == 2)
    }

    @Test func playingFollowsTheStepsAndStops() async throws {
        let vm = try await open(autoPlay: "t 1 1\nd 5\nc 2\nt 1 1\nd 60000\nt 1 2\n").vm
        vm.choose(.autoPlay)
        vm.playFromStep()
        try await until { vm.stepID == vm.steps[1].id }
        #expect(vm.chain == 1)
        try await until { sound.plays.count == 2 }
        #expect(vm.isPlaying)
        vm.stopPlaying()
        #expect(!vm.isPlaying)
    }

    @Test func losingTheSoundToAnotherAppStopsPlaying() async throws {
        let player = sound.player()
        let root = try await open(autoPlay: "t 1 1\nd 60000\nt 1 2\n").root
        let vm = PackEditViewModel(root: root, stagingRoot: try folder.make(), player: player)
        await vm.load()
        vm.shown()
        vm.choose(.autoPlay)
        vm.playFromStep()
        try await until { sound.plays.count == 1 }
        let resets = vm.inputResetVersion
        player.onSilenced()
        #expect(!vm.isPlaying)
        #expect(vm.inputResetVersion > resets, "pads held then are let go")
    }

    @Test func aSourceThatFailsIsReportedAndLeavesNoSound() async throws {
        let vm = try await open().vm
        await vm.addSounds([.init(name: "x.wav") { _ in throw CocoaError(.fileReadNoPermission) }], to: vm.pad)
        #expect(vm.notice?.message == .soundUnreadable)
        await vm.addSounds([.init(name: "x.wav") { _ in throw CocoaError(.fileWriteOutOfSpace) }], to: vm.pad)
        #expect(vm.notice?.message == .noSpace)
        #expect(!vm.isChanged)
    }
}
