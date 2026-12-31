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
        /// Bytes received and expected while downloading; the total is 0 until the server says.
        var receivedBytes: Int64 = 0
        var totalBytes: Int64 = 0
        /// The file is in and the pack is being unpacked into the library.
        var installing = false
        /// Sounds decoded while installing, and how many there are; 0 for a pack with none to decode.
        var decodedSounds = 0
        var soundsToDecode = 0
        /// Where the pack is in the library, once there.
        var installedFolder: URL?

        /// How far the download is, from 0 to 1, or nil before its size is known.
        var progress: Double? {
            guard downloading, !installing, totalBytes > 0 else { return nil }
            return min(max(Double(receivedBytes) / Double(totalBytes), 0), 1)
        }

        /// How far the sounds are decoded, from 0 to 1, or nil when none are being decoded.
        var decodeProgress: Double? {
            guard downloading, installing, soundsToDecode > 0 else { return nil }
            return min(max(Double(decodedSounds) / Double(soundsToDecode), 0), 1)
        }

        /// Of receiving, then of decoding, from 0 to 1, or nil while it is not known.
        var share: Double? { progress ?? decodeProgress }

        var percent: Int? { share.map { Int(($0 * 100).rounded(.down)) } }

        /// A download's state in words, for the row and VoiceOver.
        var statusText: String? {
            if downloading {
                if installing {
                    let importing = String(localized: "importing")
                    return percent.map { "\(importing) \($0)%" } ?? importing
                }
                return percent.map { "\($0)%" } ?? String(localized: "downloading")
            }
            if downloadFailed { return String(localized: "failed") }
            if downloaded { return String(localized: "downloaded") }
            return nil
        }
    }

    var storeItems: [StoreItem] = []
    var isLoading = true
    /// The list could not be read and there is nothing to show from before.
    var loadFailed = false
    /// The store tab is on screen; a download failing elsewhere marks the rail until it is.
    var isInView = false {
        didSet { if isInView { hasUnseenFailure = false } }
    }
    var hasUnseenFailure = false
    /// Called with the pack's folder when a download has put it in the library.
    @ObservationIgnored var onInstalled: ((URL) -> Void)?
    /// Counts requests to take the list back to the top.
    var scrollToTopRequests = 0

    var selectedItem: StoreItem? {
        storeItems.first { $0.isToggle }
    }

    var downloadedCount: Int {
        storeItems.filter(\.downloaded).count
    }

    /// How far the running downloads are together, as the rail shows it.
    enum DownloadsProgress: Equatable {
        /// The share received or decoded, from 0 to 1.
        case known(Double)
        /// One of them has no size yet, or goes into the library with nothing to decode.
        case unknown
    }

    /// The running downloads together, for the rail; nil when none runs.
    var downloadsProgress: DownloadsProgress? {
        let running = storeItems.filter(\.downloading)
        guard !running.isEmpty else { return nil }
        let shares = running.compactMap(\.share)
        guard shares.count == running.count else { return .unknown }
        return .known(shares.reduce(0, +) / Double(running.count))
    }

    // MARK: - Actions

    private let store: any FirestoreServiceProtocol
    private let workspaceManager = WorkspaceManager.shared
    private let accounting: any DownloadAccounting
    private let makeDownloader: () -> UniPackDownloader
    private let readInstalledPacks: () async -> [String: URL]
    private let reviewRequests: ReviewRequestCoordinator
    private let mp3Edition: (String) -> String?

    init(
        store: (any FirestoreServiceProtocol)? = nil,
        accounting: any DownloadAccounting = DownloadAccountingService.shared,
        reviewRequests: ReviewRequestCoordinator = .shared,
        makeDownloader: @escaping () -> UniPackDownloader = { UniPackDownloader() },
        readInstalledPacks: (() async -> [String: URL])? = nil,
        mp3Edition: @escaping (String) -> String? = StorePackEdition.mp3URL(for:)
    ) {
        self.store = store ?? FirebaseManager.shared.firestore
        self.accounting = accounting
        self.reviewRequests = reviewRequests
        self.makeDownloader = makeDownloader
        self.mp3Edition = mp3Edition
        self.readInstalledPacks = readInstalledPacks ?? {
            await Self.installedPacks(in: WorkspaceManager.shared.downloadWorkspace)
        }
    }

    func loadStore() {
        isLoading = true
        Task { @MainActor in
            do {
                let firestoreItems = try await store.fetchStoreItems()

                // A download may finish while the library is being scanned off the main actor.
                let downloadedBeforeScan = Set(storeItems.filter(\.downloaded).map(\.id))
                let installedPacks = await readInstalledPacks()

                let fetched = firestoreItems.map { item in
                    let installedFolder = installedPacks[item.id]
                    let isDownloaded = installedFolder != nil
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
                        installedFolder: installedFolder
                    )
                }
                storeItems = Self.merging(fetched, into: storeItems, downloadedBeforeScan: downloadedBeforeScan)
                loadFailed = false
            } catch {
                // A list already on screen stays, with any download still running in it.
                loadFailed = storeItems.isEmpty
            }
            isLoading = false
        }
    }

    /// The tab reads the list again each time it shows. Keep selection, running and failed downloads,
    /// and completions published during the library scan. Otherwise the library decides installation.
    /// A running download the server no longer lists stays at the end, where its progress shows.
    private static func merging(_ fetched: [StoreItem], into current: [StoreItem],
                                downloadedBeforeScan: Set<String>) -> [StoreItem] {
        let currentById = Dictionary(current.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let merged = fetched.map { fresh -> StoreItem in
            guard let known = currentById[fresh.id] else { return fresh }
            var item = fresh
            item.isToggle = known.isToggle
            if known.downloading || (!fresh.downloaded && (known.downloadFailed ||
                (known.downloaded && !downloadedBeforeScan.contains(known.id)))) {
                item.downloaded = known.downloaded
                item.downloading = known.downloading
                item.downloadFailed = known.downloadFailed
                item.receivedBytes = known.receivedBytes
                item.totalBytes = known.totalBytes
                item.installing = known.installing
                item.decodedSounds = known.decodedSounds
                item.soundsToDecode = known.soundsToDecode
                item.installedFolder = known.installedFolder
            }
            return item
        }
        let fetchedIds = Set(fetched.map(\.id))
        return merged + current.filter { $0.downloading && !fetchedIds.contains($0.id) }
    }

    /// Reads every installed pack off the main actor; with a large library this held up the screen.
    @concurrent private static func installedPacks(in workspace: WorkspaceManager.Workspace) async -> [String: URL] {
        var folders: [String: URL] = [:]
        for folderURL in WorkspaceManager.unipackFolders(in: workspace) {
            let pack = UniPackFolder(rootFolder: folderURL)
            pack.load()
            if folders[pack.id] == nil { folders[pack.id] = folderURL }
        }
        return folders
    }

    func toggleSelection(_ item: StoreItem) {
        withAnimation(.easeInOut(duration: 0.2)) {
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
        storeItems[index].installing = false
        storeItems[index].receivedBytes = 0
        storeItems[index].totalBytes = 0
        storeItems[index].decodedSounds = 0
        storeItems[index].soundsToDecode = 0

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
                    mp3Edition: mp3Edition(resolvedURL),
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
    private var report: PackInstallReport?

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

    @MainActor func onInstallStart() {}

    /// The original may follow an MP3 edition that got as far as decoding.
    @MainActor func onReceiveStart() {
        updateItem {
            $0.receivedBytes = 0
            $0.totalBytes = 0
            $0.installing = false
            $0.decodedSounds = 0
            $0.soundsToDecode = 0
        }
    }

    @MainActor func onGetFileSize(fileSize: Int64, contentLength: Int64, preKnownFileSize: Int64) {
        updateItem {
            $0.receivedBytes = 0
            $0.totalBytes = fileSize
        }
    }

    @MainActor func onDownloadProgress(percent: Int, downloadedSize: Int64, fileSize: Int64) {
        updateItem {
            $0.receivedBytes = downloadedSize
            $0.totalBytes = fileSize
        }
    }

    @MainActor func onImportStart() {
        updateItem { $0.installing = true }
    }

    @MainActor func onDecodeProgress(done: Int, total: Int) {
        updateItem {
            $0.decodedSounds = done
            $0.soundsToDecode = total
        }
    }

    @MainActor func onInstallReport(_ report: PackInstallReport) {
        self.report = report
    }

    @MainActor func onInstallComplete(folder: URL) {
        let completion = Date()
        Task { [accounting, receipt, itemId] in
            if let receipt = await receipt.value {
                await accounting.saved(code: itemId, receipt: receipt, at: completion)
            }
        }
        UsageAnalytics.shared.packImportSucceeded(source: .store, install: report)
        updateItem {
            $0.downloading = false
            $0.installing = false
            $0.downloaded = true
            $0.installedFolder = folder
        }
        viewModel?.onInstalled?(folder)
    }

    @MainActor func onError(_ error: Error) {
        receipt.cancel()
        UsageAnalytics.shared.packImportFailed(source: .store, error: error)
        updateItem {
            $0.downloading = false
            $0.installing = false
            $0.downloadFailed = true
        }
        if let viewModel, !viewModel.isInView {
            viewModel.hasUnseenFailure = true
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
