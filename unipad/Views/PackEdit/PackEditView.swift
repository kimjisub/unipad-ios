import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// The pack editor: a rail with its three parts, the pack's own pads and chains, and a panel for what is
/// chosen, laid out by `PackEditLayout`. The pack changes only when the person saves.
struct PackEditView: View {
    let packPath: String

    @Environment(AppRouter.self) private var router
    @State private var vm: PackEditViewModel

    init(packPath: String) {
        self.packPath = packPath
        _vm = State(initialValue: PackEditViewModel(root: URL(fileURLWithPath: packPath)))
    }

    var body: some View {
        PackEditScreen(vm: vm, onClose: { router.pop() })
            .task { await vm.load() }
            .onAppear { vm.shown() }
            .onDisappear {
                // Another screen can cover this one; popping it is leaving for good.
                if router.isPackEditOpen { vm.hidden() } else { vm.closed() }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in vm.hidden() }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in vm.shown() }
    }
}

/// The editor without its place in the app's navigation.
struct PackEditScreen: View {
    let vm: PackEditViewModel
    let onClose: () -> Void

    /// How much of the bottom the keyboard takes.
    @State private var keyboardHeight: CGFloat = 0

    var body: some View {
        ZStack {
            switch vm.phase {
            case .loading: ProgressView().tint(AppColors.white)
            case .failed: cannotOpen
            case .ready: editor
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clearingStatusBar()
        .belowWindowControls()
        .overlay(alignment: .bottom) { noticeView }
        .background(AppColors.background1.ignoresSafeArea())
        .platformNavigationBarHidden(true)
        .statusBarHidden(true)
        .onKeyPress(.escape) {
            back()
            return .handled
        }
        .alert(String(localized: "pack_edit_leave_title"), isPresented: isAsking(.leave)) {
            Button(String(localized: "pack_edit_discard"), role: .destructive, action: onClose)
            Button(String(localized: "pack_edit_keep"), role: .cancel) {}
        }
        .alert(String(localized: "pack_edit_replace_title"), isPresented: isAsking(.replaceAutoPlay)) {
            Button(String(localized: "pack_edit_record")) { vm.startRecording() }
            Button(String(localized: "cancel"), role: .cancel) {}
        }
    }

    private func isAsking(_ question: PackEditViewModel.Question) -> Binding<Bool> {
        Binding(get: { vm.question == question }, set: { if !$0, vm.question == question { vm.dismissQuestion() } })
    }

    private func back() {
        if vm.leave() { onClose() }
    }

    private var cannotOpen: some View {
        VStack(spacing: 12) {
            Text(String(localized: "pack_edit_cannot_open"))
                .font(.callout)
                .foregroundStyle(AppColors.white)
                .multilineTextAlignment(.center)
            Button(String(localized: "pack_edit_back"), action: onClose)
                .foregroundStyle(AppColors.logoCyan)
                .frame(minHeight: PackEditLayout.touch)
        }
        .padding(24)
    }

    private var editor: some View {
        GeometryReader { geometry in
            let layout = PackEditLayout(size: geometry.size, grid: vm.grid)
            let panel = panelRect(layout, height: geometry.size.height)
            ZStack(alignment: .topLeading) {
                PackEditRail(vm: vm, onBack: back)
                    .placed(layout.rail)
                PackEditGrid(vm: vm, cell: layout.cell)
                    .placed(layout.grid)
                if layout.chainColumns > 0 {
                    PackEditChains(vm: vm, columns: layout.chainColumns)
                        .placed(layout.chains)
                }
                panelView(layout, panel)
                    .placed(panel)
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
        }
        .ignoresSafeArea(.keyboard)
        .background {
            // This copy does give way to the keyboard, which tells how much of the bottom it takes.
            GeometryReader { outer in
                Color.clear
                    .ignoresSafeArea(.keyboard)
                    .overlay {
                        GeometryReader { full in
                            Color.clear.onChange(of: full.size.height - outer.size.height, initial: true) { _, height in
                                keyboardHeight = max(0, height)
                            }
                        }
                    }
            }
        }
    }

    /// The keyboard takes the bottom of the window: the panel moves above it, over the pads if it must.
    private func panelRect(_ layout: PackEditLayout, height: CGFloat) -> CGRect {
        guard keyboardHeight > 0, vm.tab == .info else { return layout.panel }
        let room = max(height - keyboardHeight, PackEditLayout.touch)
        let panelHeight = min(layout.panel.height, room)
        return CGRect(x: layout.panel.minX, y: min(layout.panel.minY, room - panelHeight), width: layout.panel.width, height: panelHeight)
    }

    /// While typing in a low window the field needs the room; closing the keyboard brings the row back.
    private static let roomForActions: CGFloat = 210
    private static let narrowPanel: CGFloat = 240

    private func panelView(_ layout: PackEditLayout, _ panel: CGRect) -> some View {
        let isNarrow = panel.width < Self.narrowPanel
        return VStack(spacing: 8) {
            Group {
                switch vm.tab {
                case .sound: PackEditSoundPanel(vm: vm, isNarrow: isNarrow)
                case .autoPlay: PackEditAutoPlayPanel(vm: vm, isNarrow: isNarrow, layout: layout)
                case .info: PackEditInfoPanel(vm: vm)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            if panel.height == layout.panel.height || panel.height >= Self.roomForActions {
                HStack(spacing: 0) {
                    switch vm.tab {
                    case .sound: PackEditSoundActions(vm: vm)
                    case .autoPlay: if !vm.isRecording { PackEditAutoPlayActions(vm: vm) }
                    case .info: EmptyView()
                    }
                    Spacer(minLength: 0)
                    saveButton(layout.save.width)
                }
                .frame(height: layout.save.height)
            }
        }
        .padding(layout.panelPadding)
        .background(AppColors.darkSurface, in: RoundedRectangle(cornerRadius: 16))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("editPanel")
    }

    /// The one orange button: saves what changed, and with nothing changed is simply done.
    private func saveButton(_ size: CGFloat) -> some View {
        Button {
            if vm.isChanged { Task { await vm.save() } } else { onClose() }
        } label: {
            ZStack {
                Circle().fill(vm.isRecording ? AppColors.divider : AppColors.logoOrange)
                if vm.isSaving {
                    ProgressView().tint(AppColors.onLogoOrange)
                } else {
                    Image(systemName: "checkmark")
                        .font(.system(size: size * 0.4, weight: .semibold))
                        .foregroundStyle(AppColors.onLogoOrange)
                }
            }
            .frame(width: size, height: size)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(vm.isBusy)
        .accessibilityLabel(Text(String(localized: "pack_edit_save")))
        .accessibilityIdentifier("editSave")
    }

    // MARK: - Notices

    @ViewBuilder
    private var noticeView: some View {
        if let notice = vm.notice {
            Text(Self.text(notice.message))
                .font(.footnote)
                .foregroundStyle(AppColors.white)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(AppColors.darkSurfaceHigh, in: RoundedRectangle(cornerRadius: 12))
                .frame(maxWidth: 360)
                .padding(.bottom, 16)
                .allowsHitTesting(false)
                .transition(.opacity)
                .accessibilityIdentifier("editNotice")
                .task(id: notice) {
                    UIAccessibility.post(notification: .announcement, argument: Self.text(notice.message))
                    try? await Task.sleep(for: .seconds(3))
                    guard !Task.isCancelled else { return }
                    withAnimation { vm.notice = nil }
                }
        }
    }

    private static func text(_ message: PackEditViewModel.Message) -> String {
        switch message {
        case .saved: String(localized: "pack_edit_saved")
        case .readOnly: String(localized: "pack_edit_read_only")
        case .noSpace: String(localized: "pack_edit_no_space")
        case .changedOutside: String(localized: "pack_edit_changed_outside")
        case .saveFailed: String(localized: "pack_edit_save_failed")
        case .soundUnreadable: String(localized: "pack_edit_cannot_open_file")
        }
    }
}

private struct PackEditRail: View {
    let vm: PackEditViewModel
    let onBack: () -> Void

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 4) {
                    item("arrow.left", String(localized: "pack_edit_back"), id: "editBack", tint: AppColors.white, action: onBack)
                        .disabled(vm.isSaving)
                    Rectangle().fill(AppColors.divider).frame(width: 32, height: 1)
                    tab(.sound, "music.note", String(localized: "pack_edit_tab_sound"))
                    tab(.autoPlay, "livephoto.play", String(localized: "autoPlay"))
                    tab(.info, "info.circle", String(localized: "pack_edit_tab_info"))
                    Spacer(minLength: 4)
                    item("arrow.uturn.backward", String(localized: "pack_edit_undo"), id: "editUndo") { vm.undo() }
                        .disabled(!vm.canUndo)
                    item("arrow.uturn.forward", String(localized: "pack_edit_redo"), id: "editRedo") { vm.redo() }
                        .disabled(!vm.canRedo)
                }
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
        }
        .accessibilityElement(children: .contain)
    }

    private func tab(_ tab: PackEditViewModel.Tab, _ icon: String, _ label: String) -> some View {
        let isChosen = vm.tab == tab
        return item(icon, label, id: "editTab.\(tab.rawValue)", tint: isChosen ? AppColors.logoCyan : AppColors.textPrimary, isChosen: isChosen) {
            vm.choose(tab)
        }
        .disabled(vm.isRecording || vm.isSaving)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private func item(_ icon: String, _ label: String, id: String, tint: Color = AppColors.textPrimary,
                      isChosen: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 19))
                .foregroundStyle(tint)
                .frame(width: PackEditLayout.touch, height: PackEditLayout.touch)
                .background(isChosen ? AppColors.darkSurfaceHigh : .clear, in: RoundedRectangle(cornerRadius: 12))
                .overlay(alignment: .leading) {
                    if isChosen { Capsule().fill(AppColors.logoCyan).frame(width: 3, height: 24) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(PackEditButtonStyle())
        .accessibilityLabel(Text(label))
        .accessibilityIdentifier(id)
        .accessibilityShowsLargeContentViewer { Label(label, systemImage: icon) }
    }
}
