import Foundation

/// Undo and redo over whole states; the states share what did not change, so keeping them is cheap.
/// Edits given the same `merge` key one after another (typing in one field) undo as one, and an edit
/// that changes nothing is not a step.
nonisolated struct EditHistory<State: Equatable> {
    private(set) var current: State
    private var done: [State] = []
    private var undone: [State] = []
    private var mergeKey: String?
    private let limit: Int

    init(_ initial: State, limit: Int = 200) {
        current = initial
        self.limit = limit
    }

    var canUndo: Bool { !done.isEmpty }
    var canRedo: Bool { !undone.isEmpty }

    mutating func edit(_ next: State, merge: String? = nil) {
        guard next != current else { return }
        if merge == nil || merge != mergeKey {
            done.append(current)
            if done.count > limit { done.removeFirst() }
        }
        mergeKey = merge
        undone.removeAll()
        current = next
    }

    @discardableResult
    mutating func undo() -> Bool { Self.step(from: &done, to: &undone, &current, &mergeKey) }

    @discardableResult
    mutating func redo() -> Bool { Self.step(from: &undone, to: &done, &current, &mergeKey) }

    /// Changes the current state without a step of its own.
    mutating func amend(_ next: State) {
        current = next
        mergeKey = nil
    }

    private static func step(from: inout [State], to: inout [State], _ current: inout State, _ mergeKey: inout String?) -> Bool {
        guard let next = from.popLast() else { return false }
        to.append(current)
        current = next
        mergeKey = nil
        return true
    }
}
