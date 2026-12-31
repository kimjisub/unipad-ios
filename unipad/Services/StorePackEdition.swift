import Foundation

/// A store pack's MP3 edition lies beside the original under the same file name. The server alone
/// decides which packs have one; the others answer 404 there.
nonisolated enum StorePackEdition {
    /// The address to ask for the MP3 edition of the pack at `original`, or nil for a file that is
    /// not one of the store's own.
    static func mp3URL(for original: String) -> String? {
        guard var url = URLComponents(string: original), url.scheme == "https",
              url.host == "unipack.unipad.io", url.port == nil else { return nil }
        // Still percent-encoded, so the name is asked for exactly as the original's is.
        let path = url.percentEncodedPath.split(separator: "/", omittingEmptySubsequences: false)
        guard path.count == 3, path[0].isEmpty, path[1] == "store", path[2].hasSuffix(".zip"), path[2] != ".zip" else { return nil }
        url.percentEncodedPath = "/variants/mp3-192k/" + path[2]
        url.query = nil
        url.fragment = nil
        return url.string
    }
}

/// How a store pack got into the library, for usage reports.
nonisolated struct PackInstallReport: Equatable, Sendable {
    enum Edition: String, Sendable {
        case mp3
        /// Also when the server has no MP3 edition of the pack.
        case original
        /// The server failed to send the MP3 edition, or it could not be decoded or stored.
        case originalAfterMp3 = "original_after_mp3"
    }

    var edition: Edition
    /// Seconds spent receiving in all: retries, and an edition that was given up, included.
    var receiving: TimeInterval
    /// Seconds spent decoding its sounds; nil for an original.
    var decoding: TimeInterval?
}
