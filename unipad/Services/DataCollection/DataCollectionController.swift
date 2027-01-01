import Foundation

/// The third-party services that record use, crashes and push registrations.
protocol DataCollectionServices: AnyObject {
    /// Crash records of earlier launches, and records still waiting to be sent. Only before
    /// `start`: from then on the services use them.
    func deleteStoredReports()
    /// Starting already makes an installation ID. Safe to call again.
    func start()
    func setCollecting(_ isCollecting: Bool)
    func deleteUsageData()
    func deletePushRegistration() async throws
    func deleteInstallation() async throws
}

/// Decides at each launch whether this device sends usage and crash records.
///
/// Where a law requires it, the system is asked for an age range, and a person under 13 sends
/// nothing: the services stop, what they stored is deleted, and later launches do not start them.
/// Everyone else is never asked. Opening the app waits for none of this.
final class DataCollectionController {
    /// The longest a new installation's first launch keeps the services from starting, to learn
    /// whether the person has to be asked. Later launches start them at once.
    static let firstWait: Duration = .seconds(5)

    private let gate: DataCollectionGate
    private let services: any DataCollectionServices
    private let store: DataCollectionStore
    private let ages: (any AgeRangeSource)?
    private let wasUsedBefore: Bool
    private let sleep: (Duration) async throws -> Void

    private(set) var erasing: Task<Void, Never>?
    /// The question of this launch.
    private(set) var asking: Task<Void, Never>?

    /// `ages` is nil on a system that cannot be asked. `wasUsedBefore`: an earlier app version
    /// already sends from here, so there is no first wait.
    init(gate: DataCollectionGate, services: any DataCollectionServices, store: DataCollectionStore,
         ages: (any AgeRangeSource)?, wasUsedBefore: Bool,
         sleep: @escaping (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
        self.gate = gate
        self.services = services
        self.store = store
        self.ages = ages
        self.wasUsedBefore = wasUsedBefore
        self.sleep = sleep
    }

    func launch() {
        switch store.decision {
        case .off(var remaining):
            gate.close()
            if remaining.contains(.reports) {
                services.deleteStoredReports()
                remaining.remove(.reports)
                store.decision = .off(remaining: remaining)
            }
            if !remaining.isEmpty { erase(remaining) }
        case .undecided where ages != nil && !wasUsedBefore && !store.hasUsedFirstWait:
            // Saved before waiting, so that a launch that dies while waiting is not repeated unseen.
            store.hasUsedFirstWait = true
        case .undecided, .on:
            turnOn()
        }
        guard let ages else {
            apply(.notRequired)
            return
        }
        asking = Task { await ask(ages) }
    }

    private func ask(_ ages: any AgeRangeSource) async {
        let limit = Task {
            try await sleep(Self.firstWait)
            try Task.checkCancellation()
            if gate.state == .waiting { turnOn() }
        }
        var answer = AgeAnswer.none
        do {
            let isRequired = try await ages.isRequired()
            limit.cancel()
            answer = isRequired ? AgeAnswer(try await ages.requestBounds()) : .notRequired
        } catch {
            limit.cancel()
        }
        if answer == .atLeast13 { await erasing?.value }
        apply(answer)
    }

    private func apply(_ answer: AgeAnswer) {
        switch answer {
        case .notRequired where gate.state == .closed: break
        case .under13 where gate.state == .closed: break
        case .notRequired:
            store.decision = .on
            turnOn()
        case .atLeast13:
            if gate.state == .closed && erasing == nil { services.deleteStoredReports() }
            store.decision = .on
            turnOn()
        case .under13:
            turnOff()
        case .none:
            if gate.state == .waiting { turnOn() }
        }
    }

    private func turnOn() {
        guard !gate.isOpen else { return }
        services.start()
        services.setCollecting(true)
        gate.open()
    }

    private func turnOff() {
        // A device that never sent holds nothing to delete, and asking the services to delete would
        // start them and make the identifiers first.
        guard gate.isOpen else {
            gate.close()
            store.decision = .off(remaining: [])
            return
        }
        gate.close()
        erase(DataErasure.all.subtracting(.reports))
    }

    /// Each step is struck off once done. One that fails, usually for want of a connection, is
    /// taken up again at the next launch together with those after it; the services stay off.
    /// What this launch itself records about crashes goes at the start of the next one.
    private func erase(_ steps: DataErasure) {
        store.decision = .off(remaining: steps.union(.reports))
        services.start()
        services.setCollecting(false)
        erasing = Task { await run(steps) }
    }

    private func run(_ steps: DataErasure) async {
        if steps.contains(.usage) {
            services.deleteUsageData()
            finish(.usage)
        }
        do {
            // The push registration is found by the installation, so it goes first.
            if steps.contains(.push) {
                try await services.deletePushRegistration()
                finish(.push)
            }
            if steps.contains(.installation) {
                try await services.deleteInstallation()
                finish(.installation)
            }
        } catch {}
    }

    private func finish(_ step: DataErasure) {
        guard case .off(let remaining) = store.decision else { return }
        store.decision = .off(remaining: remaining.subtracting(step))
    }
}
