import Foundation
import Testing

/// How the app bundle carries its strings, read from the built app these tests run in.
///
/// iOS reads a `Localizable.strings` at the top of the bundle before any `.lproj`
/// folder, so the English file must live in `en.lproj`. iOS also does not fall
/// back to English one key at a time: a key missing from the chosen language's
/// table shows up as the raw key. Every language table therefore carries every
/// English key, with the English text where there is no translation yet.
/// Connection labels supply their own per-key English fallback, tested separately.
struct LocalizationBundleTests {

    private static let table = "Localizable"

    /// Read from the language folder itself: `Bundle.url(forResource:localization:)`
    /// returns the top-level file for every language when there is one.
    static func strings(for localization: String) -> [String: String]? {
        let url = Bundle.main.bundleURL
            .appendingPathComponent("\(localization).lproj")
            .appendingPathComponent("\(table).strings")
        return NSDictionary(contentsOf: url) as? [String: String]
    }

    private static var translations: [String] {
        Bundle.main.localizations.filter { $0 != "Base" && $0 != "en" }
    }

    @Test func englishStringsAreNotAtTheTopOfTheBundle() {
        let topLevel = Bundle.main.bundleURL.appendingPathComponent("\(Self.table).strings")
        #expect(!FileManager.default.fileExists(atPath: topLevel.path))
        #expect(Self.strings(for: "en")?.isEmpty == false)
    }

    @Test func languagesAreBundled() {
        #expect(Self.translations.count >= 17)
        #expect(Self.translations.contains("ko"))
        #expect(Self.translations.contains("es"))
    }

    @Test func koreanDevicePicksKoreanStrings() throws {
        let chosen = Bundle.preferredLocalizations(from: Bundle.main.localizations, forPreferences: ["ko-KR"])
        #expect(chosen.first == "ko")
        let ko = try #require(Self.strings(for: "ko"))
        #expect(ko["settings_info"] == "정보")
    }

    @Test func everyLanguageHasEveryEnglishKey() throws {
        let english = try #require(Self.strings(for: "en"))
        for localization in Self.translations {
            let table = try #require(Self.strings(for: localization), "no \(Self.table).strings for \(localization)")
            // Connection labels have an explicit, tested English fallback and only en/ko translations.
            let requiredKeys = english.keys.filter { !$0.hasPrefix("midi_help_") }
            let missing = Set(requiredKeys).subtracting(table.keys).sorted()
            #expect(missing.isEmpty, "\(localization) would show these keys as raw names: \(missing)")
            let empty = table.filter { $0.value.isEmpty && english[$0.key]?.isEmpty == false }.keys.sorted()
            #expect(empty.isEmpty, "\(localization) has empty values: \(empty)")
        }
    }

    // MARK: - Folder words

    /// What the app shows for a key in one language, with the plural rules of that language.
    private static func text(_ key: String, in localization: String, _ arguments: CVarArg...) throws -> String {
        let path = try #require(Bundle.main.path(forResource: localization, ofType: "lproj"))
        let format = try #require(Bundle(path: path)).localizedString(forKey: key, value: nil, table: table)
        return String(format: format, locale: Locale(identifier: localization), arguments: arguments)
    }

    @Test func folderSentencesAreTranslated() throws {
        let english = try #require(Self.strings(for: "en"))
        let sentences = english.keys.filter { $0.hasPrefix("folder_") && (english[$0] ?? "").split(separator: " ").count > 2 }
        #expect(sentences.count > 15)
        for localization in Self.translations {
            let table = try #require(Self.strings(for: localization))
            let untranslated = sentences.filter { table[$0] == english[$0] }.sorted()
            #expect(untranslated.isEmpty, "\(localization) is still English: \(untranslated)")
        }
    }

    @Test(arguments: [
        ("en", "1 pack", "2 packs"), ("de", "1 Pack", "2 Packs"), ("es", "1 pack", "2 packs"),
        ("fr", "1 pack", "2 packs"), ("pt-BR", "1 pack", "2 packs"), ("it", "1 pack", "2 pack"),
        ("id", "1 pack", "2 pack"), ("tr", "1 paket", "2 paket"), ("ru", "Паков: 1", "Паков: 2"),
        ("ja", "1個", "2個"), ("ko", "1개", "2개"),
    ])
    func folderCountsAgreeWithTheNumber(localization: String, one: String, two: String) throws {
        #expect(try Self.text("folder_count %lld", in: localization, 1) == one)
        #expect(try Self.text("folder_count %lld", in: localization, 2) == two)
    }

    @Test func folderResultsNameTheirNumbersInEveryLanguage() throws {
        #expect(try Self.text("folder_moved %lld %@", in: "fr", 1, "Live") == "1 pack déplacé vers Live")
        #expect(try Self.text("folder_moved %lld %@", in: "fr", 3, "Live") == "3 packs déplacés vers Live")
        #expect(try Self.text("folder_restored_kept %lld %lld", in: "de", 2, 1)
            == "2 Packs wiederhergestellt · 1 verschobenes Pack bleibt in seinem Ordner")
        for localization in Self.translations + ["en"] {
            for (one, two) in [(1, 2), (2, 1), (5, 21)] {
                // Some languages write numbers in their own digits.
                let digits = { (number: Int) in String(format: "%lld", locale: Locale(identifier: localization), number) }
                let moved = try Self.text("folder_moved %lld %@", in: localization, one, "Live")
                #expect(moved.contains(digits(one)) && moved.contains("Live"), "\(localization): \(moved)")
                let kept = try Self.text("folder_restored_kept %lld %lld", in: localization, one, two)
                let first = try #require(kept.range(of: digits(one)), "\(localization): \(kept)")
                #expect(kept[first.upperBound...].contains(digits(two)), "\(localization): \(kept)")
                for key in ["folder_packs %lld", "folder_chosen %lld", "folder_chosen_packs %lld",
                            "folder_deleted_kept %lld", "folder_restored %lld", "folder_unverified %lld"] {
                    let shown = try Self.text(key, in: localization, one)
                    #expect(shown.contains(digits(one)) && !shown.contains("%"), "\(localization): \(shown)")
                }
            }
        }
    }
}
