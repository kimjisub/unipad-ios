import Foundation
import SwiftUI
import Testing
@testable import unipad

struct MidiConnectionHelpTests {
    private static let connectedAt = Date(timeIntervalSinceReferenceDate: 1_000)

    private static func report(_ build: (inout MidiConnectionReport) -> Void) -> MidiConnectionReport {
        var report = MidiConnectionReport()
        build(&report)
        return report
    }

    private static func connected(recognised: Bool = true, firmware: MidiConnectionReport.CustomFirmware? = nil,
                                  pressed: Bool = false) -> MidiConnectionReport {
        report {
            $0.connected(deviceName: "LPX MIDI", isModelRecognised: recognised, customFirmware: firmware, at: connectedAt)
            if pressed { _ = $0.padPressed() }
        }
    }

    private static let waiting = MidiConnectionStatus.waiting(device: "LPX MIDI", longWait: false)

    @Test func statusNamesHaveNoDeviceNameOrExplanation() {
        let korean = Bundle.main.preferredLocalizations.first == "ko"
        #expect(MidiConnectionStatus.noDevice.title == (korean ? "런치패드 없음" : "No Launchpad"))
        #expect(Self.waiting.title == (korean ? "연결됨" : "Connected"))
        #expect(MidiConnectionStatus.padReceived(device: "LPX MIDI").title == (korean ? "신호 받음" : "Pad signal"))
        #expect(MidiConnectionStatus.unknownModel(device: "USB MIDI Device").title == (korean ? "기종 모름" : "Unknown model"))
    }

    // MARK: - Status icon

    /// Red, green and blue of the icon drawn on the status box, `x` and `y` points from its centre.
    @MainActor private static func iconColor(_ status: MidiConnectionStatus, x: CGFloat, y: CGFloat) throws -> [Int] {
        let canvas = CGSize(width: 60, height: 60)
        let renderer = ImageRenderer(content: MidiStatusIcon(status: status, color: AppColors.orange)
            .frame(width: canvas.width, height: canvas.height)
            .background(AppColors.darkSurface))
        // The pixels of an iPhone screen, so the symbols land where they do in the app.
        let scale: CGFloat = 3
        renderer.scale = scale
        let icon = try #require(renderer.cgImage)
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = try #require(CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        // Bitmap contexts start at the bottom left.
        context.draw(icon, in: CGRect(x: -((canvas.width / 2 + x) * scale).rounded(),
                                      y: -((canvas.height / 2 - y) * scale - 1).rounded(),
                                      width: canvas.width * scale, height: canvas.height * scale))
        return pixel.prefix(3).map(Int.init)
    }

    private static func matches(_ drawn: [Int], _ color: Color) -> Bool {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return zip(drawn, [red, green, blue]).allSatisfy { abs($0 - Int(($1 * 255).rounded())) <= 12 }
    }

    /// The badge is an orange disc beside the cable, not an exclamation mark on a disc the colour of the box.
    @MainActor @Test(arguments: [MidiConnectionStatus.openFailed(device: "LPX MIDI"), .unknownModel(device: "USB MIDI Device")])
    func attentionIconHasAnOrangeBadge(_ status: MidiConnectionStatus) throws {
        for x: CGFloat in [2, 9] {
            let drawn = try Self.iconColor(status, x: x, y: 9)
            #expect(Self.matches(drawn, AppColors.orange), "\(x) points right of the cable: \(drawn)")
        }
        // The end of the cable's lead, left of the disc.
        for (x, y) in [(-1, 12), (-1, 13), (-0.5, 13)] as [(CGFloat, CGFloat)] {
            let tail = try Self.iconColor(status, x: x, y: y)
            #expect(Self.matches(tail, AppColors.darkSurface), "a piece of the cable shows at \(x), \(y): \(tail)")
        }
    }

    @MainActor @Test func connectedIconHasNoBadge() throws {
        for status in [Self.waiting, .padReceived(device: "LPX MIDI")] {
            #expect(Self.matches(try Self.iconColor(status, x: 9, y: 8), AppColors.darkSurface))
        }
    }

    // MARK: - Automatic confirmation

    @Test func openingWebGuidePermanentlyCancelsAutorun() {
        var state = MidiSelectState()
        state.detectedModel(3)
        let started = state.startAutorun(for: Self.waiting)
        #expect(started)
        let notDue = state.tickAutorun()
        #expect(!notDue)
        state.openWebGuide()
        #expect(state.remainingSeconds == nil)
        for _ in 0..<6 {
            let due = state.tickAutorun()
            #expect(!due)
        }
        let restarted = state.startAutorun(for: Self.waiting)
        #expect(!restarted)
        #expect(state.remainingSeconds == nil)
    }

    @Test(arguments: [MidiConnectionStatus.waiting(device: "LPX MIDI", longWait: false),
                      .waiting(device: "LPX MIDI", longWait: true), .padReceived(device: "LPX MIDI")])
    func recognisedConnectionStillConfirmsOnTheFifthTick(_ status: MidiConnectionStatus) {
        var state = MidiSelectState()
        state.detectedModel(3)
        let started = state.startAutorun(for: status)
        #expect(started)
        for _ in 0..<4 {
            let due = state.tickAutorun()
            #expect(!due)
        }
        let due = state.tickAutorun()
        #expect(due)
        let notDue = state.tickAutorun()
        #expect(!notDue)
    }

    @Test(arguments: [MidiConnectionStatus.noDevice, .openFailed(device: "LPX MIDI"),
                      .unknownModel(device: "USB MIDI Device"), .disconnected])
    func noAutomaticConfirmationWithoutARecognisedDevice(_ status: MidiConnectionStatus) {
        var state = MidiSelectState()
        state.restoreModel(0)
        let started = state.startAutorun(for: status)
        #expect(!started)
        #expect(state.remainingSeconds == nil)
        for _ in 0..<6 {
            let due = state.tickAutorun()
            #expect(!due)
        }
        // A device connecting later on the same screen does not start it either.
        state.detectedModel(3)
        let later = state.startAutorun(for: Self.waiting)
        #expect(!later)
    }

    @Test func modelChosenBeforeTheScreenOpenedHasNoAutomaticConfirmation() {
        var state = MidiSelectState()
        state.earlierChoice(9)
        #expect(state.modelSource == .manual)
        let started = state.startAutorun(for: Self.waiting)
        #expect(!started)
    }

    @Test(arguments: [MidiConnectionStatus.disconnected, .unknownModel(device: "USB MIDI Device")])
    func losingTheRecognisedDeviceStopsTheCountdown(_ status: MidiConnectionStatus) {
        var state = MidiSelectState()
        state.detectedModel(3)
        let started = state.startAutorun(for: Self.waiting)
        #expect(started)
        state.statusChanged(to: .padReceived(device: "LPX MIDI"))
        #expect(state.remainingSeconds == 5)
        state.statusChanged(to: status)
        #expect(state.remainingSeconds == nil)
    }

    @Test func selectingAModelCancelsAutorunAndMarksItManual() {
        var state = MidiSelectState()
        state.detectedModel(3)
        let started = state.startAutorun(for: Self.waiting)
        #expect(started)
        state.selectModel(4)
        #expect(state.remainingSeconds == nil)
        #expect(state.selectedIndex == 4)
        #expect(state.modelSource == .manual)
        // Reconnecting shows the recognised model again.
        state.detectedModel(1)
        #expect(state.modelSource == .automatic)
        #expect(state.selectedIndex == 1)
    }

    @Test func modelSourceFollowsTheConnection() {
        var state = MidiSelectState()
        state.restoreModel(9)
        #expect(state.modelSource == nil)
        state.unrecognisedModel(8)
        #expect(state.modelSource == nil)
        #expect(state.selectedIndex == 8)
        state.selectModel(4)
        state.deviceLeft()
        #expect(state.modelSource == nil)
        #expect(state.selectedIndex == 4)
    }

    @MainActor @Test func openingWebGuideKeepsSelectionPreferencesAndDriver() {
        let saved = PreferenceManager.shared.launchpadConnectMethod
        let driver = MidiManager.shared.driver
        let log = MidiManager.shared.debugLog
        var state = MidiSelectState()
        state.selectModel(4)
        state.openWebGuide()
        #expect(state.selectedIndex == 4)
        #expect(state.modelSource == .manual)
        #expect(PreferenceManager.shared.launchpadConnectMethod == saved)
        #expect(MidiManager.shared.driver === driver)
        #expect(MidiManager.shared.debugLog == log)
    }

    // MARK: - What the manager records

    @Test func firstPadPressIsRecordedOncePerConnection() {
        var report = Self.connected()
        let pressed1 = report.padPressed()
        #expect(pressed1)
        let pressed2 = report.padPressed()
        #expect(!pressed2)
        #expect(report.hasPadInput)
        report.connected(deviceName: "LPX MIDI", isModelRecognised: true, customFirmware: nil, at: Self.connectedAt)
        #expect(!report.hasPadInput, "a new connection starts without input")
    }

    @Test func modelAppliedByHandToAnUnknownDeviceEndsTheKeyboardStateUntilReconnection() {
        var report = Self.connected(recognised: false)
        #expect(MidiConnectionStatus(report, now: Self.connectedAt) == .unknownModel(device: "LPX MIDI"))
        report.modelApplied(byHand: true)
        #expect(MidiConnectionStatus(report, now: Self.connectedAt) == .waiting(device: "LPX MIDI", longWait: false))
        report.modelApplied(byHand: false)
        #expect(report.isConnectedAsKeyboard, "applying the detected keyboard model again keeps it a keyboard")
        report.modelApplied(byHand: true)
        report.connected(deviceName: "LPX MIDI", isModelRecognised: false, customFirmware: nil, at: Self.connectedAt)
        #expect(report.isConnectedAsKeyboard, "a new connection starts from detection again")
        var disconnected = MidiConnectionReport()
        disconnected.modelApplied(byHand: true)
        #expect(!disconnected.isModelChosenByHand, "nothing is applied without a connection")
    }

    @Test func padPressesWithoutAConnectionAreNotRecorded() {
        var report = MidiConnectionReport()
        let pressed3 = report.padPressed()
        #expect(!pressed3)
        report.openFailed(deviceName: "LPX MIDI")
        let pressed4 = report.padPressed()
        #expect(!pressed4)
        report.connected(deviceName: "LPX MIDI", isModelRecognised: true, customFirmware: nil, at: Self.connectedAt)
        report.disconnected()
        let pressed5 = report.padPressed()
        #expect(!pressed5)
        #expect(!report.hasPadInput)
    }

    @Test func onlyAConnectedDeviceCanDisconnect() {
        var report = MidiConnectionReport()
        report.disconnected()
        #expect(report.phase == .noDevice)
        report.openFailed(deviceName: "LPX MIDI")
        report.disconnected()
        #expect(report.phase == .openFailed)
        report.openFailedDeviceRemoved()
        #expect(report.phase == .noDevice)
        report.connected(deviceName: "LPX MIDI", isModelRecognised: true, customFirmware: .coreFW, at: Self.connectedAt)
        report.openFailedDeviceRemoved()
        #expect(report.phase == .connected)
        report.disconnected()
        #expect(report.phase == .disconnected)
        #expect(report.deviceName == nil && report.customFirmware == nil && report.connectedAt == nil)
    }

    // MARK: - Status box

    @Test func statusFollowsTheReport() {
        let now = Self.connectedAt.addingTimeInterval(19.9)
        let later = Self.connectedAt.addingTimeInterval(20)
        #expect(MidiConnectionStatus(MidiConnectionReport(), now: now) == .noDevice)
        #expect(MidiConnectionStatus(Self.report { $0.openFailed(deviceName: "LPX MIDI") }, now: now)
                == .openFailed(device: "LPX MIDI"))
        #expect(MidiConnectionStatus(Self.connected(recognised: false), now: now) == .unknownModel(device: "LPX MIDI"))
        #expect(MidiConnectionStatus(Self.connected(), now: now) == .waiting(device: "LPX MIDI", longWait: false))
        #expect(MidiConnectionStatus(Self.connected(), now: later) == .waiting(device: "LPX MIDI", longWait: true))
        #expect(MidiConnectionStatus(Self.connected(pressed: true), now: later) == .padReceived(device: "LPX MIDI"))
        let gone = Self.report {
            $0.connected(deviceName: "LPX MIDI", isModelRecognised: true, customFirmware: nil, at: Self.connectedAt)
            $0.disconnected()
        }
        #expect(MidiConnectionStatus(gone, now: now) == .disconnected)
    }

    @Test func waitingLongIsNeverShownAsAProblem() {
        let status = MidiConnectionStatus.waiting(device: "LPX MIDI", longWait: true)
        #expect(status.tone == .neutral)
        #expect(status.announcement == nil)
        #expect(MidiConnectionStatus.padReceived(device: "x").announcement != nil)
        #expect(MidiConnectionStatus.disconnected.announcement != nil)
    }

    @Test func statusHasOnlyItsNextActionAndKeepsTheDeviceInItsSpokenName() {
        #expect(MidiConnectionStatus.noDevice.action == .reconnect)
        #expect(MidiConnectionStatus.openFailed(device: "x").action == .reconnect)
        #expect(MidiConnectionStatus.disconnected.action == .reconnect)
        #expect(MidiConnectionStatus.unknownModel(device: "x").action == .chooseModel)
        #expect(Self.waiting.action == nil)
        #expect(MidiConnectionStatus.padReceived(device: "x").action == nil)
        #expect(MidiConnectionStatus.noDevice.tone == .disconnected)
        #expect(MidiConnectionStatus.openFailed(device: "x").tone == .attention)
        #expect(Self.waiting.tone == .neutral)
        #expect(Self.waiting.accessibilityLabel == Self.waiting.title + ", LPX MIDI")
        #expect(MidiConnectionStatus.padReceived(device: "LPX MIDI").announcement
                == MidiConnectionStatus.padReceived(device: "LPX MIDI").title + ", LPX MIDI")
        #expect(MidiHelpLinks.guide.absoluteString == "https://unipad.io/docs/guide#launchpad")
    }

    @Test(arguments: ["en", "ko"])
    func everyConnectionLabelIsTranslatedWithoutHelpParagraphs(_ language: String) throws {
        let table = try #require(LocalizationBundleTests.strings(for: language))
        let names = language == "ko"
            ? ["런치패드 없음", "열지 못함", "기종 모름", "연결됨", "신호 받음", "연결 끊김"]
            : ["No Launchpad", "Can't open", "Unknown model", "Connected", "Pad signal", "Disconnected"]
        for (key, name) in zip(["none", "openfail", "unknown", "connected", "input", "disc"], names) {
            #expect(table["midi_help_status_" + key + "_title"] == name)
        }
        let keys = ["none", "openfail", "unknown", "connected", "input", "disc"].map { "midi_help_status_" + $0 + "_title" }
            + ["midi_help_reconnect", "midi_help_choose_model", "midi_help_web", "midi_help_link_failed"]
        #expect(Set(table.keys.filter { $0.hasPrefix("midi_help_") }) == Set(keys))
        #expect(table["midi_help_reconnect"] == (language == "ko" ? "다시 연결" : "Reconnect"))
        #expect(table["midi_help_choose_model"] == (language == "ko" ? "기종 고르기" : "Choose model"))
        #expect(table["midi_help_web"] == (language == "ko" ? "웹 안내" : "Web guide"))
        #expect(table["settings_ok"] == (language == "ko" ? "확인" : "OK"))
    }

    @Test func proCustomFirmwareCardHasTheSameNameInEveryLanguage() throws {
        for language in Bundle.main.localizations where language != "Base" {
            let table = try #require(LocalizationBundleTests.strings(for: language), "\(language)")
            #expect(table["midi_lp_pro_cfw"] == "Launchpad Pro (Launchpad Open)", "\(language)")
        }
    }

    @Test func untranslatedHelpUsesEnglishPerKey() throws {
        let english = try #require(LocalizationBundleTests.strings(for: "en"))
        let languages = Bundle.main.localizations.filter { !["Base", "en", "ko"].contains($0) }
        #expect(!languages.isEmpty)
        for language in languages {
            let url = try #require(Bundle.main.url(forResource: language, withExtension: "lproj"))
            let bundle = try #require(Bundle(url: url))
            for (key, expected) in english where key.hasPrefix("midi_help_") {
                #expect(MidiHelpText.text(key, bundle: bundle) == expected, "\(language).\(key)")
            }
        }
    }
}
