import SwiftUI
import SwiftData
import Combine
#if canImport(FirebaseCore)
import FirebaseCore
#endif
#if canImport(FirebaseMessaging)
import FirebaseMessaging
#endif
#if canImport(UserNotifications)
import UserNotifications
#endif

#if canImport(UIKit) && canImport(FirebaseCore)
@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate {
    private var dataCollection: DataCollectionController?

    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        return .landscape
    }

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        let manager = FirebaseManager.shared
        manager.configureOnAppLaunch()
        manager.gate.runWhenOpened {
            ReviewRequestCoordinator.shared.appLaunched(
                afterCrash: manager.crashlytics.didCrashDuringPreviousExecution()
            )
        }
        guard !FirebaseRuntime.isLocalOnly else { return true }
#if canImport(FirebaseMessaging) && canImport(UserNotifications)
        manager.gate.runWhenOpened {
            UNUserNotificationCenter.current().delegate = self
            Messaging.messaging().delegate = self
            application.registerForRemoteNotifications()
        }
#endif
        dataCollection = .live(gate: manager.gate)
        dataCollection?.launch()
        return true
    }

#if canImport(FirebaseMessaging)
    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        guard FirebaseManager.shared.gate.isOpen else { return }
        Messaging.messaging().apnsToken = deviceToken
        // Only now: turned on without the device token, it would ask for a registration at once.
        Messaging.messaging().isAutoInitEnabled = true
    }
#endif
}
#endif

#if canImport(UIKit) && canImport(FirebaseMessaging) && canImport(UserNotifications)
extension AppDelegate: UNUserNotificationCenterDelegate, MessagingDelegate {
    func messaging(_ messaging: Messaging, didReceiveRegistrationToken fcmToken: String?) {
        FirebaseManager.shared.onMessagingTokenRefreshed(fcmToken)
    }

    /// FCM calls this instead of `didReceiveRegistrationToken` once
    /// `FirebaseMessagingInstallationIdEnabled` is `YES`.
    func messaging(_ messaging: Messaging, didReceiveRegistration installationId: String?) {
        FirebaseManager.shared.onMessagingInstallationRegistered(installationId)
    }
}
#endif

@main
struct unipadApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var router = AppRouter()
    @State private var midiBanner = MidiBannerCoordinator()
    @State private var midiBannerBottom: CGFloat = 0
    private let reviewRequests = ReviewRequestCoordinator.shared
#if DEBUG || UNIPAD_RELEASE_TESTS
    @State private var openedTestLink = false
    @State private var showedTestMidiBanner = false
#endif
    #if canImport(UIKit) && canImport(FirebaseCore)
    @UIApplicationDelegateAdaptor(AppDelegate.self) var delegate
    #endif

    private let sharedModelContainer: ModelContainer
    @State private var modelStoreStatus: ModelStoreStatus

    init() {
#if DEBUG || UNIPAD_RELEASE_TESTS
        do { try ReleaseTestSupport.prepare() }
        catch { fatalError("Release test fixture could not be prepared: \(error)") }
        let opened = ModelContainerFactory.make(storeURL: ReleaseTestSupport.storeURL)
        ReleaseTestSupport.datePacks(in: opened.container)
#else
        let opened = ModelContainerFactory.make()
#endif
        sharedModelContainer = opened.container
        _modelStoreStatus = State(initialValue: ModelStoreStatus(openError: opened.persistentStoreError))
        UniPackStaging.removeLeftovers()
    }

    // MIDI timing runs use an in-process play model. The host's menu must not send its own
    // watermark or selection lights into that model's recording after a scene activation.
    private var isMidiTimingUnitTest: Bool {
#if DEBUG
        let env = ProcessInfo.processInfo.environment
        return env["XCTestConfigurationFilePath"] != nil && env["UNIPAD_LED_TIMING_MIDI"] != nil
#else
        return false
#endif
    }

    /// The pack list is not the one thing in view.
    private var isListOutOfView: Bool {
        scenePhase != .active || router.showSplash || !router.isHomeListInView
            || midiBanner.isVisible || modelStoreStatus.showsNotice
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                NavigationStack(path: $router.path) {
                    Group {
                        if !isMidiTimingUnitTest {
                            MainView()
                        }
                    }
                        .navigationDestination(for: Route.self) { route in
                            switch route {
                            case .play(let path):
                                PlayView(packPath: path)
                            case .midiSelect:
                                MidiSelectView()
                            case .main:
                                MainView()
                            }
                        }
                }

                if router.showSplash {
                    SplashView()
                        .transition(.opacity)
                }
            }
            .environment(router)
            .environment(modelStoreStatus)
            .environment(\.midiBannerBottom, midiBanner.isVisible ? midiBannerBottom : 0)
            .publishingWindowFillsScreen()
            .cappingTextSize()
#if (DEBUG || UNIPAD_RELEASE_TESTS) && canImport(UIKit)
            .background(alignment: .topLeading) {
                if let gate = ReleaseTestSupport.soundLoadGate {
                    ReleaseTestSoundLoadStatusView(gate: gate)
                        .frame(width: 1, height: 1)
                        .allowsHitTesting(false)
                }
                if ReleaseTestSupport.root != nil,
                   UserDefaults.standard.bool(forKey: "UniPadReleaseObserveActivation") {
                    ReleaseTestActivationView()
                        .frame(width: 1, height: 1)
                        .allowsHitTesting(false)
                }
#if os(iOS)
                if ReviewRequestTestSupport.isRequested {
                    ReviewRequestTestStatusView()
                        .frame(width: 1, height: 1)
                        .allowsHitTesting(false)
                }
#endif
            }
#endif
#if os(iOS)
            .background {
                if reviewRequests.chance != .none {
                    WindowTouchObserver { reviewRequests.interacted() }
                }
            }
#endif
            .preferredColorScheme(.dark)
            .overlay(alignment: .top) {
                if midiBanner.isVisible {
                    MidiConnectionBannerView(
                        message: midiBanner.message,
                        onOpen: { midiBanner.openMidiPanel(router: router) },
                        onDismiss: { midiBanner.dismiss() }
                    )
                        .padding(.top, 16)
                        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: {
                            midiBannerBottom = $0
                        }
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .overlay(alignment: .bottom) {
                // Only on the main screen, where bookmarks and play counts are shown; a banner over
                // the pads in Play would get in the way of playing.
                if modelStoreStatus.showsNotice && !router.showSplash && router.currentRoute == .main {
                    TemporaryStoreNoticeView(onDismiss: {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            modelStoreStatus.dismissNotice()
                        }
                    })
                        .padding(.bottom, 16)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .onOpenURL { url in
                router.handleDeepLink(url)
            }
            .onAppear {
                midiBanner.start()
                Task { await DownloadAccountingService.shared.setActive(scenePhase == .active) }
#if DEBUG || UNIPAD_RELEASE_TESTS
                if !openedTestLink, ReleaseTestSupport.root != nil,
                   let link = UserDefaults.standard.string(forKey: "UniPadReleaseURL"), let url = URL(string: link) {
                    openedTestLink = true
                    router.handleDeepLink(url)
                }
#endif
                modelStoreStatus.reportIfNeeded(to: FirebaseManager.shared.crashlytics)
            }
            .onChange(of: isListOutOfView, initial: true) { _, isOutOfView in
                reviewRequests.setBlocked(.app, isOutOfView)
            }
            .onReceive(MidiManager.shared.$isConnected.removeDuplicates()) { connected in
                midiBanner.handleConnectionStateChanged(connected, scenePhase: scenePhase, router: router)
            }
            .onChange(of: scenePhase) { _, newPhase in
                midiBanner.handleScenePhaseChanged(newPhase, router: router)
                Task { await DownloadAccountingService.shared.setActive(newPhase == .active) }
                if newPhase == .active {
                    reviewRequests.appBecameActive(isPlaying: router.isPlayOpen)
                }
            }
#if DEBUG || UNIPAD_RELEASE_TESTS
            .onChange(of: router.currentRoute) { _, route in
                guard case .play = route, !showedTestMidiBanner,
                      UserDefaults.standard.bool(forKey: "UniPadReleaseMidiBanner") else { return }
                showedTestMidiBanner = true
                midiBanner.presentForTesting()
            }
#endif
        }
        .modelContainer(sharedModelContainer)
    }
}
