import Foundation
import XCTest
#if !PREPARATION_STANDALONE
@testable import unipad
#endif

final class SoundPreparationTests: XCTestCase {
    private func files() -> [SoundPreparation.File] {
        [([0], [1]), ([0], [2]), ([1, 2], [3, 4]), ([1], [5])].enumerated().map { i, item in
            .init(url: URL(fileURLWithPath: "/sounds/\(i).wav"), soundIDs: Set(item.1), chains: Set(item.0))
        }
    }

    func testChainRoundTripAndSharedFileKeepTheSameDenominator() throws {
        var preparation = SoundPreparation(files: files())
        let shared = try XCTUnwrap(preparation.nextFile(chain: 2))
        XCTAssertEqual(shared.identity, "/sounds/2.wav")
        preparation.set(.decoding, for: shared.identity)
        XCTAssertEqual(preparation.nextFile(chain: 0)?.identity, "/sounds/0.wav")
        preparation.set(.ready, for: shared.identity)
        XCTAssertEqual(preparation.percent(chain: 2), 100)
        XCTAssertEqual(preparation.percent(chain: 1), 50)
        XCTAssertEqual(preparation.percent, 25)
        XCTAssertEqual(preparation.nextFile(chain: 1)?.identity, "/sounds/3.wav")
        XCTAssertEqual(preparation.nextFile(chain: 0)?.identity, "/sounds/0.wav")
        XCTAssertEqual(preparation.total, 4)
    }

    func testAChainSettlesOnlyAfterEveryReferencedSoundHasAnOutcome() {
        var preparation = SoundPreparation(files: files())
        preparation.set(.ready, for: "/sounds/0.wav")
        XCTAssertEqual(preparation.state(chain: 0), .preparing)
        preparation.set(.failed(.undecodable), for: "/sounds/1.wav")
        XCTAssertEqual(preparation.state(chain: 0), .failed)
        XCTAssertEqual(preparation.percent(chain: 0), 50)
        preparation.set(.ready, for: "/sounds/2.wav")
        XCTAssertEqual(preparation.state(chain: 2), .ready)
        XCTAssertEqual(preparation.state(chain: 1), .preparing)
        XCTAssertEqual(preparation.state(chain: 7), .noSounds)
    }

    func testFailuresSettleWithoutCountingAsSuccessOrReturningToTheQueue() throws {
        var preparation = SoundPreparation(files: files())
        for (i, file) in preparation.files.enumerated() {
            preparation.set(i == 0 ? .ready : .failed(i == 1 ? .tooLarge : .outOfMemory), for: file.identity)
        }
        XCTAssertTrue(preparation.isSettled)
        XCTAssertNil(preparation.nextFile(chain: 0))
        XCTAssertEqual(preparation.percent, 25)
        XCTAssertEqual(preparation.report.loadedFiles, 1)
        XCTAssertEqual(preparation.report.entries.count, 3)
        XCTAssertTrue(preparation.allSettled(Set(preparation.files.map(\.identity))))
        XCTAssertFalse(preparation.allSettled(["unknown"]))
    }

    func testRequiredFilesCanSettleWhileOtherFilesRemainPending() {
        var preparation = SoundPreparation(files: files())
        preparation.set(.ready, for: "/sounds/2.wav")
        preparation.set(.failed(.undecodable), for: "/sounds/3.wav")
        XCTAssertTrue(preparation.allSettled(["/sounds/2.wav", "/sounds/3.wav"]))
        XCTAssertFalse(preparation.isSettled)
        XCTAssertEqual(preparation.report.usedFiles, 2)
        XCTAssertEqual(preparation.successful, 1)
        XCTAssertEqual(preparation.total, 4)
    }

    func testLightOnlyPackIsSettledWithoutFailureOrProgress() {
        let preparation = SoundPreparation(files: [])
        XCTAssertTrue(preparation.isSettled)
        XCTAssertTrue(preparation.allSettled([]))
        XCTAssertFalse(preparation.report.nothingPlays)
        XCTAssertEqual(preparation.total, 0)
        XCTAssertEqual(preparation.report.entries.count, 0)
    }
}
