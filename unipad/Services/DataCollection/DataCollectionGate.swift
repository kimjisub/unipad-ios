import Foundation

/// Where every call to the analytics, crash, Remote Config and push services passes. Calls made
/// before it is settled whether this launch may send anything are kept in memory, in order, then
/// either made or dropped.
final class DataCollectionGate {
    enum State {
        case waiting
        case open
        case closed
    }

    private(set) var state: State
    private var held: [() -> Void] = []

    init(_ state: State = .waiting) {
        self.state = state
    }

    var isOpen: Bool { state == .open }

    func run(_ call: @escaping () -> Void) {
        switch state {
        case .waiting: held.append(call)
        case .open: call()
        case .closed: break
        }
    }

    func open() {
        state = .open
        let calls = held
        held = []
        calls.forEach { $0() }
    }

    func close() {
        state = .closed
        held = []
    }
}
