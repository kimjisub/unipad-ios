import Foundation
import StoreKit
#if os(iOS)
import UIKit
#endif

extension ReviewRequestCoordinator {
    static let shared = ReviewRequestCoordinator(liveDependencies())

#if os(iOS)
    static func isSupported(idiom: UIUserInterfaceIdiom, runsOnMac: Bool) -> Bool {
        idiom == .phone && !runsOnMac
    }
#endif

    /// Only on iPhone: nil on iPad, on a Mac and in unit tests.
    private static func liveDependencies() -> Dependencies? {
#if os(iOS)
        let process = ProcessInfo.processInfo
        guard isSupported(idiom: UIDevice.current.userInterfaceIdiom,
                          runsOnMac: process.isiOSAppOnMac || process.isMacCatalystApp),
              process.environment["XCTestConfigurationFilePath"] == nil else { return nil }
        var live = Dependencies(
            version: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "",
            remoteConfig: FirebaseManager.shared.remoteConfig,
            store: ReviewRequestDefaultsStore(defaults: .standard),
            makeRequest: {
                let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) else { return nil }
                return { AppStore.requestReview(in: scene) }
            },
            recordRequest: { UsageAnalytics.shared.reviewRequested() }
        )
        // The system's own size: the app caps the text size of its scenes, not of the prompt.
        live.usesAccessibilityTextSize = { UIApplication.shared.preferredContentSizeCategory.isAccessibilityCategory }
#if DEBUG || UNIPAD_RELEASE_TESTS
        return ReviewRequestTestSupport.adapt(live)
#else
        return live
#endif
#else
        return nil
#endif
    }
}
