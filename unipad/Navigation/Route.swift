import Foundation

enum Route: Hashable {
    case main
    case play(packPath: String)
    case edit(packPath: String)
    case midiSelect
}
