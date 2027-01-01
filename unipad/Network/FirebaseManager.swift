import Foundation
import Combine
import os
#if canImport(FirebaseAnalytics)
import FirebaseAnalytics
#endif
#if canImport(FirebaseCrashlytics)
import FirebaseCrashlytics
#endif
#if canImport(FirebaseRemoteConfig)
import FirebaseRemoteConfig
#endif

// MARK: - Firebase Protocols

/// Protocol for Firebase Firestore data fetching.
/// Implement with actual Firebase SDK when integrated.
protocol FirestoreServiceProtocol: Sendable {
    func fetchStoreItems() async throws -> [FirestoreStoreItem]
    func fetchStoreItemCount() async throws -> Int
    func incrementDownloadCount(for itemId: String) async throws
}

/// Protocol for Firebase Cloud Messaging token management.
protocol FCMServiceProtocol: Sendable {
    /// Whether FCM addresses this install by installation ID instead of a registration token.
    var usesInstallationID: Bool { get }
    func register() async throws -> PushRegistration
}

/// Protocol for Firebase Analytics.
protocol AnalyticsServiceProtocol: Sendable {
    func logEvent(name: String, parameters: [String: Any]?)
    func setUserProperty(value: String?, forName name: String)
}

/// Protocol for Firebase Crashlytics.
protocol CrashlyticsServiceProtocol: Sendable {
    func log(_ message: String)
    func record(_ error: Error)
    /// Sets a key on every report from now on. A nil value removes the key.
    func setCustomValue(_ value: String?, forKey key: String)
    func didCrashDuringPreviousExecution() -> Bool
}

/// An on/off value and when the server last confirmed it.
struct ReceivedSwitch: Equatable, Sendable {
    let isOn: Bool
    let receivedAt: Date
}

/// Protocol for Firebase Remote Config.
protocol RemoteConfigServiceProtocol: Sendable {
    func configureForAppLaunch() async
    /// Asks for the values again, within the minimum fetch interval from what was received before.
    func refresh() async
    func getString(_ key: String) -> String
    /// Nil unless the latest refresh succeeded and the server has a value for the key.
    func receivedSwitch(_ key: String) -> ReceivedSwitch?
}

// MARK: - Store Item Model

struct FirestoreStoreItem: Identifiable, Sendable {
    let id: String
    let title: String
    let producer: String
    let downloadURL: String
    let fileSize: Int64
    let downloadCount: Int
    let isLED: Bool
    let isAutoPlay: Bool
    let timestamp: Date?
}

// MARK: - Realtime Database Implementation

private struct RealtimeStoreItemDTO: Decodable {
    let code: String?
    let title: String?
    let producerName: String?
    let isAutoPlay: Bool?
    let isLED: Bool?
    let downloadCount: Int?
    let url: String?

    enum CodingKeys: String, CodingKey {
        case code, title, producerName, isAutoPlay, isLED, downloadCount
        case url = "URL"
    }
}

/// Firebase Realtime Database service matching Android store source.
final class RealtimeDatabaseService: FirestoreServiceProtocol {
    private let session: URLSession
    private let databaseBaseCandidates: [URL] = [
        URL(string: "https://unipad-e41ab.firebaseio.com")!,
        URL(string: "https://unipad-e41ab-default-rtdb.firebaseio.com")!
    ]
    private let legacyDownloadBaseURL = "https://us-central1-unipad-e41ab.cloudfunctions.net/downloadUniPackLegacy"

    init(session: URLSession = .shared) {
        self.session = session
    }

    func fetchStoreItems() async throws -> [FirestoreStoreItem] {
        let data = try await fetchRealtimeData(path: "store.json")

        let root = try JSONDecoder().decode([String: RealtimeStoreItemDTO].self, from: data)
        let orderedEntries = root.sorted { $0.key < $1.key }.reversed()
        return orderedEntries.compactMap { key, value in
            let resolvedId = value.code?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                ? value.code!
                : key
            let title = value.title ?? resolvedId
            let producer = value.producerName ?? ""

            let downloadURL: String
            if let remoteURL = value.url, remoteURL.hasPrefix("http") {
                downloadURL = remoteURL
            } else {
                let encodedCode = resolvedId.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? resolvedId
                downloadURL = "\(legacyDownloadBaseURL)?code=\(encodedCode)"
            }

            return FirestoreStoreItem(
                id: resolvedId,
                title: title,
                producer: producer,
                downloadURL: downloadURL,
                fileSize: 0,
                downloadCount: value.downloadCount ?? 0,
                isLED: value.isLED ?? false,
                isAutoPlay: value.isAutoPlay ?? false,
                timestamp: nil
            )
        }
    }

    func fetchStoreItemCount() async throws -> Int {
        let data = try await fetchRealtimeData(path: "storeCount.json")

        if let count = try? JSONDecoder().decode(Int.self, from: data) {
            return count
        }
        if let count = try? JSONDecoder().decode(Double.self, from: data) {
            return Int(count)
        }
        return 0
    }

    func incrementDownloadCount(for itemId: String) async throws {
        // Kept for existing conformers; store saves use DownloadAccounting instead of the legacy counter.
    }

    private func fetchRealtimeData(path: String) async throws -> Data {
        for baseURL in databaseBaseCandidates {
            let endpoint = baseURL.appendingPathComponent(path)
            do {
                let (data, response) = try await session.data(from: endpoint)
                guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                    continue
                }
                return data
            } catch {
                continue
            }
        }
        throw URLError(.badServerResponse)
    }
}

/// Push registration that always fails as unavailable; used whenever Firebase Messaging is not live.
final class FCMServiceStub: FCMServiceProtocol {
    let usesInstallationID: Bool

    init(usesInstallationID: Bool = false) {
        self.usesInstallationID = usesInstallationID
    }

    func register() async throws -> PushRegistration {
        throw PushRegistrationError.unavailable
    }
}

/// Writes events to the unified log instead of sending them; used whenever Firebase is not live.
final class AnalyticsServiceStub: AnalyticsServiceProtocol {
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "UniPad", category: "AnalyticsLocal")

    func logEvent(name: String, parameters: [String: Any]?) {
        let rendered = (parameters ?? [:])
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: " ")
        logger.info("event \(name, privacy: .public) \(rendered, privacy: .public)")
    }

    func setUserProperty(value: String?, forName name: String) {
        logger.info("user_property \(name, privacy: .public)=\(value ?? "<nil>", privacy: .public)")
    }
}

final class CrashlyticsServiceStub: CrashlyticsServiceProtocol {
    func log(_ message: String) {
        _ = message
    }

    func record(_ error: Error) {
        _ = error
    }

    func setCustomValue(_ value: String?, forKey key: String) {
        _ = (value, key)
    }

    func didCrashDuringPreviousExecution() -> Bool { false }
}

final class RemoteConfigServiceStub: RemoteConfigServiceProtocol {
    func configureForAppLaunch() async {}
    func refresh() async {}
    func getString(_ key: String) -> String { "" }
    func receivedSwitch(_ key: String) -> ReceivedSwitch? { nil }
}

#if canImport(FirebaseAnalytics)
final class AnalyticsServiceLive: AnalyticsServiceProtocol, @unchecked Sendable {
    private let gate: DataCollectionGate

    init(gate: DataCollectionGate) {
        self.gate = gate
    }

    func logEvent(name: String, parameters: [String: Any]?) {
        gate.run { Analytics.logEvent(name, parameters: parameters) }
    }

    func setUserProperty(value: String?, forName name: String) {
        gate.run { Analytics.setUserProperty(value, forName: name) }
    }
}
#endif

#if canImport(FirebaseMessaging)
final class MessagingServiceLive: FCMServiceProtocol, @unchecked Sendable {
    private let registrationClient = FirebaseMessagingRegistrationClient()
    private let gate: DataCollectionGate

    init(gate: DataCollectionGate) {
        self.gate = gate
    }

    var usesInstallationID: Bool {
        registrationClient.isInstallationIdEnabled
    }

    func register() async throws -> PushRegistration {
        guard gate.isOpen else { throw PushRegistrationError.unavailable }
        return try await PushRegistrar(client: registrationClient).register()
    }
}
#endif

#if canImport(FirebaseCrashlytics)
final class CrashlyticsServiceLive: CrashlyticsServiceProtocol, @unchecked Sendable {
    private let gate: DataCollectionGate

    init(gate: DataCollectionGate) {
        self.gate = gate
    }

    func log(_ message: String) {
        gate.run { Crashlytics.crashlytics().log(message) }
    }

    func record(_ error: Error) {
        gate.run { Crashlytics.crashlytics().record(error: error) }
    }

    func setCustomValue(_ value: String?, forKey key: String) {
        gate.run { Crashlytics.crashlytics().setCustomValue(value, forKey: key) }
    }

    func didCrashDuringPreviousExecution() -> Bool {
        gate.isOpen && Crashlytics.crashlytics().didCrashDuringPreviousExecution()
    }
}
#endif

/// The part of Remote Config the app reads, so that what a refresh means can be checked without Firebase.
protocol RemoteConfigClient {
    func configure()
    /// True only when the values last fetched are the ones in use. Within the minimum fetch interval
    /// this reads what was fetched before and does not reach the server.
    func fetchAndActivate() async throws -> Bool
    /// When a fetch from the server last succeeded; nil when none has.
    var lastSuccessfulFetch: Date? { get }
    func string(_ key: String) -> String
    /// Nil when the server has no value for the key.
    func serverBool(_ key: String) -> Bool?
}

final class RemoteConfigServiceLive: RemoteConfigServiceProtocol, @unchecked Sendable {
    private let client: RemoteConfigClient
    private let gate: DataCollectionGate
    private var isConfigured = false
    private var isRefreshing = false
    private var isConfirmed = false

    /// A fetch makes an installation ID, so there is none unless `gate` is open.
    init(client: RemoteConfigClient, gate: DataCollectionGate) {
        self.client = client
        self.gate = gate
    }

    func configureForAppLaunch() async {
        guard gate.isOpen else { return }
        client.configure()
        isConfigured = true
        await refresh()
    }

    func refresh() async {
        guard gate.isOpen, isConfigured, !isRefreshing else { return }
        isRefreshing = true
        isConfirmed = false
        isConfirmed = (try? await client.fetchAndActivate()) ?? false
        isRefreshing = false
    }

    func getString(_ key: String) -> String { gate.isOpen ? client.string(key) : "" }

    func receivedSwitch(_ key: String) -> ReceivedSwitch? {
        guard gate.isOpen, isConfirmed, let isOn = client.serverBool(key), let receivedAt = client.lastSuccessfulFetch else { return nil }
        return ReceivedSwitch(isOn: isOn, receivedAt: receivedAt)
    }
}

#if canImport(FirebaseRemoteConfig)
struct FirebaseRemoteConfigClient: RemoteConfigClient {
    func configure() {
        let settings = RemoteConfigSettings()
#if DEBUG
        settings.minimumFetchInterval = 60
#endif
        RemoteConfig.remoteConfig().configSettings = settings
    }

    func fetchAndActivate() async throws -> Bool {
        // The SDK reports this status for fetched values it activated, from the server or from its
        // cache within the interval. It can also end in `.error` without throwing.
        try await RemoteConfig.remoteConfig().fetchAndActivate() == .successFetchedFromRemote
    }

    /// The SDK moves `lastFetchTime` only when a fetch succeeds, and reports 1970 before the first.
    var lastSuccessfulFetch: Date? {
        RemoteConfig.remoteConfig().lastFetchTime.flatMap { $0.timeIntervalSince1970 > 0 ? $0 : nil }
    }

    func string(_ key: String) -> String {
        RemoteConfig.remoteConfig().configValue(forKey: key).stringValue  // non-optional since Firebase 12
    }

    func serverBool(_ key: String) -> Bool? {
        let value = RemoteConfig.remoteConfig().configValue(forKey: key)
        return value.source == .remote ? value.boolValue : nil
    }
}
#endif

// MARK: - Firebase Runtime

/// Keeps unit tests and Debug/release-check installs on the local analytics, crash, push and
/// Remote Config stubs, so a test launch that passes no arguments cannot reach the release
/// analytics or crash numbers. The store catalog and downloads are not covered. Launch with
/// `-UniPadFirebaseLocalOnly NO` to opt in to production; the choice survives notification and
/// Home Screen launches without arguments until a reinstall. Store builds ignore it.
enum FirebaseRuntime {
    static let localOnlyLaunchArgument = "UniPadFirebaseLocalOnly"

    static let isLocalOnly: Bool = {
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return true }
#if DEBUG || UNIPAD_RELEASE_TESTS
        let localOnly = resolveLocalOnly(defaults: .standard, allowsOverride: true)
        let hasOverride = ProcessInfo.processInfo.arguments.contains("-\(localOnlyLaunchArgument)")
        Logger(subsystem: Bundle.main.bundleIdentifier ?? "UniPad", category: "FirebaseRuntime")
            .notice("local_only=\(localOnly ? "YES" : "NO", privacy: .public) launch_override=\(hasOverride ? "YES" : "NO", privacy: .public)")
        return localOnly
#else
        return false
#endif
    }()

    static func resolveLocalOnly(defaults: UserDefaults, allowsOverride: Bool) -> Bool {
        guard allowsOverride else { return false }
        // The argument domain takes precedence over the saved value. Copy the resolved choice
        // into the persistent domain so a later system launch retains it, including explicit NO.
        let localOnly = defaults.object(forKey: localOnlyLaunchArgument) == nil
            || defaults.bool(forKey: localOnlyLaunchArgument)
        defaults.set(localOnly, forKey: localOnlyLaunchArgument)
        return localOnly
    }

    /// For UI tests: a local-only run presents the installation-ID model with the stub, not
    /// Firebase, behind it.
    static let fakeInstallationIdLaunchArgument = "UniPadFakeInstallationIdModel"

    static let fakesInstallationIdModel: Bool = {
#if DEBUG || UNIPAD_RELEASE_TESTS
        return isLocalOnly && UserDefaults.standard.bool(forKey: fakeInstallationIdLaunchArgument)
#else
        return false
#endif
    }()
}

// MARK: - Firebase Manager

/// Central access point for Firebase services.
/// Switch stubs to real implementations when Firebase SDK is integrated.
@MainActor
final class FirebaseManager: ObservableObject {
    static let shared = FirebaseManager()

    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "UniPad", category: "Firebase")

    let firestore: FirestoreServiceProtocol
    let messaging: FCMServiceProtocol
    let analytics: AnalyticsServiceProtocol
    let crashlytics: CrashlyticsServiceProtocol
    let remoteConfig: RemoteConfigServiceProtocol
    /// Every live service above sends through this.
    let gate: DataCollectionGate

    private init() {
        gate = DataCollectionGate(FirebaseRuntime.isLocalOnly ? .open : .waiting)
#if DEBUG || UNIPAD_RELEASE_TESTS
        self.firestore = ReleaseTestSupport.root != nil ? ReleaseStore() : RealtimeDatabaseService()
#else
        self.firestore = RealtimeDatabaseService()
#endif
        if FirebaseRuntime.isLocalOnly {
            self.messaging = FCMServiceStub(usesInstallationID: FirebaseRuntime.fakesInstallationIdModel)
            self.analytics = AnalyticsServiceStub()
            self.crashlytics = CrashlyticsServiceStub()
            self.remoteConfig = RemoteConfigServiceStub()
            return
        }
#if canImport(FirebaseMessaging)
        self.messaging = MessagingServiceLive(gate: gate)
#else
        self.messaging = FCMServiceStub()
#endif
#if canImport(FirebaseAnalytics)
        self.analytics = AnalyticsServiceLive(gate: gate)
#else
        self.analytics = AnalyticsServiceStub()
#endif
#if canImport(FirebaseCrashlytics)
        self.crashlytics = CrashlyticsServiceLive(gate: gate)
#else
        self.crashlytics = CrashlyticsServiceStub()
#endif
#if canImport(FirebaseRemoteConfig)
        self.remoteConfig = RemoteConfigServiceLive(client: FirebaseRemoteConfigClient(), gate: gate)
#else
        self.remoteConfig = RemoteConfigServiceStub()
#endif
    }

    /// Runs once this launch may send, before anything else the app recorded meanwhile.
    func configureOnAppLaunch() {
        gate.runWhenOpened { [self] in
            analytics.setUserProperty(value: "ios", forName: "platform")
            crashlytics.log("Firebase app launch configured")
            MetricKitExitSubscriber.start(reportingTo: crashlytics)
            Task { [remoteConfig] in
                await remoteConfig.configureForAppLaunch()
            }
        }
    }

#if canImport(FirebaseMessaging)
    private var registrationCallbacks: PushRegistrationCallbackRecorder {
        PushRegistrationCallbackRecorder(analytics: analytics) { [logger] message in
            logger.info("\(message, privacy: .public)")
        }
    }

    func onMessagingTokenRefreshed(_ token: String?) {
        registrationCallbacks.registrationTokenRefreshed(token)
    }

    func onMessagingInstallationRegistered(_ installationID: String?) {
        registrationCallbacks.installationRegistered(installationID)
    }
#endif
}
