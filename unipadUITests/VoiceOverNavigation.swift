import Foundation
import XCTest

/// Uses the same accessibility activation as VoiceOver, without relying on synthetic touch delivery.
/// The probe only permits the screen's named controls; scrolling and spoken focus are checked separately.
@MainActor
struct VoiceOverNavigation {
    private let logPath: String
    private let notification: String

    init(app: XCUIApplication) throws {
        let folder = try XCTUnwrap(ProcessInfo.processInfo.environment["HOST_KEYS_DIR"],
                                   "run ci/host-keys.sh or ci/midi-input-tests.sh")
        logPath = "\(folder)/navigation-\(UUID().uuidString)"
        notification = "unipad.ui-tests.navigation.\(UUID().uuidString)"
        app.launchEnvironment["DYLD_INSERT_LIBRARIES"] = "\(folder)/key-arrival-probe.dylib"
        app.launchEnvironment["UNIPAD_KEY_ARRIVAL_LOG"] = logPath
        app.launchEnvironment["UNIPAD_VOICEOVER_NAVIGATION"] = notification
    }

    func activate(identifier: String, label: String, to testCase: XCTestCase) throws {
        let before = ((try? String(contentsOfFile: logPath, encoding: .utf8)) ?? "").count
        let request = URL(fileURLWithPath: logPath + "-navigation.json")
        defer { try? FileManager.default.removeItem(at: request) }
        try JSONSerialization.data(withJSONObject: ["identifier": identifier, "label": label])
            .write(to: request, options: .atomic)
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName(rawValue: notification as CFString), nil, nil, true)
        let completed = XCTNSPredicateExpectation(predicate: NSPredicate { [logPath] _, _ in
            let log = (try? String(contentsOfFile: logPath, encoding: .utf8)) ?? ""
            return log.dropFirst(before).contains("navigation target \(identifier) | \(label) allowed=1\nnavigation activated=1")
        }, object: nil)
        let result = XCTWaiter.wait(for: [completed], timeout: 5)
        let log = (try? String(contentsOfFile: logPath, encoding: .utf8)) ?? ""
        UITestSupport.attachText(String(log.dropFirst(before)), name: "voiceover-activation-" + identifier, to: testCase)
        XCTAssertEqual(result, .completed, "the accessibility action must execute: \(log)")
    }
}
