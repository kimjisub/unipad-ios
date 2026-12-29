import Foundation
import Testing
@testable import unipad

/// The pack editor's words are in every language the app ships, with the same numbers in them.
struct PackEditStringsTests {
    static let languages = Bundle.main.localizations.filter { $0 != "Base" }.sorted()

    private func words(_ language: String) throws -> [String: String] {
        try #require(LocalizationBundleTests.strings(for: language)).filter { $0.key.hasPrefix("pack_edit_") || $0.key.hasPrefix("play_menu_") }
    }

    private func numbers(_ text: String) -> Set<String> {
        Set(text.matches(of: /%[0-9]\$(lld|@)/).map { String($0.output.0) })
    }

    @Test func thereAre18Languages() { #expect(Self.languages.count == 18) }

    @Test(arguments: languages)
    func everyWordIsThereWithItsNumbers(language: String) throws {
        let english = try words("en"), local = try words(language)
        #expect(english.count > 45)
        #expect(Set(local.keys) == Set(english.keys))
        for (key, text) in local {
            #expect(!text.trimmingCharacters(in: .whitespaces).isEmpty, "\(key) is empty")
            #expect(numbers(text) == numbers(english[key] ?? ""), "\(key)")
            // A key's own places for numbers match the numbers in its text, or the wrong word would be formatted.
            #expect(numbers(text).count == key.components(separatedBy: "%").count - 1, "\(key)")
        }
    }

    /// Names of parts and units that some languages share with English.
    private static let shared: Set<String> = ["pack_edit_pad %lld %lld", "pack_edit_seconds %@", "pack_edit_tab_sound",
                                              "pack_edit_repeat_times %lld", "pack_edit_open", "pack_edit_chain %lld", "play_menu_pro_light"]

    @Test(arguments: languages.filter { $0 != "en" })
    func noLanguageWasLeftInEnglish(language: String) throws {
        let english = try words("en")
        let same = try words(language).filter { $0.value == english[$0.key] && !Self.shared.contains($0.key) }
        #expect(same.isEmpty, "\(same.keys.sorted())")
    }

    @Test(arguments: [("en", 1, "1 sound"), ("en", 2, "2 sounds"), ("ru", 1, "1 звук"), ("ru", 3, "3 звука"), ("ru", 5, "5 звуков"), ("ko", 1, "소리 1개")])
    func countsFollowTheLanguagesPlurals(language: String, count: Int, expected: String) throws {
        let bundle = try #require(Bundle(url: Bundle.main.bundleURL.appendingPathComponent("\(language).lproj")))
        let format = bundle.localizedString(forKey: "pack_edit_sound_count %lld", value: nil, table: nil)
        #expect(String(format: format, locale: Locale(identifier: language), count) == expected)
    }
}
