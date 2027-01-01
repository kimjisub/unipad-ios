import SwiftUI

enum DeviceIcon {
    case asset(String)
    case system(String)
}

struct MidiSelectView: View {
    @Environment(AppRouter.self) private var router
    @Environment(\.closeScreen) private var closeScreen
    @ObservedObject private var midiManager = MidiManager.shared
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.openURL) private var openURL
    @State private var selection = MidiSelectState()
    @State private var reconnecting = false
    @State private var highlightingModels = false
    @State private var modelSelectionRequest = 0
    @State private var linkFailed = false
    @State private var padPulse = 0
    @State private var showingPadPulse = false
    @State private var pendingModelFocusRequest: Int?
    @ScaledMetric(relativeTo: .subheadline) private var statusFontSize: CGFloat = 15

    private var selectedIndex: Int { selection.selectedIndex }
    private var remainingSeconds: Int? { selection.remainingSeconds }
    private var status: MidiConnectionStatus { MidiConnectionStatus(midiManager.connectionReport, now: Date()) }
    @State private var midiListener = MidiSelectListener()

    private static let modelListID = "midi.models.list"

    private let midiDevices: [MidiDevice] = [
        MidiDevice(id: 0, name: String(localized: "midi_lp_s"), icon: .asset("midi_lp_s"), makeDriver: { LaunchpadSDriver() }),
        MidiDevice(id: 1, name: String(localized: "midi_lp_mk2"), icon: .asset("midi_lp_mk2"), makeDriver: { LaunchpadMK2Driver() }),
        MidiDevice(id: 2, name: String(localized: "midi_lp_pro"), icon: .asset("midi_lp_pro"), makeDriver: { LaunchpadProDriver() }),
        MidiDevice(id: 3, name: String(localized: "midi_lp_x"), icon: .asset("midi_lp_x"), makeDriver: { LaunchpadXDriver() }),
        MidiDevice(id: 4, name: String(localized: "midi_lp_mini_mk3"), icon: .asset("midi_lp_mini_mk3"), makeDriver: { LaunchpadMiniMK3Driver() }),
        MidiDevice(id: 5, name: String(localized: "midi_lp_mk3"), icon: .asset("midi_lp_mk3"), makeDriver: { LaunchpadProMK3Driver() }),
        MidiDevice(id: 6, name: String(localized: "midi_midi_fighter"), icon: .asset("midi_midifighter"), makeDriver: { MidiFighterDriver() }),
        MidiDevice(id: 7, name: String(localized: "midi_matrix"), icon: .asset("midi_matrix"), makeDriver: { MatrixDriver() }),
        MidiDevice(id: 8, name: String(localized: "midi_master_keyboard"), icon: .system("pianokeys"), makeDriver: { MasterKeyboardDriver() }),
        // Appended last: launchpadConnectMethod persists the position in this array, so
        // inserting in the middle would shift every existing user's saved selection.
        MidiDevice(id: 9, name: String(localized: "midi_lp_pro_cfw"), icon: .asset("midi_lp_pro"), makeDriver: { LaunchpadProCFWDriver() }),
        MidiDevice(id: 10, name: String(localized: "midi_lp_core_cfw"), icon: .asset("midi_lp_pro"), makeDriver: { LaunchpadCoreCFWDriver() }),
    ]

    var body: some View {
        GeometryReader { geometry in
            let leftFraction: CGFloat = dynamicTypeSize > .large ? 0.45 : 0.35
            // Keep room for a readable status while leaving one 100pt card and its padding.
            let leftWidth = max(geometry.size.width * leftFraction, min(240, geometry.size.width - 132))
            HStack(spacing: 0) {
                leftPanel
                    .frame(width: leftWidth)
                deviceGrid
                    .frame(width: geometry.size.width - leftWidth)
            }
        }
        .background(AppColors.background1)
        .platformNavigationBarHidden(true)
        .onAppear {
            if !selection.hasStartedAutorun {
                if MidiManager.shared.isConnected {
                    showModel(of: MidiManager.shared.driver)
                } else {
                    selection.restoreModel(min(max(PreferenceManager.shared.launchpadConnectMethod, 0), midiDevices.count - 1))
                }
            }
            bindMidiListener()
            startAutorunTimer()
#if DEBUG || UNIPAD_RELEASE_TESTS
            ReleaseTestSupport.soundLoadGate?.connectionScreenAppeared()
#endif
        }
        .onChange(of: status) { _, newStatus in
            selection.statusChanged(to: newStatus)
            if !newStatus.isConnected { showingPadPulse = false }
            if let announcement = newStatus.announcement {
                AccessibilityNotification.Announcement(announcement).post()
            }
        }
        .onReceive(midiManager.padPresses) {
            showingPadPulse = true
            padPulse += 1
        }
        .task(id: padPulse) {
            guard padPulse > 0 else { return }
            do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
            showingPadPulse = false
        }
        .task(id: reconnecting) {
            guard reconnecting else { return }
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            reconnecting = false
        }
        .task(id: modelSelectionRequest) {
            guard modelSelectionRequest > 0 else { return }
            do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
            highlightingModels = false
        }
        .alert(MidiHelpText.text("midi_help_link_failed"), isPresented: $linkFailed) {
            Button(String(localized: "settings_ok"), role: .cancel) {}
        }
        .onDisappear {
            cancelAutorun()
            if MidiManager.shared.listener === midiListener {
                MidiManager.shared.listener = nil
            }
        }
    }

    // MARK: - Left Panel

    private var leftPanel: some View {
        VStack(spacing: 0) {
            statusBox
                .accessibilitySortPriority(3)
            devicePreview
                .frame(maxHeight: .infinity)
                .accessibilitySortPriority(1)

            VStack(spacing: 8) {
                Button {
                    cancelAutorun()
                    applySelection()
                    close()
                } label: {
                    HStack {
                        Text(String(localized: "settings_ok"))
                        if let seconds = remainingSeconds {
                            Text("(\(seconds))")
                                .font(.caption)
                        }
                    }
                    .font(.body.weight(.medium))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(AppColors.blue)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .accessibilityIdentifier("midi.confirm")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .belowWindowControls()
        .accessibilityElement(children: .contain)
    }

    private var statusBox: some View {
        let status = self.status
        let iconColor: Color = switch status.tone {
        case .disconnected: AppColors.textSecondary
        case .attention: AppColors.orange
        case .neutral: showingPadPulse ? AppColors.green : AppColors.white
        }
        return VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 0) {
                    HStack(spacing: 8) {
                        MidiStatusIcon(status: status, color: iconColor)
                        statusTitle(status).fixedSize()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    webGuideButton
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        MidiStatusIcon(status: status, color: iconColor)
                        Spacer(minLength: 0)
                        webGuideButton
                    }
                    statusTitle(status)
                }
            }
            if let action = status.action, let title = status.actionTitle {
                Button {
                    cancelAutorun()
                    switch action {
                    case .reconnect:
                        reconnecting = true
                        midiManager.reconnect()
                    case .chooseModel:
                        highlightingModels = true
                        modelSelectionRequest += 1
                        pendingModelFocusRequest = modelSelectionRequest
                    }
                } label: {
                    ZStack {
                        Text(title).opacity(reconnecting ? 0 : 1)
                        if reconnecting { ProgressView().tint(.white) }
                    }
                    .font(.body.weight(.medium))
                    .foregroundStyle(AppColors.white)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(AppColors.divider)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .disabled(reconnecting)
                .accessibilityLabel(title)
                .accessibilityIdentifier("midi.status.action")
            }
        }
        .padding(12)
        .background(AppColors.darkSurface)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, 16)
        .padding(.top, 12)
    }

    private func statusTitle(_ status: MidiConnectionStatus) -> some View {
        Text(status.title)
            .font(.system(size: statusFontSize, weight: .medium))
            .foregroundStyle(AppColors.white)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .accessibilityLabel(status.accessibilityLabel)
            .accessibilityIdentifier("midi.status")
    }

    private var webGuideButton: some View {
        Button(action: openWebGuide) {
            Image(systemName: "questionmark.circle")
                .font(.system(size: 18))
                .foregroundStyle(AppColors.textPrimary)
                .frame(width: 36, height: 36)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(MidiHelpText.text("midi_help_web"))
        .accessibilityIdentifier("midi.webGuide")
    }

    private func openWebGuide() {
        selection.openWebGuide()
        var opener = openURL
#if DEBUG || UNIPAD_RELEASE_TESTS
        if UserDefaults.standard.bool(forKey: "UniPadFirebaseLocalOnly"),
           ProcessInfo.processInfo.arguments.contains("-UniPadHelpRejectExternalURL") {
            opener = OpenURLAction { _ in .discarded }
        }
#endif
        opener(ExternalWebLink.url(MidiHelpLinks.guide)) { accepted in
            if !accepted { linkFailed = true }
        }
    }

    private var devicePreview: some View {
        VStack(spacing: 0) {
            // Selected device preview
            VStack(spacing: 8) {
                if let selectedDevice = midiDevices.first(where: { $0.id == selectedIndex }) {
                    Group {
                        switch selectedDevice.icon {
                        case .asset(let name):
                            Image(name)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(maxHeight: 120)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .accessibilityHidden(true)
                        case .system(let systemName):
                            Image(systemName: systemName)
                                .resizable()
                                .scaledToFit()
                                .foregroundStyle(AppColors.blue)
                                .frame(maxHeight: 120)
                                .accessibilityHidden(true)
                        }
                    }

                    Text(selectedDevice.name)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(AppColors.textPrimary)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                        .fixedSize(horizontal: false, vertical: true)
                        .layoutPriority(1)
                        .accessibilityIdentifier("midi.model.name")

                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 16)
            .animation(.easeInOut(duration: 0.3), value: selectedIndex)

        }
    }

    // MARK: - Device Grid

    private var deviceGrid: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 100, maximum: 160), spacing: 12)],
                    spacing: 12
                ) {
                    ForEach(midiDevices) { device in
                        DeviceCardView(
                            device: device,
                            isSelected: device.id == selectedIndex,
                            focusRequest: device.id == midiDevices.first?.id ? pendingModelFocusRequest : nil,
                            onFocus: { pendingModelFocusRequest = nil }
                        ) {
                            selection.selectModel(device.id)
                            highlightingModels = false
                            pendingModelFocusRequest = nil
                        }
                    }
                }
                .padding(16)
                .id(Self.modelListID)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .stroke(highlightingModels ? AppColors.orange : .clear, lineWidth: 2)
                    .padding(8)
                    .allowsHitTesting(false)
            }
            .accessibilityIdentifier("midi.models")
            .onChange(of: modelSelectionRequest) { _, _ in
                // The whole list, so the outline keeps the space around the first row.
                proxy.scrollTo(Self.modelListID, anchor: .top)
            }
        }
    }

    // MARK: - Actions & Autorun Timer

    /// Inside the settings tab it goes back to the device items; over play it leaves the stack.
    private func close() {
        if let closeScreen { closeScreen() } else { router.pop() }
    }

    private func applySelection() {
        PreferenceManager.shared.launchpadConnectMethod = selectedIndex
        if let device = midiDevices.first(where: { $0.id == selectedIndex }) {
            MidiManager.shared.applyChosenModel(device.makeDriver())
        }
    }

    private func startAutorunTimer() {
        guard selection.startAutorun(for: status) else { return }
        Task {
            while let seconds = remainingSeconds, seconds > 0 {
                try? await Task.sleep(for: .seconds(1))
                if selection.tickAutorun() {
                    applySelection()
                    close()
                }
            }
        }
    }

    private func cancelAutorun() {
        selection.cancelAutorun()
    }

    /// Shows the model the connected device runs on and where that choice came from.
    private func showModel(of driver: MidiDriver) {
        let manager = MidiManager.shared
        guard manager.isConnected else {
            selection.deviceLeft()
            return
        }
        let device = midiDevices.first(where: { type(of: $0.makeDriver()) == type(of: driver) })?.id
        if manager.connectionReport.isConnectedAsKeyboard {
            selection.unrecognisedModel(device)
        } else if manager.isDriverDetected || device == nil {
            selection.detectedModel(device)
        } else {
            selection.earlierChoice(device!)
        }
    }

    private func bindMidiListener() {
        midiListener.driverChangeHandler = { driver in
            showModel(of: driver)
        }
        MidiManager.shared.listener = midiListener
    }
}

// MARK: - Status Icon

/// The cable of the status box. States that need one tap carry an exclamation badge, so colour is not the only sign.
struct MidiStatusIcon: View {
    let status: MidiConnectionStatus
    let color: Color

    var body: some View {
        Image(systemName: status.symbol)
            .font(.system(size: 24))
            .foregroundStyle(color)
            .frame(width: 20)
            .overlay {
                if status.tone == .attention {
                    Image(systemName: "exclamationmark.circle.fill")
                        .resizable()
                        .frame(width: 13, height: 13)
                        .foregroundStyle(AppColors.darkSurface, AppColors.orange)
                        // The ring separates the badge from the cable behind it.
                        .padding(1.5)
                        .background(AppColors.darkSurface, in: Circle())
                        .offset(x: 6, y: 8)
                }
            }
            .accessibilityHidden(true)
    }
}

// MARK: - Data

struct MidiDevice: Identifiable {
    let id: Int
    let name: String
    let icon: DeviceIcon
    let makeDriver: () -> MidiDriver
}

private final class MidiSelectListener: MidiManagerListener {
    var driverChangeHandler: ((MidiDriver) -> Void)?

    func onConnected() {}

    func onDisconnected() {}

    func onChangeDriver(driver: MidiDriver) {
        driverChangeHandler?(driver)
    }

    func onLog(_ message: String) {}
}

// MARK: - Device Card

private struct DeviceCardView: View {
    let device: MidiDevice
    let isSelected: Bool
    let focusRequest: Int?
    let onFocus: () -> Void
    let action: () -> Void
    @AccessibilityFocusState private var isFocused: Bool

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                switch device.icon {
                case .asset(let name):
                    Image(name)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(height: 48)
                        .opacity(isSelected ? 1.0 : 0.6)
                case .system(let systemName):
                    Image(systemName: systemName)
                        .font(.system(size: 34))
                        .foregroundStyle(isSelected ? AppColors.blue : AppColors.textPrimary.opacity(0.6))
                        .frame(height: 48)
                }

                Text(device.name)
                    .font(.system(size: 11))
                    .foregroundStyle(AppColors.white)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                    .frame(minHeight: 30)
            }
            .padding(12)
            .frame(maxWidth: .infinity)
            .background(isSelected ? AppColors.darkSurface : AppColors.darkSurfaceHigh)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(isSelected ? AppColors.blue : .clear, lineWidth: 2)
            )
            .animation(.easeInOut(duration: 0.3), value: isSelected)
        }
        .accessibilityFocused($isFocused)
        .task(id: focusRequest) {
            guard focusRequest != nil else { return }
            // The lazy card owns the focus request once its actual button has appeared.
            // VoiceOver keeps focus on the button it just activated until that activation
            // settles, which undoes an immediate move, so hand focus over after it and
            // repeat briefly until VoiceOver reports the card as focused.
            if UIAccessibility.isVoiceOverRunning {
                for _ in 0..<5 where !isFocused {
                    try? await Task.sleep(for: .milliseconds(300))
                    guard !Task.isCancelled else { return }
                    isFocused = true
                }
            }
            onFocus()
        }
    }
}

#Preview {
    MidiSelectView()
        .environment(AppRouter())
        .preferredColorScheme(.dark)
}
