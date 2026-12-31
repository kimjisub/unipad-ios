import Foundation

/// Core usage events shared by the pack import, pack load and play flows.
///
/// Only categorical values leave the device: pack titles, file names, paths, URLs, store codes,
/// raw error text and identifiers are never passed as parameters.
enum UsageEvent {
    static let packImport = "pack_import"
    static let packLoad = "pack_load"
    static let playStart = "play_start"
    static let playFirstInput = "play_first_input"
    static let playEnd = "play_end"
    /// The system was asked to show its review prompt. Whether it did, and what came of it, is unknown.
    static let reviewRequest = "review_request"
}

enum UsageParam {
    static let result = "result"
    static let importSource = "import_source"
    static let errorType = "error_type"
    static let durationBucket = "duration_bucket"
    static let trigger = "trigger"
    static let inputSource = "input_source"
    static let orientation = "orientation"
    static let screenShortSide = "screen_short_side"
    static let windowMode = "window_mode"
    static let edition = "edition"
    static let receiveBucket = "receive_bucket"
    static let decodeBucket = "decode_bucket"

    static let allowed: Set<String> = [
        result, importSource, errorType, durationBucket, trigger, inputSource, orientation, screenShortSide, windowMode,
        edition, receiveBucket, decodeBucket,
    ]
}

enum UsageResult: String {
    case success
    case failure
    case cancelled
}

enum PackImportSource: String {
    /// Picked with the in-app file importer.
    case file
    /// Opened from another app ("Open in UniPad").
    case openIn = "open_in"
    case store
}

enum PlayTrigger: Equatable {
    /// A person pressed a pad.
    case pad(PlayInputSource)
    case autoplay

    var name: String {
        switch self {
        case .pad: return "pad"
        case .autoplay: return "autoplay"
        }
    }
}

/// Where a person's pad press came from. Device names, models and connection types are never sent.
enum PlayInputSource: String {
    /// A pad on the screen.
    case screen
    /// An external controller such as a Launchpad, over USB or Bluetooth.
    case midi
}

enum UsageErrorType: String {
    case invalidPack = "invalid_pack"
    case corruptArchive = "corrupt_archive"
    case fileAccess = "file_access"
    case storage
    case notFound = "not_found"
    case server
    case network
    case networkTimeout = "network_timeout"
    case networkLost = "network_lost"
    case networkOffline = "network_offline"
    case soundEngine = "sound_engine"
    case unknown

    static func classify(_ error: Error) -> UsageErrorType {
        switch error {
        case let error as UniPackImporter.ImportError:
            switch error {
            case .criticalError, .multiplePacks: return .invalidPack
            case .emptyZip, .extractionFailed: return .corruptArchive
            }
        case let error as UniPackDownloader.DownloadError:
            switch error {
            case .criticalError: return .invalidPack
            case .httpError(let status): return status == 404 ? .notFound : .server
            case .writeFailed: return .storage
            case .invalidResponse: return .server
            case .emptyResponse, .cancelled: return .network
            }
        case let error as URLError:
            switch error.code {
            case .timedOut: return .networkTimeout
            case .networkConnectionLost: return .networkLost
            case .notConnectedToInternet: return .networkOffline
            default: return .network
            }
        case let error as CocoaError:
            return error.code == .fileWriteOutOfSpace ? .storage : .fileAccess
        default:
            return .unknown
        }
    }
}

extension Error {
    /// User or system cancellation, which is reported as `cancelled` rather than as a failure.
    nonisolated var isUsageCancellation: Bool {
        if self is CancellationError { return true }
        if let error = self as? URLError, error.code == .cancelled { return true }
        if case .cancelled? = self as? UniPackDownloader.DownloadError { return true }
        return false
    }

    /// Includes a file choice the person called off, which `isUsageCancellation` leaves out.
    var isPersonCancellation: Bool {
        isUsageCancellation || (self as? CocoaError)?.code == .userCancelled
    }
}

/// Coarse duration ranges, so that timings are comparable without sending exact values.
enum DurationBucket {
    private static let bounds: [(upperBound: TimeInterval, label: String)] = [
        (1, "lt_1s"),
        (3, "1s_3s"),
        (10, "3s_10s"),
        (30, "10s_30s"),
        (120, "30s_2m"),
        (600, "2m_10m"),
        (1800, "10m_30m"),
    ]

    static func label(for seconds: TimeInterval) -> String {
        bounds.first { seconds < $0.upperBound }?.label ?? "30m_plus"
    }
}

/// Sends the core usage events through the analytics service.
final class UsageAnalytics {
    static let shared = UsageAnalytics(
        sink: FirebaseManager.shared.analytics,
        onImportFailure: { ReviewRequestCoordinator.shared.packFailed() }
    )

    private let sink: AnalyticsServiceProtocol
    private let onImportFailure: () -> Void

    /// `onImportFailure` hears of every failed download or import, not of one that was called off.
    init(sink: AnalyticsServiceProtocol, onImportFailure: @escaping () -> Void = {}) {
        self.sink = sink
        self.onImportFailure = onImportFailure
    }

    /// `install` is known for a store download only.
    func packImportSucceeded(source: PackImportSource, install: PackInstallReport? = nil) {
        var parameters = [
            UsageParam.result: UsageResult.success.rawValue,
            UsageParam.importSource: source.rawValue,
        ]
        if let install {
            parameters[UsageParam.edition] = install.edition.rawValue
            parameters[UsageParam.receiveBucket] = DurationBucket.label(for: install.receiving)
            if let decoding = install.decoding {
                parameters[UsageParam.decodeBucket] = DurationBucket.label(for: decoding)
            }
        }
        log(UsageEvent.packImport, parameters)
    }

    func packImportFailed(source: PackImportSource, error: Error) {
        if !error.isPersonCancellation { onImportFailure() }
        if error.isUsageCancellation {
            log(UsageEvent.packImport, [
                UsageParam.result: UsageResult.cancelled.rawValue,
                UsageParam.importSource: source.rawValue,
            ])
            return
        }
        log(UsageEvent.packImport, [
            UsageParam.result: UsageResult.failure.rawValue,
            UsageParam.importSource: source.rawValue,
            UsageParam.errorType: UsageErrorType.classify(error).rawValue,
        ])
    }

    func reviewRequested() {
        log(UsageEvent.reviewRequest, [:])
    }

    func makePlaySession(now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) -> PlaySessionTracker {
        PlaySessionTracker(now: now, log: { name, parameters in
            self.log(name, parameters)
        })
    }

    private func log(_ name: String, _ parameters: [String: String]) {
        assert(Set(parameters.keys).isSubset(of: UsageParam.allowed), "Unexpected analytics parameter")
        sink.logEvent(name: name, parameters: parameters)
    }
}
