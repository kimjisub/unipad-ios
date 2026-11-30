import SwiftUI

@Observable
final class StoreViewModel {

    struct StoreItem: Identifiable {
        let id: String
        var title: String
        var producerName: String
        var downloadURL: String = ""
        var fileSize: Int64 = 0
        var downloadCount: Int
        var isLED: Bool
        var isAutoPlay: Bool
        var downloaded: Bool
        var downloading: Bool = false
        /// The last download failed; stays set until the user starts the next one.
        var downloadFailed: Bool = false
        var isToggle: Bool = false
        var playText: String = ""
        var flagColorOverride: Color?

        /// The selected row's flag reads the download's progress or failure while there is one,
        /// otherwise whether the pack is already in the library.
        var listFlagText: String? {
            if downloading || downloadFailed { return playText }
            guard isToggle else { return nil }
            return downloaded ? String(localized: "downloaded") : String(localized: "download")
        }
    }

    var storeItems: [StoreItem] = []
    var isLoading = true

    var selectedItem: StoreItem? {
        storeItems.first { $0.isToggle }
    }

    var downloadedCount: Int {
        storeItems.filter(\.downloaded).count
    }

    // MARK: - Actions

    private let store: any FirestoreServiceProtocol
    private let workspaceManager = WorkspaceManager.shared
    private let accounting: any DownloadAccounting
    private let makeDownloader: () -> UniPackDownloader
    private let reviewRequests: ReviewRequestCoordinator

    init(
        store: (any FirestoreServiceProtocol)? = nil,
        accounting: any DownloadAccounting = DownloadAccountingService.shared,
        reviewRequests: ReviewRequestCoordinator = .shared,
        makeDownloader: @escaping () -> UniPackDownloader = { UniPackDownloader() }
    ) {
        self.store = store ?? FirebaseManager.shared.firestore
        self.accounting = accounting
        self.reviewRequests = reviewRequests
        self.makeDownloader = makeDownloader
    }

    func loadStore() {
        isLoading = true
        Task { @MainActor in
            do {
                let firestoreItems = try await store.fetchStoreItems()

                let downloadedPackIds = await Self.installedPackIds(in: workspaceManager.downloadWorkspace)

                let fetched = firestoreItems.map { item in
                    let isDownloaded = downloadedPackIds.contains(item.id)
                    return StoreItem(
                        id: item.id,
                        title: item.title,
                        producerName: item.producer,
                        downloadURL: item.downloadURL,
                        fileSize: item.fileSize,
                        downloadCount: item.downloadCount,
                        isLED: item.isLED,
                        isAutoPlay: item.isAutoPlay,
                        downloaded: isDownloaded,
                        playText: isDownloaded ? String(localized: "downloaded") : "",
                        flagColorOverride: isDownloaded ? AppColors.green : nil
                    )
                }
                storeItems = Self.merging(fetched, into: storeItems)
            } catch {
                // A list already on screen stays, with any download still running in it.
            }
            isLoading = false
        }
    }

    /// The screen reads the list again each time it shows, also when a screen over it closes.
    /// A fresh row keeps what this screen knows about it: the selection, and a download that is
    /// running, failed or finished since the list was read. A running download the server no
    /// longer lists stays at the end so the back button still waits for it.
    private static func merging(_ fetched: [StoreItem], into current: [StoreItem]) -> [StoreItem] {
        let currentById = Dictionary(current.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let merged = fetched.map { fresh -> StoreItem in
            guard let known = currentById[fresh.id] else { return fresh }
            var item = fresh
            item.isToggle = known.isToggle
            if known.downloading || (!fresh.downloaded && (known.downloadFailed || known.downloaded)) {
                item.downloaded = known.downloaded
                item.downloading = known.downloading
                item.downloadFailed = known.downloadFailed
                item.playText = known.playText
                item.flagColorOverride = known.flagColorOverride
            }
            return item
        }
        let fetchedIds = Set(fetched.map(\.id))
        return merged + current.filter { $0.downloading && !fetchedIds.contains($0.id) }
    }

    /// Reads every installed pack off the main actor; with a large library this held up the screen.
    @concurrent private static func installedPackIds(in workspace: WorkspaceManager.Workspace) async -> Set<String> {
        Set(WorkspaceManager.unipackFolders(in: workspace).compactMap { folderURL -> String? in
            let pack = UniPackFolder(rootFolder: folderURL)
            pack.load()
            return pack.id
        })
    }

    func toggleSelection(_ item: StoreItem) {
        withAnimation(.easeInOut(duration: 0.5)) {
            for i in storeItems.indices {
                if storeItems[i].id == item.id {
                    storeItems[i].isToggle.toggle()
                } else {
                    storeItems[i].isToggle = false
                }
            }
        }
    }

    func startDownload(_ item: StoreItem) {
        guard let index = storeItems.firstIndex(where: { $0.id == item.id }) else { return }
        guard !storeItems[index].downloaded, !storeItems[index].downloading else { return }

        storeItems[index].downloading = true
        storeItems[index].downloadFailed = false
        storeItems[index].flagColorOverride = AppColors.textPrimary
        storeItems[index].playText = "0%"

        let itemId = item.id
        let title = item.title
        let downloadURL = item.downloadURL
        let fileSize = item.fileSize
        let workspace = workspaceManager.downloadWorkspace.url
        let downloader = makeDownloader()

        Task {
            let receipt = Task { await accounting.issueReceipt(code: itemId) }
            let delegate = StoreDownloadDelegate(viewModel: self, itemId: itemId, accounting: accounting, receipt: receipt)
            await reviewRequests.transferring {
                let resolvedURL: String
                do {
                    resolvedURL = try await StoreDownloadURL.resolve(downloadURL)
                } catch {
                    delegate.onError(error)
                    return
                }
                await downloader.download(
                    title: title,
                    url: resolvedURL,
                    workspace: workspace,
                    folderName: itemId,
                    preKnownFileSize: fileSize,
                    delegate: delegate
                )
            }
        }
    }

    func openYouTubeSearch(for item: StoreItem) {
        let query = "UniPad \(item.title) \(item.producerName)"
            .addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        if let url = URL(string: "https://www.youtube.com/results?search_query=\(query)") {
            PlatformHelpers.openURL(url)
        }
    }
}

// MARK: - Store Download Delegate

private final class StoreDownloadDelegate: UniPackDownloader.Delegate, @unchecked Sendable {
    private weak var viewModel: StoreViewModel?
    private let itemId: String
    private let accounting: any DownloadAccounting
    private let receipt: Task<DownloadReceipt?, Never>

    init(viewModel: StoreViewModel, itemId: String, accounting: any DownloadAccounting, receipt: Task<DownloadReceipt?, Never>) {
        self.accounting = accounting
        self.receipt = receipt
        self.viewModel = viewModel
        self.itemId = itemId
    }

    private func updateItem(_ block: (inout StoreViewModel.StoreItem) -> Void) {
        guard let vm = viewModel,
              let index = vm.storeItems.firstIndex(where: { $0.id == itemId }) else { return }
        block(&vm.storeItems[index])
    }

    @MainActor func onInstallStart() {
        updateItem { $0.playText = String(localized: "downloading") }
    }

    @MainActor func onGetFileSize(fileSize: Int64, contentLength: Int64, preKnownFileSize: Int64) {
        let totalMB = String(format: "%.2f", Double(fileSize) / 1_048_576.0)
        updateItem { $0.playText = "0%\n0.00 / \(totalMB) MB" }
    }

    @MainActor func onDownloadProgress(percent: Int, downloadedSize: Int64, fileSize: Int64) {
        let dlMB = String(format: "%.2f", Double(downloadedSize) / 1_048_576.0)
        let totalMB = String(format: "%.2f", Double(fileSize) / 1_048_576.0)
        updateItem { $0.playText = "\(percent)%\n\(dlMB) / \(totalMB) MB" }
    }

    @MainActor func onImportStart() {
        updateItem {
            $0.playText = String(localized: "importing")
            $0.flagColorOverride = AppColors.orange
        }
    }

    @MainActor func onInstallComplete(folder: URL) {
        let completion = Date()
        Task { [accounting, receipt, itemId] in
            if let receipt = await receipt.value {
                await accounting.saved(code: itemId, receipt: receipt, at: completion)
            }
        }
        UsageAnalytics.shared.packImportSucceeded(source: .store)
        updateItem {
            $0.downloading = false
            $0.downloaded = true
            $0.playText = String(localized: "downloaded")
            $0.flagColorOverride = AppColors.green
        }
    }

    @MainActor func onError(_ error: Error) {
        receipt.cancel()
        UsageAnalytics.shared.packImportFailed(source: .store, error: error)
        updateItem {
            $0.downloading = false
            $0.downloadFailed = true
            $0.playText = String(localized: "failed")
            $0.flagColorOverride = AppColors.red
        }
    }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: alpha
        )
    }
}
