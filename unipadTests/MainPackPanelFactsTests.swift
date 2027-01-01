import Foundation
import Testing
@testable import unipad

/// Which facts the selected pack's panel shows, and how a size reads in one of its tiles.
@MainActor
struct MainPackPanelFactsTests {
    private let day = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func aPackNeverPlayedShowsItsSizeAndArrivalInsteadOfZeroAndADash() {
        let facts = MainPackPanel.facts(openCount: 0, lastOpenedAt: nil, hasLed: true,
                                        hasFileSize: true, createdAt: day)
        #expect(facts == [.padSize, .chain, .sounds, .leds, .fileSize, .downloaded])
    }

    @Test func aPlayedPackShowsHowOftenAndWhen() {
        let facts = MainPackPanel.facts(openCount: 3, lastOpenedAt: day, hasLed: true,
                                        hasFileSize: true, createdAt: day)
        #expect(facts == [.padSize, .chain, .sounds, .leds, .playCount, .lastPlayed])
    }

    @Test func aPackWithoutLedsHasNoLedTile() {
        let facts = MainPackPanel.facts(openCount: 0, lastOpenedAt: nil, hasLed: false,
                                        hasFileSize: true, createdAt: day)
        #expect(!facts.contains(.leds))
        #expect(facts.count == 5)
    }

    @Test func neverMoreThanSixTiles() {
        for count: Int64 in [0, 1] {
            for led in [false, true] {
                let facts = MainPackPanel.facts(openCount: count, lastOpenedAt: count > 0 ? day : nil, hasLed: led,
                                                hasFileSize: true, createdAt: day)
                #expect(facts.count <= 6)
            }
        }
    }

    @Test func aPlayCountWithoutADateNeverShowsADash() {
        let facts = MainPackPanel.facts(openCount: 2, lastOpenedAt: nil, hasLed: false,
                                        hasFileSize: true, createdAt: nil)
        #expect(facts == [.padSize, .chain, .sounds, .playCount, .fileSize])
    }

    @Test(arguments: [
        (Int64(41_639_485), "39.7 MB"),
        (Int64(5_242_880), "5.00 MB"),
        (Int64(10_485_760), "10.0 MB"),
        (Int64(416_284_672), "397 MB"),
        (Int64(1_047_527_424), "999 MB"),
        // 999.5 MB would round to 1000 MB.
        (Int64(1_048_051_712), "0.98 GB"),
        (Int64(1_073_741_824), "1.00 GB"),
        (Int64(26_843_545_600), "25.0 GB"),
        (Int64(107_374_182_400), "100 GB"),
    ])
    func sizesKeepThreeDigits(bytes: Int64, expected: String) {
        #expect(FileManagerExtensions.byteToShortSize(bytes) == expected)
    }

    /// A 375pt iPad window leaves the panel 307pt: three columns would be 62pt each. Every fact shows
    /// without scrolling where that leaves the list two thirds, and a low window scrolls them.
    @Test(arguments: [
        (CGFloat(307), CGFloat(975), 2, CGFloat(246)),
        (CGFloat(407), CGFloat(975), 2, CGFloat(246)),
        (CGFloat(408), CGFloat(975), 3, CGFloat(202)),
        (CGFloat(307), CGFloat(690), 2, CGFloat(230)),
        (CGFloat(307), CGFloat(400), 2, CGFloat(150)),
        (CGFloat(307), CGFloat(240), 2, CGFloat(120)),
    ])
    func theNarrowPanelFitsEveryFactWhereTheWindowIsTall(width: CGFloat, screen: CGFloat, columns: Int, height: CGFloat) {
        let layout = NarrowPackPanelLayout(panelWidth: width, screenHeight: screen, textScale: 1, hasLargeText: false)
        #expect(layout.columns == columns)
        #expect(layout.height == height)
    }

    @Test func largeTextKeepsTwoColumnsInTheNarrowPanel() {
        let layout = NarrowPackPanelLayout(panelWidth: 520, screenHeight: 975, textScale: 1.2, hasLargeText: true)
        #expect(layout.columns == 2)
    }

    /// The narrow panel gives the date a row under the other facts, so VoiceOver reads them in order.
    @Test(arguments: [Int64(0), 3], [false, true])
    func theDateIsTheLastFact(openCount: Int64, hasLed: Bool) {
        let facts = MainPackPanel.facts(openCount: openCount, lastOpenedAt: openCount > 0 ? day : nil, hasLed: hasLed,
                                        hasFileSize: true, createdAt: day)
        #expect(facts.filter(\.isDate) == facts.suffix(1))
    }
}
