import Foundation
import os.log
#if os(iOS)
import UIKit
#endif

actor UniPackDownloader {
    private let logger = Logger(subsystem: "com.kimjisub.unipad", category: "Downloader")

    enum DownloadError: LocalizedError {
        case emptyResponse
        case criticalError(String)
        case cancelled
        case httpError(statusCode: Int)
        case writeFailed
        case invalidResponse

        var errorDescription: String? {
            switch self {
            case .emptyResponse: return "Empty response body"
            case .httpError(let statusCode): return "Server returned HTTP \(statusCode)"
            case .writeFailed: return "Could not write the downloaded file"
            case .invalidResponse: return "Server returned an invalid partial response"
            case .criticalError(let msg): return "Critical error: \(msg)"
            case .cancelled: return "Download cancelled"
            }
        }
    }

    protocol Delegate: AnyObject, Sendable {
        @MainActor func onInstallStart()
        @MainActor func onGetFileSize(fileSize: Int64, contentLength: Int64, preKnownFileSize: Int64)
        @MainActor func onDownloadProgress(percent: Int, downloadedSize: Int64, fileSize: Int64)
        @MainActor func onImportStart()
        @MainActor func onInstallComplete(folder: URL)
        @MainActor func onError(_ error: Error)
        /// An edition of the pack starts to be received; what an earlier one reported is void.
        @MainActor func onReceiveStart()
        /// Sounds decoded so far, between `onImportStart` and `onInstallComplete`.
        @MainActor func onDecodeProgress(done: Int, total: Int)
        /// Comes right before `onInstallComplete`.
        @MainActor func onInstallReport(_ report: PackInstallReport)
    }

    private let importer = UniPackImporter()
    private let session: URLSession
    private let stagingRoot: URL
    private let retryTime: DownloadRetryTime
    private let expander: Mp3EditionExpander
    private let backgroundTime: BackgroundTime

    /// Chunks are written to disk on the session's delegate queue, so downloads get their own
    /// session instead of occupying the queue that `URLSession.shared` callbacks share.
    private static let downloadSession: URLSession = {
        let configuration = URLSessionConfiguration.default
#if DEBUG || UNIPAD_RELEASE_TESTS
        ReleaseTestSupport.configure(configuration)
#endif
        return URLSession(configuration: configuration)
    }()

    init(
        session: URLSession = downloadSession,
        stagingRoot: URL = UniPackStaging.defaultRoot,
        retryTime: DownloadRetryTime = .system,
        expander: Mp3EditionExpander = Mp3EditionExpander(),
        backgroundTime: BackgroundTime = .system
    ) {
        self.session = session
        self.stagingRoot = stagingRoot
        self.retryTime = retryTime
        self.expander = expander
        self.backgroundTime = backgroundTime
    }

    /// Receives a pack and adds it to `workspace`. With `mp3Edition`, that smaller edition is
    /// received first, under the same retry and resume rules as any pack, and its sounds are decoded
    /// to WAV. Only when that cannot be done is everything it left removed and `url` received.
    /// Cancelling, or a connection that stays lost, ends the whole download.
    func download(
        title: String,
        url: String,
        mp3Edition: String? = nil,
        workspace: URL,
        folderName: String,
        preKnownFileSize: Int64 = 0,
        delegate: Delegate?
    ) async {
        await delegate?.onInstallStart()
        let background = await DownloadBackgroundExecution(backgroundTime, now: retryTime.now)

        // The archive and the unpacked pack stay in a staging folder until the pack is complete, so
        // neither a failure nor the app being killed leaves a partial pack in the library.
        var staging: UniPackStaging?

        do {
            guard let requestURL = URL(string: url) else {
                throw DownloadError.emptyResponse
            }

            var report = PackInstallReport(edition: .original, receiving: 0, decoding: nil)
            if let mp3URL = mp3Edition.flatMap(URL.init(string:)) {
                do {
                    let staged = try UniPackStaging(root: stagingRoot)
                    staging = staged
                    // `preKnownFileSize` is the original's size and says nothing about this one.
                    report.decoding = try await receive(from: mp3URL, into: staged, preKnownFileSize: 0, decodesSounds: true,
                                                        receiving: &report.receiving, delegate: delegate, background: background)
                    report.edition = .mp3
                } catch {
                    try Task.checkCancellation()
                    // The original would need the connection that stayed lost.
                    if error.isUsageCancellation || Self.isConnectionLoss(error) { throw error }
                    if case DownloadError.httpError(statusCode: 404) = error {
                        logger.info("No MP3 edition; receiving the original")
                    } else {
                        logger.error("MP3 edition failed, receiving the original: \(error.localizedDescription)")
                        report.edition = .originalAfterMp3
                    }
                    staging?.discard()
                }
            }
            if report.edition != .mp3 {
                let staged = try UniPackStaging(root: stagingRoot)
                staging = staged
                _ = try await receive(from: requestURL, into: staged, preKnownFileSize: preKnownFileSize, decodesSounds: false,
                                      receiving: &report.receiving, delegate: delegate, background: background)
            }
            guard let staging else { throw DownloadError.emptyResponse }

            // Another download of the same name may finish meanwhile; publishing takes the next
            // free name instead of replacing it.
            try Task.checkCancellation()
            let folder = try staging.publish(to: workspace, name: folderName)

            await delegate?.onInstallReport(report)
            await delegate?.onInstallComplete(folder: folder)
            logger.info("Download + install complete: \(folder.lastPathComponent)")

        } catch {
            logger.error("Download failed: \(error.localizedDescription)")
            await delegate?.onError(error)
        }

        await background.end()
        staging?.discard()
    }

    /// Receives one edition into `staged` and unpacks and checks it there. Adds the seconds spent
    /// receiving to `receiving`, also when it fails, and returns those spent decoding sounds.
    private func receive(
        from url: URL,
        into staged: UniPackStaging,
        preKnownFileSize: Int64,
        decodesSounds: Bool,
        receiving: inout TimeInterval,
        delegate: Delegate?,
        background: DownloadBackgroundExecution
    ) async throws -> TimeInterval? {
        await delegate?.onReceiveStart()
        let archive = staged.file(named: "download.zip")

        // Download with progress reporting
        let contentLength: Int64
        do {
            let started = ProcessInfo.processInfo.systemUptime
            defer { receiving += ProcessInfo.processInfo.systemUptime - started }
            contentLength = try await downloadWithProgress(
                from: url,
                to: archive,
                preKnownFileSize: preKnownFileSize,
                delegate: delegate,
                background: background
            )
        }

        let fileSize = max(contentLength, preKnownFileSize)
        await delegate?.onGetFileSize(fileSize: fileSize, contentLength: contentLength, preKnownFileSize: preKnownFileSize)

        try Task.checkCancellation()
        await delegate?.onImportStart()

        try await importer.extractOnly(at: archive, to: staged.packFolder)
        try FileManagerExtensions.unwrapUniPackFolder(at: staged.packFolder)

        var decoding: TimeInterval?
        if decodesSounds {
            // Its space is worth more to the sounds about to be written.
            try FileManager.default.removeItem(at: archive)
            let started = ProcessInfo.processInfo.systemUptime
            // Once the system ends the time given in the background, the next sound waits for
            // the app to return, as the next connection does.
            try await expander.expand(staged.packFolder, beforeEachFile: { try await background.prepareForAttempt() },
                                      onProgress: { await delegate?.onDecodeProgress(done: $0, total: $1) })
            decoding = ProcessInfo.processInfo.systemUptime - started
        }

        // Validate extracted pack. load() runs the case-insensitive checkFile; the exact-case
        // `info` pre-check that used to sit here rejected a pack named `Info` that imports fine.
        let unipack = UniPackFolder(rootFolder: staged.packFolder)
        unipack.load()
        unipack.loadDetail()
        if unipack.criticalError {
            throw DownloadError.criticalError(unipack.errorDetail ?? "Invalid unipack structure")
        }
        return decoding
    }

    // MARK: - Download with Progress

    /// How long a lost connection is tried again without receiving anything new.
    private static let retryWindow: Duration = .seconds(60)
    private static let longestRetryGap: Duration = .seconds(5)
    /// A connection silent for this many seconds counts as lost. The system's 60 would use up the
    /// whole window in one try.
    private static let silenceLimit: TimeInterval = 20

    private func downloadWithProgress(
        from url: URL,
        to destination: URL,
        preKnownFileSize: Int64,
        delegate: Delegate?,
        background: DownloadBackgroundExecution
    ) async throws -> Int64 {
        var resume: DownloadFileWriter.Resume?
        var retries = 0
        // Bytes received again after starting over are not new, so a server that always breaks off
        // at the same place does not keep the download going forever.
        var furthest: Int64 = 0
        var lastProgress = retryTime.now()
        while true {
            try Task.checkCancellation()
            let away = try await background.prepareForAttempt()
            lastProgress = min(lastProgress + away, retryTime.now())
            var request = URLRequest(url: url, timeoutInterval: Self.silenceLimit)
            // Range offsets refer to the stored representation, never a transparently decoded body.
            request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
            if let resume {
                request.setValue("bytes=\(resume.received)-", forHTTPHeaderField: "Range")
                request.setValue(resume.validator, forHTTPHeaderField: "If-Range")
            }
            let writer = DownloadFileWriter(destination: destination, resume: resume)
            let task = session.dataTask(with: request)
            task.delegate = writer
            writer.cancelOnTermination(task)
            await background.track(task)
            task.resume()

            do {
                var prevPercent = -1
                for try await progress in writer.progress {
                    if progress.received > furthest {
                        furthest = progress.received
                        lastProgress = retryTime.now()
                        retries = 0
                    }
                    let fileSize = max(progress.expected, preKnownFileSize)
                    guard fileSize > 0 else { continue }
                    let percent = min(100, Int(Double(progress.received) / Double(fileSize) * 100))
                    if percent != prevPercent {
                        prevPercent = percent
                        await delegate?.onDownloadProgress(percent: percent, downloadedSize: progress.received, fileSize: fileSize)
                    }
                }
                try Task.checkCancellation()
                await writer.waitUntilComplete()
                await background.track(nil)
                guard writer.response != nil else { throw DownloadError.emptyResponse }
                return writer.expected
            } catch {
                // Close the file before either reusing its bytes or allowing staging cleanup.
                task.cancel()
                await writer.waitUntilComplete()
                await background.track(nil)
                try Task.checkCancellation()
                let expiredAt = await background.expiredAt
                let failure = expiredAt != nil && (error as? URLError)?.code == .cancelled
                    ? URLError(.networkConnectionLost) : error
                let left = Self.retryWindow - lastProgress.duration(to: expiredAt ?? retryTime.now())
                guard left > .zero, Self.isConnectionLoss(failure) else { throw failure }
                resume = writer.resumeState
                let gap = min(.seconds(1 << min(retries, 3)), Self.longestRetryGap)
                retries += 1
                // The last try comes when the window ends.
                try await retryTime.wait(min(gap, left))
            }
        }
    }

    /// Whether the connection failed, as opposed to a server that answered or cannot be trusted.
    private static func isConnectionLoss(_ error: Error) -> Bool {
        guard let error = error as? URLError else { return false }
        switch error.code {
        case .timedOut, .networkConnectionLost, .notConnectedToInternet,
             .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed,
             .dataNotAllowed, .internationalRoamingOff, .callIsActive:
            return true
        default:
            return false
        }
    }
}

extension UniPackDownloader.Delegate {
    @MainActor func onReceiveStart() {}
    @MainActor func onDecodeProgress(done: Int, total: Int) {}
    @MainActor func onInstallReport(_ report: PackInstallReport) {}
}

/// The time the system gives an app to finish work after it leaves the screen.
nonisolated struct BackgroundTime: Sendable {
    /// Asks for time and returns its identifier; the closure is called when that time runs out.
    var begin: @MainActor @Sendable (_ onExpired: @escaping @MainActor @Sendable () -> Void) -> Int?
    var end: @MainActor @Sendable (Int) -> Void
    var isInBackground: @MainActor @Sendable () -> Bool

    #if os(iOS)
    static let system = BackgroundTime(
        begin: { onExpired in
            let identifier = UIApplication.shared.beginBackgroundTask(withName: "Pack download", expirationHandler: onExpired)
            return identifier == .invalid ? nil : identifier.rawValue
        },
        end: { UIApplication.shared.endBackgroundTask(UIBackgroundTaskIdentifier(rawValue: $0)) },
        isInBackground: { UIApplication.shared.applicationState == .background }
    )
    #else
    static let system = BackgroundTime(begin: { _ in nil }, end: { _ in }, isInBackground: { false })
    #endif
}

/// Owns a short background assertion for one download. Expiration stops its connection, then the
/// normal retry loop waits for the foreground without spending its time offscreen.
/// Decoding waits there too before its next sound.
@MainActor
private final class DownloadBackgroundExecution {
    private let time: BackgroundTime
    private let now: @Sendable () -> ContinuousClock.Instant
    private var identifier: Int?
    private var task: URLSessionTask?
    /// When the time given ran out; nil while the app may work.
    private(set) var expiredAt: ContinuousClock.Instant?

    init(_ time: BackgroundTime, now: @escaping @Sendable () -> ContinuousClock.Instant) {
        self.time = time
        self.now = now
        begin()
    }

    private func begin() {
        expiredAt = nil
        identifier = time.begin { [weak self] in
            guard let self else { return }
            self.expiredAt = self.now()
            self.task?.cancel()
            self.end()
        }
    }

    /// Returns how long the app could not work since its time ran out, or zero.
    @discardableResult
    func prepareForAttempt() async throws -> Duration {
        guard let expiredAt else { return .zero }
        while time.isInBackground() {
            try await Task.sleep(for: .milliseconds(100))
        }
        try Task.checkCancellation()
        // Sounds decoded side by side wait here together; the first one back asks for all.
        if self.expiredAt != nil { begin() }
        return expiredAt.duration(to: now())
    }

    func track(_ task: URLSessionTask?) {
        self.task = task
        if expiredAt != nil { task?.cancel() }
    }

    func end() {
        task = nil
        guard let identifier else { return }
        time.end(identifier)
        self.identifier = nil
    }
}

/// Writes each response on the session's serial delegate queue. State is read only after task
/// completion; resuming requires both range support and a validator for the bytes already stored.
/// Bodies stay on disk and progress is coalesced so a busy main actor cannot queue every chunk.
private final class DownloadFileWriter: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    struct Progress: Sendable {
        let received: Int64
        let expected: Int64
    }

    struct Resume: Sendable {
        let received: Int64
        let expected: Int64
        let validator: String
    }

    let progress: AsyncThrowingStream<Progress, Error>
    private let continuation: AsyncThrowingStream<Progress, Error>.Continuation
    private let destination: URL
    private let previous: Resume?
    private(set) var response: URLResponse?
    private var handle: FileHandle?
    private var received: Int64
    private(set) var expected: Int64
    private var validator: String?
    private var failure: Error?

    var resumeState: Resume? {
        guard received > 0, let validator else { return nil }
        return Resume(received: received, expected: expected, validator: validator)
    }

    private let completionLock = NSLock()
    private var isComplete = false
    private var completionWaiters: [CheckedContinuation<Void, Never>] = []

    init(destination: URL, resume: Resume?) {
        self.destination = destination
        previous = resume
        received = resume?.received ?? 0
        expected = resume?.expected ?? -1
        validator = resume?.validator
        (progress, continuation) = AsyncThrowingStream.makeStream(bufferingPolicy: .bufferingNewest(1))
    }

    func cancelOnTermination(_ task: URLSessionTask) {
        continuation.onTermination = { _ in task.cancel() }
    }

    /// Deliberately not cancellable: cleanup must wait for the file to close on cancellation too.
    func waitUntilComplete() async {
        await withCheckedContinuation { waiter in
            let alreadyComplete = completionLock.withLock {
                if !isComplete { completionWaiters.append(waiter) }
                return isComplete
            }
            if alreadyComplete { waiter.resume() }
        }
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            failure = UniPackDownloader.DownloadError.httpError(statusCode: http.statusCode)
            completionHandler(.cancel)
            return
        }
        do {
            if let http = response as? HTTPURLResponse, http.statusCode == 206 {
                guard let previous, Self.validPartialResponse(http, previous: previous) else {
                    throw UniPackDownloader.DownloadError.invalidResponse
                }
                handle = try FileHandle(forWritingTo: destination)
                let size = try handle?.seekToEnd()
                guard size == UInt64(previous.received) else {
                    throw UniPackDownloader.DownloadError.writeFailed
                }
                expected = Self.partialTotal(http) ?? previous.expected
            } else {
                guard FileManager.default.createFile(atPath: destination.path, contents: nil) else {
                    throw UniPackDownloader.DownloadError.writeFailed
                }
                handle = try FileHandle(forWritingTo: destination)
                received = 0
                expected = response.expectedContentLength
                validator = (response as? HTTPURLResponse).flatMap(Self.resumeValidator)
            }
            self.response = response
            completionHandler(.allow)
        } catch {
            failure = error
            completionHandler(.cancel)
        }
    }

    private static func resumeValidator(_ http: HTTPURLResponse) -> String? {
        guard http.value(forHTTPHeaderField: "Accept-Ranges")?.lowercased() == "bytes",
              http.value(forHTTPHeaderField: "Content-Encoding").map({ $0.lowercased() == "identity" }) ?? true else { return nil }
        if let tag = http.value(forHTTPHeaderField: "ETag"), tag.hasPrefix("\""), tag.hasSuffix("\"") { return tag }
        guard let date = http.value(forHTTPHeaderField: "Last-Modified"), !date.isEmpty else { return nil }
        return date
    }

    private static func partialTotal(_ http: HTTPURLResponse) -> Int64? {
        guard let parts = http.value(forHTTPHeaderField: "Content-Range")?.split(separator: "/"), parts.count == 2 else { return nil }
        return Int64(parts[1])
    }

    private static func validPartialResponse(_ http: HTTPURLResponse, previous: Resume) -> Bool {
        guard let range = http.value(forHTTPHeaderField: "Content-Range"), range.hasPrefix("bytes "),
              let total = partialTotal(http), total > previous.received,
              previous.expected < 0 || total == previous.expected else { return false }
        let bounds = range.dropFirst(6).split(separator: "/").first?.split(separator: "-") ?? []
        guard bounds.count == 2, let start = Int64(bounds[0]), let end = Int64(bounds[1]),
              start == previous.received, end == total - 1,
              http.expectedContentLength < 0 || http.expectedContentLength == total - start,
              http.value(forHTTPHeaderField: "Content-Encoding").map({ $0.lowercased() == "identity" }) ?? true else { return false }
        // A server honoring If-Range may omit the validator, but must not send a different one.
        if let validator = http.value(forHTTPHeaderField: "ETag"), previous.validator.hasPrefix("\"") {
            return validator == previous.validator
        }
        if let date = http.value(forHTTPHeaderField: "Last-Modified"), !previous.validator.hasPrefix("\"") {
            return date == previous.validator
        }
        return true
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let handle, failure == nil else { return }
        do {
            try handle.write(contentsOf: data)
        } catch {
            failure = error
            dataTask.cancel()
            return
        }
        received += Int64(data.count)
        continuation.yield(Progress(received: received, expected: expected))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        do { try handle?.close() } catch { if failure == nil { failure = error } }
        handle = nil
        if failure == nil, error == nil, expected >= 0, received != expected {
            failure = received < expected ? URLError(.networkConnectionLost) : UniPackDownloader.DownloadError.invalidResponse
        }
        let waiters = completionLock.withLock {
            isComplete = true
            defer { completionWaiters.removeAll() }
            return completionWaiters
        }
        waiters.forEach { $0.resume() }
        if let failure = failure ?? error {
            continuation.finish(throwing: failure)
        } else {
            continuation.finish()
        }
    }
}
