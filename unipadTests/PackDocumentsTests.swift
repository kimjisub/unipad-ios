import Foundation
import Testing
@testable import unipad

/// Editing a pack's text files changes what was edited and keeps every other character. The cases are
/// the Android app's, so both apps write the same bytes for the same edit.
struct PackDocumentsTests {
    private let grid = PackGrid(chains: 6, rows: 8, columns: 8)
    private static let stay: (PadPlace, Int) -> Int = { _, _ in Sound.noWormhole }

    private func keySound(_ content: String) -> KeySoundDocument { KeySoundDocument(PackText(content), grid: grid) }
    private func autoPlay(_ content: String) -> AutoPlayDocument { AutoPlayDocument(PackText(content), grid: grid) }
    private func info(_ content: String) -> InfoDocument { InfoDocument(PackText(content)) }
    private func steps(_ document: AutoPlayDocument, _ wormhole: @escaping (PadPlace, Int) -> Int = stay) -> [AutoPlayStep] {
        document.reading(wormholeOf: wormhole).steps
    }

    private func pad(_ chain: Int, _ x: Int, _ y: Int) -> PadPlace { PadPlace(chain: chain, x: x, y: y) }

    // MARK: - Text

    @Test(arguments: ["", "a", "a\n", "a\r\nb\rc\n\nd", "\n\r\n\r", " a \t\n", "e\u{301} \u{2028}x\u{0B}y\n"])
    func everyLineEndingAndAnOpenEndSurviveReadingAndWriting(content: String) {
        #expect(PackText(reading: Data(content.utf8)).data == Data(content.utf8))
    }

    @Test func linesAreSplitAsTheReadersSplitThem() {
        #expect(PackText("a\r\nb\rc\n\nd\r").lines.map(\.text) == ["a", "b", "c", "", "d"])
        #expect(PackText("a\r\nb\rc\n\nd\r").lines.map(\.end) == ["\r\n", "\r", "\n", "\n", "\r"])
    }

    @Test func oldEncodingsAreWrittenAsUtf8WithTheSameLetters() throws {
        let content = "title=한글 제목\r\n"
        let little = Data([0xFF, 0xFE]) + (try #require(content.data(using: .utf16LittleEndian)))
        let big = Data([0xFE, 0xFF]) + (try #require(content.data(using: .utf16BigEndian)))
        let cp949 = try #require(content.data(using: LegacyText.cp949))
        for data in [little, big, cp949] { #expect(PackText(reading: data).data == Data(content.utf8)) }
    }

    @Test func aUtf8MarkIsKept() {
        let data = Data([0xEF, 0xBB, 0xBF]) + Data("title=a\n".utf8)
        #expect(PackText(reading: data).data == data)
        #expect(InfoDocument(PackText(reading: data))[.title] == "a")
    }

    /// Swift calls the two spellings of é equal; the file's bytes differ.
    @Test func anotherUnicodeSpellingIsAChange() {
        #expect(!PackText("title=\u{E9}\n").hasSameContent(as: PackText("title=e\u{301}\n")))
        #expect(PackText("a\nb").hasSameContent(as: PackText("a\nb")))
    }

    // MARK: - Info

    @Test func changingAValueKeepsSpacingUnknownKeysAndTextLines() {
        let info = info("  title =  Old  \r\n# note\r\nmyKey=1\r\nproducerName=Me\r\nbuttonX=8")
        let changed = info.with(.title, "New=1").with(.producer, " You ")
        #expect(changed.text.content == "  title =  New=1  \r\n# note\r\nmyKey=1\r\nproducerName=You\r\nbuttonX=8")
    }

    @Test func theLastOfRepeatedKeysIsTheOneReadAndChanged() {
        let info = info("title=first\ntitle=second\n")
        #expect(info[.title] == "second")
        #expect(info.with(.title, "new").text.content == "title=first\ntitle=new\n")
    }

    @Test func aMissingKeyIsAddedOnItsOwnLineAndAnEmptyOneAddsNothing() {
        let info = info("title=a\r\nchain=1")
        #expect(info.with(.website, "unipad.io").text.content == "title=a\r\nchain=1\r\nwebsite=unipad.io")
        #expect(info.with(.website, " ").text.content == "title=a\r\nchain=1")
        #expect(self.info("website=x.io").with(.website, "").text.content == "website=")
        #expect(self.info("website=").with(.website, "x.io").text.content == "website=x.io")
    }

    @Test func aValueNeverBreaksIntoLines() {
        #expect(info("title=x\n").with(.title, "a\r\nb\n").text.content == "title=a b\n")
        #expect(info("title=x\n").with(.title, "a\n\n\nb").text.content == "title=a b\n")
    }

    @Test(arguments: [("", true), (" ", true), ("unipad.io", true), ("https://unipad.io/a?b=c", true),
                      ("javascript:alert(1)", false), ("/path", false), ("a b c", false)])
    func websitesTheAppCannotOpenAreRefused(value: String, accepted: Bool) {
        #expect(InfoDocument.accepts(website: value) == accepted)
    }

    // MARK: - keySound

    @Test func loopAndWormholeAreReadZeroBasedAndWrittenOneBased() throws {
        let doc = keySound("1 1 1 a.wav 0 3\n1 1 1 b.wav\n")
        let sounds = doc.sounds(of: pad(0, 0, 0))
        try #require(sounds.count == 2)
        let (a, b) = (sounds[0], sounds[1])
        #expect(a.loop == -1 && a.wormhole == 2 && b.loop == 0 && b.wormhole == Sound.noWormhole)
        #expect(doc.withLoop(3, of: a.id).withWormhole(5, of: b.id).text.content == "1 1 1 a.wav 4 3\n1 1 1 b.wav 1 6\n")
        #expect(doc.withWormhole(Sound.noWormhole, of: a.id).withWormhole(Sound.noWormhole, of: b.id).text.content
            == "1 1 1 a.wav 0 0\n1 1 1 b.wav\n")
    }

    @Test func changingOneFieldKeepsTheLinesSpacingAndExtraFields() throws {
        let doc = keySound(" 1\t1  1 a.wav  2 0 extra \n")
        let sound = try #require(doc.sounds(of: pad(0, 0, 0)).first)
        #expect(doc.withLoop(4, of: sound.id).text.content == " 1\t1  1 a.wav  5 0 extra \n")
    }

    @Test func aNewSoundGoesUnderThePadsOthersAndUnreadLinesStay() {
        let doc = keySound("# kick\r\n1 1 1 a.wav\r\n9 1 1 gone.wav\r\n1 1 2 b.wav")
        #expect(doc.adding(["c.wav", "d.wav"], to: pad(0, 0, 0)).text.content
            == "# kick\r\n1 1 1 a.wav\r\n1 1 1 c.wav\r\n1 1 1 d.wav\r\n9 1 1 gone.wav\r\n1 1 2 b.wav")
        #expect(doc.adding(["e.wav"], to: pad(1, 2, 3)).text.content
            == "# kick\r\n1 1 1 a.wav\r\n9 1 1 gone.wav\r\n1 1 2 b.wav\r\n2 3 4 e.wav")
        #expect(keySound("").adding(["a.wav"], to: pad(0, 0, 0)).text.content == "1 1 1 a.wav\n")
    }

    @Test func changingTheOrderExchangesOnlyThePadsLines() {
        let doc = keySound("1 1 1 a.wav\n1 1 2 x.wav\n1 1 1 b.wav 2\n# c\n1 1 1 c.wav")
        let pad = pad(0, 0, 0)
        let moved = doc.moving(pad, from: 0, to: 2)
        #expect(moved.text.content == "1 1 1 b.wav 2\n1 1 2 x.wav\n1 1 1 c.wav\n# c\n1 1 1 a.wav")
        #expect(moved.sounds(of: pad).map(\.name) == ["b.wav", "c.wav", "a.wav"])
        #expect(moved.moving(pad, from: 2, to: 0).text.content == doc.text.content)
        #expect(doc.moving(pad, from: 0, to: 3).text.content == doc.text.content)
    }

    @Test func removingASoundRemovesOnlyItsLine() throws {
        let doc = keySound("1 1 1 a.wav\n\n1 1 1 b.wav\n")
        let first = try #require(doc.sounds(of: pad(0, 0, 0)).first)
        #expect(doc.removing(first.id).text.content == "\n1 1 1 b.wav\n")
    }

    // MARK: - autoPlay

    @Test func stepsCountPressesWithTheWaitUntilTheNext() {
        let steps = steps(autoPlay("c 2\nd 500\non 1 1\nd 100\noff 1 1\nd 50\nt 2 3\nt 2 4\nd 70\n"))
        #expect(steps.map(\.pad) == [pad(1, 0, 0), pad(1, 1, 2), pad(1, 1, 3)])
        #expect(steps.map(\.gapMs) == [150, 0, nil])
    }

    private static let firstPadMovesToChain5: (PadPlace, Int) -> Int = { pad, _ in
        pad == PadPlace(chain: 0, x: 0, y: 0) ? 4 : Sound.noWormhole
    }

    @Test func aChainMovedByASoundShowsInTheStepsAndIsNeverWritten() {
        let doc = autoPlay("t 1 1\nd 200\nt 1 2\nd 300\nt 1 3\n")
        let steps = steps(doc, Self.firstPadMovesToChain5)
        #expect(steps.map(\.pad.chain) == [0, 4, 4])
        let changed = doc.withGaps([steps[1].id: 900])
        #expect(changed.text.content == "t 1 1\nd 200\nt 1 2\nd 900\nt 1 3\n")
        #expect(changed.reading(wormholeOf: Self.firstPadMovesToChain5).elements.contains(.chain(c: 4)))
    }

    @Test func aNewWaitGoesToTheLastDelayAndKeepsReleasesAndOtherLines() throws {
        let doc = autoPlay("on 1 1\ndelay 100\noff 1 1\n# mid\nd  50 \nchain 2\non 1 2\n")
        let id = try #require(steps(doc).first).id
        #expect(doc.withGaps([id: 500]).text.content == "on 1 1\ndelay 100\noff 1 1\n# mid\nd  400 \nchain 2\non 1 2\n")
        #expect(doc.withGaps([id: 30]).text.content == "on 1 1\ndelay 30\noff 1 1\n# mid\nd  0 \nchain 2\non 1 2\n")
        for ms in [0, 30, 150, 9999] { #expect(steps(doc.withGaps([id: ms])).first?.gapMs == ms) }
    }

    @Test func aWaitIsAddedWhereThereWasNoneAndNegativeOnesStay() throws {
        let none = autoPlay("t 1 1\r\nt 1 2")
        #expect(none.withGaps([try #require(steps(none).first).id: 80]).text.content == "t 1 1\r\nd 80\r\nt 1 2")
        let negative = autoPlay("t 1 1\nd -50\nd 200\nt 1 2\n")
        #expect(negative.withGaps([try #require(steps(negative).first).id: 0]).text.content == "t 1 1\nd -50\nd 50\nt 1 2\n")
    }

    @Test func aRemovedStepLeavesTheSongItsLength() {
        let doc = autoPlay("on 1 1\nd 100\noff 1 1\nd 50\nt 1 2\nd 70\nt 1 3\n")
        let all = steps(doc)
        #expect(doc.removingStep(all[0].id).text.content == "d 100\nd 50\nt 1 2\nd 70\nt 1 3\n")
        #expect(steps(doc.removingStep(all[1].id)).map(\.gapMs) == [220, nil])
        #expect(steps(doc.removingStep(all[2].id)).map(\.gapMs) == [150, nil])
    }

    @Test func aReleaseOfAnEarlierPressStays() {
        let doc = autoPlay("on 1 1\nd 10\non 1 1\nd 10\noff 1 1\n")
        #expect(doc.removingStep(steps(doc)[1].id).text.content == "on 1 1\nd 10\nd 10\noff 1 1\n")
    }

    // MARK: - Recording

    @Test func aRecordingStartsAtTheFirstPressAndKeepsTimesAndHolds() {
        var recorder = AutoPlayRecorder(grid: grid, wormholeOf: Self.stay)
        recorder.choose(chain: 3, at: 900)
        recorder.press(pad(3, 0, 0), held: false, at: 1000)
        recorder.press(pad(3, 1, 1), held: true, at: 1250)
        recorder.release(x: 1, y: 1, at: 1300)
        recorder.choose(chain: 0, at: 1400)
        recorder.press(pad(0, 2, 2), held: false, at: 1500)
        #expect(recorder.finished()?.text.content == "c 4\nt 1 1\nd 250\no 2 2\nd 50\nf 2 2\nd 100\nc 1\nd 100\nt 3 3\n")
    }

    @Test func anEmptyRecordingIsNothing() {
        var recorder = AutoPlayRecorder(grid: grid, wormholeOf: Self.stay)
        recorder.choose(chain: 1, at: 5)
        recorder.release(x: 0, y: 0, at: 9)
        #expect(recorder.finished() == nil)
    }

    private func record(_ presses: [(ms: Int64, pad: PadPlace)]) throws -> AutoPlayDocument {
        var recorder = AutoPlayRecorder(grid: grid, wormholeOf: Self.firstPadMovesToChain5)
        for press in presses { recorder.press(press.pad, held: false, at: press.ms) }
        return try #require(recorder.finished())
    }

    @Test func aRecordingLeavesChainMovesOfSoundsToTheSoundsAndPlaysEveryPressOnItsChain() throws {
        let pressed = [pad(0, 0, 0), pad(4, 1, 1), pad(4, 2, 2)]
        let doc = try record(Array(zip([0, 300, 500], pressed)))
        #expect(doc.text.content == "c 1\nt 1 1\nd 300\nt 2 2\nd 200\nt 3 3\n")
        #expect(steps(doc, Self.firstPadMovesToChain5).map(\.pad) == pressed)
    }

    /// The screen follows a sound's chain move a little late; a press in between was heard on the old chain.
    @Test func aPressTheScreenStillHadOnTheOldChainIsRecordedThere() throws {
        let pressed = [pad(0, 0, 0), pad(0, 1, 1), pad(4, 2, 2)]
        let doc = try record(Array(zip([0, 104, 500], pressed)))
        #expect(steps(doc, Self.firstPadMovesToChain5).map(\.pad) == pressed)
    }

    // MARK: - History

    @Test func undoAndRedoWalkTheEditsAndTypingUndoesAsOne() {
        var history = EditHistory("0")
        history.edit("1")
        for typed in ["a", "ab", "abc"] { history.edit(typed, merge: "title") }
        #expect(history.undo() && history.current == "1")
        #expect(history.redo() && history.current == "abc")
        // Typing after an undo or redo is a new step.
        history.edit("abcd", merge: "title")
        #expect(history.undo() && history.current == "abc")
        history.edit("x")
        #expect(!history.canRedo)
        for _ in 0..<9 { history.undo() }
        #expect(history.current == "0" && !history.canUndo)
    }

    @Test func theHistoryForgetsTheOldestStepsFirst() {
        var history = EditHistory(0, limit: 3)
        for next in 1...5 { history.edit(next) }
        for _ in 0..<9 { history.undo() }
        #expect(history.current == 2)
    }

    @Test func anEditThatChangesNothingIsNoStep() {
        var history = EditHistory(1)
        history.edit(1)
        #expect(!history.canUndo)
    }
}
