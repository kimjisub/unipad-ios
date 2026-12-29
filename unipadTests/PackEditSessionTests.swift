import Foundation
import Testing
@testable import unipad

/// A save changes the edited files together or not at all, and the pack read back is the draft. The
/// cases are the Android app's.
struct PackEditSessionTests {
    private let folder: TemporaryFolder

    init() throws { folder = try TemporaryFolder() }

    private static let info = "title=Test\nproducerName=Tester\nbuttonX=4\nbuttonY=5\nchain=3\nextra=kept\n"
    private static let keySound = "1 1 1 a.wav\n1 1 1 b.wav 0 2\n# note\n2 4 5 b.wav\n1 2 2 missing.wav\n"
    private static let autoPlay = "t 1 1\nd 200\non 1 1\nd 300\noff 1 1\nt 4 5\n"

    private func pack(autoPlay: String? = autoPlay) throws -> URL {
        let root = try folder.make()
        try root.write("info", Self.info)
        try root.write("keySound", Self.keySound)
        try root.write("sounds/a.wav", "sound a")
        try root.write("sounds/b.wav", "sound bb")
        try root.write("keyLED/1 1 1 1", "o 1 1 a 5\n")
        if let autoPlay { try root.write("autoPlay", autoPlay) }
        return root
    }

    private func newSound(_ content: String = "a new sound") throws -> URL {
        let file = try folder.make().appending(path: "picked")
        try Data(content.utf8).write(to: file)
        return file
    }

    /// Changes all three files and adds a sound.
    private func fullDraft(_ session: PackEditSession) throws -> PackDraft {
        var draft = session.original
        let first = try #require(session.reading(of: draft).autoPlay?.steps.first)
        draft.info = draft.info.with(.title, "새 제목")
        draft.keySound = draft.keySound.adding(["new.wav"], to: PadPlace(chain: 2, x: 3, y: 4))
        let sound = try #require(draft.keySound.sounds(of: PadPlace(chain: 0, x: 0, y: 0)).first)
        draft.keySound = draft.keySound.withLoop(2, of: sound.id)
        draft.autoPlay = draft.autoPlay?.withGaps([first.id: 555])
        draft.newSounds = ["new.wav": try newSound()]
        return draft
    }

    private func loaded(_ root: URL) -> UniPackFolder {
        let pack = UniPackFolder(rootFolder: root)
        pack.load()
        pack.loadDetail()
        return pack
    }

    private func saveError(_ body: () throws -> Void) -> PackSaveError? {
        do { try body(); return nil } catch { return error as? PackSaveError }
    }

    @Test func openingAndThrowingADraftAwayLeavesEveryByte() throws {
        let root = try pack()
        let before = try root.contents()
        let session = try PackEditSession(opening: root)
        #expect(session.isChanged(try fullDraft(session)))
        #expect(!session.isChanged(session.original))
        #expect(try root.contents() == before)
    }

    @Test func savingWithoutAChangeWritesNothing() throws {
        let root = try pack()
        let before = try root.contents()
        let session = try PackEditSession(opening: root)
        // Edited and edited back.
        var back = session.original
        back.info = back.info.with(.title, "x").with(.title, "Test")
        for draft in [session.original, back] {
            #expect(!session.isChanged(draft))
            _ = try session.save(draft, transaction: PackFilesTransaction(move: { _, _ in Issue.record("a file was moved") }))
        }
        #expect(try root.contents() == before)
    }

    @Test func aSaveWritesEveryChangeAndNothingElse() throws {
        let root = try pack()
        let before = try root.contents()
        let session = try PackEditSession(opening: root)
        let saved = try session.save(try fullDraft(session))

        let after = try root.contents()
        #expect(Set(after.keys) == Set(before.keys).union(["sounds/new.wav", "autoPlay_previous"]))
        #expect(after["autoPlay_previous"] == before["autoPlay"])
        for kept in ["sounds/a.wav", "sounds/b.wav", "keyLED/1 1 1 1"] { #expect(after[kept] == before[kept]) }
        #expect(try root.text("info") == "title=새 제목\nproducerName=Tester\nbuttonX=4\nbuttonY=5\nchain=3\nextra=kept\n")
        #expect(try root.text("keySound") == "1 1 1 a.wav 3\n1 1 1 b.wav 0 2\n# note\n2 4 5 b.wav\n1 2 2 missing.wav\n3 4 5 new.wav\n")
        #expect(try root.text("autoPlay") == "t 1 1\nd 555\non 1 1\nd 300\noff 1 1\nt 4 5\n")
        #expect(saved.hasPreviousAutoPlay)

        let pack = loaded(root)
        #expect(pack.title == "새 제목")
        #expect(pack.soundGet(c: 2, x: 3, y: 4)?.file.lastPathComponent == "new.wav")
        #expect(pack.soundGet(c: 0, x: 0, y: 0)?.loop == 2)
    }

    @Test func onlyTheEditedFileIsReplaced() throws {
        let root = try pack()
        let names = ["info", "keySound", "autoPlay"]
        func inodes() throws -> [Int?] {
            try names.map { try FileManager.default.attributesOfItem(atPath: root.appending(path: $0).path)[.systemFileNumber] as? Int }
        }
        let before = try inodes()
        let session = try PackEditSession(opening: root)
        var draft = session.original
        draft.info = draft.info.with(.producer, "Someone")
        _ = try session.save(draft)
        let after = try inodes()
        #expect(after[0] != before[0] && Array(after[1...]) == Array(before[1...]))
        #expect(!root.has("autoPlay_previous"))
    }

    @Test func anUntouchedOldEncodingStaysAndAnEditedOneBecomesUtf8() throws {
        let root = try pack()
        let koreanInfo = try #require(Self.info.replacingOccurrences(of: "Tester", with: "만든이").data(using: LegacyText.cp949))
        let koreanKeySound = try #require("1 1 1 소리.wav\r\n".data(using: LegacyText.cp949))
        try koreanInfo.write(to: root.appending(path: "info"))
        try koreanKeySound.write(to: root.appending(path: "keySound"))
        try root.write("sounds/소리.wav", "k")
        let session = try PackEditSession(opening: root)
        var draft = session.original
        draft.info = draft.info.with(.title, "제목")
        let again = try session.save(draft)
        #expect(try Data(contentsOf: root.appending(path: "keySound")) == koreanKeySound)
        #expect(try root.text("info") == Self.info.replacingOccurrences(of: "Tester", with: "만든이").replacingOccurrences(of: "title=Test", with: "title=제목"))

        draft = again.original
        draft.keySound = draft.keySound.adding(["a.wav"], to: PadPlace(chain: 0, x: 0, y: 0))
        _ = try again.save(draft)
        #expect(try root.text("keySound") == "1 1 1 소리.wav\r\n1 1 1 a.wav\r\n")
    }

    @Test func aUtf16PackCanBeSaved() throws {
        let root = try pack()
        try (Data([0xFF, 0xFE]) + (try #require(Self.info.data(using: .utf16LittleEndian)))).write(to: root.appending(path: "info"))
        let session = try PackEditSession(opening: root)
        var draft = session.original
        draft.info = draft.info.with(.title, "é")
        _ = try session.save(draft)
        #expect(try root.text("info") == Self.info.replacingOccurrences(of: "title=Test", with: "title=é"))
    }

    // MARK: - Interruptions

    private struct Stopped: Error {}

    /// Every point where the app can be closed: opening the pack again reads all old or all new.
    @Test func aStopAtAnyMoveReadsAsTheWholeOldOrTheWholeNewPack() throws {
        let template = try pack()
        let before = try template.contents()
        var stopAt = 0
        while true {
            let root = try folder.copy(of: template)
            let session = try PackEditSession(opening: root)
            let draft = try fullDraft(session)
            var moves = 0
            // A stop leaves the files as they are at that moment: copy them away before anything is undone.
            var frozen: URL?
            let transaction = PackFilesTransaction(move: { from, to in
                defer { moves += 1 }
                if moves == stopAt {
                    frozen = try folder.copy(of: root)
                    throw Stopped()
                }
                try PackFilesTransaction.rename(from, to)
            })
            if saveError({ _ = try session.save(draft, transaction: transaction) }) == nil { break }
            let stopped = try #require(frozen)
            #expect(stopped.has(PackFilesTransaction.workFolder))
            UniPackFolder(rootFolder: stopped).load()
            #expect(try stopped.contents() == before, "stopped at move \(stopAt)")
            #expect(!stopped.has(PackFilesTransaction.workFolder))
            #expect(try root.contents() == before, "undone at once at move \(stopAt)")
            stopAt += 1
        }
        // The journal, four files, the added sound and the closing move were each stopped at.
        #expect(stopAt == 7)
    }

    @Test func aStopWhileUndoingContinuesTheNextTime() throws {
        let root = try pack()
        let before = try root.contents()
        let session = try PackEditSession(opening: root)
        var moves = 0
        var frozen: URL?
        let transaction = PackFilesTransaction(move: { from, to in
            defer { moves += 1 }
            if moves == 4 {
                frozen = try folder.copy(of: root)
                throw Stopped()
            }
            try PackFilesTransaction.rename(from, to)
        })
        let draft = try fullDraft(session)
        #expect(saveError { _ = try session.save(draft, transaction: transaction) } == .failed)
        // Undoing got as far as the first file.
        let stopped = try #require(frozen)
        let journal = stopped.appending(path: "\(PackFilesTransaction.workFolder)/\(PackFilesTransaction.journalName)")
        try PackFilesTransaction.rename(journal.appending(path: "old-0"), stopped.appending(path: "info"))
        try PackFilesTransaction.recover(stopped)
        #expect(try stopped.contents() == before)
    }

    @Test func aStopAfterTheSaveWasClosedKeepsTheNewPack() throws {
        let root = try pack()
        let session = try PackEditSession(opening: root)
        _ = try session.save(try fullDraft(session))
        let after = try root.contents()
        try root.write("\(PackFilesTransaction.workFolder)/committed/old-0", Self.info)
        UniPackFolder(rootFolder: root).load()
        #expect(try root.contents() == after)
    }

    @Test func aSaveThatReadsBackWrongIsUndone() throws {
        let root = try pack()
        let before = try root.contents()
        let session = try PackEditSession(opening: root)
        // The disk loses the end of the new keySound.
        let lossy = PackFilesTransaction(move: { from, to in
            if to.lastPathComponent == "keySound" { try Data("1 1 1 a.wav\n".utf8).write(to: from) }
            try PackFilesTransaction.rename(from, to)
        })
        let draft = try fullDraft(session)
        #expect(saveError { _ = try session.save(draft, transaction: lossy) } == .failed)
        #expect(try root.contents() == before)
        // The draft can be saved again.
        _ = try session.save(draft)
    }

    @Test(arguments: [CocoaError(.fileWriteOutOfSpace) as NSError, POSIXError(.ENOSPC) as NSError,
                      NSError(domain: "x", code: 1, userInfo: [NSUnderlyingErrorKey: POSIXError(.ENOSPC)])])
    func runningOutOfSpaceIsNamedAndUndone(error: NSError) throws {
        let root = try pack()
        let before = try root.contents()
        let session = try PackEditSession(opening: root)
        let draft = try fullDraft(session)
        #expect(saveError { _ = try session.save(draft, transaction: PackFilesTransaction(copy: { _, _ in throw error })) } == .noSpace)
        #expect(try root.contents() == before)
        #expect(!root.has(PackFilesTransaction.workFolder))
    }

    @Test func aFileChangedOutsideIsNotOverwritten() throws {
        let root = try pack()
        let session = try PackEditSession(opening: root)
        try root.write("keySound", "1 1 1 b.wav\n")
        let before = try root.contents()
        let draft = try fullDraft(session)
        #expect(saveError { _ = try session.save(draft) } == .changedOutside)
        #expect(try root.contents() == before)
    }

    @Test func aReadOnlyFolderIsNamed() throws {
        let root = try pack()
        let session = try PackEditSession(opening: root)
        let draft = try fullDraft(session)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: root.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path) }
        #expect(saveError { _ = try session.save(draft) } == .readOnly)
    }

    @Test func aForgedJournalCannotReachOutsideThePack() throws {
        let root = try pack()
        let outside = root.deletingLastPathComponent().appending(path: "outside")
        try Data("safe".utf8).write(to: outside)
        try root.write("\(PackFilesTransaction.workFolder)/\(PackFilesTransaction.journalName)/manifest",
                       #"{"format":1,"files":[{"path":"../outside","existed":false}],"folders":[]}"#)
        #expect(!loaded(root).criticalError)
        #expect(try String(contentsOf: outside, encoding: .utf8) == "safe")
    }

    /// What Android's kotlinx JSON writes for an interrupted save is undone here too.
    @Test func anInterruptedSaveOfTheAndroidAppIsUndone() throws {
        let root = try pack()
        let journal = "\(PackFilesTransaction.workFolder)/\(PackFilesTransaction.journalName)"
        try root.write("\(journal)/manifest", #"{"format":1,"files":[{"path":"info","existed":true},{"path":"sounds/n.wav","existed":false}],"folders":[]}"#)
        try root.write("\(journal)/old-0", Self.info)
        try root.write("info", "title=half")
        try root.write("sounds/n.wav", "n")
        #expect(loaded(root).title == "Test")
        #expect(!root.has("sounds/n.wav") && !root.has(PackFilesTransaction.workFolder))
    }

    // MARK: - Sounds

    @Test func soundsGetASoundsFolderWhereThereWasNone() throws {
        let root = try pack()
        try FileManager.default.removeItem(at: root.appending(path: "sounds"))
        try root.write("keySound", "")
        let before = try root.contents()
        let session = try PackEditSession(opening: root)
        var draft = session.original
        draft.keySound = draft.keySound.adding(["n.wav"], to: PadPlace(chain: 0, x: 0, y: 0))
        draft.newSounds = ["n.wav": try newSound()]
        var moves = 0
        let failing = PackFilesTransaction(move: { from, to in
            defer { moves += 1 }
            if moves == 2 { throw Stopped() }
            try PackFilesTransaction.rename(from, to)
        })
        #expect(saveError { _ = try session.save(draft, transaction: failing) } == .failed)
        #expect(try root.contents() == before)
        #expect(!root.has("sounds"))
        _ = try session.save(draft)
        #expect(loaded(root).soundGet(c: 0, x: 0, y: 0)?.file.lastPathComponent == "n.wav")
    }

    @Test func anAddedSoundNoPadUsesIsNotCopiedAndARemovedOneIsKept() throws {
        let root = try pack()
        let session = try PackEditSession(opening: root)
        var draft = session.original
        draft.keySound = draft.keySound.removing(try #require(draft.keySound.sounds(of: PadPlace(chain: 0, x: 0, y: 0)).first).id)
        draft.newSounds = ["unused.wav": try newSound()]
        _ = try session.save(draft)
        #expect(!root.has("sounds/unused.wav") && root.has("sounds/a.wav"))
    }

    @Test func aStateFromBeforeASaveCanBeSavedAgain() throws {
        let root = try pack()
        let session = try PackEditSession(opening: root)
        let draft = try fullDraft(session)
        // Undo to before the save, then redo: the added sound is in the pack already.
        let third = try session.save(draft).save(session.original)
        #expect(try root.text("info") == Self.info)
        _ = try third.save(draft)
        #expect(try root.text("sounds/new.wav") == "a new sound")
    }

    @Test func newNamesFitTheFormatAndMeetNoOtherSound() throws {
        let root = try pack()
        try root.write("sounds/Kick.WAV", "k")
        let sounds = try PackEditSession(opening: root).sounds
        #expect(sounds.newName(for: "my long\u{3000}sound.mp3", used: []) == "my_long_sound.mp3")
        #expect(sounds.newName(for: "a.wav", used: []) == "a_2.wav")
        #expect(sounds.newName(for: "a.wav", used: ["a_2.wav"]) == "a_3.wav")
        #expect(sounds.newName(for: "kick.wav", used: []) == "kick_2.wav")
        #expect(sounds.newName(for: "../x/b?c*.wav", used: []) == "b_c_.wav")
        let long = sounds.newName(for: String(repeating: "가", count: 300) + ".wav", used: [])
        #expect(long.utf8.count <= 200 && long.hasSuffix(".wav"))
        for name in ["", " ", "...", "\u{FEFF}"] { #expect(PackSounds.canName(sounds.newName(for: name, used: []))) }
    }

    /// Files the importer had to store under other names are offered and played by their own.
    @Test func soundsStoredUnderOtherNamesKeepTheirOwn() throws {
        let root = try pack()
        let folder = root.appending(path: "sounds")
        try ImportedSoundPaths.write([.init(name: "sounds/a.wav", stored: "a.wav"), .init(name: "sounds/A.wav", stored: "b.wav")], in: folder)
        let sounds = try PackEditSession(opening: root).sounds
        #expect(sounds.files.map(\.name) == ["A.wav", "a.wav"])
        #expect(sounds.find("A.wav")?.lastPathComponent == "b.wav")
        #expect(sounds.newName(for: "b.wav", used: []) == "b_2.wav", "the stored name is taken too")
    }

    // MARK: - Autoplay

    @Test func aPackWithoutAutoPlayGetsOneAndNoEarlierVersion() throws {
        let root = try pack(autoPlay: nil)
        let session = try PackEditSession(opening: root)
        #expect(session.original.autoPlay == nil)
        var recorder = AutoPlayRecorder(grid: session.grid) { _, _ in Sound.noWormhole }
        recorder.press(PadPlace(chain: 0, x: 0, y: 0), held: false, at: 0)
        recorder.press(PadPlace(chain: 1, x: 3, y: 4), held: false, at: 120)
        var draft = session.original
        draft.autoPlay = recorder.finished()
        let saved = try session.save(draft)
        #expect(try root.text("autoPlay") == "c 1\nt 1 1\nd 120\nc 2\nt 4 5\n")
        #expect(!saved.hasPreviousAutoPlay)
        #expect(loaded(root).autoPlayExist)
    }

    /// One version deep: going back keeps what was replaced, so it can be gone back to again.
    @Test func goingBackToTheEarlierAutoPlayKeepsTheCurrentOneAsTheEarlier() throws {
        let root = try pack(autoPlay: "t 1 2\n")
        try root.write("autoPlay_previous", Self.autoPlay)
        let session = try PackEditSession(opening: root)
        var draft = session.original
        draft.autoPlay = try session.previousAutoPlay()
        #expect(draft.autoPlay?.text.content == Self.autoPlay)
        let saved = try session.save(draft)
        #expect(try root.text("autoPlay") == Self.autoPlay)
        #expect(try root.text("autoPlay_previous") == "t 1 2\n")
        #expect(try saved.previousAutoPlay()?.text.content == "t 1 2\n")
    }

    /// Releases before the single backup named each one by its time; the oldest is the pack's own.
    @Test func theOldestDatedBackupOfOlderReleasesIsTheEarlierAutoPlay() throws {
        let root = try pack()
        try root.write("autoPlay_2026_10_02-10_00_00", "t 1 3\n")
        try root.write("autoPlay_2026_10_01-23_59_59-2", "t 1 4\n")
        try root.write("autoPlay_2026_10_01-23_59_59", "t 1 2\n")
        try root.write("autoPlay_notes", "x")
        #expect(try PackEditSession(opening: root).previousAutoPlay()?.text.content == "t 1 2\n")
        try root.write("autoPlay_previous", "t 1 5\n")
        #expect(try PackEditSession(opening: root).previousAutoPlay()?.text.content == "t 1 5\n")
    }

    /// The same waits the mapper writes, without losing the releases it drops.
    @Test func aFitGivesEveryPressTheTimeTheAutoMapperGivesIt() async throws {
        let content = "c 1\nd 50\non 1 1\nd 10\noff 1 1\nd 20\nc 2\nd 5\nt 4 5\nd 7\nt 1 1\nt 1 2\nd 90\nc 1\nt 1 1\nd 40\nt 1 1\nd 400\nt 4 5\nd 33\n"
        let lengths: SoundLengthReader = { ["a.wav": 400.0, "b.wav": 250.0][$0.lastPathComponent] }
        func pressTimes(_ root: URL) throws -> [[Int]] {
            var ms = 0
            return try #require(loaded(root).autoPlayTable).elements.compactMap { element in
                switch element {
                case .delay(let delay): ms += delay; return nil
                case .on(let x, let y, let chain, let num): return [ms, chain, x, y, num]
                default: return nil
                }
            }
        }
        let mapped = try pack(autoPlay: content)
        try root(mapped, fitted: try await loaded(mapped).fitted(soundLength: lengths))

        let edited = try pack(autoPlay: content)
        let session = try PackEditSession(opening: edited)
        let document = try #require(session.original.autoPlay)
        let fit = try await AutoPlayFit.make(document, reading: session.reading(of: session.original), soundLength: lengths)
        var draft = session.original
        draft.autoPlay = fit.after
        draft.fit = fit
        _ = try session.save(draft)

        #expect(try pressTimes(edited) == pressTimes(mapped))
        #expect(try edited.text("autoPlay").contains("off 1 1"))
        let first = try #require(session.reading(of: session.original).autoPlay?.steps.first)
        #expect(fit.oldGaps[first.id] == 35)
    }

    private func root(_ root: URL, fitted: String) throws { try root.write("autoPlay", fitted) }
}

/// Folders that go when the test does.
final class TemporaryFolder: Sendable {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory.appending(path: "PackEditTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    /// An empty folder with a parent of its own.
    func make() throws -> URL {
        let folder = url.appending(path: "\(UUID().uuidString)/pack")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    func copy(of root: URL) throws -> URL {
        let copy = url.appending(path: UUID().uuidString)
        try FileManager.default.copyItem(at: root, to: copy)
        return copy
    }
}

extension URL {
    func write(_ path: String, _ text: String) throws {
        let file = appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }

    func text(_ path: String) throws -> String { try String(contentsOf: appending(path: path), encoding: .utf8) }
    func has(_ path: String) -> Bool { FileManager.default.fileExists(atPath: appending(path: path).path) }

    /// Every file below this folder with its bytes.
    func contents() throws -> [String: Data] {
        var contents: [String: Data] = [:]
        for path in try FileManager.default.subpathsOfDirectory(atPath: self.path) {
            var isFolder: ObjCBool = false
            FileManager.default.fileExists(atPath: appending(path: path).path, isDirectory: &isFolder)
            if !isFolder.boolValue { contents[path] = try Data(contentsOf: appending(path: path)) }
        }
        return contents
    }
}
