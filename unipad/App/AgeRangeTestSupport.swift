#if DEBUG || UNIPAD_RELEASE_TESTS
import Foundation

/// Answers in place of the system, so that each outcome can be seen against the real services.
/// `-UniPadAgeAnswer notRequired|under13|atLeast13|declined|error`, with `-UniPadAgeDelay <seconds>`
/// before the first answer. Store builds cannot read either.
struct ScriptedAgeRangeSource: AgeRangeSource {
    let answer: String
    let delay: Double

    init?(defaults: UserDefaults) {
        guard let answer = defaults.string(forKey: "UniPadAgeAnswer") else { return nil }
        self.answer = answer
        delay = defaults.double(forKey: "UniPadAgeDelay")
    }

    func isRequired() async throws -> Bool {
        try await Task.sleep(for: .seconds(delay))
        if answer == "error" { throw URLError(.notConnectedToInternet) }
        return answer != "notRequired"
    }

    func requestBounds() async throws -> AgeBounds? {
        switch answer {
        case "under13": AgeBounds(lower: nil, upper: 12)
        case "atLeast13": AgeBounds(lower: 13, upper: nil)
        default: nil
        }
    }
}
#endif
