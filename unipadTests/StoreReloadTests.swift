import Foundation
import os
import Testing
@testable import unipad

/// The store reads its list again each time its tab shows, including when play or the device screen
/// opened over it closes. Reading it again must not
/// forget a download that is running or failed, nor the selected row.
@MainActor
struct StoreReloadTests {
    private final class ScriptedStore: FirestoreServiceProtocol {
        private let results: OSAllocatedUnfairLock<[Result<[FirestoreStoreItem], URLError>]>

        init(_ results: [Result<[FirestoreStoreItem], URLError>]) {
            self.results = OSAllocatedUnfairLock(initialState: results)
        }

        func fetchStoreItems() async throws -> [FirestoreStoreItem] {
            let result = results.withLock { $0.count > 1 ? $0.removeFirst() : $0[0] }
            return try result.get()
        }

        func fetchStoreItemCount() async throws -> Int { 0 }
        func incrementDownloadCount(for itemId: String) async throws {}
    }

    private final class LibraryRead {
        private var continuation: CheckedContinuation<[String: URL], Never>?
        private var finished = false
        private(set) var isWaiting = false

        func read() async -> [String: URL] {
            guard !finished else { return [:] }
            return await withCheckedContinuation {
                continuation = $0
                isWaiting = true
            }
        }

        func finish() {
            finished = true
            continuation?.resume(returning: [:])
            continuation = nil
        }
    }

    private let stagingRoot: URL
    private let session: URLSession
    private let host = "stub-\(UUID().uuidString.lowercased()).test"
    private let packId = "store-reload-\(UUID().uuidString)"
    private let otherId = "store-reload-other-\(UUID().uuidString)"

    init() {
        stagingRoot = FileManager.default.temporaryDirectory
            .appending(path: "StoreReloadTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        session = URLSession(configuration: configuration)
    }

    private func cleanUp() {
        StubURLProtocol.remove(host: host)
        session.invalidateAndCancel()
        try? FileManager.default.removeItem(at: stagingRoot)
    }

    private var listing: [FirestoreStoreItem] {
        [packId, otherId].map {
            FirestoreStoreItem(id: $0, title: $0, producer: "Tests", downloadURL: "https://\(host)/pack.zip",
                               fileSize: 0, downloadCount: 0, isLED: false, isAutoPlay: false, timestamp: nil)
        }
    }

    private func makeViewModel(_ results: [Result<[FirestoreStoreItem], URLError>],
                               readInstalledPacks: (() async -> [String: URL])? = nil) -> StoreViewModel {
        StoreViewModel(store: ScriptedStore(results), makeDownloader: { [session, stagingRoot] in
            UniPackDownloader(session: session, stagingRoot: stagingRoot, retryTime: FakeRetryTime().time)
        }, readInstalledPacks: readInstalledPacks)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(10)
        while !condition() {
            guard Date() < deadline else { throw CancellationError() }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private func load(_ vm: StoreViewModel) async throws {
        vm.loadStore()
        try await waitUntil { !vm.isLoading }
    }

    private func row(_ vm: StoreViewModel) throws -> StoreViewModel.StoreItem {
        try #require(vm.storeItems.first { $0.id == packId })
    }

    /// Selects the pack and starts its download, which then waits on the server until released.
    private func startStalledDownload(_ vm: StoreViewModel) async throws {
        StubURLProtocol.register(host: host, .init(status: 200, chunks: [], contentLength: 1024, stallsAfterChunks: true))
        try await load(vm)
        if vm.selectedItem?.id != packId { vm.toggleSelection(try row(vm)) }
        vm.startDownload(try row(vm))
        try await waitUntil { StubURLProtocol.isStalled(host: host) }
    }

    private func endDownload(_ vm: StoreViewModel) async throws {
        StubURLProtocol.release(host: host, .fail(URLError(.networkConnectionLost)))
        try await waitUntil { !vm.storeItems.contains { $0.downloading } }
    }

    @Test func showingTheStoreAgainKeepsTheRunningDownload() async throws {
        defer { cleanUp() }
        let vm = makeViewModel([.success(listing)])
        try await startStalledDownload(vm)
        let before = try row(vm)

        try await load(vm)

        let after = try row(vm)
        #expect(after.downloading, "the running download is no longer shown")
        #expect(after.receivedBytes == before.receivedBytes)
        #expect(after.totalBytes == before.totalBytes)
        #expect(vm.selectedItem?.id == packId)
        #expect(vm.downloadsProgress != nil, "the rail no longer sees a running download")

        vm.startDownload(after)
        try await Task.sleep(for: .milliseconds(300))
        #expect(StubURLProtocol.requests(host: host).count == 1, "a second download of the same pack started")

        try await endDownload(vm)
    }

    @Test func failingToReadTheListAgainKeepsTheRunningDownload() async throws {
        defer { cleanUp() }
        let vm = makeViewModel([.success(listing), .failure(URLError(.notConnectedToInternet))])
        try await startStalledDownload(vm)

        try await load(vm)

        #expect(vm.storeItems.map(\.id) == [packId, otherId])
        #expect(try row(vm).downloading)
        #expect(vm.selectedItem?.id == packId)

        try await endDownload(vm)
    }

    @Test func showingTheStoreAgainDropsAPackDeletedFromTheLibrary() async throws {
        defer { cleanUp() }
        let vm = makeViewModel([.success(listing)])
        try await load(vm)
        vm.toggleSelection(try row(vm))
        let index = try #require(vm.storeItems.firstIndex { $0.id == packId })
        // The previous store visit completed this pack's download. Its folder has since gone.
        vm.storeItems[index].downloaded = true
        vm.storeItems[index].installedFolder = stagingRoot.appending(path: packId)

        try await load(vm)

        let after = try row(vm)
        #expect(!after.downloaded, "a pack deleted in the library still looks installed")
        #expect(after.installedFolder == nil, "Play would open the deleted folder")
        #expect(after.statusText == nil)
        #expect(vm.downloadedCount == 0)
        #expect(vm.selectedItem?.id == packId, "updating installation state lost the selection")
        try await startStalledDownload(vm)
        #expect(try row(vm).downloading, "the deleted pack cannot be downloaded again")
        try await endDownload(vm)
    }

    @Test(arguments: [true, false])
    func aDownloadCompletingInsideLoadStoreKeepsItsPublishedFolder(startedBeforeRead: Bool) async throws {
        let read = LibraryRead()
        let folder = WorkspaceManager.shared.downloadWorkspace.url.appending(path: packId)
        defer {
            read.finish()
            try? FileManager.default.removeItem(at: folder)
            cleanUp()
        }
        let zip = TestZip.stored([
            ("info", Data("title=Reload\nproducerName=Tests\nbuttonX=8\nbuttonY=8\nchain=1\n".utf8)),
            ("keySound", Data("1 1 1 a.wav\n".utf8)),
            ("sounds/a.wav", Data(repeating: 0, count: 8192))
        ])
        StubURLProtocol.register(host: host, .init(status: 200, chunks: [], contentLength: zip.count,
                                                  stallsAfterChunks: true))
        let vm = makeViewModel([.success(listing)], readInstalledPacks: { await read.read() })
        vm.storeItems = [.init(id: packId, title: packId, producerName: "Tests",
                              downloadURL: "https://\(host)/pack.zip", downloadCount: 0,
                              isLED: false, isAutoPlay: false, downloaded: false, isToggle: true)]
        if startedBeforeRead {
            vm.startDownload(try row(vm))
            try await waitUntil { StubURLProtocol.isStalled(host: host) }
        }
        vm.loadStore()
        try await waitUntil { read.isWaiting }
        if !startedBeforeRead {
            vm.startDownload(try row(vm))
            try await waitUntil { StubURLProtocol.isStalled(host: host) }
        }
        StubURLProtocol.release(host: host, .finish([zip]))
        try await waitUntil { (try? row(vm).downloaded) == true }
        let published = try #require(try row(vm).installedFolder)
        #expect(FileManager.default.fileExists(atPath: published.appending(path: "info").path))

        read.finish()
        try await waitUntil { !vm.isLoading }

        let after = try row(vm)
        #expect(after.downloaded, "the library scan forgot a download completed while it was reading")
        #expect(after.installedFolder == published)
        #expect(vm.downloadedCount == 1)
        #expect(vm.selectedItem?.id == packId)
        if after.downloaded {
            vm.startDownload(after)
            #expect(!vm.storeItems.contains { $0.downloading }, "an installed pack was downloaded twice")
            #expect(StubURLProtocol.requests(host: host).count == 1)
        }
    }

    @Test func showingTheStoreAgainKeepsTheFailedMark() async throws {
        defer { cleanUp() }
        StubURLProtocol.register(host: host, .init(status: 404, chunks: []))
        let vm = makeViewModel([.success(listing)])
        try await load(vm)
        vm.toggleSelection(try row(vm))
        vm.startDownload(try row(vm))
        try await waitUntil { (try? row(vm).downloadFailed) == true }

        try await load(vm)

        let after = try row(vm)
        #expect(after.downloadFailed)
        #expect(after.statusText == String(localized: "failed"))
        #expect(vm.selectedItem?.id == packId)
    }
}
