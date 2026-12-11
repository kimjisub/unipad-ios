import Foundation
import Testing
@testable import unipad

/// The rail's basket shows how far the store's downloads are only when every one of them knows its
/// size; otherwise it turns, as the store's own panel does, instead of sitting at a fixed dot.
@MainActor
struct StoreDownloadsProgressTests {
    private func item(_ id: String, downloading: Bool = true, received: Int64 = 0, total: Int64 = 0,
                      installing: Bool = false) -> StoreViewModel.StoreItem {
        var item = StoreViewModel.StoreItem(id: id, title: id, producerName: "Tests", downloadCount: 0,
                                            isLED: false, isAutoPlay: false, downloaded: false)
        item.downloading = downloading
        item.receivedBytes = received
        item.totalBytes = total
        item.installing = installing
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

    @Test func goingIntoTheLibraryTurns() {
        #expect(progress([item("a", received: 100, total: 100, installing: true)]) == .unknown)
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
