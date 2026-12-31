import Foundation
import Testing
@testable import unipad

/// The downloader writes the body to disk chunk by chunk, reports progress, and leaves nothing
/// behind (and deletes nothing it did not create) when the transfer fails or is cancelled, even
/// while another download of the same name is in flight.
@MainActor
struct UniPackDownloaderTests {
    private let workspace: URL
    private let stagingRoot: URL
    private let session: URLSession
    private let host = "stub-\(UUID().uuidString.lowercased()).test"
    private let otherHost = "stub-\(UUID().uuidString.lowercased()).test"

    init() throws {
        workspace = FileManager.default.temporaryDirectory
            .appending(path: "UniPackDownloaderTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        stagingRoot = workspace.appendingPathExtension("staging")
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        session = URLSession(configuration: configuration)
    }

    private func cleanUp() {
        StubURLProtocol.remove(host: host)
        StubURLProtocol.remove(host: otherHost)
        session.invalidateAndCancel()
        try? FileManager.default.removeItem(at: workspace)
        try? FileManager.default.removeItem(at: stagingRoot)
    }

    private func workspaceContents() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: workspace.path).sorted()
    }

    private func download(
        _ recorder: RecordingDelegate, from host: String? = nil, folderName: String = "pack", preKnownFileSize: Int64 = 0,
        retryTime: FakeRetryTime = FakeRetryTime()
    ) async {
        await UniPackDownloader(session: session, stagingRoot: stagingRoot, retryTime: retryTime.time).download(
            title: "pack",
            url: "https://\(host ?? self.host)/pack.zip",
            workspace: workspace,
            folderName: folderName,
            preKnownFileSize: preKnownFileSize,
            delegate: recorder
        )
    }

    @Test func writesEveryChunkInOrderAndReportsFullProgress() async throws {
        defer { cleanUp() }
        let chunks = (0..<40).map { i in Data(repeating: UInt8(i), count: 64 * 1024 + i) }
        let body = chunks.reduce(Data(), +)
        StubURLProtocol.register(host: host, .init(status: 200, chunks: chunks, contentLength: body.count))
        let recorder = RecordingDelegate(stagingRoot: stagingRoot)

        await download(recorder)

        #expect(recorder.zipAtImportStart == body)
        #expect(recorder.percents.last == 100)
        #expect(recorder.percents == recorder.percents.sorted())
        #expect(recorder.lastDownloadedSize == Int64(body.count))
        // The body is not a ZIP, so extraction fails and both the ZIP and the folder are removed.
        #expect(recorder.error != nil)
        #expect(try workspaceContents().isEmpty)
    }

    @Test func httpErrorIsReportedAndLeavesNothing() async throws {
        defer { cleanUp() }
        StubURLProtocol.register(host: host, .init(status: 404, chunks: [Data("missing".utf8)]))
        let recorder = RecordingDelegate()

        await download(recorder)

        guard case .httpError(statusCode: 404)? = recorder.error as? UniPackDownloader.DownloadError else {
            Issue.record("expected httpError(404), got \(String(describing: recorder.error))")
            return
        }
        #expect(!recorder.importStarted)
        #expect(StubURLProtocol.requests(host: host).count == 1)
        #expect(try workspaceContents().isEmpty)
    }

    @Test func failureMidTransferLeavesNothingAndKeepsInstalledPack() async throws {
        defer { cleanUp() }
        let installed = workspace.appending(path: "pack", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: installed, withIntermediateDirectories: true)
        try Data("title=Installed\n".utf8).write(to: installed.appending(path: "info"))
        StubURLProtocol.register(host: host, .init(
            status: 200,
            chunks: [Data(repeating: 1, count: 100_000)],
            contentLength: 1_000_000,
            failure: URLError(.networkConnectionLost)
        ))
        let recorder = RecordingDelegate()

        await download(recorder)

        #expect((recorder.error as? URLError)?.code == .networkConnectionLost)
        #expect(!recorder.importStarted)
        #expect(try workspaceContents() == ["pack"])
        #expect(try Data(contentsOf: installed.appending(path: "info")) == Data("title=Installed\n".utf8))
    }

    @Test func cancellationStopsTheTransferAndLeavesNothing() async throws {
        defer { cleanUp() }
        StubURLProtocol.register(host: host, .init(
            status: 200,
            chunks: [Data(repeating: 1, count: 100_000)],
            contentLength: 10_000_000,
            stallsAfterChunks: true
        ))
        let recorder = RecordingDelegate()

        let task = Task { await download(recorder) }
        let deadline = ContinuousClock.now + .seconds(10)
        while recorder.percents.isEmpty, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(!recorder.percents.isEmpty)
        task.cancel()
        await task.value

        #expect(recorder.error?.isUsageCancellation == true)
        #expect(!recorder.importStarted)
        #expect(StubURLProtocol.requests(host: host).count == 1)
        #expect(try workspaceContents().isEmpty)
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: stagingRoot.path)) ?? []).isEmpty)
    }

    @Test func resumesAfterConnectionLossWithoutDuplicatingBytes() async throws {
        defer { cleanUp() }
        let body = Self.packZip(title: "Resumed")
        let split = 4096
        StubURLProtocol.register(host: host, scripts: [
            .init(status: 200, chunks: [body.prefix(split)], contentLength: body.count,
                  failure: URLError(.networkConnectionLost),
                  headers: ["Accept-Ranges": "bytes", "ETag": "\"version-one\""]),
            .init(status: 206, chunks: [body.dropFirst(split)], contentLength: body.count - split,
                  headers: ["Content-Range": "bytes \(split)-\(body.count - 1)/\(body.count)"]),
        ])
        let recorder = RecordingDelegate(stagingRoot: stagingRoot)
        await download(recorder)
        #expect(recorder.error == nil)
        #expect(recorder.zipAtImportStart == body)
        #expect(recorder.percents == recorder.percents.sorted())
        #expect(recorder.percents.last == 100)
        let requests = StubURLProtocol.requests(host: host)
        #expect(requests.count == 2)
        #expect(requests.last?.value(forHTTPHeaderField: "Range") == "bytes=\(split)-")
        #expect(requests.last?.value(forHTTPHeaderField: "If-Range") == "\"version-one\"")
    }

    @Test(arguments: [true, false])
    func restartsWhenServerDoesNotResume(advertisesRanges: Bool) async throws {
        defer { cleanUp() }
        let old = Self.packZip(title: "Old")
        let body = Self.packZip(title: "Replacement")
        StubURLProtocol.register(host: host, scripts: [
            .init(status: 200, chunks: [old.prefix(4096)], contentLength: old.count,
                  failure: URLError(.networkConnectionLost),
                  headers: advertisesRanges ? ["Accept-Ranges": "bytes", "ETag": "\"old\""] : [:]),
            .init(status: 200, chunks: [body], contentLength: body.count),
        ])
        let recorder = RecordingDelegate(stagingRoot: stagingRoot)
        await download(recorder)
        #expect(recorder.error == nil)
        #expect(recorder.zipAtImportStart == body)
        #expect(StubURLProtocol.requests(host: host).count == 2)
        if !advertisesRanges {
            #expect(StubURLProtocol.requests(host: host).last?.value(forHTTPHeaderField: "Range") == nil)
        }
    }

    @Test func connectionLostForAMinuteReportsOneFinalNetworkFailure() async throws {
        defer { cleanUp() }
        StubURLProtocol.register(host: host, .init(status: 200, chunks: [], failure: URLError(.networkConnectionLost)))
        let recorder = RecordingDelegate()
        let retryTime = FakeRetryTime()
        await download(recorder, retryTime: retryTime)
        #expect(retryTime.waits == FakeRetryTime.wholeWindow)
        #expect(StubURLProtocol.requests(host: host).count == FakeRetryTime.wholeWindow.count + 1)
        #expect(recorder.errorCount == 1)
        #expect((recorder.error as? URLError)?.code == .networkConnectionLost)
        let sink = UsageAnalyticsTests.RecordingAnalytics()
        UsageAnalytics(sink: sink).packImportFailed(source: .store, error: try #require(recorder.error))
        #expect(sink.events.map(\.parameters) == [
            ["result": "failure", "import_source": "store", "error_type": "network_lost"],
        ])
    }

    /// The server cannot continue a file and always breaks off at the same place: bytes received
    /// again are no progress, so the download still ends.
    @Test func receivingTheSameBytesAgainDoesNotKeepTheDownloadGoing() async throws {
        defer { cleanUp() }
        StubURLProtocol.register(host: host, .init(status: 200, chunks: [Data(repeating: 1, count: 8192)],
                                                  contentLength: 100_000, failure: URLError(.networkConnectionLost)))
        let recorder = RecordingDelegate()
        let retryTime = FakeRetryTime()
        await download(recorder, retryTime: retryTime)
        #expect(retryTime.waits == FakeRetryTime.wholeWindow)
        #expect((recorder.error as? URLError)?.code == .networkConnectionLost)
        #expect(try workspaceContents().isEmpty)
    }

    @Test func serverErrorIsNotTriedAgain() async throws {
        defer { cleanUp() }
        StubURLProtocol.register(host: host, .init(status: 503, chunks: []))
        let recorder = RecordingDelegate()
        let retryTime = FakeRetryTime()
        await download(recorder, retryTime: retryTime)
        #expect(recorder.errorCount == 1)
        #expect(retryTime.waits.isEmpty)
        #expect(StubURLProtocol.requests(host: host).count == 1)
    }

    @Test(arguments: [URLError.timedOut, .notConnectedToInternet, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed,
                      .dataNotAllowed, .internationalRoamingOff, .callIsActive])
    func retriesTransientErrors(code: URLError.Code) async throws {
        defer { cleanUp() }
        let body = Self.packZip(title: "Recovered")
        StubURLProtocol.register(host: host, scripts: [
            .init(status: 200, chunks: [], failure: URLError(code)),
            .init(status: 200, chunks: [body], contentLength: body.count),
        ])
        let recorder = RecordingDelegate()
        await download(recorder)
        #expect(recorder.error == nil)
        #expect(StubURLProtocol.requests(host: host).count == 2)
    }

    @Test(arguments: [URLError.cancelled, .secureConnectionFailed, .badURL])
    func doesNotRetryPermanentErrors(code: URLError.Code) async throws {
        defer { cleanUp() }
        StubURLProtocol.register(host: host, .init(status: 200, chunks: [], failure: URLError(code)))
        let recorder = RecordingDelegate()
        await download(recorder)
        #expect((recorder.error as? URLError)?.code == code)
        #expect(StubURLProtocol.requests(host: host).count == 1)
    }

    @Test func rejectsMismatchedPartialResponse() async throws {
        defer { cleanUp() }
        let body = Self.packZip(title: "Never mix bytes")
        StubURLProtocol.register(host: host, scripts: [
            .init(status: 200, chunks: [body.prefix(4096)], contentLength: body.count,
                  failure: URLError(.networkConnectionLost),
                  headers: ["Accept-Ranges": "bytes", "ETag": "\"one\""]),
            .init(status: 206, chunks: [body.dropFirst(4096)], contentLength: body.count - 4096,
                  headers: ["Content-Range": "bytes 0-\(body.count - 4097)/\(body.count)"]),
        ])
        let recorder = RecordingDelegate()
        await download(recorder)
        #expect(recorder.error != nil)
        #expect(!recorder.importStarted)
        #expect(StubURLProtocol.requests(host: host).count == 2)
        #expect(try workspaceContents().isEmpty)
    }

    @Test func cancellationDuringBackoffDoesNotStartAnotherRequest() async throws {
        defer { cleanUp() }
        StubURLProtocol.register(host: host, .init(status: 200, chunks: [Data(repeating: 1, count: 4096)],
                                                  contentLength: 100_000, failure: URLError(.networkConnectionLost)))
        let recorder = RecordingDelegate()
        let retryTime = FakeRetryTime(holds: true)
        let task = Task { await download(recorder, retryTime: retryTime) }
        let deadline = ContinuousClock.now + .seconds(10)
        while retryTime.waits.isEmpty, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(retryTime.waits == [.seconds(1)])
        task.cancel()
        await task.value
        #expect(recorder.error?.isUsageCancellation == true)
        #expect(StubURLProtocol.requests(host: host).count == 1)
    }

    @Test func keepsPartialBytesWhenTheNextConnectionCannotOpen() async throws {
        defer { cleanUp() }
        let body = Self.packZip(title: "Date validated")
        let date = "Mon, 19 Oct 2026 00:00:00 GMT"
        let split = 4096
        StubURLProtocol.register(host: host, scripts: [
            .init(status: 200, chunks: [body.prefix(split)], contentLength: body.count,
                  failure: URLError(.networkConnectionLost),
                  headers: ["Accept-Ranges": "bytes", "ETag": "W/\"weak\"", "Last-Modified": date]),
            .init(status: 200, chunks: [], failure: URLError(.cannotConnectToHost), failureBeforeResponse: true),
            .init(status: 206, chunks: [body.dropFirst(split)], contentLength: body.count - split,
                  headers: ["Content-Range": "bytes \(split)-\(body.count - 1)/\(body.count)", "Last-Modified": date]),
        ])
        let recorder = RecordingDelegate(stagingRoot: stagingRoot)
        await download(recorder)
        #expect(recorder.error == nil)
        #expect(recorder.zipAtImportStart == body)
        let requests = StubURLProtocol.requests(host: host)
        #expect(requests.count == 3)
        #expect(requests.dropFirst().allSatisfy { $0.value(forHTTPHeaderField: "Range") == "bytes=\(split)-" })
        #expect(requests.last?.value(forHTTPHeaderField: "If-Range") == date)
    }

    /// A store item whose name is longer than a file name may be fails like any other write
    /// failure, leaving neither a pack nor a staging folder behind.
    @Test func nameLongerThanAFileNameMayBeFailsAndLeavesNothing() async throws {
        defer { cleanUp() }
        StubURLProtocol.register(host: host, .init(status: 200, chunks: [Self.packZip(title: "Long")]))
        let recorder = RecordingDelegate()

        await download(recorder, folderName: String(repeating: "a", count: 300))

        #expect(recorder.importStarted)
        #expect(recorder.installedFolder == nil)
        #expect(recorder.error != nil)
        #expect(try workspaceContents().isEmpty)
        #expect((try? FileManager.default.contentsOfDirectory(atPath: stagingRoot.path))?.isEmpty ?? true)
    }

    // MARK: - Two downloads of the same name

    private static func packZip(title: String) -> Data {
        TestZip.stored([
            ("info", Data("title=\(title)\nproducerName=Tester\nbuttonX=8\nbuttonY=8\nchain=1\n".utf8)),
            ("keySound", Data("1 1 1 a.wav\n".utf8)),
            ("sounds/a.wav", Data(repeating: 0, count: 8 * 1024)),
        ])
    }

    private func info(in folder: String) throws -> String {
        try String(contentsOf: workspace.appending(path: folder).appending(path: "info"), encoding: .utf8)
    }

    /// URLSession holds back the response until it has enough bytes to sniff the content type.
    private static let stalledHeadSize = 4 * 1024

    /// Starts a download from `otherHost` that writes the first bytes of `body` and then waits for
    /// `StubURLProtocol.release`: the other request overlapping the one under test.
    private func startStalledDownload(
        _ recorder: RecordingDelegate,
        body: Data = Data(repeating: 1, count: 100_000)
    ) async throws -> Task<Void, Never> {
        StubURLProtocol.register(host: otherHost, .init(
            status: 200,
            chunks: [body.prefix(Self.stalledHeadSize)],
            contentLength: body.count,
            stallsAfterChunks: true
        ))
        let task = Task { await download(recorder, from: otherHost) }
        let deadline = ContinuousClock.now + .seconds(10)
        while !StubURLProtocol.isStalled(host: otherHost) || recorder.percents.isEmpty, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(!recorder.percents.isEmpty)
        return task
    }

    private func installPack(title: String, _ recorder: RecordingDelegate) async {
        let zip = Self.packZip(title: title)
        StubURLProtocol.register(host: host, .init(status: 200, chunks: [zip], contentLength: zip.count))
        await download(recorder)
    }

    @Test func cancellingOneOfTwoKeepsTheOtherResultAndTheExistingPack() async throws {
        defer { cleanUp() }
        let existing = workspace.appending(path: "pack", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: existing, withIntermediateDirectories: true)
        try Data("title=Installed\n".utf8).write(to: existing.appending(path: "info"))
        let cancelled = RecordingDelegate()
        let succeeded = RecordingDelegate()

        let other = try await startStalledDownload(cancelled)
        await installPack(title: "Succeeded", succeeded)
        other.cancel()
        await other.value

        #expect(cancelled.error?.isUsageCancellation == true)
        let installed = try #require(succeeded.installedFolder)
        #expect(try workspaceContents() == ["pack", installed.lastPathComponent].sorted())
        #expect(try info(in: installed.lastPathComponent).contains("title=Succeeded"))
        #expect(try info(in: "pack") == "title=Installed\n")
    }

    @Test func failingOneOfTwoKeepsTheOtherResult() async throws {
        defer { cleanUp() }
        let failed = RecordingDelegate()
        let succeeded = RecordingDelegate()

        let other = try await startStalledDownload(failed)
        await installPack(title: "Succeeded", succeeded)
        StubURLProtocol.release(host: otherHost, .fail(URLError(.networkConnectionLost)))
        await other.value

        #expect((failed.error as? URLError)?.code == .networkConnectionLost)
        let installed = try #require(succeeded.installedFolder)
        #expect(try workspaceContents() == [installed.lastPathComponent])
        #expect(try info(in: installed.lastPathComponent).contains("title=Succeeded"))
    }

    @Test func twoOverlappingSuccessesInstallSeparately() async throws {
        defer { cleanUp() }
        let second = RecordingDelegate()
        let first = RecordingDelegate()

        let secondZip = Self.packZip(title: "Second")
        let other = try await startStalledDownload(second, body: secondZip)
        await installPack(title: "First", first)
        StubURLProtocol.release(host: otherHost, .finish([secondZip.dropFirst(Self.stalledHeadSize)]))
        await other.value

        #expect(first.error == nil)
        #expect(second.error == nil)
        let firstFolder = try #require(first.installedFolder).lastPathComponent
        let secondFolder = try #require(second.installedFolder).lastPathComponent
        #expect(firstFolder != secondFolder)
        #expect(try workspaceContents() == ["pack", "pack (2)"])
        #expect(try info(in: firstFolder).contains("title=First"))
        #expect(try info(in: secondFolder).contains("title=Second"))
    }

    @Test func retryAfterFailureInstallsUnderTheOriginalName() async throws {
        defer { cleanUp() }
        StubURLProtocol.register(host: host, .init(status: 500, chunks: [Data("down".utf8)]))
        let failed = RecordingDelegate()
        await download(failed)
        #expect(failed.error != nil)
        #expect(try workspaceContents().isEmpty)

        let retried = RecordingDelegate()
        await installPack(title: "Retried", retried)

        #expect(retried.error == nil)
        #expect(retried.installedFolder?.lastPathComponent == "pack")
        #expect(try workspaceContents() == ["pack"])
        #expect(try info(in: "pack").contains("title=Retried"))
    }
}

@MainActor
private final class RecordingDelegate: UniPackDownloader.Delegate, @unchecked Sendable {
    private let stagingRoot: URL?
    var percents: [Int] = []
    var lastDownloadedSize: Int64 = 0
    var importStarted = false
    var zipAtImportStart: Data?
    var installedFolder: URL?
    var error: Error?
    var errorCount = 0

    /// `stagingRoot` is where the downloader under test stages its archive; give it to read the
    /// archive as it stands when unpacking starts.
    init(stagingRoot: URL? = nil) {
        self.stagingRoot = stagingRoot
    }

    func onInstallStart() {}
    func onGetFileSize(fileSize: Int64, contentLength: Int64, preKnownFileSize: Int64) {}

    func onDownloadProgress(percent: Int, downloadedSize: Int64, fileSize: Int64) {
        percents.append(percent)
        lastDownloadedSize = downloadedSize
    }

    func onImportStart() {
        importStarted = true
        guard let stagingRoot,
              let staged = try? FileManager.default.contentsOfDirectory(at: stagingRoot, includingPropertiesForKeys: nil),
              staged.count == 1 else { return }
        zipAtImportStart = try? Data(contentsOf: staged[0].appending(path: "download.zip"))
    }

    func onInstallComplete(folder: URL) { installedFolder = folder }
    func onError(_ error: Error) { errorCount += 1; self.error = error }
}
