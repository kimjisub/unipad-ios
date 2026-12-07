import Foundation

enum Route: Hashable {
    case main
    case play(packPath: String)
    case midiSelect
}
