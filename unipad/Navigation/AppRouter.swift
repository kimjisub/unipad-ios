import SwiftUI

@Observable
final class AppRouter {
    var path = NavigationPath()
    private(set) var routeStack: [Route] = []
    var showSplash = true
    private let reviewRequests: ReviewRequestCoordinator

    init(reviewRequests: ReviewRequestCoordinator = .shared) {
        self.reviewRequests = reviewRequests
    }

    var currentRoute: Route {
        routeStack.last ?? .main
    }

    /// The home screen's tab: the rail stays and only the area beside it changes.
    private(set) var homeTab: HomeTab = .library
    /// The tab shown before `homeTab`, which tells the new content which way to come in from.
    private(set) var previousHomeTab: HomeTab = .library
    var settingsCategory: SettingsCategory = .device
    /// A screen opened inside the settings tab, in place of its categories.
    private(set) var settingsScreen: SettingsScreen?
    /// The settings screen came back to its categories rather than opening from them.
    private(set) var settingsScreenClosing = false
    /// Counts presses of the tab already shown, which take its list back to the top.
    private(set) var homeTabReselections: [HomeTab: Int] = [:]

    /// The pack list is what the home screen shows, with nothing pushed over it.
    var isHomeListInView: Bool {
        routeStack.isEmpty && homeTab == .library
    }

    var isShowingMidiSelect: Bool {
        if case .midiSelect = currentRoute {
            return true
        }
        return routeStack.isEmpty && homeTab == .settings && settingsScreen == .midiSelect
    }

    /// Shows a home tab. Pressing the tab already shown closes a screen opened inside it, or takes
    /// its list back to the top.
    func selectHomeTab(_ tab: HomeTab) {
        guard tab != homeTab else {
            if tab == .settings, settingsScreen != nil {
                closeSettingsScreen()
            } else {
                homeTabReselections[tab, default: 0] += 1
            }
            return
        }
        withAnimation(HomeTabMotion.tabChange) {
            previousHomeTab = homeTab
            homeTab = tab
        }
    }

    func openSettingsScreen(_ screen: SettingsScreen) {
        settingsScreenClosing = false
        withAnimation(HomeTabMotion.tabChange) {
            settingsScreen = screen
        }
    }

    func closeSettingsScreen() {
        guard settingsScreen != nil else { return }
        settingsScreenClosing = true
        withAnimation(HomeTabMotion.tabChange) {
            settingsScreen = nil
        }
    }

    /// A play screen is open, on top or under another screen.
    var isPlayOpen: Bool {
        routeStack.contains { if case .play = $0 { true } else { false } }
    }

    /// The pack editor is open, on top or under another screen.
    var isPackEditOpen: Bool {
        routeStack.contains { if case .edit = $0 { true } else { false } }
    }

    func navigate(to route: Route) {
        routeStack.append(route)
        path.append(route)
    }

    /// From the home screen the device screen opens in the settings tab; over play it opens on top.
    func navigateToMidiSelectIfNeeded() {
        guard !isShowingMidiSelect else { return }
        if routeStack.isEmpty {
            settingsCategory = .device
            openSettingsScreen(.midiSelect)
            if homeTab != .settings { selectHomeTab(.settings) }
        } else {
            navigate(to: .midiSelect)
        }
    }

    func pop() {
        guard !path.isEmpty else { return }
        if !routeStack.isEmpty {
            routeStack.removeLast()
        }
        path.removeLast()
    }

    func popToRoot() {
        routeStack.removeAll()
        path = NavigationPath()
    }

    func dismissSplash() {
        withAnimation(.easeOut(duration: 0.3)) {
            showSplash = false
        }
    }

    func handleDeepLink(_ url: URL) {
        if url.scheme == "file" {
            handleFileOpen(url)
        } else if url.scheme == "unipad" {
            handleUnipadScheme(url)
        }
    }

    private func handleFileOpen(_ url: URL) {
        let fileName = url.lastPathComponent
        guard fileName.lowercased().hasSuffix(".zip") else { return }

        guard url.startAccessingSecurityScopedResource() else {
            UsageAnalytics.shared.packImportFailed(source: .openIn, error: CocoaError(.fileReadNoPermission))
            NotificationCenter.default.post(
                name: NSNotification.Name("UniPadExternalFileImportFailed"),
                object: nil,
                userInfo: ["error": String(localized: "import_no_file_access")]
            )
            return
        }

        // The importer copies the file from where it is; access lasts until it is done.
        Task { @MainActor in
            defer { url.stopAccessingSecurityScopedResource() }
            await importFile(at: url)
        }
    }

    @MainActor
    private func importFile(at url: URL) async {
        let workspace = WorkspaceManager.shared.downloadWorkspace.url
        let importer = UniPackImporter()

        do {
            let importedFolder = try await reviewRequests.transferring {
                try await importer.importPack(from: url, to: workspace, delegate: nil)
            }
            UsageAnalytics.shared.packImportSucceeded(source: .openIn)

            NotificationCenter.default.post(
                name: NSNotification.Name("UniPadExternalFileImported"),
                object: nil,
                userInfo: ["importedFolder": importedFolder]
            )
        } catch {
            UsageAnalytics.shared.packImportFailed(source: .openIn, error: error)
            NotificationCenter.default.post(
                name: NSNotification.Name("UniPadExternalFileImportFailed"),
                object: nil,
                userInfo: ["error": error.localizedDescription]
            )
        }
    }

    private func handleUnipadScheme(_ url: URL) {
        guard url.scheme == "unipad" else { return }

        switch url.host {
        case "play":
            if let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
               let path = components.queryItems?.first(where: { $0.name == "path" })?.value,
               !path.isEmpty {
                navigate(to: .play(packPath: path))
            }
        default:
            break
        }
    }
}

/// The home screen's tabs, in the order the rail shows them from the top.
enum HomeTab: Int, CaseIterable, Hashable {
    case library
    case store
    case settings
}

/// The settings tab's categories.
enum SettingsCategory: Hashable, CaseIterable {
    case device
    case play
    case storage
    case community
    case info
}

/// Screens that open inside the settings tab and close with their back chevron.
enum SettingsScreen: Hashable {
    case theme
    case midiSelect
    case openSourceLicenses
}

/// Timing of the home tabs: the old content fades out, then the new one fades in and settles by a
/// few points.
enum HomeTabMotion {
    /// Drives the change; each layer of content picks its own timing from it.
    static let tabChange = Animation.timingCurve(0.2, 0, 0, 1, duration: 0.22)
    static let fadeOut = Animation.timingCurve(0.2, 0, 0, 1, duration: 0.09)
    static let fadeIn = Animation.timingCurve(0.2, 0, 0, 1, duration: 0.17).delay(0.05)
    static let railSelection = Animation.timingCurve(0.2, 0, 0, 1, duration: 0.2)
    /// How far new content travels as it comes in: up and down between tabs, sideways into and out
    /// of a screen inside a tab.
    static let tabDistance: CGFloat = 8
    static let screenDistance: CGFloat = 16
}
