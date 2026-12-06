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
    /// before it are dropped, and only when none of them could belong to an address.
    /// Before a hidden scheme the dropped characters must also stand apart from `host`
    /// on the recognized line, since letters touching it could be part of another host
    /// ("xunipad.io"). Otherwise the joined line is returned unchanged, so a wrong address
    /// still fails the caller's checks. Returns nil when the line does not mention `host`.
    static func address(in line: String, host: String, maxDroppedPrefix: Int = 2) -> String? {
        let joined = joinedWords(line)
        guard let hostStart = joined.range(of: host, options: .caseInsensitive)?.lowerBound else { return nil }
        let address: String
        if let schemeStart = joined.range(of: "http", options: .caseInsensitive)?.lowerBound,
           schemeStart < hostStart {
            let prefix = joined[..<schemeStart]
            address = canDrop(prefix, maxDroppedPrefix) ? String(joined[schemeStart...]) : joined
        } else if hostStart == joined.startIndex {
            address = joined
        } else if let lineHost = line.range(of: host, options: .caseInsensitive),
                  let before = line[..<lineHost.lowerBound].last, before.isWhitespace,
                  canDrop(joinedWords(line[..<lineHost.lowerBound]), maxDroppedPrefix) {
            address = joinedWords(line[lineHost.lowerBound...])
        } else {
            address = joined
        }
        return address.range(of: "http", options: [.caseInsensitive, .anchored]) == nil
            ? "https://" + address : address
    }

    private static func joinedWords<S: StringProtocol>(_ text: S) -> String {
        text.components(separatedBy: .whitespacesAndNewlines).joined()
    }

    private static func canDrop<S: StringProtocol>(_ prefix: S, _ maxDroppedPrefix: Int) -> Bool {
        prefix.count <= maxDroppedPrefix
            && prefix.unicodeScalars.allSatisfy { !addressPunctuation.contains($0) }
    }
}
