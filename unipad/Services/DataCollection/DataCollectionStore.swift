import Foundation

/// What is left to delete on a device that stopped sending.
nonisolated struct DataErasure: OptionSet {
    let rawValue: Int

    static let reports = DataErasure(rawValue: 1)
    static let usage = DataErasure(rawValue: 2)
    static let push = DataErasure(rawValue: 4)
    static let installation = DataErasure(rawValue: 8)
    static let all: DataErasure = [.reports, .usage, .push, .installation]
}

enum DataCollectionDecision: Equatable {
    case undecided
    case on
    /// `remaining` is empty once everything is deleted; from then on Firebase is not started at all.
    case off(remaining: DataErasure)
}

/// The only two values kept about this: whether the device sends, and whether the one first wait
/// was used. Never the age range, whether a law applies, or a region.
struct DataCollectionStore {
    static let decisionKey = "DataCollectionDecision"
    static let firstWaitKey = "DataCollectionFirstWaitUsed"

    let defaults: UserDefaults

    var decision: DataCollectionDecision {
        get {
            guard let saved = defaults.string(forKey: Self.decisionKey) else { return .undecided }
            if saved == "on" { return .on }
            return .off(remaining: DataErasure(rawValue: Int(saved.dropFirst("off".count)) ?? 0))
        }
        nonmutating set {
            switch newValue {
            case .undecided: defaults.removeObject(forKey: Self.decisionKey)
            case .on: defaults.set("on", forKey: Self.decisionKey)
            case .off(let remaining): defaults.set("off\(remaining.rawValue)", forKey: Self.decisionKey)
            }
        }
    }

    var hasUsedFirstWait: Bool {
        get { defaults.bool(forKey: Self.firstWaitKey) }
        nonmutating set { defaults.set(newValue, forKey: Self.firstWaitKey) }
    }
}
