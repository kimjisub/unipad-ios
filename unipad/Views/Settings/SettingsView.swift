import SwiftUI

/// The settings tab: its categories beside the chosen one's items. A screen opened from an item
/// (theme, Launchpad connection, licenses) takes the whole tab and comes back with its chevron;
/// the rail stays. In a narrow window the categories and the items take turns.
struct SettingsView: View {
    let layout: MainLayout

    @Environment(AppRouter.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var midiManager = MidiManager.shared
    @State private var vm = SettingsViewModel()
    @State private var showAlert = false
    @State private var alertMessage = ""
    /// The MIDI log is a support tool, not a setting. It stays reachable because
    /// the two issues that have run longest in this repo were both someone's
    /// Launchpad not being recognised, and a log from the person holding the
    /// device is the only thing that resolves those. It starts closed because a
    /// wall of `MidiManager.start()` in the middle of Settings is not a setting.
    @State private var showMidiLog = false
    /// In a narrow window: the chosen category's items are shown instead of the categories.
    @State private var showsNarrowItems = false
    @AppStorage(PreferenceManager.Keys.traceLogClassic) private var traceLogClassic = true
    @AppStorage(PreferenceManager.Keys.slideEnabled) private var slideEnabled = false

    var body: some View {
        ZStack {
            if let screen = router.settingsScreen {
                subscreen(screen)
                    .transition(screenTransition(fromTrailing: true))
            } else {
                categoriesAndItems
                    .transition(screenTransition(fromTrailing: false))
            }
        }
        .background(AppColors.background1)
        .onChange(of: router.homeTab) { _, tab in
            if tab == .settings { vm.refreshStorageInfo() }
        }
        .alert(String(localized: "settings_info"), isPresented: $showAlert) {
            Button(String(localized: "accept")) {}
        } message: {
            Text(alertMessage)
        }
    }

    /// A screen comes in from the side it is reached toward: a screen inside from the right, the
    /// categories again from the left. Only the fade is left with Reduce Motion.
    private func screenTransition(fromTrailing: Bool) -> AnyTransition {
        let distance = reduceMotion ? 0 : HomeTabMotion.screenDistance
        return .asymmetric(
            insertion: .opacity.combined(with: .offset(x: fromTrailing ? distance : -distance))
                .animation(HomeTabMotion.fadeIn),
            removal: .opacity.animation(HomeTabMotion.fadeOut)
        )
    }

    // MARK: - Screens inside the tab

    @ViewBuilder
    private func subscreen(_ screen: SettingsScreen) -> some View {
        Group {
            switch screen {
            case .theme:
                ThemeView()
            case .midiSelect:
                VStack(spacing: 0) {
                    ScreenHeader(String(localized: "reconnect_launchpad")) { router.closeSettingsScreen() }
                        .padding(EdgeInsets(top: layout.padding, leading: 12, bottom: -16, trailing: 12))
                    // The device screen listens to the controller; it stops when the tab is left.
                    if router.homeTab == .settings {
                        MidiSelectView()
                    } else {
                        Spacer()
                    }
                }
            case .openSourceLicenses:
                OpenSourceLicensesView()
            }
        }
        .environment(\.closeScreen, CloseScreenAction { router.closeSettingsScreen() })
    }

    // MARK: - Categories and items

    private var categoryWidth: CGFloat {
        layout.railWidth >= 64 ? 240 : 200
    }

    @ViewBuilder
    private var categoriesAndItems: some View {
        if layout.isNarrow {
            if showsNarrowItems {
                VStack(alignment: .leading, spacing: 0) {
                    ScreenHeader(categoryTitle(router.settingsCategory)) {
                        withAnimation(HomeTabMotion.tabChange) { showsNarrowItems = false }
                    }
                    .padding(EdgeInsets(top: layout.padding, leading: 12, bottom: -16, trailing: 12))
                    items
                }
                .transition(screenTransition(fromTrailing: true))
            } else {
                categoryList
                    .transition(screenTransition(fromTrailing: false))
            }
        } else {
            HStack(spacing: 0) {
                categoryList
                    .frame(width: categoryWidth)
                items
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private var categoryList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                categoryRow(.device)
                categoryRow(.play)
                categoryRow(.storage)
                categoryButton(icon: "paintpalette", title: String(localized: "settings_theme"),
                               isSelected: false, opensScreen: true) {
                    router.openSettingsScreen(.theme)
                }
                categoryRow(.community)
                categoryRow(.info)
            }
            .padding(EdgeInsets(top: layout.padding, leading: 8, bottom: 16, trailing: 8))
        }
        .scrollBounceBehavior(.basedOnSize)
        .accessibilityIdentifier("settings.categories")
    }

    private func categoryRow(_ category: SettingsCategory) -> some View {
        categoryButton(
            icon: categoryIcon(category),
            title: categoryTitle(category),
            // In a narrow window the list leads somewhere rather than showing a choice.
            isSelected: !layout.isNarrow && router.settingsCategory == category,
            opensScreen: layout.isNarrow
        ) {
            router.settingsCategory = category
            if layout.isNarrow {
                withAnimation(HomeTabMotion.tabChange) { showsNarrowItems = true }
            }
        }
    }

    private func categoryIcon(_ category: SettingsCategory) -> String {
        switch category {
        case .device: "pianokeys"
        case .play: "hand.tap"
        case .storage: "externaldrive"
        case .community: "bubble.left.and.bubble.right"
        case .info: "info.circle"
        }
    }

    private func categoryTitle(_ category: SettingsCategory) -> String {
        switch category {
        case .device: String(localized: "settings_device")
        case .play: String(localized: "settings_play")
        case .storage: String(localized: "settings_storage")
        case .community: String(localized: "community")
        case .info: String(localized: "settings_info")
        }
    }

    private func categoryButton(
        icon: String,
        title: String,
        isSelected: Bool,
        opensScreen: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 18))
                    .foregroundStyle(isSelected ? AppColors.logoCyan : AppColors.textPrimary)
                    .frame(width: 24)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.subheadline.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(AppColors.white)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if opensScreen {
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(AppColors.textPrimary)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .background(isSelected ? AppColors.darkSurfaceHigh : .clear, in: RoundedRectangle(cornerRadius: 8))
            .overlay(alignment: .leading) {
                if isSelected {
                    Capsule()
                        .fill(AppColors.logoCyan)
                        .frame(width: 4, height: 24)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: - Items

    private var items: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                switch router.settingsCategory {
                case .device: deviceItems
                case .play: playItems
                case .storage: storageItems
                case .community: communityItems
                case .info: infoItems
                }
            }
            .padding(EdgeInsets(top: layout.padding, leading: 8, bottom: 24, trailing: layout.padding))
            .id(router.settingsCategory)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    // MARK: Device

    @ViewBuilder
    private var deviceItems: some View {
        card {
            itemRow(
                icon: "pianokeys",
                title: String(localized: "reconnect_launchpad"),
                subtitle: midiManager.isConnected
                    ? String(localized: "settings_midi_connected \(midiManager.connectedDeviceName ?? "?")")
                    : String(localized: "settings_midi_not_connected"),
                accessory: .chevron
            ) {
                router.openSettingsScreen(.midiSelect)
            }
            cardDivider
            midiLog
        }
    }

    private var midiLog: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { showMidiLog.toggle() }
            } label: {
                rowLabel(
                    icon: "waveform.path.ecg",
                    title: String(localized: "settings_midi_report_title"),
                    subtitle: nil,
                    accessory: showMidiLog ? .collapse : .expand
                )
            }
            .buttonStyle(.plain)

            if showMidiLog {
                Group {
                    if midiManager.debugLog.isEmpty {
                        Text(String(localized: "settings_midi_no_logs"))
                            .font(.caption)
                            .foregroundStyle(AppColors.textPrimary)
                            .padding(.vertical, 4)
                    } else {
                        ScrollViewReader { proxy in
                            ScrollView {
                                LazyVStack(alignment: .leading, spacing: 2) {
                                    ForEach(Array(midiManager.debugLog.enumerated()), id: \.offset) { index, line in
                                        Text(line)
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundStyle(AppColors.textPrimary)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .id(index)
                                    }
                                }
                                .padding(6)
                            }
                            .frame(maxHeight: 140)
                            .background(AppColors.background1.opacity(0.5))
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .onChange(of: midiManager.debugLog.count) { _, newCount in
                                if newCount > 0 {
                                    proxy.scrollTo(newCount - 1, anchor: .bottom)
                                }
                            }
                        }
                    }
                    HStack(spacing: 16) {
                        Button {
                            #if canImport(UIKit)
                            UIPasteboard.general.string = midiManager.debugLog.joined(separator: "\n")
                            #endif
                        } label: {
                            Label(String(localized: "settings_midi_copy_log"), systemImage: "doc.on.doc")
                                .foregroundStyle(AppColors.onLogoOrange)
                                .padding(.horizontal, 14)
                                .frame(minHeight: 36)
                                .background(AppColors.logoOrange, in: Capsule())
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        Button(String(localized: "settings_midi_rescan")) {
                            midiManager.scanForDevices()
                        }
                        Button(String(localized: "settings_midi_clear_log")) {
                            midiManager.clearDebugLog()
                        }
                    }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(AppColors.logoCyan)
                    .frame(minHeight: 44)
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 8)
            }
        }
    }

    // MARK: Play

    @ViewBuilder
    private var playItems: some View {
        card {
            toggleRow(icon: "hand.draw", title: String(localized: "slide_title"), isOn: $slideEnabled,
                      identifier: "SlideEnabled")
            cardDivider
            toggleRow(icon: "number", title: String(localized: "trace_log_classic"), isOn: $traceLogClassic,
                      identifier: "TraceLogClassic")
        }
    }

    // MARK: Storage

    @ViewBuilder
    private var storageItems: some View {
        card {
            itemRow(icon: "music.note.list", title: String(localized: "settings_unipack_count \(vm.unipackCount)"))
            if !vm.storageUsed.isEmpty {
                cardDivider
                itemRow(icon: "internaldrive", title: vm.storageUsed)
            }
        }
    }

    // MARK: Community

    @ViewBuilder
    private var communityItems: some View {
        card {
            ForEach(Array(vm.communityLinks.enumerated()), id: \.element.id) { index, link in
                if index > 0 { cardDivider }
                itemRow(icon: link.iconName, title: link.title, subtitle: link.subtitle, accessory: .external) {
                    vm.openURL(link.url)
                }
            }
        }
    }

    // MARK: Information

    @ViewBuilder
    private var infoItems: some View {
        card {
            itemRow(icon: "info.circle", title: vm.appVersionInfo, subtitle: String(localized: "copyright"))
            cardDivider
            itemRow(icon: "character.bubble", title: String(localized: "language"), subtitle: vm.appLanguageName)
            cardDivider
            itemRow(icon: "chevron.left.forwardslash.chevron.right", title: String(localized: "github"),
                    accessory: .external) {
                vm.openGitHub()
            }
            cardDivider
            itemRow(icon: "doc.text", title: String(localized: "openSourceLicense"), accessory: .chevron) {
                router.openSettingsScreen(.openSourceLicenses)
            }
            // A developer's row: shown on test installs only, never to people who got the app
            // from the App Store.
            if vm.showsPushIdentifier {
                cardDivider
                itemRow(icon: "bell", title: vm.pushIdentifierTitle, accessory: .copy) {
                    Task {
                        alertMessage = await vm.copyPushIdentifier()
                        showAlert = true
                    }
                }
            }
        }
        .task { await vm.readInstallKind() }
    }

    // MARK: - Rows

    private enum Accessory {
        case chevron, external, copy, expand, collapse

        var icon: String {
            switch self {
            case .chevron: "chevron.right"
            case .external: "arrow.up.right"
            case .copy: "doc.on.doc"
            case .expand: "chevron.down"
            case .collapse: "chevron.up"
            }
        }
    }

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) {
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppColors.darkSurface)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    @ViewBuilder
    private func itemRow(
        icon: String,
        title: String,
        subtitle: String? = nil,
        accessory: Accessory? = nil,
        action: (() -> Void)? = nil
    ) -> some View {
        if let action {
            Button(action: action) {
                rowLabel(icon: icon, title: title, subtitle: subtitle, accessory: accessory)
            }
            .buttonStyle(.plain)
            // Named by what it does; the line under it, such as the connection, is its value.
            .accessibilityLabel(title)
            .accessibilityValue(subtitle ?? "")
        } else {
            rowLabel(icon: icon, title: title, subtitle: subtitle, accessory: nil)
                .accessibilityElement(children: .combine)
        }
    }

    private func rowLabel(icon: String, title: String, subtitle: String?, accessory: Accessory?) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 17))
                .foregroundStyle(AppColors.textPrimary)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(AppColors.white)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(AppColors.textPrimary)
                }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 8)
            if let accessory {
                Image(systemName: accessory.icon)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(AppColors.textPrimary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .contentShape(Rectangle())
    }

    /// The title stays readable text of its own; the switch beside it carries the title for
    /// VoiceOver.
    private func toggleRow(icon: String, title: String, isOn: Binding<Bool>, identifier: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 17))
                .foregroundStyle(AppColors.textPrimary)
                .frame(width: 24)
                .accessibilityHidden(true)
            Text(title)
                .font(.subheadline)
                .foregroundStyle(AppColors.white)
            Spacer(minLength: 8)
            Toggle(title, isOn: isOn)
                .labelsHidden()
                .tint(AppColors.logoCyan)
                .accessibilityIdentifier(identifier)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(minHeight: 52)
    }

    private var cardDivider: some View {
        Rectangle()
            .fill(AppColors.divider)
            .frame(height: 1)
            .padding(.leading, 50)
    }
}

/// Closes the screen a view is on: a screen inside the settings tab goes back to its categories.
struct CloseScreenAction: Equatable {
    let action: () -> Void

    func callAsFunction() { action() }

    /// Every action closes the same screen; a new closure on each update changes nothing.
    static func == (lhs: CloseScreenAction, rhs: CloseScreenAction) -> Bool { true }
}

extension EnvironmentValues {
    /// Nil where the navigation stack closes the screen.
    @Entry var closeScreen: CloseScreenAction?
}
