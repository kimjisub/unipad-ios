import Foundation

/// Reads a web address from one line of text recognized in a browser's address field.
/// The unit and UI test targets both build this file.
enum RecognizedAddress {
    /// Characters that belong to an address. A prefix containing one of them is part of
    /// what the browser shows, so it is never dropped.
    private static let addressPunctuation = CharacterSet(charactersIn: "./:?=&#%@")

    /// While its address field is being edited, Safari draws a magnifying glass before the
    /// address, and text recognition can read it as a letter on the same line
    /// ("Q https://unipad.io/…"). Recognition can also break the address with spaces.
    /// This joins the line and starts it at the address itself: its scheme, or `host` when
    /// the scheme is hidden, adding `https://` then. Up to `maxDroppedPrefix` characters
    /// before it are dropped, and only when none of them could belong to an address;
    /// otherwise the joined line is returned unchanged, so a wrong address still fails
    /// the caller's checks. Returns nil when the line does not mention `host`.
    static func address(in line: String, host: String, maxDroppedPrefix: Int = 2) -> String? {
        let joined = line.components(separatedBy: .whitespacesAndNewlines).joined()
        guard let hostStart = joined.range(of: host, options: .caseInsensitive)?.lowerBound else { return nil }
        let schemeStart = joined.range(of: "http", options: .caseInsensitive)?.lowerBound
        let start = schemeStart.map { min($0, hostStart) } ?? hostStart
        let prefix = joined[..<start]
        let address: String
        if prefix.count <= maxDroppedPrefix,
           prefix.unicodeScalars.allSatisfy({ !addressPunctuation.contains($0) }) {
            address = String(joined[start...])
        } else {
            address = joined
        }
        return address.range(of: "http", options: [.caseInsensitive, .anchored]) == nil
            ? "https://" + address : address
    }
}
