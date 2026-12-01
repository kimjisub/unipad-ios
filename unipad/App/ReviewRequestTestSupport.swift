#if (DEBUG || UNIPAD_RELEASE_TESTS) && os(iOS)
import SwiftUI
import UIKit

/// Lets a device check start from a known point. It exists only in test builds, and needs both an
/// isolated test library and local-only Firebase; a store build cannot read any of it.
///
/// - `UniPadReviewRequest`: `on`, `off`, `missing` or `stale`, the remote value the app sees.
/// - `UniPadReviewDays`: how many earlier days already count as successful.
/// - `UniPadReviewSeconds`: the play time to exceed, instead of 120.
enum ReviewRequestTestSupport {
    static private(set) var requests = 0

    static var isRequested: Bool {
        FirebaseRuntime.isLocalOnly && ReleaseTestSupport.root != nil && mode != nil
    }

    static var status: String {
        let history = try? store?.load()
        let chance = ReviewRequestCoordinator.shared.chance
        return "requests=\(requests) days=\(history?.successDays.count ?? 0) chance=\(chance)"
    }

    static func adapt(_ live: ReviewRequestCoordinator.Dependencies) -> ReviewRequestCoordinator.Dependencies {
        guard isRequested, let mode, let store else { return live }
        seed(store)
        var adapted = live
        adapted.store = store
        adapted.remoteConfig = FixedRemoteConfig(mode: mode)
        let seconds = UserDefaults.standard.double(forKey: "UniPadReviewSeconds")
        if seconds > 0 { adapted.minimumPlayTime = seconds }
        adapted.recordRequest = {
            requests += 1
            live.recordRequest()
        }
        return adapted
    }

    private static var mode: String? {
        UserDefaults.standard.string(forKey: "UniPadReviewRequest")
            .flatMap { ["on", "off", "missing", "stale"].contains($0) ? $0 : nil }
    }

    private static var store: ReviewRequestDefaultsStore? {
        guard let token = ReleaseTestSupport.token,
              let defaults = UserDefaults(suiteName: "ReviewRequestFixture-" + token) else { return nil }
        return ReviewRequestDefaultsStore(defaults: defaults)
    }

    private static func seed(_ store: ReviewRequestDefaultsStore) {
        guard store.defaults.object(forKey: store.key) == nil else { return }
        let timeZone = TimeZone.autoupdatingCurrent
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let now = Date()
        var history = ReviewRequestHistory()
        // Calendar days, not 24-hour steps: a daylight saving change would put two steps on one day.
        for daysAgo in stride(from: UserDefaults.standard.integer(forKey: "UniPadReviewDays"), to: 0, by: -1) {
            guard let date = calendar.date(byAdding: .day, value: -daysAgo, to: now) else { continue }
            _ = history.recordSuccess(on: LocalDay(date, in: timeZone), in: timeZone)
        }
        try? store.save(history, durably: true)
    }

    private final class FixedRemoteConfig: RemoteConfigServiceProtocol {
        private let received: ReceivedSwitch?

        init(mode: String) {
            switch mode {
            case "on": received = ReceivedSwitch(isOn: true, receivedAt: Date())
            case "stale": received = ReceivedSwitch(isOn: true, receivedAt: Date(timeIntervalSinceNow: -86_401))
            case "off": received = ReceivedSwitch(isOn: false, receivedAt: Date())
            default: received = nil
            }
        }

        func configureForAppLaunch() async {}
        func refresh() async {}
        func getString(_ key: String) -> String { "" }
        func receivedSwitch(_ key: String) -> ReceivedSwitch? {
            key == ReviewRequestCoordinator.remoteKey ? received : nil
        }
    }
}

/// The count of requests made, for device checks.
struct ReviewRequestTestStatusView: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let view = StatusView(frame: .zero)
        view.isAccessibilityElement = true
        view.accessibilityIdentifier = "test.reviewRequest"
        view.accessibilityLabel = "Review request"
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {}

    private final class StatusView: UIView {
        override var accessibilityValue: String? {
            get { ReviewRequestTestSupport.status }
            set {} // Read live for each query.
        }
    }
}
#endif
