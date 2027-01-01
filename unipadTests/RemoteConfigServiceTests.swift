import Foundation
import Testing
@testable import unipad

/// What the app may conclude from a Remote Config refresh, without Firebase.
@MainActor
struct RemoteConfigServiceTests {
    final class Client: RemoteConfigClient {
        var configured = 0
        var fetches = 0
        var result: Result<Bool, any Error> = .success(true)
        var hold: CheckedContinuation<Void, Never>?
        var holds = false
        var lastSuccessfulFetch: Date? = Date(timeIntervalSince1970: 1_796_094_000)
        var values: [String: Bool] = [:]

        func configure() { configured += 1 }
        func fetchAndActivate() async throws -> Bool {
            fetches += 1
            if holds { await withCheckedContinuation { hold = $0 } }
            return try result.get()
        }
        func string(_ key: String) -> String { values[key].map { "\($0)" } ?? "" }
        func serverBool(_ key: String) -> Bool? { values[key] }
    }

    private func make(_ values: [String: Bool] = ["key": true]) -> (Client, RemoteConfigServiceLive) {
        let client = Client()
        client.values = values
        return (client, RemoteConfigServiceLive(client: client, gate: DataCollectionGate(.open)))
    }

    @Test func aConfirmedValueCarriesTheTimeOfItsFetch() async {
        let (client, service) = make()
        #expect(service.receivedSwitch("key") == nil, "nothing was received yet")
        await service.configureForAppLaunch()
        #expect(client.configured == 1)
        #expect(service.receivedSwitch("key") == ReceivedSwitch(isOn: true, receivedAt: Date(timeIntervalSince1970: 1_796_094_000)))
        #expect(service.getString("key") == "true")
    }

    /// A refresh within the minimum interval succeeds from the cache and moves no time.
    @Test func aCachedRefreshDoesNotMakeTheValueNewer() async {
        let (_, service) = make()
        await service.configureForAppLaunch()
        let first = service.receivedSwitch("key")
        await service.refresh()
        #expect(service.receivedSwitch("key") == first)
    }

    @Test func aMissingValueOrAFetchThatNeverSucceededIsNothing() async {
        let (client, service) = make([:])
        await service.configureForAppLaunch()
        #expect(service.receivedSwitch("key") == nil)
        client.values = ["key": true]
        client.lastSuccessfulFetch = nil
        #expect(service.receivedSwitch("key") == nil)
    }

    /// `.error` can come back without an error being thrown.
    @Test(arguments: [true, false])
    func aFailedRefreshTakesTheValueAwayUntilOneSucceeds(throwsError: Bool) async {
        let (client, service) = make()
        await service.configureForAppLaunch()
        client.result = throwsError ? .failure(URLError(.notConnectedToInternet)) : .success(false)
        await service.refresh()
        #expect(service.receivedSwitch("key") == nil)
        client.result = .success(true)
        client.values = ["key": false]
        await service.refresh()
        #expect(service.receivedSwitch("key")?.isOn == false)
    }

    @Test func aRefreshUnderWayIsNotRepeatedAndItsValueIsNotUsed() async {
        let (client, service) = make()
        await service.refresh()
        #expect(client.fetches == 0, "refreshed before it was configured")
        await service.configureForAppLaunch()
        client.holds = true
        let running = Task { await service.refresh() }
        while client.hold == nil { await Task.yield() }
        await service.refresh()
        #expect(client.fetches == 2)
        #expect(service.receivedSwitch("key") == nil)
        client.hold?.resume()
        await running.value
        #expect(service.receivedSwitch("key")?.isOn == true)
    }

    @Test func theStubHasNothing() async {
        let stub = RemoteConfigServiceStub()
        await stub.refresh()
        #expect(stub.receivedSwitch(ReviewRequestCoordinator.remoteKey) == nil)
        #expect(!CrashlyticsServiceStub().didCrashDuringPreviousExecution())
    }
}
