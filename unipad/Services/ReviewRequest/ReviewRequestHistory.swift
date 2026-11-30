import Foundation

/// A date on the device's local calendar, without a time.
nonisolated struct LocalDay: Codable, Hashable, Comparable, Sendable {
    /// Year, month and day as one sortable number: 20261130.
    let value: Int

    init(_ date: Date, in timeZone: TimeZone) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        value = (parts.year ?? 0) * 10_000 + (parts.month ?? 0) * 100 + (parts.day ?? 0)
    }

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.value < rhs.value }
}

/// What this install remembers for deciding when to ask for an App Store review. It names no pack
/// and carries no identifier, and it never leaves the device.
///
/// Anything unclear (a clock that went back, a time zone that changed, a version that cannot be read)
/// is decided towards not asking.
nonisolated struct ReviewRequestHistory: Codable, Equatable, Sendable {
    static let requiredDays = 3
    static let minimumInterval: TimeInterval = 120 * 24 * 60 * 60

    struct Request: Codable, Equatable, Sendable {
        let at: Date
        let version: String
    }

    /// Days with a successful performance since the last request: oldest first, at most `requiredDays`.
    private(set) var successDays: [LocalDay] = []
    private(set) var lastRequest: Request?
    /// The latest day that neither counts a success nor asks: a pack failed, the app came back from a
    /// crash or an unfinished performance, or the time zone changed.
    private(set) var excludedDay: LocalDay?
    private(set) var hasUnfinishedPlay = false
    private(set) var timeZoneIdentifier: String?

    init() {}

    /// A field missing from what is stored keeps its starting value, so a later version that adds one
    /// still reads what an earlier version wrote.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        successDays = try container.decodeIfPresent([LocalDay].self, forKey: .successDays) ?? []
        lastRequest = try container.decodeIfPresent(Request.self, forKey: .lastRequest)
        excludedDay = try container.decodeIfPresent(LocalDay.self, forKey: .excludedDay)
        hasUnfinishedPlay = try container.decodeIfPresent(Bool.self, forKey: .hasUnfinishedPlay) ?? false
        timeZoneIdentifier = try container.decodeIfPresent(String.self, forKey: .timeZoneIdentifier)
    }

    /// A stored value this code could not have written is not trusted.
    var isConsistent: Bool {
        successDays.count <= Self.requiredDays && zip(successDays, successDays.dropFirst()).allSatisfy { $0 < $1 }
    }

    mutating func noteTimeZone(_ identifier: String, today: LocalDay) {
        if let timeZoneIdentifier, timeZoneIdentifier != identifier { exclude(today) }
        timeZoneIdentifier = identifier
    }

    /// A pack could not be downloaded, imported or opened: a success counted earlier that day goes too.
    mutating func packFailed(on day: LocalDay) {
        successDays.removeAll { $0 == day }
        exclude(day)
    }

    mutating func playOpened() { hasUnfinishedPlay = true }

    mutating func playClosed() { hasUnfinishedPlay = false }

    /// The app starts again after a crash, or after ending with the play screen open.
    mutating func recovered(afterCrash: Bool, on day: LocalDay) {
        if afterCrash || hasUnfinishedPlay { exclude(day) }
        hasUnfinishedPlay = false
    }

    /// Counts the day once. False when the day is excluded or the clock went back.
    mutating func recordSuccess(on day: LocalDay, in timeZone: TimeZone) -> Bool {
        guard !isUnclear(day, in: timeZone) else { return false }
        if successDays.count < Self.requiredDays,
           day != successDays.last,
           lastRequest.map({ LocalDay($0.at, in: timeZone) }) != day {
            successDays.append(day)
        }
        return true
    }

    func mayRequest(at now: Date, in timeZone: TimeZone, version: String) -> Bool {
        guard successDays.count == Self.requiredDays,
              !isUnclear(LocalDay(now, in: timeZone), in: timeZone),
              let current = NumericAppVersion(version) else { return false }
        guard let lastRequest else { return true }
        guard let previous = NumericAppVersion(lastRequest.version) else { return false }
        return current > previous && now.timeIntervalSince(lastRequest.at) >= Self.minimumInterval
    }

    mutating func requested(at now: Date, version: String) {
        lastRequest = Request(at: now, version: version)
        successDays = []
    }

    private mutating func exclude(_ day: LocalDay) {
        excludedDay = max(excludedDay ?? day, day)
    }

    /// Excluded, or earlier than a day already recorded.
    private func isUnclear(_ day: LocalDay, in timeZone: TimeZone) -> Bool {
        if let excludedDay, day <= excludedDay { return true }
        if let last = successDays.last, day < last { return true }
        if let lastRequest, day < LocalDay(lastRequest.at, in: timeZone) { return true }
        return false
    }
}

protocol ReviewRequestHistoryStore {
    /// An empty history when nothing is stored yet; throws when what is stored cannot be read.
    func load() throws -> ReviewRequestHistory
    /// With `durably`, returns only once the history has left this process.
    func save(_ history: ReviewRequestHistory, durably: Bool) throws
}

struct ReviewRequestDefaultsStore: ReviewRequestHistoryStore {
    enum StoreError: Error { case unreadable, notSaved }

    let defaults: UserDefaults
    var key = PreferenceManager.Keys.reviewRequestHistory

    func load() throws -> ReviewRequestHistory {
        guard let stored = defaults.object(forKey: key) else { return ReviewRequestHistory() }
        guard let data = stored as? Data else { throw StoreError.unreadable }
        let history = try JSONDecoder().decode(ReviewRequestHistory.self, from: data)
        guard history.isConsistent else { throw StoreError.unreadable }
        return history
    }

    func save(_ history: ReviewRequestHistory, durably: Bool) throws {
        let data = try JSONEncoder().encode(history)
        defaults.set(data, forKey: key)
        guard defaults.data(forKey: key) == data else { throw StoreError.notSaved }
        if durably, !defaults.synchronize() { throw StoreError.notSaved }
    }
}
