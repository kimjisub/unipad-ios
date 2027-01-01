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
    private var launchWork: [() -> Void] = []
    private var held: [() -> Void] = []

    init(_ state: State = .waiting) {
        self.state = state
    }

    var isOpen: Bool { state == .open }

    /// Work that sets the services up, made before any held call. Unlike those it records nothing
    /// about the person, so closing keeps it for a launch that opens later after all.
    func runWhenOpened(_ work: @escaping () -> Void) {
        if isOpen { work() } else { launchWork.append(work) }
    }

    func run(_ call: @escaping () -> Void) {
        switch state {
        case .waiting: held.append(call)
        case .open: call()
        case .closed: break
        }
    }

    func open() {
        state = .open
        let calls = launchWork + held
        launchWork = []
        held = []
        calls.forEach { $0() }
    }

    func close() {
        state = .closed
        held = []
    }
}
