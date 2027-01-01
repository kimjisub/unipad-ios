import Foundation
import Testing
@testable import unipad

/// Whether a launch sends records, for every answer about age and every value a device may hold,
/// with recorded services instead of Firebase.
@MainActor
struct DataCollectionTests {
    @MainActor final class Services: DataCollectionServices {
        enum Call: Equatable {
            case deleteReports, start, collect(Bool), deleteUsage, deletePush, deleteInstallation
        }

        var calls: [Call] = []
        var isOffline = false
        var onDelete: () -> Void = {}

        func start() {
            calls.append(.start)
        }
        func setCollecting(_ isCollecting: Bool) { calls.append(.collect(isCollecting)) }
        func deleteStoredReports() {
            #expect(!calls.contains(.start), "the crash service was already using them")
            calls.append(.deleteReports)
        }
        func deleteUsageData() {
            calls.append(.deleteUsage)
            onDelete()
        }
        func deletePushRegistration() async throws {
            calls.append(.deletePush)
            if isOffline { throw URLError(.notConnectedToInternet) }
        }
        func deleteInstallation() async throws {
            calls.append(.deleteInstallation)
            if isOffline { throw URLError(.notConnectedToInternet) }
        }
    }

    /// Holds each answer back until the test gives it.
    @MainActor final class Ages: AgeRangeSource {
        var required: Result<Bool, any Error>
        var bounds: Result<AgeBounds?, any Error>
        var holdsRequired = false
        var holdsBounds = false
        private(set) var boundsRequests = 0
        private var waiting: CheckedContinuation<Void, Never>?

        init(required: Result<Bool, any Error>, bounds: Result<AgeBounds?, any Error> = .success(nil)) {
            self.required = required
            self.bounds = bounds
        }

        func isRequired() async throws -> Bool {
            if holdsRequired { await withCheckedContinuation { waiting = $0 } }
            return try required.get()
        }
        func requestBounds() async throws -> AgeBounds? {
            boundsRequests += 1
            if holdsBounds { await withCheckedContinuation { waiting = $0 } }
            return try bounds.get()
        }
        func answer() async {
            while waiting == nil { await Task.yield() }
            waiting?.resume()
            waiting = nil
        }
    }

    enum Case: String, CaseIterable {
        case notRequired, under13, atLeast13, declined, error, questionError

        @MainActor var ages: Ages {
            let failure = URLError(.notConnectedToInternet)
            return switch self {
            case .notRequired: Ages(required: .success(false), bounds: .success(AgeBounds(lower: nil, upper: 12)))
            case .under13: Ages(required: .success(true), bounds: .success(AgeBounds(lower: nil, upper: 12)))
            case .atLeast13: Ages(required: .success(true), bounds: .success(AgeBounds(lower: 13, upper: nil)))
            case .declined: Ages(required: .success(true), bounds: .success(nil))
            case .error: Ages(required: .failure(failure))
            case .questionError: Ages(required: .success(true), bounds: .failure(failure))
            }
        }
    }

    /// One device: what it stored outlives a launch, the rest is new at each.
    @MainActor final class Device {
        let store: DataCollectionStore
        let suite = "DataCollectionTests-\(UUID().uuidString)"
        var services = Services()
        var gate = DataCollectionGate()
        var controller: DataCollectionController?
        var timeout: CheckedContinuation<Void, Never>?
        var waits: [Duration] = []

        init(_ decision: DataCollectionDecision = .undecided) {
            store = DataCollectionStore(defaults: UserDefaults(suiteName: suite)!)
            store.decision = decision
        }

        deinit { UserDefaults().removePersistentDomain(forName: suite) }

        func launch(_ ages: Ages?, wasUsedBefore: Bool = false, isOffline: Bool = false) {
            services = Services()
            services.isOffline = isOffline
            gate = DataCollectionGate()
            timeout = nil
            controller = DataCollectionController(
                gate: gate, services: services, store: store, ages: ages, wasUsedBefore: wasUsedBefore
            ) { [weak self] duration in
                self?.waits.append(duration)
                await withCheckedContinuation { self?.timeout = $0 }
            }
            controller?.launch()
        }

        func settle() async {
            await controller?.asking?.value
            await controller?.erasing?.value
        }

        func timeOut() async {
            while timeout == nil { await Task.yield() }
            timeout?.resume()
            timeout = nil
            while gate.state == .waiting { await Task.yield() }
        }
    }

    private static let off = DataCollectionDecision.off(remaining: [])
    /// The crash records of the launch that stopped go at the start of the next.
    private static let offButReports = DataCollectionDecision.off(remaining: .reports)
    private static let deletions: [Services.Call] = [.deleteUsage, .deletePush, .deleteInstallation]

    // MARK: - Every answer on every stored value

    @Test(arguments: Case.allCases)
    func anAnswerOnAFirstLaunch(_ answer: Case) async {
        let device = Device()
        let ages = answer.ages
        device.launch(ages)
        #expect(device.gate.state == .waiting)
        #expect(device.services.calls.isEmpty, "something started before the answer")
        await device.settle()

        #expect(ages.boundsRequests == (answer == .notRequired || answer == .error ? 0 : 1))
        switch answer {
        case .under13:
            #expect(device.services.calls.isEmpty, "a person under 13 reached the services")
            #expect(device.gate.state == .closed)
            #expect(device.store.decision == Self.off)
        case .notRequired, .atLeast13:
            #expect(device.services.calls == [.start, .collect(true)])
            #expect(device.gate.isOpen)
            #expect(device.store.decision == .on)
        case .declined, .error, .questionError:
            #expect(device.services.calls == [.start, .collect(true)])
            #expect(device.gate.isOpen)
            #expect(device.store.decision == .undecided)
        }
    }

    @Test(arguments: Case.allCases)
    func anAnswerOnADeviceThatSends(_ answer: Case) async {
        let device = Device(.on)
        let ages = answer.ages
        device.launch(ages)
        #expect(device.gate.isOpen, "a device that already sends waited")
        #expect(device.services.calls == [.start, .collect(true)])
        await device.settle()

        #expect(ages.boundsRequests == (answer == .notRequired || answer == .error ? 0 : 1))
        if answer == .under13 {
            #expect(device.services.calls == [.start, .collect(true), .start, .collect(false)] + Self.deletions)
            #expect(device.gate.state == .closed)
            #expect(device.store.decision == Self.offButReports)
        } else {
            #expect(device.services.calls == [.start, .collect(true)])
            #expect(device.gate.isOpen)
            #expect(device.store.decision == .on)
        }
    }

    @Test(arguments: Case.allCases)
    func anAnswerOnADeviceThatDoesNotSend(_ answer: Case) async {
        let device = Device(Self.off)
        let ages = answer.ages
        device.launch(ages)
        #expect(device.gate.state == .closed)
        await device.settle()

        #expect(ages.boundsRequests == (answer == .notRequired || answer == .error ? 0 : 1))
        if answer == .atLeast13 {
            #expect(device.services.calls == [.deleteReports, .start, .collect(true)], "old reports went out")
            #expect(device.gate.isOpen)
            #expect(device.store.decision == .on)
        } else {
            #expect(device.services.calls.isEmpty)
            #expect(device.gate.state == .closed)
            #expect(device.store.decision == Self.off)
        }
    }

    /// Below iOS 26.4 there is nothing to ask.
    @Test func aSystemThatCannotBeAskedSendsAtOnce() {
        let device = Device()
        device.launch(nil)
        #expect(device.gate.isOpen)
        #expect(device.store.decision == .on)
        #expect(!device.store.hasUsedFirstWait)

        let off = Device(Self.off)
        off.launch(nil)
        #expect(off.services.calls.isEmpty)
        #expect(off.store.decision == Self.off)
    }

    @Test func theBoundsDecideTheAge() {
        #expect(AgeAnswer(nil) == .none)
        #expect(AgeAnswer(AgeBounds(lower: nil, upper: nil)) == .none)
        #expect(AgeAnswer(AgeBounds(lower: nil, upper: 12)) == .under13)
        #expect(AgeAnswer(AgeBounds(lower: 0, upper: 12)) == .under13)
        #expect(AgeAnswer(AgeBounds(lower: 12, upper: nil)) == .under13)
        #expect(AgeAnswer(AgeBounds(lower: 13, upper: nil)) == .atLeast13)
        #expect(AgeAnswer(AgeBounds(lower: 18, upper: nil)) == .atLeast13)
    }

    // MARK: - The first wait

    @Test func theFirstWaitEndsAfterFiveSecondsAndHappensOnce() async {
        let device = Device()
        let ages = Case.notRequired.ages
        ages.holdsRequired = true
        device.launch(ages)
        #expect(device.store.hasUsedFirstWait, "the wait must be saved before it begins")
        await device.timeOut()
        #expect(device.waits == [.seconds(5)])
        #expect(device.services.calls == [.start, .collect(true)])
        #expect(device.store.decision == .undecided)

        // The launch ended without an answer; the next one sends from the start.
        device.launch(ages)
        #expect(device.gate.isOpen)
    }

    /// Once the person has to be asked, the wait lasts until they answer.
    @Test func aQuestionKeepsTheWaitPastFiveSeconds() async {
        let device = Device()
        let ages = Case.under13.ages
        ages.holdsBounds = true
        device.launch(ages)
        while ages.boundsRequests == 0 { await Task.yield() }
        device.timeout?.resume()
        device.timeout = nil
        for _ in 0..<50 { await Task.yield() }
        #expect(device.gate.state == .waiting)
        await ages.answer()
        await device.settle()
        #expect(device.services.calls.isEmpty)
        #expect(device.store.decision == Self.off)
    }

    @Test func anAnswerUnder13AfterTheWaitStopsAndDeletes() async {
        let device = Device()
        let ages = Case.under13.ages
        ages.holdsRequired = true
        device.launch(ages)
        await device.timeOut()
        #expect(device.gate.isOpen)
        await ages.answer()
        await device.settle()
        #expect(device.services.calls == [.start, .collect(true), .start, .collect(false)] + Self.deletions)
        #expect(device.store.decision == Self.offButReports)
    }

    /// A device updated from a version without this check has sent all along.
    @Test func anUpdatedDeviceDoesNotWait() async {
        let device = Device()
        device.launch(Case.under13.ages, wasUsedBefore: true)
        #expect(device.gate.isOpen)
        #expect(!device.store.hasUsedFirstWait)
        await device.settle()
        #expect(device.services.calls == [.start, .collect(true), .start, .collect(false)] + Self.deletions)
        #expect(device.store.decision == Self.offButReports)
    }

    // MARK: - Deleting

    @Test func aDeletionThatFailsOfflineIsFinishedAtTheNextLaunch() async {
        let device = Device(.on)
        device.launch(Case.under13.ages, isOffline: true)
        await device.settle()
        #expect(device.services.calls.last == .deletePush, "the installation went before the push registration")
        #expect(device.store.decision == .off(remaining: [.reports, .push, .installation]))

        device.launch(Case.error.ages)
        #expect(device.gate.state == .closed)
        await device.settle()
        #expect(device.services.calls == [.deleteReports, .start, .collect(false), .deletePush, .deleteInstallation])
        #expect(device.store.decision == Self.offButReports)

        // Only files are left: the services are not started for them, nor ever after.
        device.launch(Case.under13.ages)
        await device.settle()
        #expect(device.services.calls == [.deleteReports])
        #expect(device.store.decision == Self.off)
        device.launch(Case.under13.ages)
        await device.settle()
        #expect(device.services.calls.isEmpty)
    }

    /// The person turned 13 while a deletion was still left from before.
    @Test func sendingAgainWaitsForTheDeletion() async {
        let device = Device(.off(remaining: [.installation]))
        device.launch(Case.atLeast13.ages)
        await device.settle()
        #expect(device.services.calls == [.start, .collect(false), .deleteInstallation, .start, .collect(true)])
        #expect(device.store.decision == .on)
    }

    /// A launch that dies while deleting must not send again at the next one.
    @Test func stoppingIsSavedBeforeAnythingIsDeleted() async {
        let device = Device(.on)
        device.launch(Case.under13.ages)
        var saved: DataCollectionDecision?
        device.services.onDelete = { saved = device.store.decision }
        await device.settle()
        #expect(saved == .off(remaining: .all))
    }

    // MARK: - What is kept

    @Test(arguments: Case.allCases)
    func onlyTheDecisionAndTheWaitAreStored(_ answer: Case) async {
        let device = Device()
        device.launch(answer.ages)
        await device.settle()
        let stored = device.store.defaults.persistentDomain(forName: device.suite) ?? [:]
        #expect(Set(stored.keys).isSubset(of: [DataCollectionStore.decisionKey, DataCollectionStore.firstWaitKey]))
        #expect([nil, "on", "off0"].contains(stored[DataCollectionStore.decisionKey] as? String))
    }

    @Test(arguments: [DataErasure.all, [.push, .installation], .reports, []])
    func theDecisionIsReadBackAsSaved(_ remaining: DataErasure) {
        let device = Device(.off(remaining: remaining))
        #expect(device.store.decision == .off(remaining: remaining))
    }

    @Test func callsAreHeldInOrderThenMadeOrDropped() {
        for opens in [true, false] {
            let gate = DataCollectionGate()
            var made: [Int] = []
            gate.run {
                made.append(1)
                gate.run { made.append(2) }
            }
            gate.run { made.append(3) }
            #expect(made.isEmpty)
            opens ? gate.open() : gate.close()
            gate.run { made.append(4) }
            #expect(made == (opens ? [1, 2, 3, 4] : []))
        }
    }

    /// A device that did not send and turns out to belong to someone of 13 or older is set up in
    /// that same launch, without what was recorded before.
    @Test func launchWorkOutlivesAClosedGate() async {
        let device = Device(Self.off)
        device.launch(Case.atLeast13.ages)
        var made: [String] = []
        device.gate.runWhenOpened { made.append("set up") }
        device.gate.run { made.append("record") }
        await device.settle()
        #expect(made == ["set up"])

        let gate = DataCollectionGate()
        made = []
        gate.run { made.append("record") }
        gate.runWhenOpened { made.append("set up") }
        gate.open()
        gate.open()
        #expect(made == ["set up", "record"])
    }

    // MARK: - Records waiting to be sent

    @Test func aBlockedQueueTakesNothingUntilItIsUnblocked() throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appending(path: "UploadQueue-\(UUID().uuidString)")
        defer { try? files.removeItem(at: folder) }
        let queue = UploadQueue(folder: folder)
        // What the sender does for each record.
        func enqueue() throws {
            let target = folder.appending(path: "Storage/event_data/1001")
            try files.createDirectory(at: target, withIntermediateDirectories: true)
            try Data("record".utf8).write(to: target.appending(path: "1"), options: .atomic)
        }
        func waiting() -> Int { (files.subpaths(atPath: folder.path) ?? []).filter { $0.hasSuffix("/1") }.count }

        try enqueue()
        queue.unblock()
        #expect(waiting() == 1, "a device that sends lost what was waiting")
        for _ in 0..<2 {
            queue.block()
            #expect(waiting() == 0)
            #expect(throws: (any Error).self) { try enqueue() }
            #expect(waiting() == 0)
        }
        queue.unblock()
        try enqueue()
        #expect(waiting() == 1)
    }

    /// The sender puts its folder back whenever it looks for records.
    @Test func aQueueIsBlockedWhileTheSenderUsesIt() async {
        let folder = FileManager.default.temporaryDirectory.appending(path: "UploadQueue-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let sender = Task.detached {
            while !Task.isCancelled {
                try? FileManager.default.createDirectory(at: folder.appending(path: "a"), withIntermediateDirectories: true)
            }
        }
        let queue = UploadQueue(folder: folder)
        for _ in 0..<50 {
            queue.block()
            #expect(queue.isBlocked)
            queue.unblock()
            await Task.yield()
        }
        sender.cancel()
        await sender.value
    }

    @Test func aClosedGateKeepsRemoteConfigFromFetching() async {
        for state in [DataCollectionGate.State.waiting, .closed] {
            let client = RemoteConfigServiceTests.Client()
            let service = RemoteConfigServiceLive(client: client, gate: DataCollectionGate(state))
            await service.configureForAppLaunch()
            await service.refresh()
            #expect(client.configured == 0 && client.fetches == 0)
            #expect(service.getString("key").isEmpty)
            #expect(service.receivedSwitch("key") == nil)
        }
    }

    /// The settings row then copies the notice it already has for a missing identifier.
    @Test func aClosedGateHasNoPushIdentifier() async {
        for state in [DataCollectionGate.State.waiting, .closed] {
            var copied: [String] = []
            let settings = SettingsViewModel(messaging: MessagingServiceLive(gate: DataCollectionGate(state))) { copied.append($0) }
            #expect(await settings.copyPushIdentifier() == String(localized: "fcm_token_unavailable"))
            #expect(copied == [String(localized: "fcm_token_unavailable")])
        }
    }
}
