import Foundation
import os

/// One line of a pack's text file exactly as written, with its own line ending. `id` stays with the
/// line through edits, so a selection or an old value can point at it while lines come and go around it.
nonisolated struct PackTextLine: Sendable {
    let id: Int
    var text: String
    var end: String

    private static let lastID = OSAllocatedUnfairLock(initialState: 0)

    /// The first of `count` ids no other line has.
    static func ids(_ count: Int) -> Int {
        lastID.withLock { last in
            defer { last += count }
            return last + 1
        }
    }

    static func new(_ text: String, end: String) -> PackTextLine {
        PackTextLine(id: ids(1), text: text, end: end)
    }
}

/// A text file read into lines without losing anything. Whatever encoding it was read from, it is
/// written as UTF-8; a UTF-8 byte order mark is kept.
nonisolated struct PackText: Sendable {
    private let utf8Mark: Bool
    var lines: [PackTextLine]

    init(_ content: String, utf8Mark: Bool = false) {
        self.utf8Mark = utf8Mark
        lines = Self.split(content)
    }

    init(reading data: Data) {
        self.init(Self.decode(data), utf8Mark: data.starts(with: Self.mark) && String(data: data, encoding: .utf8) != nil)
    }

    /// The ending new lines get: the one the file uses first.
    var newline: String { lines.first { !$0.end.isEmpty }?.end ?? "\n" }

    var content: String {
        var result = ""
        for line in lines { result += line.text + line.end }
        return result
    }

    var data: Data { (utf8Mark ? Data(Self.mark) : Data()) + Data(content.utf8) }

    /// By bytes: Swift compares strings by canonical equivalence, which would take a name rewritten in
    /// another Unicode composition for no change.
    func hasSameContent(as other: PackText) -> Bool {
        guard utf8Mark == other.utf8Mark else { return false }
        if lines.count == other.lines.count,
           zip(lines, other.lines).allSatisfy({ $0.text.utf8.elementsEqual($1.text.utf8) && $0.end.utf8.elementsEqual($1.end.utf8) }) {
            return true
        }
        return content.utf8.elementsEqual(other.content.utf8)
    }

    // MARK: - Reading

    private static let mark: [UInt8] = [0xEF, 0xBB, 0xBF]

    /// Tries UTF-8, BOM-marked UTF-16, then CP949 with replacement for invalid bytes (T-01 to T-04), and
    /// removes a leading byte order mark.
    static func decode(_ data: Data) -> String {
        let text = decodeKeepingMark(data)
        return text.unicodeScalars.first == "\u{FEFF}" ? String(text.unicodeScalars.dropFirst()) : text
    }

    private static func decodeKeepingMark(_ data: Data) -> String {
        if let utf8 = String(data: data, encoding: .utf8) { return utf8 }
        // Require a byte order mark for UTF-16 so legacy byte pairs are decoded as CP949.
        if data.starts(with: [0xFE, 0xFF]) || data.starts(with: [0xFF, 0xFE]),
           let utf16 = String(data: data, encoding: .utf16) { return utf16 }
        return LegacyText.cp949(data)
    }

    /// A line ends at LF, CRLF or a lone CR (T-05). The other Unicode line breaks (VT, FF, NEL,
    /// U+2028, U+2029) stay inside the line, as Android's and the web's line readers leave them.
    private static func split(_ content: String) -> [PackTextLine] {
        var pieces: [(text: Substring, end: Substring)] = []
        let bytes = content.utf8
        var start = bytes.startIndex, index = start
        while index < bytes.endIndex {
            let byte = bytes[index]
            guard byte == 0x0A || byte == 0x0D else {
                bytes.formIndex(after: &index)
                continue
            }
            var next = bytes.index(after: index)
            if byte == 0x0D, next < bytes.endIndex, bytes[next] == 0x0A { bytes.formIndex(after: &next) }
            pieces.append((Substring(bytes[start..<index]), Substring(bytes[index..<next])))
            start = next
            index = next
        }
        if start < bytes.endIndex { pieces.append((Substring(bytes[start...]), "")) }
        let firstID = PackTextLine.ids(pieces.count)
        return pieces.enumerated().map { PackTextLine(id: firstID + $0.offset, text: String($0.element.text), end: String($0.element.end)) }
    }

    // MARK: - Editing

    /// Inserts lines at `index`, each on a line of its own even where the file ends without a line ending.
    mutating func insert(_ texts: [String], at index: Int) {
        guard !texts.isEmpty else { return }
        let newline = self.newline
        let atOpenEnd = index > 0 && lines[index - 1].end.isEmpty
        if atOpenEnd { lines[index - 1].end = newline }
        // The file keeps ending the way it did.
        let added = texts.enumerated().map { PackTextLine.new($0.element, end: atOpenEnd && $0.offset == texts.count - 1 ? "" : newline) }
        lines.insert(contentsOf: added, at: index)
    }

    /// `line` with token `index` replaced by `value`; tokens missing before it are added from `defaults`.
    static func replacingToken(_ index: Int, in line: String, with value: String, defaults: [Int: String] = [:]) -> String {
        let tokens = PackLineRules.tokens(line[...])
        if let token = tokens[safe: index] {
            return line[..<token.startIndex] + value + line[token.endIndex...]
        }
        let end = tokens.last?.endIndex ?? line.startIndex
        let added = (tokens.count...index).map { " " + ($0 == index ? value : defaults[$0] ?? "") }.joined()
        return line[..<end] + added + line[end...]
    }
}
