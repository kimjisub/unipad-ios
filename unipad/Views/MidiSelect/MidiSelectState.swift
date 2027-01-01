import SwiftUI

/// Pending UI state only. Persisting and sending MIDI remain in applySelection().
struct MidiSelectState {
    private(set) var selectedIndex = 0
    /// Where the selected model came from; nil while no device is connected or its model is unknown.
    private(set) var modelSource: MidiModelSource?
    private(set) var remainingSeconds: Int?
    private(set) var hasStartedAutorun = false

    /// No device is connected: show the saved model without a source.
    mutating func restoreModel(_ index: Int) {
        selectedIndex = index
        modelSource = nil
    }

    mutating func detectedModel(_ index: Int?) {
        if let index { selectedIndex = index }
        modelSource = .automatic
    }

    /// The device connected, but no model matched it.
    mutating func unrecognisedModel(_ index: Int?) {
        if let index { selectedIndex = index }
        modelSource = nil
    }

    /// The connected device runs on a model chosen before this screen opened.
    mutating func earlierChoice(_ index: Int) {
        selectedIndex = index
        modelSource = .manual
    }

    mutating func selectModel(_ index: Int) {
        cancelAutorun()
        selectedIndex = index
        modelSource = .manual
    }

    mutating func deviceLeft() {
        modelSource = nil
    }

    /// Starts the existing five-second confirmation once per screen, and only for a connected device
    /// whose model was recognised automatically.
    mutating func startAutorun(for status: MidiConnectionStatus) -> Bool {
        guard !hasStartedAutorun else { return false }
        hasStartedAutorun = true
        guard status.allowsAutomaticConfirmation, modelSource == .automatic else { return false }
        remainingSeconds = 5
        return true
    }

    /// Returns true only when the existing automatic confirmation is due.
    mutating func tickAutorun() -> Bool {
        guard let seconds = remainingSeconds, seconds > 0 else { return false }
        remainingSeconds = seconds - 1
        return remainingSeconds == 0
    }

    mutating func statusChanged(to status: MidiConnectionStatus) {
        if !status.allowsAutomaticConfirmation || modelSource != .automatic { cancelAutorun() }
    }

    mutating func cancelAutorun() {
        remainingSeconds = nil
    }

    mutating func openWebGuide() {
        cancelAutorun()
    }
}

/// Connection labels use English per-key fallback outside the Korean translation.
nonisolated enum MidiHelpText {
    static func text(_ key: String, bundle: Bundle = .main) -> String {
        let english = Bundle.main.url(forResource: "en", withExtension: "lproj")
            .flatMap { Bundle(url: $0) }?
            .localizedString(forKey: key, value: nil, table: nil)
        return bundle.localizedString(forKey: key, value: english, table: nil)
    }
}
