import AVFoundation
import Foundation
import os
import Testing
@testable import unipad

/// A store pack received as its MP3 edition becomes the pack people always got; whenever that
/// cannot be done, nothing of it stays and the original is received.
@MainActor
struct Mp3EditionDownloadTests {
    private let root: URL
    private let workspace: URL
    private let stagingRoot: URL
    private let session: URLSession
    private let editionHost = "stub-edition-\(UUID().uuidString.lowercased()).test"
    private let originalHost = "stub-original-\(UUID().uuidString.lowercased()).test"

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appending(path: "Mp3EditionDownloadTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        workspace = root.appending(path: "packs", directoryHint: .isDirectory)
        stagingRoot = root.appending(path: "staging", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        session = URLSession(configuration: configuration)
        let original = Self.originalZip
        StubURLProtocol.register(host: originalHost, .init(status: 200, chunks: [original], contentLength: original.count))
    }

    private func cleanUp() {
        StubURLProtocol.remove(host: editionHost)
        StubURLProtocol.remove(host: originalHost)
        session.invalidateAndCancel()
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - Packs

    private static let soundCount = 6

    private static func files(title: String, keySoundSuffix: String, sounds: (Int) throws -> (String, Data)) rethrows -> [(name: String, data: Data)] {
        let keySound = (0..<soundCount).map { "1 1 \($0 + 1) \($0).\(keySoundSuffix)\n" }.joined()
        return try [
            ("info", Data("title=\(title)\nproducerName=Tester\nbuttonX=8\nbuttonY=8\nchain=1\n".utf8)),
            ("keySound", Data(keySound.utf8)),
        ] + (0..<soundCount).map(sounds)
    }

    private static let originalZip = TestZip.stored(files(title: "Original", keySoundSuffix: "wav") { ("sounds/\($0).wav", Data(repeating: 7, count: 1024)) })

    private static func editionZip() throws -> Data {
        let mp3 = try Data(contentsOf: EditionFixture.mp3)
        return TestZip.stored(files(title: "Edition", keySoundSuffix: "mp3") { ("sounds/\($0).mp3", mp3) })
    }

    private func serveEdition() throws {
        let zip = try Self.editionZip()
        StubURLProtocol.register(host: editionHost, .init(status: 200, chunks: [zip], contentLength: zip.count))
    }

    private func download(
        _ recorder: EditionRecorder,
        decode: Mp3EditionExpander.Decode? = nil,
        backgroundTime: BackgroundTime = .system,
        retryTime: FakeRetryTime = FakeRetryTime()
    ) async {
        let expander = decode.map { Mp3EditionExpander(decode: $0) } ?? Mp3EditionExpander()
        await UniPackDownloader(session: session, stagingRoot: stagingRoot, retryTime: retryTime.time,
                                expander: expander, backgroundTime: backgroundTime).download(
            title: "pack", url: "https://\(originalHost)/pack.zip", mp3Edition: "https://\(editionHost)/pack.zip",
            workspace: workspace, folderName: "pack", preKnownFileSize: 1_000_000, delegate: recorder
        )
    }

    private func contents(_ folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }

    private func title() throws -> String {
        let pack = UniPackFolder(rootFolder: workspace.appending(path: "pack"))
        pack.load()
        pack.loadDetail()
        #expect(!pack.criticalError)
        #expect(pack.soundCount == Self.soundCount)
        return pack.title
    }

    private func expectInstalledOriginal(_ recorder: EditionRecorder, as edition: PackInstallReport.Edition) throws {
        #expect(recorder.errors.isEmpty)
        #expect(recorder.installs == 1)
        #expect(try title() == "Original")
        #expect(contents(workspace) == ["pack"])
        #expect(contents(stagingRoot).isEmpty)
        #expect(recorder.report?.edition == edition)
        #expect(recorder.report?.decoding == nil)
        #expect(StubURLProtocol.requests(host: originalHost).count == 1)
        #expect(recorder.starts == 2, "progress of the edition was not taken back")
    }

    // MARK: - Installing the edition

    @Test func editionIsStoredWithWaveSoundsAndTheOriginalIsNotAskedFor() async throws {
        defer { cleanUp() }
        try serveEdition()
        let recorder = EditionRecorder()

        await download(recorder)

        #expect(recorder.errors.isEmpty)
        #expect(try title() == "Edition")
        let pack = workspace.appending(path: "pack")
        #expect(contents(pack.appending(path: "sounds")) == (0..<Self.soundCount).map { "\($0).wav" })
        #expect(try String(contentsOf: pack.appending(path: "keySound"), encoding: .utf8)
            == (0..<Self.soundCount).map { "1 1 \($0 + 1) \($0).wav\n" }.joined())
        #expect(contents(pack) == ["info", "keySound", "sounds"])
        #expect(contents(stagingRoot).isEmpty)
        #expect(StubURLProtocol.requests(host: originalHost).isEmpty)
        #expect(recorder.report?.edition == .mp3)
        #expect(recorder.report?.decoding != nil)
        #expect(recorder.installs == 1)
    }

    @Test func progressFollowsTheEditionsOwnSizeAndThenEachDecodedSound() async throws {
        defer { cleanUp() }
        try serveEdition()
        let recorder = EditionRecorder()

        await download(recorder)

        #expect(recorder.percents.last == 100, "the original's size was used for the edition")
        #expect(recorder.decoded.map(\.done) == Array(0...Self.soundCount))
        #expect(recorder.decoded.allSatisfy { $0.total == Self.soundCount })
    }

    @Test func brokenConnectionResumesTheEdition() async throws {
        defer { cleanUp() }
        let zip = try Self.editionZip(), split = 8192
        StubURLProtocol.register(host: editionHost, scripts: [
            .init(status: 200, chunks: [zip.prefix(split)], contentLength: zip.count, failure: URLError(.networkConnectionLost),
                  headers: ["Accept-Ranges": "bytes", "ETag": "\"one\""]),
            .init(status: 206, chunks: [zip.dropFirst(split)], contentLength: zip.count - split,
                  headers: ["Content-Range": "bytes \(split)-\(zip.count - 1)/\(zip.count)", "ETag": "\"one\""]),
        ])
        let recorder = EditionRecorder()

        await download(recorder)

        #expect(recorder.errors.isEmpty)
        #expect(try title() == "Edition")
        let requests = StubURLProtocol.requests(host: editionHost)
        #expect(requests.map { $0.value(forHTTPHeaderField: "Range") } == [nil, "bytes=\(split)-"])
        #expect(StubURLProtocol.requests(host: originalHost).isEmpty)
        #expect(recorder.report?.edition == .mp3)
    }

    // MARK: - Losing the connection

    private static let noConnection = StubURLProtocol.Script(status: 200, chunks: [], failure: URLError(.notConnectedToInternet),
                                                             failureBeforeResponse: true)

    /// Sends the bytes of `zip` in `range` to a request for all from its start; the connection is
    /// lost after them unless they reach the end.
    private static func part(of zip: Data, _ range: Range<Int>) -> StubURLProtocol.Script {
        let resumed = range.lowerBound > 0
        var headers = ["Accept-Ranges": "bytes", "ETag": "\"one\""]
        if resumed { headers["Content-Range"] = "bytes \(range.lowerBound)-\(zip.count - 1)/\(zip.count)" }
        return .init(status: resumed ? 206 : 200, chunks: [zip.subdata(in: range)], contentLength: zip.count - range.lowerBound,
                     failure: range.upperBound < zip.count ? URLError(.networkConnectionLost) : nil, headers: headers)
    }

    private func editionRanges() -> [String?] {
        StubURLProtocol.requests(host: editionHost).map { $0.value(forHTTPHeaderField: "Range") }
    }

    /// No try in the first 10 seconds finds a network.
    @Test func tenSecondLossResumesTheEdition() async throws {
        defer { cleanUp() }
        let zip = try Self.editionZip(), split = 8192
        StubURLProtocol.register(host: editionHost, scripts: [Self.part(of: zip, 0..<split)]
            + Array(repeating: Self.noConnection, count: 3) + [Self.part(of: zip, split..<zip.count)])
        let recorder = EditionRecorder(), retryTime = FakeRetryTime()

        await download(recorder, retryTime: retryTime)

        #expect(recorder.errors.isEmpty)
        #expect(try title() == "Edition")
        #expect(retryTime.waits == [.seconds(1), .seconds(2), .seconds(4), .seconds(5)])
        #expect(editionRanges() == [nil] + Array(repeating: "bytes=\(split)-", count: 4))
        #expect(StubURLProtocol.requests(host: originalHost).isEmpty)
        #expect(recorder.report?.edition == .mp3)
        #expect(recorder.installs == 1)
        #expect(recorder.starts == 1)
        #expect(recorder.percents == recorder.percents.sorted(), "progress went back while waiting")
    }

    @Test func lossPastTheWindowFailsWithoutAskingForTheOriginal() async throws {
        defer { cleanUp() }
        let zip = try Self.editionZip()
        StubURLProtocol.register(host: editionHost, scripts: [Self.part(of: zip, 0..<8192), Self.noConnection])
        let recorder = EditionRecorder(), retryTime = FakeRetryTime()

        await download(recorder, retryTime: retryTime)

        #expect(retryTime.waits == FakeRetryTime.wholeWindow)
        expectLost(recorder)
    }

    /// Two losses of 57 seconds each, together longer than one window.
    @Test func newBytesStartTheWindowAgain() async throws {
        defer { cleanUp() }
        let zip = try Self.editionZip(), first = 8192, second = 16384
        let loss = Array(repeating: Self.noConnection, count: 12)
        StubURLProtocol.register(host: editionHost, scripts: [Self.part(of: zip, 0..<first)] + loss
            + [Self.part(of: zip, first..<second)] + loss + [Self.part(of: zip, second..<zip.count)])
        let recorder = EditionRecorder(), retryTime = FakeRetryTime()

        await download(recorder, retryTime: retryTime)

        #expect(recorder.errors.isEmpty)
        #expect(try title() == "Edition")
        let waits = Array(FakeRetryTime.wholeWindow.dropLast())
        #expect(retryTime.waits == waits + waits)
        #expect(editionRanges().last == "bytes=\(second)-")
        #expect(StubURLProtocol.requests(host: originalHost).isEmpty)
    }

    /// The app is suspended for an hour while it receives. On return the edition is resumed or,
    /// with the connection still lost, tried for a whole window before it fails.
    @Test(arguments: [true, false])
    func timeSuspendedInTheBackgroundIsNotCounted(connectionIsBack: Bool) async throws {
        defer { cleanUp() }
        let zip = try Self.editionZip(), split = 8192
        var received = Self.part(of: zip, 0..<split)
        received.stallsAfterChunks = true
        StubURLProtocol.register(host: editionHost, scripts: [received, Self.noConnection]
            + (connectionIsBack ? [Self.part(of: zip, split..<zip.count)] : []))
        let app = FakeApp(), recorder = EditionRecorder(), retryTime = FakeRetryTime()
        let task = Task { await download(recorder, backgroundTime: app.time, retryTime: retryTime) }
        try await waitUntil { !recorder.percents.isEmpty }

        app.isInBackground = true
        app.expire()
        try await waitUntil { !retryTime.waits.isEmpty }
        retryTime.advance(by: .seconds(3600))
        try await Task.sleep(for: .milliseconds(300))
        #expect(editionRanges() == [nil], "a connection was tried without time to use it")
        app.isInBackground = false
        await task.value

        #expect(app.running.isEmpty)
        if connectionIsBack {
            #expect(recorder.errors.isEmpty)
            #expect(try title() == "Edition")
            #expect(editionRanges().last == "bytes=\(split)-")
            #expect(StubURLProtocol.requests(host: originalHost).isEmpty)
        } else {
            // The first wait passed while the app was away.
            #expect(retryTime.waits.dropFirst().reduce(.zero, +) == .seconds(60))
            expectLost(recorder)
        }
    }

    @Test(arguments: [false, true])
    func cancellingWhileWaitingEndsTheDownloadAtOnce(inBackground: Bool) async throws {
        defer { cleanUp() }
        var received = Self.part(of: try Self.editionZip(), 0..<8192)
        received.stallsAfterChunks = inBackground
        StubURLProtocol.register(host: editionHost, received)
        let app = FakeApp(), recorder = EditionRecorder(), retryTime = FakeRetryTime(holds: !inBackground)
        let task = Task { await download(recorder, backgroundTime: app.time, retryTime: retryTime) }
        if inBackground {
            try await waitUntil { !recorder.percents.isEmpty }
            app.isInBackground = true
            app.expire()
        }
        try await waitUntil { !retryTime.waits.isEmpty }

        task.cancel()
        await task.value

        expectCancelled(recorder)
        #expect(StubURLProtocol.requests(host: editionHost).count == 1)
    }

    @Test func originalHasTheSameWindow() async throws {
        defer { cleanUp() }
        let zip = Self.originalZip, split = 4096
        StubURLProtocol.register(host: editionHost, .init(status: 404, chunks: []))
        StubURLProtocol.register(host: originalHost, scripts: [Self.part(of: zip, 0..<split)]
            + Array(repeating: Self.noConnection, count: 12) + [Self.part(of: zip, split..<zip.count)])
        let recorder = EditionRecorder(), retryTime = FakeRetryTime()

        await download(recorder, retryTime: retryTime)

        #expect(recorder.errors.isEmpty)
        #expect(try title() == "Original")
        #expect(retryTime.waits == Array(FakeRetryTime.wholeWindow.dropLast()))
        #expect(StubURLProtocol.requests(host: originalHost).last?.value(forHTTPHeaderField: "Range") == "bytes=\(split)-")
        #expect(recorder.report?.edition == .original)
        #expect(recorder.installs == 1)
    }

    private func expectLost(_ recorder: EditionRecorder) {
        #expect(recorder.errors.map { ($0 as? URLError)?.code } == [.notConnectedToInternet])
        #expect(recorder.installs == 0)
        #expect(StubURLProtocol.requests(host: originalHost).isEmpty)
        #expect(contents(workspace).isEmpty)
        #expect(contents(stagingRoot).isEmpty)
    }

    // MARK: - Falling back to the original

    @Test func missingEditionIsAskedForOnceAndTheOriginalInstalled() async throws {
        defer { cleanUp() }
        StubURLProtocol.register(host: editionHost, .init(status: 404, chunks: []))
        let recorder = EditionRecorder()

        await download(recorder)

        try expectInstalledOriginal(recorder, as: .original)
        #expect(StubURLProtocol.requests(host: editionHost).count == 1)
    }

    @Test func editionTheServerFailsToSendGivesWayToTheOriginal() async throws {
        defer { cleanUp() }
        StubURLProtocol.register(host: editionHost, .init(status: 503, chunks: []))
        let recorder = EditionRecorder(), retryTime = FakeRetryTime()

        await download(recorder, retryTime: retryTime)

        try expectInstalledOriginal(recorder, as: .originalAfterMp3)
        #expect(StubURLProtocol.requests(host: editionHost).count == 1, "the edition has the tries an original has")
        #expect(retryTime.waits.isEmpty)
    }

    /// The third sound fails after others were stored: with a decoder error, or with no space left.
    @Test(arguments: [
        Mp3EditionExpander.Failure.undecodable("2.mp3") as any Error & Sendable,
        CocoaError(.fileWriteOutOfSpace),
    ])
    func soundThatCannotBeDecodedOrStoredGivesWayToTheOriginal(failure: any Error & Sendable) async throws {
        defer { cleanUp() }
        try serveEdition()
        let recorder = EditionRecorder()

        await download(recorder, decode: { mp3, wav in
            if mp3.lastPathComponent == "2.mp3" { throw failure }
            try Mp3WaveWriter.write(mp3, to: wav)
        })

        try expectInstalledOriginal(recorder, as: .originalAfterMp3)
    }

    @Test func editionThatIsNoPackGivesWayToTheOriginal() async throws {
        defer { cleanUp() }
        let zip = TestZip.stored([("readme.txt", Data("not a pack".utf8))])
        StubURLProtocol.register(host: editionHost, .init(status: 200, chunks: [zip], contentLength: zip.count))
        let recorder = EditionRecorder()

        await download(recorder)

        try expectInstalledOriginal(recorder, as: .originalAfterMp3)
    }

    @Test func failingBothReportsOneError() async throws {
        defer { cleanUp() }
        StubURLProtocol.register(host: editionHost, .init(status: 404, chunks: []))
        StubURLProtocol.register(host: originalHost, .init(status: 500, chunks: []))
        let recorder = EditionRecorder()

        await download(recorder)

        #expect(recorder.errors.count == 1)
        #expect(recorder.installs == 0)
        #expect(contents(workspace).isEmpty)
        #expect(contents(stagingRoot).isEmpty)
    }

    // MARK: - Leaving while it runs

    @Test func cancellingWhileReceivingNeverStartsTheOriginal() async throws {
        defer { cleanUp() }
        StubURLProtocol.register(host: editionHost, .init(status: 200, chunks: [Data(repeating: 1, count: 100_000)],
                                                         contentLength: 10_000_000, stallsAfterChunks: true))
        let recorder = EditionRecorder()

        let task = Task { await download(recorder) }
        try await waitUntil { !recorder.percents.isEmpty }
        task.cancel()
        await task.value

        expectCancelled(recorder)
    }

    @Test func cancellingWhileDecodingNeverStartsTheOriginal() async throws {
        defer { cleanUp() }
        try serveEdition()
        let recorder = EditionRecorder()
        let gate = DecodeGate()

        let task = Task { await download(recorder, decode: gate.decode) }
        try await waitUntil { gate.started > 0 }
        task.cancel()
        await task.value

        expectCancelled(recorder)
    }

    private func expectCancelled(_ recorder: EditionRecorder) {
        #expect(recorder.errors.count == 1)
        #expect(recorder.errors.first?.isUsageCancellation == true)
        #expect(recorder.installs == 0)
        #expect(StubURLProtocol.requests(host: originalHost).isEmpty)
        #expect(contents(workspace).isEmpty)
        #expect(contents(stagingRoot).isEmpty)
    }

    /// Whatever is on disk while sounds are decoded is what a killed app leaves behind.
    @Test func appKilledWhileDecodingLeavesNoPackAndTheNextLaunchCleansUp() async throws {
        defer { cleanUp() }
        try serveEdition()
        let gate = DecodeGate()
        let recorder = EditionRecorder()
        let task = Task { await download(recorder, decode: gate.decode) }
        try await waitUntil { gate.started > 0 }

        #expect(contents(workspace).isEmpty)
        #expect(contents(stagingRoot).count == 1)
        let left = root.appending(path: "left", directoryHint: .isDirectory)
        try FileManager.default.copyItem(at: stagingRoot, to: left)
        await UniPackStaging.removeLeftovers(in: left).value
        #expect(contents(left).isEmpty)

        gate.open()
        await task.value
        #expect(recorder.installs == 1)
    }

    /// The system takes back the time it gave while sounds are decoded in the background: no
    /// further sound starts until the app returns, and the pack is then finished from there.
    @Test func decodingWaitsInTheBackgroundOnceItsTimeIsUpAndFinishesOnReturn() async throws {
        defer { cleanUp() }
        try serveEdition()
        let app = FakeApp()
        let gate = DecodeGate()
        let recorder = EditionRecorder()
        let task = Task { await download(recorder, decode: gate.decode, backgroundTime: app.time) }
        try await waitUntil { gate.started > 0 }
        let parallel = Mp3EditionExpander().parallelism
        try await waitUntil { gate.started == parallel }

        app.isInBackground = true
        app.expire()
        #expect(app.running.isEmpty, "time that ran out was not given back")
        gate.open()
        try await waitUntil { recorder.decoded.last?.done == parallel }
        try await Task.sleep(for: .milliseconds(300))
        #expect(gate.started == parallel, "a sound was started without time to finish it")
        #expect(recorder.installs == 0)

        app.isInBackground = false
        await task.value
        #expect(recorder.errors.isEmpty)
        #expect(recorder.report?.edition == .mp3)
        #expect(gate.started == Self.soundCount, "a sound was decoded twice")
        #expect(app.begun == 2, "each waiting sound asked for time of its own")
        #expect(app.running.isEmpty)
        #expect(StubURLProtocol.requests(host: originalHost).isEmpty)
        #expect(contents(stagingRoot).isEmpty)
    }

    // MARK: - In the store

    private actor Accounting: DownloadAccounting {
        private(set) var saved: [String] = []
        func issueReceipt(code: String) async -> DownloadReceipt? {
            DownloadReceipt(receipt: "receipt", expiresAt: .distantFuture)
        }
        func saved(code: String, receipt: DownloadReceipt, at completion: Date) async { saved.append(receipt.receipt) }
    }

    /// The store row while its pack is decoded, after a fallback, and what is counted at the end.
    @Test(arguments: [false, true])
    func storeRowShowsDecodingAndOneDownloadIsCounted(fails: Bool) async throws {
        defer { cleanUp() }
        try serveEdition()
        let gate = DecodeGate()
        let accounting = Accounting()
        let id = "mp3-edition-\(UUID().uuidString)"
        let edition = "https://\(editionHost)/pack.zip"
        let vm = StoreViewModel(accounting: accounting, makeDownloader: { [session, stagingRoot] in
            UniPackDownloader(session: session, stagingRoot: stagingRoot, retryTime: FakeRetryTime().time, expander: .init(parallelism: 1) { mp3, wav in
                try await gate.decode(mp3, wav)
                if fails { throw Mp3EditionExpander.Failure.undecodable(mp3.lastPathComponent) }
            })
        }, mp3Edition: { _ in edition })
        vm.storeItems = [.init(id: id, title: "Pack", producerName: "Tests", downloadURL: "https://\(originalHost)/pack.zip",
                               downloadCount: 0, isLED: false, isAutoPlay: false, downloaded: false)]
        defer { vm.storeItems[0].installedFolder.map { try? FileManager.default.removeItem(at: $0) } }

        vm.startDownload(vm.storeItems[0])
        try await waitUntil { gate.started > 0 }
        #expect(vm.storeItems[0].installing)
        #expect(vm.storeItems[0].soundsToDecode == Self.soundCount)
        #expect(vm.storeItems[0].percent == 0)
        #expect(vm.storeItems[0].statusText == "\(String(localized: "importing")) 0%")
        gate.open()
        try await waitUntil { !vm.storeItems[0].downloading }

        #expect(vm.storeItems[0].downloaded)
        #expect(vm.storeItems[0].soundsToDecode == (fails ? 0 : Self.soundCount))
        #expect(vm.storeItems[0].decodeProgress == nil)
        var saved: [String] = []
        for _ in 0..<100 where saved.isEmpty {
            saved = await accounting.saved
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(await accounting.saved == ["receipt"])
        #expect(StubURLProtocol.requests(host: originalHost).count == (fails ? 1 : 0))
    }

    @Test func decodedShareIsShownInTheRow() {
        defer { cleanUp() }
        var item = StoreViewModel.StoreItem(id: "a", title: "a", producerName: "Tests", downloadCount: 0,
                                            isLED: false, isAutoPlay: false, downloaded: false)
        item.downloading = true
        item.receivedBytes = 100
        item.totalBytes = 100
        item.installing = true
        #expect(item.share == nil, "the row's bar stands still at an unknown share")
        #expect(item.percent == nil)
        #expect(item.statusText == String(localized: "importing"))
        item.decodedSounds = 113
        item.soundsToDecode = 227
        #expect(item.progress == nil)
        #expect(item.share == 113.0 / 227)
        #expect(item.percent == 49)
        #expect(item.statusText == "\(String(localized: "importing")) 49%")
    }

    @Test(arguments: [
        ("https://unipack.unipad.io/store/_Faded.zip", "https://unipack.unipad.io/variants/mp3-192k/_Faded.zip"),
        ("https://unipack.unipad.io/store/a%20b%231.zip?x=1#y", "https://unipack.unipad.io/variants/mp3-192k/a%20b%231.zip"),
        ("https://unipack.unipad.io/store/.zip", nil),
        ("https://unipack.unipad.io/store/sub/a.zip", nil),
        ("https://unipack.unipad.io/other/a.zip", nil),
        ("http://unipack.unipad.io/store/a.zip", nil),
        ("https://unipack.unipad.io:8443/store/a.zip", nil),
        ("https://example.com/store/a.zip", nil),
        ("", nil),
    ] as [(String, String?)])
    func editionAddressOfAStorePack(original: String, edition: String?) {
        defer { cleanUp() }
        #expect(StorePackEdition.mp3URL(for: original) == edition)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(20)
        while !condition() {
            guard ContinuousClock.now < deadline else {
                Issue.record("timed out")
                throw CancellationError()
            }
            try await Task.sleep(for: .milliseconds(5))
        }
    }
}

/// The pack rewriting itself, without a download.
struct Mp3EditionExpanderTests {
    private let root = FileManager.default.temporaryDirectory
        .appending(path: "Mp3EditionExpanderTests-\(UUID().uuidString)", directoryHint: .isDirectory)

    private func write(_ files: [String: Data]) throws {
        for (path, data) in files {
            let url = root.appending(path: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
        }
    }

    private func cleanUp() { try? FileManager.default.removeItem(at: root) }

    private func paths() -> [String] {
        (FileManager.default.subpaths(atPath: root.path) ?? []).filter { !root.appending(path: $0).hasDirectoryPath && $0.contains(".") }.sorted()
    }

    /// Marks its output with the file it came from.
    private let mark: Mp3EditionExpander.Decode = { mp3, wav in try Data(mp3.lastPathComponent.utf8).write(to: wav) }

    @Test func onlyTheSoundColumnOfMatchingLinesChanges() async throws {
        defer { cleanUp() }
        let keySound = "\u{FEFF}1 1 1 a.mp3\r\n1 1 2 sub\\b.mp3 2\n\n2 1 1 keep.wav 1 1\r1 2 1  a.mp3  \n1 2 2\tA.MP3\n1 3 1 missing.mp3\n1 a.mp3"
        try write(["keySound": Data(keySound.utf8), "sounds/a.mp3": Data([1]), "sounds/sub/b.mp3": Data([2]),
                   "sounds/unused.mp3": Data([3]), "sounds/keep.wav": Data([4])])

        let count = try await Mp3EditionExpander(decode: mark).expand(root)

        #expect(count == 3)
        #expect(paths() == ["sounds/a.wav", "sounds/keep.wav", "sounds/sub/b.wav", "sounds/unused.wav"])
        let expected = "\u{FEFF}1 1 1 a.wav\r\n1 1 2 sub\\b.wav 2\n\n2 1 1 keep.wav 1 1\r1 2 1  a.wav  \n1 2 2\tA.wav\n1 3 1 missing.mp3\n1 a.mp3"
        #expect(try Data(contentsOf: root.appending(path: "keySound")) == Data(expected.utf8))
        #expect(try Data(contentsOf: root.appending(path: "sounds/keep.wav")) == Data([4]))
        #expect(try Data(contentsOf: root.appending(path: "sounds/sub/b.wav")) == Data("b.mp3".utf8))
    }

    @Test func packWithoutMp3IsLeftAsItIs() async throws {
        defer { cleanUp() }
        try write(["keySound": Data([0xB0, 0xA1]), "sounds/a.wav": Data([1])])
        #expect(try await Mp3EditionExpander(decode: mark).expand(root) == 0)
        #expect(try Data(contentsOf: root.appending(path: "keySound")) == Data([0xB0, 0xA1]))
    }

    @Test func doubtfulPackFailsBeforeAnySoundIsDecoded() async throws {
        let line = Data("1 1 1 a.mp3\n".utf8)
        let packs: [([String: Data], Mp3EditionExpander.Failure)] = [
            (["keySound": line, "sounds/a.mp3": Data([1]), "sounds/A.wav": Data([9])], .nameTaken("a.wav")),
            (["keySound": Data([0x31, 0x20, 0xB0, 0xA1]), "sounds/a.mp3": Data([1])], .unreadableNames),
            (["keySound": line, "sounds/a.mp3": Data([1]), "sounds/\(ImportedSoundPaths.fileName)": Data("{}".utf8)], .unreadableNames),
        ]
        for (files, failure) in packs {
            defer { cleanUp() }
            try write(files)
            await #expect(throws: failure) {
                try await Mp3EditionExpander(decode: { _, _ in Issue.record("decoded") }).expand(root)
            }
        }
    }

    /// Names a disk cannot keep are catalogued on unpacking; the catalog follows the decoded files.
    @Test func cataloguedNamesFollowTheDecodedFiles() async throws {
        defer { cleanUp() }
        let zip = TestZip.stored([
            ("info", Data("title=t\nproducerName=p\nbuttonX=8\nbuttonY=8\nchain=1\n".utf8)),
            ("keySound", Data("1 1 1 소리.mp3\n1 1 2 효과.wav\n".utf8)),
            ("sounds/소리.mp3", Data([1])), ("sounds/효과.wav", Data([2])),
        ])
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let archive = root.appendingPathExtension("zip")
        defer { try? FileManager.default.removeItem(at: archive) }
        try zip.write(to: archive)
        try FileManager.default.unzipItem(at: archive, to: root)
        let sounds = root.appending(path: "sounds")
        #expect(ImportedSoundPaths.read(in: sounds) != nil)

        try await Mp3EditionExpander(decode: mark).expand(root)

        let entries = try #require(ImportedSoundPaths.read(in: sounds))
        #expect(entries.map(\.name).sorted() == ["sounds/소리.wav", "sounds/효과.wav"].sorted())
        #expect(entries.compactMap(\.archiveEntry).sorted() == ["sounds/소리.wav", "sounds/효과.wav"].sorted())
        let pack = UniPackFolder(rootFolder: root)
        pack.load()
        pack.loadDetail()
        #expect(pack.soundCount == 2)
    }

    @Test(arguments: [1, 4, 9])
    func neverMoreThanFourSoundsAtOnce(asked: Int) async throws {
        defer { cleanUp() }
        try write(Dictionary(uniqueKeysWithValues: (0..<24).map { ("sounds/\($0).mp3", Data([1])) }))
        let counts = OSAllocatedUnfairLock(initialState: (now: 0, most: 0))

        try await Mp3EditionExpander(parallelism: asked, decode: { _, wav in
            counts.withLock { $0.now += 1; $0.most = max($0.most, $0.now) }
            try await Task.sleep(for: .milliseconds(10))
            counts.withLock { $0.now -= 1 }
            try Data().write(to: wav)
        }).expand(root)

        let most = counts.withLock { $0.most }
        #expect(most <= min(asked, 4))
        #expect(asked == 1 || most > 1, "sounds were decoded one after another")
    }

    // MARK: - The real decoder

    /// The MP3 was encoded from the WAV; the delay and padding its encoder added must be gone.
    @Test func decodedSoundMatchesTheWaveItWasMadeFrom() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { cleanUp() }
        let decoded = root.appending(path: "decoded.wav")
        try Mp3WaveWriter.write(EditionFixture.mp3, to: decoded)

        let comparison = try SoundComparison(original: EditionFixture.wav, decoded: decoded)
        #expect(comparison.sampleRates == [44_100, 44_100])
        #expect(comparison.channels == [2, 2])
        #expect(comparison.frames[0] == comparison.frames[1])
        #expect(comparison.lag == 0)
        #expect(abs(comparison.loudnessDifference) < 0.5)
        guard case .accepted(let facts) = AudioFileInspection.inspect(url: decoded) else {
            Issue.record("the pack reader refuses the decoded WAV")
            return
        }
        #expect(facts.frames == comparison.frames[0])
    }

    @Test func cutOrForeignFileIsUndecodable() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { cleanUp() }
        let whole = try Data(contentsOf: EditionFixture.mp3)
        for (name, data) in [("cut.mp3", whole.prefix(whole.count / 2)), ("text.mp3", Data("not audio".utf8)), ("empty.mp3", Data())] {
            let mp3 = root.appending(path: name)
            try data.write(to: mp3)
            #expect(throws: Mp3EditionExpander.Failure.undecodable(name)) {
                try Mp3WaveWriter.write(mp3, to: root.appending(path: name + ".wav"))
            }
        }
    }
}

/// Compares every sound of a real pack decoded from its MP3 edition with the original's. Skipped
/// unless `UNIPAD_MP3_EDITION_ZIP` and `UNIPAD_ORIGINAL_ZIP` name the two archives; one JSON line per
/// sound goes to the existing file `UNIPAD_EDITION_REPORT`.
struct Mp3EditionPackTests {
    private static let environment = ProcessInfo.processInfo.environment

    @Test(.enabled(if: environment["UNIPAD_MP3_EDITION_ZIP"] != nil && environment["UNIPAD_ORIGINAL_ZIP"] != nil))
    func decodedPackMatchesItsOriginal() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appending(path: "Mp3EditionPackTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? fm.removeItem(at: root) }
        let edition = root.appending(path: "edition"), original = root.appending(path: "original")
        for (variable, folder) in [("UNIPAD_MP3_EDITION_ZIP", edition), ("UNIPAD_ORIGINAL_ZIP", original)] {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try fm.unzipItem(at: URL(fileURLWithPath: try #require(Self.environment[variable])), to: folder)
            try FileManagerExtensions.unwrapUniPackFolder(at: folder)
        }
        let mp3s = (fm.subpaths(atPath: edition.path) ?? []).filter { $0.lowercased().hasSuffix(".mp3") }

        let count = try await Mp3EditionExpander().expand(edition)

        #expect(count == mp3s.count)
        #expect(Set(fm.subpaths(atPath: edition.path) ?? []) == Set(fm.subpaths(atPath: original.path) ?? []))
        let report = Self.environment["UNIPAD_EDITION_REPORT"].flatMap(FileHandle.init(forWritingAtPath:))
        defer { try? report?.close() }
        try report?.seekToEnd()
        let decoded = Set(mp3s.map { String($0.dropLast(4)) + ".wav" })
        for path in (fm.subpaths(atPath: original.path) ?? []).sorted() {
            let source = original.appending(path: path), result = edition.appending(path: path)
            var isFolder: ObjCBool = false
            guard fm.fileExists(atPath: source.path, isDirectory: &isFolder), !isFolder.boolValue else { continue }
            guard decoded.contains(path) else {
                #expect(fm.contentsEqual(atPath: source.path, andPath: result.path), "\(path) differs")
                continue
            }
            let comparison = try SoundComparison(original: source, decoded: result)
            #expect(comparison.sampleRates[0] == comparison.sampleRates[1], "\(path)")
            #expect(comparison.channels[0] == comparison.channels[1], "\(path)")
            #expect(comparison.frames[0] == comparison.frames[1], "\(path)")
            #expect(comparison.lag == 0, "\(path)")
            #expect(abs(comparison.loudnessDifference) < 1, "\(path)")
            try report?.write(contentsOf: Data((comparison.json(path) + "\n").utf8))
        }
    }
}

// MARK: - Support

/// A decaying noise burst after 0.1 s of silence, 44.1 kHz stereo, and its 192 kbps MP3.
private enum EditionFixture {
    private final class Anchor {}
    static var mp3: URL { Bundle(for: Anchor.self).url(forResource: "edition-burst", withExtension: "mp3")! }
    static var wav: URL { Bundle(for: Anchor.self).url(forResource: "edition-burst", withExtension: "wav")! }
}

private struct SoundComparison {
    var sampleRates: [Double] = []
    var channels: [Int] = []
    var frames: [Int] = []
    /// Frames the decoded sound starts late (positive) or early, by cross-correlation within ±64.
    var lag = 0
    /// Decoded minus original RMS level, in dB; 0 when both are silent.
    var loudnessDifference = 0.0
    /// Correlation of the two at that lag; 1 for identical waves, nil when one is silent.
    var correlation: Double?

    init(original: URL, decoded: URL) throws {
        let files = try [original, decoded].map { try AVAudioFile(forReading: $0) }
        sampleRates = files.map(\.fileFormat.sampleRate)
        channels = files.map { Int($0.fileFormat.channelCount) }
        frames = files.map { Int($0.length) }
        let waves = try files.map(Self.mono)
        let rms = waves.map { wave in (wave.reduce(0) { $0 + Double($1 * $1) } / Double(max(wave.count, 1))).squareRoot() }
        guard rms.allSatisfy({ $0 > 0.000_01 }) else {
            loudnessDifference = rms.allSatisfy { $0 <= 0.000_05 } ? 0 : .infinity
            return
        }
        loudnessDifference = 20 * log10(rms[1] / rms[0])

        // Around the loudest moment, where the start of the sound decides.
        let peak = waves[0].indices.max { abs(waves[0][$0]) < abs(waves[0][$1]) } ?? 0
        let window = max(0, peak - 8_192)..<min(waves[0].count, peak + 8_192)
        func correlation(at shift: Int) -> Double {
            var product = 0.0, first = 0.0, second = 0.0
            for index in window where waves[1].indices.contains(index + shift) {
                let a = Double(waves[0][index]), b = Double(waves[1][index + shift])
                product += a * b; first += a * a; second += b * b
            }
            return product / max((first * second).squareRoot(), .leastNormalMagnitude)
        }
        let best = (-64...64).map { ($0, correlation(at: $0)) }.max { $0.1 < $1.1 }!
        lag = best.0
        self.correlation = best.1
    }

    private static func mono(_ file: AVAudioFile) throws -> [Float] {
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let data = try #require(buffer.floatChannelData), channels = Int(file.processingFormat.channelCount)
        return (0..<Int(buffer.frameLength)).map { frame in
            (0..<channels).reduce(Float(0)) { $0 + data[$1][frame] } / Float(channels)
        }
    }

    func json(_ path: String) -> String {
        "{\"sound\":\"\(path)\",\"rate\":[\(Int(sampleRates[0])),\(Int(sampleRates[1]))],\"channels\":[\(channels[0]),\(channels[1])],"
            + "\"frames\":[\(frames[0]),\(frames[1])],\"lag\":\(lag),"
            + "\"loudness_db\":\(String(format: "%.4f", loudnessDifference)),\"correlation\":\(correlation.map { String(format: "%.6f", $0) } ?? "null")}"
    }
}

/// Holds every decode until opened, then decodes for real. It holds no thread meanwhile: there may
/// be no more of them than sounds decoded at once.
private final class DecodeGate: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: (isOpen: false, started: 0))

    var started: Int { state.withLock { $0.started } }

    func open() { state.withLock { $0.isOpen = true } }

    var decode: Mp3EditionExpander.Decode {
        { [state] mp3, wav in
            state.withLock { $0.started += 1 }
            while !state.withLock({ $0.isOpen }) { try await Task.sleep(for: .milliseconds(5)) }
            try Task.checkCancellation()
            try Mp3WaveWriter.write(mp3, to: wav)
        }
    }
}

/// Stands for the system's background time.
@MainActor
private final class FakeApp {
    var isInBackground = false
    private(set) var begun = 0
    private(set) var running: [Int: @MainActor @Sendable () -> Void] = [:]

    func expire() { running.values.forEach { $0() } }

    var time: BackgroundTime {
        BackgroundTime(
            begin: { onExpired in
                self.begun += 1
                self.running[self.begun] = onExpired
                return self.begun
            },
            end: { self.running[$0] = nil },
            isInBackground: { self.isInBackground }
        )
    }
}

@MainActor
private final class EditionRecorder: UniPackDownloader.Delegate, @unchecked Sendable {
    var starts = 0
    var percents: [Int] = []
    var decoded: [(done: Int, total: Int)] = []
    var report: PackInstallReport?
    var installs = 0
    var errors: [Error] = []

    func onInstallStart() {}
    func onReceiveStart() { starts += 1 }
    func onGetFileSize(fileSize: Int64, contentLength: Int64, preKnownFileSize: Int64) {}
    func onDownloadProgress(percent: Int, downloadedSize: Int64, fileSize: Int64) { percents.append(percent) }
    func onImportStart() {}
    func onDecodeProgress(done: Int, total: Int) { decoded.append((done, total)) }
    func onInstallReport(_ report: PackInstallReport) { self.report = report }
    func onInstallComplete(folder: URL) { installs += 1 }
    func onError(_ error: Error) { errors.append(error) }
}
