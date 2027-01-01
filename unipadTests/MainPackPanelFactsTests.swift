import Foundation
import SwiftUI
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

    /// A 375pt iPad window leaves the narrow panel about 200pt for its tiles: three would be 62pt each.
    @Test(arguments: [
        (3, CGFloat?(203), 2),
        (3, CGFloat?(303), 2),
        (3, CGFloat?(304), 3),
        (3, CGFloat?(423), 3),
        (2, CGFloat?(120), 2),
        (3, CGFloat?.none, 3),
    ])
    func narrowTilesDropAColumnBeforeTheySqueeze(preferred: Int, width: CGFloat?, expected: Int) {
        #expect(MainPanelTiles<EmptyView>.columns(preferred, width: width, minimumTileWidth: 96) == expected)
    }
}
