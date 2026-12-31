import Foundation
import Testing
@testable import unipad

/// Folder names against the cases every UniPad platform shares (Fixtures/PackFolders/folder-cases.json).
struct PackFolderNameTests {
    private struct Cases: Decodable {
        struct Name: Decodable {
            let name: String
            let input: String
            let valid: Bool
            let stored: String?
            let graphemes: Int?
            let reason: String?
        }
        struct Pair: Decodable {
            let a: String
            let b: String
            let same: Bool
        }
        struct UndoName: Decodable {
            let original: String
            let taken: [String]
            let restored: String
        }
        let names: [Name]
        let sameName: [Pair]
        let undoName: [UndoName]
    }

    private final class BundleToken {}

    private let cases: Cases

    init() throws {
        let url = try #require(Bundle(for: BundleToken.self).url(forResource: "folder-cases", withExtension: "json"))
        cases = try JSONDecoder().decode(Cases.self, from: Data(contentsOf: url))
    }

    private func scalars(_ text: String?) -> [UInt32]? {
        text?.unicodeScalars.map(\.value)
    }

    @Test func namesAreCheckedAndStored() {
        #expect(cases.names.count == 22)
        for item in cases.names {
            switch PackFolderName.validate(item.input) {
            case .success(let stored):
                #expect(item.valid, "\(item.name) was accepted")
                #expect(scalars(stored) == scalars(item.stored), "\(item.name)")
                #expect(stored.count == item.graphemes, "\(item.name)")
            case .failure(let problem):
                #expect(!item.valid, "\(item.name) was refused")
                let reason = switch problem {
                case .empty: "empty"
                case .tooLong: "too_long"
                case .control: "control"
                case .reserved: "reserved"
                }
                #expect(reason == item.reason, "\(item.name)")
            }
        }
    }

    @Test func namesCompareWithoutCaseOrLocale() {
        #expect(cases.sameName.count == 10)
        for pair in cases.sameName {
            #expect((PackFolderName.key(pair.a) == PackFolderName.key(pair.b)) == pair.same, "\(pair.a) and \(pair.b)")
        }
    }

    @Test func restoredNamesTakeTheFirstFreeNumber() {
        #expect(cases.undoName.count == 6)
        for item in cases.undoName {
            let restored = PackFolderName.restored(item.original, taken: item.taken)
            #expect(scalars(restored) == scalars(item.restored), "\(item.original)")
            #expect(restored.count <= PackFolderName.maxLength)
        }
    }

    /// The system's folding leaves these as they are; the table kept in the app does not.
    @Test func foldingCoversScriptsTheSystemLeavesOut() {
        #expect(PackFolderName.key("\u{AB70}") == PackFolderName.key("\u{13A0}"))
        #expect(PackFolderName.key("ÀÉ ДЖ ΑΒ") == PackFolderName.key("àé дж αβ"))
    }

    @Test func typingStopsAtTheLongestNameAndKeepsToOneLine() {
        #expect(PackFolderName.limited(String(repeating: "가", count: 41)) == String(repeating: "가", count: 40))
        #expect(PackFolderName.limited("a\tb\nc") == "a b c")
        #expect(PackFolderName.limited("Live ") == "Live ")
    }
}
