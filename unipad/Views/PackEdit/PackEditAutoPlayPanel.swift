import SwiftUI

/// The presses one by one, with the wait until the next; and the two ways to make them anew.
struct PackEditAutoPlayPanel: View {
    let vm: PackEditViewModel
    let isNarrow: Bool
    let layout: PackEditLayout

    @ScaledMetric(relativeTo: .subheadline) private var textScale: CGFloat = 1
    @State private var gapStep: AutoPlayStep?

    var body: some View {
        if vm.isRecording {
            ScrollView {
                VStack(spacing: 12) {
                    title
                    toolButton(String(localized: "pack_edit_stop_record"), id: "editStopRecord", isOn: true, action: vm.stopRecording) {
                        RoundedRectangle(cornerRadius: 3).fill(AppColors.red).frame(width: 16, height: 16)
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
        } else {
            let isShort = layout.isShortPanel(textScale: textScale)
            VStack(spacing: 8) {
                if !isShort { title }
                stepList(isShort: isShort)
                if !isShort { tools }
            }
            .packEditNumberAlert(
                "\(String(localized: "pack_edit_gap")) (ms)",
                isPresented: Binding(get: { gapStep != nil }, set: { if !$0 { gapStep = nil } }),
                initial: gapStep?.gapMs ?? 0, range: 0...PackEditViewModel.longestGapMs
            ) { [gapStep] ms in
                if let gapStep { vm.setGap(ms, of: gapStep.id) }
            }
        }
    }

    private var title: some View {
        let presses = vm.isRecording ? vm.recordedPresses : vm.steps.count
        return PackEditTitle(
            title: String(localized: "autoPlay"),
            under: vm.steps.isEmpty && !vm.isRecording ? String(localized: "pack_edit_no_auto_play")
                : String(localized: "pack_edit_press_count \(presses)")
        )
    }

    private func stepList(isShort: Bool) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    if isShort {
                        title.padding(.bottom, 8)
                        tools.padding(.bottom, 8)
                    }
                    ForEach(Array(vm.steps.enumerated()), id: \.element.id) { index, step in
                        PackEditStepRow(vm: vm, index: index, step: step, isNarrow: isNarrow) { gapStep = step }
                            .id(step.id)
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .accessibilityIdentifier("editSteps")
            .onChange(of: vm.stepID) { _, id in
                guard let id else { return }
                // The chosen row grows by its buttons first.
                Task { withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id) } }
            }
            .onAppear {
                guard let id = vm.stepID, id != vm.steps.first?.id else { return }
                proxy.scrollTo(id, anchor: .center)
            }
        }
    }

    // MARK: - Tools

    @ViewBuilder
    private var tools: some View {
        // Half a narrow panel cannot hold a long word in large text: each button gets the whole width there.
        if isNarrow, textScale > 1.1 {
            VStack(spacing: 8) { toolButtons }
        } else {
            HStack(spacing: 8) { toolButtons }
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var toolButtons: some View {
        if !vm.steps.isEmpty {
            let isOn = vm.draft?.fit != nil
            toolButton(String(localized: "autoMapping"), id: "editFit", isOn: isOn, action: vm.toggleFit) {
                if let fitting = vm.fitting {
                    Circle().stroke(AppColors.divider, lineWidth: 3)
                        .overlay { Circle().trim(from: 0, to: fitting).stroke(AppColors.logoCyan, lineWidth: 3).rotationEffect(.degrees(-90)) }
                        .frame(width: 20, height: 20)
                } else {
                    Image(systemName: "wand.and.stars").font(.system(size: 18))
                }
            }
        }
        toolButton(String(localized: "pack_edit_record"), id: "editRecord", isOn: false, action: vm.askToRecord) {
            Circle().fill(AppColors.red).frame(width: 18, height: 18)
        }
        .disabled(vm.isBusy)
    }

    /// An icon over its word; white while what it does is on.
    private func toolButton(_ name: String, id: String, isOn: Bool, action: @escaping () -> Void,
                            @ViewBuilder icon: () -> some View) -> some View {
        let icon = icon()
        return Button(action: action) {
            VStack(spacing: 3) {
                icon.frame(height: 24)
                Text(name)
                    .font(.caption)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.7)
            }
            .foregroundStyle(isOn ? AppColors.background1 : AppColors.white)
            .padding(.horizontal, 4)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 56, maxHeight: .infinity)
            .background(isOn ? AppColors.white : AppColors.darkSurfaceHigh, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(PackEditButtonStyle())
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier(id)
    }
}

private struct PackEditStepRow: View {
    let vm: PackEditViewModel
    let index: Int
    let step: AutoPlayStep
    let isNarrow: Bool
    let onGap: () -> Void

    private static let nudgeMs = 10

    var body: some View {
        let isChosen = step.id == vm.stepID
        let old = vm.oldGap(of: step)
        VStack(spacing: 0) {
            Button {
                // The chosen row's own press opens its wait; the others are chosen first.
                if isChosen, step.gapMs != nil, !vm.isBusy, !vm.isPlaying { onGap() } else { vm.choose(step: step.id) }
            } label: {
                HStack(spacing: 6) {
                    Text("\(index + 1)")
                        .foregroundStyle(AppColors.textPrimary)
                        .frame(minWidth: 24, alignment: .leading)
                    Text(isNarrow ? "\(step.pad.x + 1)-\(step.pad.y + 1)" : String(localized: "pack_edit_pad \(step.pad.x + 1) \(step.pad.y + 1)"))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    // Both waits side by side would push the pad out of a narrow row.
                    let waits = isNarrow ? AnyLayout(VStackLayout(alignment: .trailing, spacing: 0)) : AnyLayout(HStackLayout(spacing: 7))
                    waits {
                        if let old { Text("\(old)").strikethrough().foregroundStyle(AppColors.textPrimary) }
                        if let gap = step.gapMs { Text(verbatim: "\(gap) ms") }
                    }
                }
                .font(.footnote.monospacedDigit())
                .foregroundStyle(AppColors.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 9)
                .frame(minHeight: PackEditLayout.touch)
                .contentShape(Rectangle())
            }
            .buttonStyle(PackEditButtonStyle())
            .accessibilityLabel(Text(spoken(old: old)))
            .accessibilityAddTraits(isChosen ? .isSelected : [])
            .accessibilityIdentifier("editStep.\(index + 1)")
            if isChosen, !vm.isPlaying {
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    if let gap = step.gapMs {
                        PackEditIconButton(icon: "minus", label: String(localized: "pack_edit_shorter"), id: "editShorter", size: 16) {
                            vm.setGap(gap - Self.nudgeMs, of: step.id)
                        }
                        .disabled(vm.isBusy || gap <= 0)
                        PackEditIconButton(icon: "plus", label: String(localized: "pack_edit_longer"), id: "editLonger", size: 16) {
                            vm.setGap(gap + Self.nudgeMs, of: step.id)
                        }
                        .disabled(vm.isBusy)
                    }
                    PackEditIconButton(icon: "trash", label: String(localized: "pack_edit_remove_step"), id: "editRemoveStep", size: 16) {
                        vm.removeStep(step.id)
                    }
                    .disabled(vm.isBusy)
                }
            }
        }
        .background(isChosen ? AppColors.darkSurfaceHigh : .clear, in: RoundedRectangle(cornerRadius: 8))
        .packEditChosenBar(isChosen)
    }

    private func spoken(old: Int?) -> String {
        var parts = [String(localized: "pack_edit_step \(index + 1) \(step.pad.x + 1) \(step.pad.y + 1)"),
                     String(localized: "pack_edit_chain \(step.pad.chain + 1)")]
        if let gap = step.gapMs {
            parts.append(old.map { String(localized: "pack_edit_gap_was \(gap) \($0)") } ?? "\(gap) ms")
        }
        return parts.joined(separator: ", ")
    }
}

struct PackEditAutoPlayActions: View {
    let vm: PackEditViewModel

    var body: some View {
        if vm.isPlaying {
            PackEditIconButton(icon: "pause.fill", label: String(localized: "pack_edit_stop"), id: "editStop", tint: AppColors.white) { vm.stopPlaying() }
        } else {
            PackEditIconButton(icon: "play.fill", label: String(localized: "pack_edit_play_from"), id: "editPlay", tint: AppColors.white) {
                vm.playFromStep()
            }
            .disabled(vm.steps.isEmpty || vm.isBusy)
        }
        if vm.hasPreviousAutoPlay {
            PackEditIconButton(icon: "clock.arrow.circlepath", label: String(localized: "autoPlayRestore"), id: "editRestore", tint: AppColors.white) {
                Task { await vm.restorePreviousAutoPlay() }
            }
            .disabled(vm.isBusy)
        }
    }
}
