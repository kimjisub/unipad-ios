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

    var isShowingMidiSelect: Bool {
        if case .midiSelect = currentRoute {
            return true
        }
        return false
    }

    /// A play screen is open, on top or under another screen.
    var isPlayOpen: Bool {
        routeStack.contains { if case .play = $0 { true } else { false } }
    }

    func navigate(to route: Route) {
        routeStack.append(route)
        path.append(route)
    }

    func navigateToMidiSelectIfNeeded() {
        guard !isShowingMidiSelect else { return }
        navigate(to: .midiSelect)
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
