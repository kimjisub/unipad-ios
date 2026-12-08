import Foundation
import Testing
@testable import unipad

/// The home sort button says which way the list runs, not only by what.
@MainActor
struct MainRailSortValueTests {
    private static let keys = ["main_sort_ascending %@", "main_sort_descending %@"]

    @Test func theSpokenValueNamesTheMethodAndTheDirection() {
        let ascending = MainRail.sortValue("Title", ascending: true)
        let descending = MainRail.sortValue("Title", ascending: false)
        #expect(ascending.contains("Title"))
        #expect(descending.contains("Title"))
        #expect(ascending != "Title")
        #expect(descending != "Title")
        #expect(ascending != descending)
    }

    @Test func englishSaysAscendingOrDescending() throws {
        let table = try #require(LocalizationBundleTests.strings(for: "en"))
        #expect(String(format: try #require(table[Self.keys[0]]), "Title") == "Title, ascending")
        #expect(String(format: try #require(table[Self.keys[1]]), "Title") == "Title, descending")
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
