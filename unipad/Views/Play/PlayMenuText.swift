import SwiftUI
import UIKit

/// The menu's fonts at the text size in use, for measuring and for drawing.
struct PlayMenuFonts {
    let title: UIFont
    let subtitle: UIFont
    let row: UIFont
    let cell: UIFont

    init(_ textSize: DynamicTypeSize) {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(textSize))
        func font(_ size: CGFloat, _ weight: UIFont.Weight, _ style: UIFont.TextStyle) -> UIFont {
            UIFontMetrics(forTextStyle: style).scaledFont(for: .systemFont(ofSize: size, weight: weight), compatibleWith: traits)
        }
        title = font(15, .medium, .subheadline)
        subtitle = font(11, .regular, .caption2)
        row = font(14, .regular, .subheadline)
        cell = font(11, .regular, .caption2)
    }
}

/// A label broken into lines only where its language allows: a line drawn to its whole width could end
/// inside a Korean or a long German word.
nonisolated struct PlayMenuLabel {
    struct Lines: Equatable {
        let text: String
        let count: Int
        let width: CGFloat
    }

    /// The narrowest way to write the label on one line, on at most two, and so on.
    let choices: [Lines]

    init(_ label: String, font: UIFont, maxLines: Int) {
        let pieces = Self.pieces(of: label)
        func width(_ range: Range<Int>) -> CGFloat {
            let line = pieces[range].joined().trimmingCharacters(in: .whitespaces)
            return ceil((line as NSString).size(withAttributes: [.font: font]).width) + 1
        }
        /// The narrowest split of the pieces from `start` into at most `lines` lines.
        func split(from start: Int, lines: Int) -> (width: CGFloat, ends: [Int]) {
            var best = (width: width(start..<pieces.count), ends: [pieces.count])
            guard lines > 1, start + 1 < pieces.count else { return best }
            for end in (start + 1)..<pieces.count {
                let first = width(start..<end)
                if first >= best.width { break }
                let rest = split(from: end, lines: lines - 1)
                let widest = max(first, rest.width)
                if widest < best.width { best = (widest, [end] + rest.ends) }
            }
            return best
        }
        choices = (1...max(1, maxLines)).map { lines in
            guard !pieces.isEmpty else { return Lines(text: label, count: 1, width: 0) }
            let (width, ends) = split(from: 0, lines: lines)
            var start = 0
            let written = ends.map { end in
                defer { start = end }
                return pieces[start..<end].joined().trimmingCharacters(in: .whitespaces)
            }
            return Lines(text: written.joined(separator: "\n"), count: written.count, width: width)
        }
    }

    /// The fewest lines that fit `width`; the narrowest where none do.
    func lines(in width: CGFloat) -> Lines { choices.first { $0.width <= width } ?? choices[choices.count - 1] }

    /// The parts of `label` between which a line may end.
    private static func pieces(of label: String) -> [String] {
        guard label.unicodeScalars.contains(where: isWrittenWithoutSpaces) else {
            var pieces: [String] = [], piece = ""
            for character in label {
                piece.append(character)
                if character == " " || character == "-" {
                    pieces.append(piece)
                    piece = ""
                }
            }
            return piece.isEmpty ? pieces : pieces + [piece]
        }
        let text = label as CFString
        let whole = CFRange(location: 0, length: CFStringGetLength(text))
        let tokenizer = CFStringTokenizerCreate(nil, text, whole, kCFStringTokenizerUnitLineBreak, nil)
        var pieces: [String] = []
        while !CFStringTokenizerAdvanceToNextToken(tokenizer).isEmpty {
            let range = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            pieces.append((label as NSString).substring(with: NSRange(location: range.location, length: range.length)))
        }
        return pieces.joined() == label ? pieces : [label]
    }

    /// Japanese, Chinese, Thai and Burmese.
    private static func isWrittenWithoutSpaces(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x0E00...0x0E7F, 0x1000...0x109F, 0x3040...0x30FF, 0x4E00...0x9FFF: true
        default: false
        }
    }
}
