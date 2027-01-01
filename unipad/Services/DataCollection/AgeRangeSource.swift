import Foundation
#if os(iOS) && canImport(DeclaredAgeRange)
import DeclaredAgeRange
import UIKit
#endif

/// The bounds the system shares, either of which may be missing.
struct AgeBounds: Equatable {
    var lower: Int?
    var upper: Int?
}

/// The system's answers about age. They are used once, in memory: never stored, logged or sent.
protocol AgeRangeSource {
    /// Whether a law requires this app to ask this person. Nobody else is asked.
    func isRequired() async throws -> Bool
    /// Nil when the person declined to share.
    func requestBounds() async throws -> AgeBounds?
}

enum AgeAnswer: Equatable {
    case notRequired
    case under13
    case atLeast13
    /// Declined, nothing usable, or an error.
    case none

    static let ageGate = 13

    init(_ bounds: AgeBounds?) {
        guard let bounds, bounds.lower != nil || bounds.upper != nil else {
            self = .none
            return
        }
        self = (bounds.lower ?? 0) < Self.ageGate ? .under13 : .atLeast13
    }
}

#if os(iOS) && canImport(DeclaredAgeRange)
@available(iOS 26.4, *)
struct SystemAgeRangeSource: AgeRangeSource {
    func isRequired() async throws -> Bool {
        try await AgeRangeService.shared.requiredRegulatoryFeatures.contains(.declaredAgeRangeRequired)
    }

    func requestBounds() async throws -> AgeBounds? {
        let response = try await AgeRangeService.shared.requestAgeRange(ageGates: AgeAnswer.ageGate, in: presenter())
        guard case .sharing(let range) = response else { return nil }
        return AgeBounds(lower: range.lowerBound, upper: range.upperBound)
    }

    /// The screen the system may show its own question over. The app asks while it is still
    /// starting, so this waits until a window is in front.
    private func presenter() async throws -> UIViewController {
        let activations = NotificationCenter.default.notifications(named: UIScene.didActivateNotification).makeAsyncIterator()
        while true {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            if let scene = scenes.first(where: { $0.activationState == .foregroundActive }),
               var top = scene.keyWindow?.rootViewController {
                while let presented = top.presentedViewController { top = presented }
                return top
            }
            guard await activations.next() != nil else { throw CancellationError() }
        }
    }
}
#endif
