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
        (Int64(41_639_485), "39.7"),
        (Int64(5_242_880), "5.00"),
        (Int64(10_485_760), "10.0"),
        (Int64(416_284_672), "397"),
    ])
    func sizesKeepThreeDigits(bytes: Int64, expected: String) {
        #expect(FileManagerExtensions.byteToShortMB(bytes) == expected)
    }
}
