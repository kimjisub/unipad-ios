import Foundation
import Testing
@testable import unipad

@MainActor
struct ReviewRequestHistoryTests {
    private let seoul = ReviewRequestFixture.seoul

    private func withStore(_ body: (ReviewRequestDefaultsStore) throws -> Void) throws {
        let suite = "ReviewRequestHistoryTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        try body(ReviewRequestDefaultsStore(defaults: defaults))
    }

    @Test func aDayFollowsTheLocalCalendar() {
        let beforeMidnight = Date(timeIntervalSince1970: 1_796_137_199) // 2026-12-01 23:59:59 in Seoul
        #expect(LocalDay(beforeMidnight, in: seoul).value == 20_261_201)
        #expect(LocalDay(beforeMidnight + 1, in: seoul).value == 20_261_202)
        #expect(LocalDay(beforeMidnight, in: TimeZone(identifier: "America/Los_Angeles")!).value == 20_261_201)
        #expect(LocalDay(beforeMidnight, in: TimeZone(identifier: "Pacific/Auckland")!).value == 20_261_202)
    }

    @Test func nothingStoredIsAnEmptyHistory() throws {
        try withStore { store in
            let history = try store.load()
            #expect(history == ReviewRequestHistory())
        }
    }

    @Test func aStoredHistoryComesBackWhole() throws {
        try withStore { store in
            var history = ReviewRequestHistory()
            history.noteTimeZone("Asia/Seoul", today: LocalDay(ReviewRequestFixture.firstNoon, in: seoul))
            history.requested(at: ReviewRequestFixture.firstNoon, version: "4.4.1")
            let counted = history.recordSuccess(on: LocalDay(ReviewRequestFixture.firstNoon + 86_400, in: seoul), in: seoul)
            #expect(counted)
            history.playOpened()
            try store.save(history, durably: true)
            let loaded = try ReviewRequestDefaultsStore(defaults: store.defaults).load()
            #expect(loaded == history)
        }
    }

    @Test func aValueThatCannotBeReadIsAnErrorAndIsKept() throws {
        try withStore { store in
            for bad in ["text" as Any, Data("{".utf8)] {
                store.defaults.set(bad, forKey: store.key)
                #expect(throws: (any Error).self) { try store.load() }
                #expect(store.defaults.object(forKey: store.key) != nil)
            }
            // Four days, and days out of order, which are never written.
            for days in ["20261201,20261202,20261203,20261204", "20261202,20261201", "20261201,20261201"] {
                let list = days.split(separator: ",").map { "{\"value\":\($0)}" }.joined(separator: ",")
                store.defaults.set(Data("{\"successDays\":[\(list)],\"hasUnfinishedPlay\":false}".utf8), forKey: store.key)
                #expect(throws: (any Error).self) { try store.load() }
            }
        }
    }

    /// A later version may add a field; what an earlier one stored still reads, the rest at its start.
    @Test func aStoredValueWithoutSomeFieldsIsRead() throws {
        try withStore { store in
            store.defaults.set(Data("{\"successDays\":[{\"value\":20261201}]}".utf8), forKey: store.key)
            let history = try store.load()
            #expect(history.successDays == [LocalDay(ReviewRequestFixture.firstNoon, in: seoul)])
            #expect(history.lastRequest == nil)
            #expect(history.excludedDay == nil)
            #expect(!history.hasUnfinishedPlay)
            #expect(history.timeZoneIdentifier == nil)
        }
    }

    /// Dates, the last request, today's exclusion, the unfinished mark and the time zone; nothing else.
    @Test func onlyTheDecisionIsStored() throws {
        var history = ReviewRequestHistory()
        let day = LocalDay(ReviewRequestFixture.firstNoon, in: seoul)
        history.noteTimeZone("Asia/Seoul", today: day)
        history.requested(at: ReviewRequestFixture.firstNoon, version: "4.4.1")
        history.packFailed(on: day)
        history.playOpened()
        let json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(history)) as? [String: Any])
        #expect(Set(json.keys) == ["successDays", "lastRequest", "excludedDay", "hasUnfinishedPlay", "timeZoneIdentifier"])
    }
}
