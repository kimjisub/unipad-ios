import Foundation

/// The info values that can be edited.
nonisolated enum InfoField: String, CaseIterable, Sendable {
    case title
    case producer = "producerName"
    case website
}

/// The pack's info file. Only the values of `InfoField` change; every other line stays as it is.
nonisolated struct InfoDocument: Sendable {
    private(set) var text: PackText

    init(_ text: PackText) { self.text = text }

    /// The value the readers use: the last one written for the key, or empty.
    subscript(field: InfoField) -> String {
        guard let index = line(of: field), let value = Self.value(in: text.lines[index].text, of: field) else { return "" }
        return String(value)
    }

    /// An empty value of a key that was never written adds nothing.
    func with(_ field: InfoField, _ value: String) -> InfoDocument {
        let clean = Self.clean(value)
        var result = self
        if let index = line(of: field), let old = Self.value(in: text.lines[index].text, of: field) {
            let line = text.lines[index].text
            result.text.lines[index].text = line[..<old.startIndex] + clean + line[old.endIndex...]
        } else if !clean.isEmpty {
            result.text.insert(["\(field.rawValue)=\(clean)"], at: text.lines.count)
        }
        return result
    }

    private func line(of field: InfoField) -> Int? {
        text.lines.lastIndex { Self.value(in: $0.text, of: field) != nil }
    }

    /// The value in a `key=value` line of `field`, without the spaces around it.
    private static func value(in line: String, of field: InfoField) -> Substring? {
        let body = PackLineRules.trimmed(line[...])
        guard let separator = body.firstIndex(of: "="),
              body[..<separator].trimmingCharacters(in: .whitespacesAndNewlines) == field.rawValue else { return nil }
        let written = body[body.index(after: separator)...]
        return written.drop { $0.isWhitespace }
    }

    /// One line without the ends the readers trim.
    static func clean(_ value: String) -> String {
        let oneLine = value.split(omittingEmptySubsequences: false) { $0.isNewline }
            .enumerated().filter { $0.offset == 0 || !$0.element.isEmpty }.map { String($0.element) }.joined(separator: " ")
        return String(PackLineRules.trimmed(oneLine[...]))
    }

    /// Whether `value` can be saved: a website the app can open, or none.
    static func accepts(website value: String) -> Bool {
        let clean = clean(value)
        if clean.isEmpty { return true }
        // Foundation escapes spaces instead of refusing them.
        guard !clean.contains(where: \.isWhitespace), let host = UniPack.websiteURL(clean)?.host else { return false }
        return !host.isEmpty
    }
}
