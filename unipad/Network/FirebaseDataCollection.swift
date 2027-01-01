#if canImport(UIKit) && canImport(FirebaseCore)
import FirebaseAnalytics
import FirebaseCore
import FirebaseCrashlytics
import FirebaseInstallations
import FirebaseMessaging
import UIKit

/// Turns Firebase on and off for `DataCollectionController`. Info.plist keeps usage collection and
/// push registration off until `setCollecting(true)`; the SDKs then remember the last choice
/// themselves. Crash collection has no such key: it would leave out the first launch's session,
/// which Crashlytics counts only if collection is on when Firebase starts.
final class FirebaseDataCollection: DataCollectionServices {
    private let uploads = UploadQueue(folder: .cachesDirectory.appending(path: "google-sdks-events"))

    func deleteStoredReports() {
        try? FileManager.default.removeItem(at: .cachesDirectory.appending(path: "com.crashlytics.data"))
        uploads.block()
    }

    func start() {
        if FirebaseApp.app() == nil { FirebaseApp.configure() }
    }

    func setCollecting(_ isCollecting: Bool) {
        isCollecting ? uploads.unblock() : uploads.block()
        Crashlytics.crashlytics().setCrashlyticsCollectionEnabled(isCollecting)
        Analytics.setAnalyticsCollectionEnabled(isCollecting)
        // Push registration is turned on once the device token arrives (AppDelegate).
        guard !isCollecting else { return }
        Messaging.messaging().isAutoInitEnabled = false
        UIApplication.shared.unregisterForRemoteNotifications()
    }

    func deleteUsageData() {
        Analytics.resetAnalyticsData()
    }

    func deletePushRegistration() async throws {
        if Messaging.messaging().isInstallationIdEnabled {
            try await Messaging.messaging().unregister()
        }
        try await Messaging.messaging().deleteData()
    }

    func deleteInstallation() async throws {
        // Analytics listens for a changed installation, even while off, and answers the deletion by
        // asking for a new one.
        NotificationCenter.default.removeObserver(Analytics.self, name: .InstallationIDDidChange, object: nil)
        do {
            try await Installations.installations().delete()
        } catch let error as NSError where error.code == InstallationsErrorCode.unknown.rawValue
            && error.userInfo[NSUnderlyingErrorKey] == nil {
            // There was none: the SDK reports that as an unknown error without a cause.
        }
    }
}

extension DataCollectionController {
    static func live(gate: DataCollectionGate) -> DataCollectionController {
        DataCollectionController(gate: gate, services: FirebaseDataCollection(),
                                 store: DataCollectionStore(defaults: .standard), ages: liveAges(),
                                 wasUsedBefore: ModelContainerFactory.hadStoreBeforeLaunch)
    }

    private static func liveAges() -> (any AgeRangeSource)? {
#if DEBUG || UNIPAD_RELEASE_TESTS
        if let scripted = ScriptedAgeRangeSource(defaults: .standard) { return scripted }
#endif
#if os(iOS) && canImport(DeclaredAgeRange)
        if #available(iOS 26.4, *) { return SystemAgeRangeSource() }
#endif
        return nil
    }
}
#endif
