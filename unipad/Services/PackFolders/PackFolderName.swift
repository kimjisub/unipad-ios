import Foundation

/// The rules a folder's name follows, the same on every UniPad platform: 1 to 40 characters as a
/// reader counts them, on one line, unlike any other folder's name when case is ignored.
nonisolated enum PackFolderName {
    enum Problem: Error, Equatable {
        case empty
        case tooLong
        case control
        /// The name of one of the two built-in lists.
        case reserved
    }

    static let maxLength = 40
    private static let reserved = Set(["전체", "미분류", "All packs", "Unfiled"].map(key))

    /// The name as it is stored: without the space around it, composed (NFC).
    static func stored(_ input: String) -> String {
        input.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
    }

    static func validate(_ input: String) -> Result<String, Problem> {
        let name = stored(input)
        if name.isEmpty { return .failure(.empty) }
        if name.unicodeScalars.contains(where: isControl) { return .failure(.control) }
        if name.count > maxLength { return .failure(.tooLong) }
        if reserved.contains(key(name)) { return .failure(.reserved) }
        return .success(name)
    }

    /// Two names are the same when their keys are.
    static func key(_ name: String) -> String {
        UnicodeCaseFolding.fold(stored(name)).precomposedStringWithCanonicalMapping
    }

    /// What can be typed: no control characters, and nothing past the longest name.
    static func limited(_ input: String) -> String {
        var text = input
        if text.unicodeScalars.contains(where: isControl) {
            text = String(String.UnicodeScalarView(text.unicodeScalars.map { isControl($0) ? " " : $0 }))
        }
        return stored(text).count > maxLength ? String(stored(text).prefix(maxLength)) : text
    }

    /// The name a deleted folder comes back with: its own, or its own with the first free number
    /// when another folder has taken it. The end gives way so that the number fits.
    static func restored(_ original: String, taken: [String]) -> String {
        let keys = Set(taken.map(key))
        guard keys.contains(key(original)) else { return original }
        var number = 2
        while true {
            let suffix = " (\(number))"
            let candidate = String(original.prefix(maxLength - suffix.count)) + suffix
            if !keys.contains(key(candidate)) { return candidate }
            number += 1
        }
    }

    private static func isControl(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .control, .lineSeparator, .paragraphSeparator: true
        default: false
        }
    }
}
