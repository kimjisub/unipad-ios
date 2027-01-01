import Foundation
import Testing
@testable import unipad

/// The home sort button says which way the list runs, not only by what.
@MainActor
struct MainRailSortValueTests {
    private static let keys = ["main_sort_ascending %@", "main_sort_descending %@"]

    private static func bundle(_ language: String) throws -> Bundle {
        let url = try #require(Bundle.main.url(forResource: language, withExtension: "lproj"), "\(language)")
        return try #require(Bundle(url: url), "\(language)")
    }

    /// The whole value, read through the app's own lookup: a missing key would read back as the key itself.
    @Test(arguments: [
        ("en", true, "Title, ascending"),
        ("en", false, "Title, descending"),
        ("ko", true, "Title, 오름차순"),
        ("ko", false, "Title, 내림차순"),
    ])
    func theSpokenValueNamesTheMethodAndTheDirection(language: String, ascending: Bool, expected: String) throws {
        #expect(MainRail.sortValue("Title", ascending: ascending, bundle: try Self.bundle(language)) == expected)
    }

    @Test func everyLanguageHasBothDirections() throws {
        let languages = Bundle.main.localizations.filter { $0 != "Base" }
        #expect(languages.count >= 18)
        for language in languages {
            let table = try #require(LocalizationBundleTests.strings(for: language), "\(language)")
            let ascending = try #require(table[Self.keys[0]], "\(language) has no ascending value")
            let descending = try #require(table[Self.keys[1]], "\(language) has no descending value")
            #expect(ascending.components(separatedBy: "%@").count == 2, "\(language): \(ascending)")
            #expect(descending.components(separatedBy: "%@").count == 2, "\(language): \(descending)")
            #expect(ascending != descending, "\(language)")
        }
    }
}
