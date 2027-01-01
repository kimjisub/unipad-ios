import Foundation

/// The connection states shown in the device screen's status box.
nonisolated enum MidiConnectionStatus: Equatable {
    case noDevice
    case openFailed(device: String)
    case unknownModel(device: String)
    /// Connected with a model it runs on, no pad press yet: a recognised model, or any model applied by hand,
    /// also to a device no model matched. `longWait` after `quietPeriod`; still not a failure.
    case waiting(device: String, longWait: Bool)
    case padReceived(device: String)
    case disconnected

    static let quietPeriod: TimeInterval = 20

    init(_ report: MidiConnectionReport, now: Date) {
        let device = report.deviceName ?? ""
        switch report.phase {
        case .noDevice: self = .noDevice
        case .openFailed: self = .openFailed(device: device)
        case .disconnected: self = .disconnected
        case .connected:
            if report.isConnectedAsKeyboard {
                self = .unknownModel(device: device)
            } else if report.hasPadInput {
                self = .padReceived(device: device)
            } else {
                let waited = report.connectedAt.map { now.timeIntervalSince($0) } ?? 0
                self = .waiting(device: device, longWait: waited >= Self.quietPeriod)
            }
        }
    }

    enum Tone { case disconnected, attention, neutral }

    var tone: Tone {
        switch self {
        case .noDevice, .disconnected: .disconnected
        case .openFailed, .unknownModel: .attention
        case .waiting, .padReceived: .neutral
        }
    }

    enum Action { case reconnect, chooseModel }

    var action: Action? {
        switch self {
        case .noDevice, .openFailed, .disconnected: .reconnect
        case .unknownModel: .chooseModel
        case .waiting, .padReceived: nil
        }
    }

    var actionTitle: String? {
        action.map { MidiHelpText.text($0 == .reconnect ? "midi_help_reconnect" : "midi_help_choose_model") }
    }

    var symbol: String { isConnected || action == .chooseModel || tone == .attention
        ? "cable.connector" : "cable.connector.slash" }

    var isConnected: Bool {
        switch self {
        case .unknownModel, .waiting, .padReceived: true
        case .noDevice, .openFailed, .disconnected: false
        }
    }

    /// A connected device that is not on the keyboard fallback. This includes a model applied by hand, so the
    /// five-second confirmation also requires the model to have been recognised automatically
    /// (`MidiSelectState.startAutorun`, `modelSource == .automatic`).
    var allowsAutomaticConfirmation: Bool {
        switch self {
        case .waiting, .padReceived: true
        default: false
        }
    }

    var title: String {
        let key: String = switch self {
        case .noDevice: "none"
        case .openFailed: "openfail"
        case .unknownModel: "unknown"
        case .waiting: "connected"
        case .padReceived: "input"
        case .disconnected: "disc"
        }
        return MidiHelpText.text("midi_help_status_" + key + "_title")
    }

    /// Device names remain available to screen readers without taking space from the status.
    var accessibilityLabel: String {
        switch self {
        case .openFailed(let device), .unknownModel(let device), .waiting(let device, _), .padReceived(let device):
            device.isEmpty ? title : title + ", " + device
        case .noDevice, .disconnected: title
        }
    }

    var announcement: String? {
        switch self {
        case .padReceived, .disconnected: accessibilityLabel
        default: nil
        }
    }
}

/// Retained for automatic confirmation and model application, without displaying provenance.
nonisolated enum MidiModelSource: Equatable {
    case automatic, manual
}

nonisolated enum MidiHelpLinks {
    static let guide = URL(string: "https://unipad.io/docs/guide#launchpad")!
}
