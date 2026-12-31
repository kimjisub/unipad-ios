import Foundation
import Testing
@testable import unipad

/// The rail's basket shows how far the store's downloads are, received or decoded, only when every
/// one of them knows its share; otherwise it turns instead of sitting at a fixed dot. While the store
/// is shown its rows show the downloads, so the basket has no ring then.
@MainActor
struct StoreDownloadsProgressTests {
    private func item(_ id: String, downloading: Bool = true, received: Int64 = 0, total: Int64 = 0,
                      installing: Bool = false, decoded: Int = 0, sounds: Int = 0) -> StoreViewModel.StoreItem {
        var item = StoreViewModel.StoreItem(id: id, title: id, producerName: "Tests", downloadCount: 0,
                                            isLED: false, isAutoPlay: false, downloaded: false)
        item.downloading = downloading
        item.receivedBytes = received
        item.totalBytes = total
        item.installing = installing
        item.decodedSounds = decoded
        item.soundsToDecode = sounds
        return item
    }

    private func progress(_ items: [StoreViewModel.StoreItem]) -> StoreViewModel.DownloadsProgress? {
        let vm = StoreViewModel()
        vm.storeItems = items
        return vm.downloadsProgress
    }

    @Test func nothingRunningShowsNothing() {
        #expect(progress([item("a", downloading: false)]) == nil)
    }

    @Test func knownSizesGiveTheShareOfAll() {
        #expect(progress([item("a", received: 50, total: 100), item("b", received: 100, total: 100)]) == .known(0.75))
    }

    @Test func aDownloadWithoutASizeTurns() {
        #expect(progress([item("a")]) == .unknown)
        #expect(progress([item("a", received: 50, total: 100), item("b")]) == .unknown)
    }

    @Test func goingIntoTheLibraryWithNothingToDecodeTurns() {
        #expect(progress([item("a", received: 100, total: 100, installing: true)]) == .unknown)
    }

    @Test func decodingGivesItsRealShare() {
        let decoding = item("a", received: 100, total: 100, installing: true, decoded: 50, sounds: 200)
        #expect(progress([decoding]) == .known(0.25))
        #expect(progress([decoding, item("b", received: 75, total: 100)]) == .known(0.5))
        #expect(progress([decoding, item("b")]) == .unknown)
    }

    @Test(arguments: [StoreViewModel.DownloadsProgress.known(0.25), .unknown])
    func theRingShowsOnlyWhereTheRowsCannotBeSeen(running: StoreViewModel.DownloadsProgress) {
        for unseen in [false, true] {
            #expect(MainRail.downloadMark(progress: running, hasUnseenFailure: unseen, selectedTab: .store) == nil)
            #expect(MainRail.downloadMark(progress: running, hasUnseenFailure: unseen, selectedTab: .library) == .ring(running))
            #expect(MainRail.downloadMark(progress: running, hasUnseenFailure: unseen, selectedTab: .settings) == .ring(running))
        }
    }

    @Test func aFailureOutOfSightIsMarkedOnceNothingRuns() {
        #expect(MainRail.downloadMark(progress: nil, hasUnseenFailure: true, selectedTab: .library) == .failure)
        #expect(MainRail.downloadMark(progress: nil, hasUnseenFailure: true, selectedTab: .settings) == .failure)
        #expect(MainRail.downloadMark(progress: nil, hasUnseenFailure: false, selectedTab: .library) == nil)
    }

    @Test func reduceMotionFadesBetweenFaintAndFull() {
        #expect(abs(TurningArc.pulse(0) - 1) < 0.0001)
        #expect(abs(TurningArc.pulse(0.8) - 0.35) < 0.0001)
        for step in 0..<32 {
            let value = TurningArc.pulse(Double(step) * 0.1)
            #expect(value >= 0.35 - 0.0001 && value <= 1 + 0.0001)
        }
    }
}
