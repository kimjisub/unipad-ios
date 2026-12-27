import SwiftUI
import UniformTypeIdentifiers

/// The chosen pad's sounds in the order presses play them, and what the chosen one does.
struct PackEditSoundPanel: View {
    let vm: PackEditViewModel
    let isNarrow: Bool

    @State private var isPicking = false
    /// The pad the picker was opened for.
    @State private var pickingFor: PadPlace?
    @State private var showsPackSounds = false
    @State private var asksRepeat = false

    /// Ogg files have a type of their own only where the system knows one.
    private static let soundTypes: [UTType] = [.audio] + ["ogg", "oga", "opus", "flac"].compactMap { UTType(filenameExtension: $0) }

    var body: some View {
        let pad = vm.pad
        let sounds = vm.sounds(of: pad)
        let chosen = sounds.first { $0.id == vm.soundID }
        ScrollView {
            VStack(spacing: 0) {
                PackEditTitle(
                    title: String(localized: "pack_edit_pad \(pad.x + 1) \(pad.y + 1)"),
                    under: sounds.count > 1 ? String(localized: "pack_edit_pad_in_turn \(pad.chain + 1)")
                        : String(localized: "pack_edit_chain \(pad.chain + 1)")
                )
                .padding(.bottom, 10)
                PackEditSoundList(vm: vm, sounds: sounds, isNarrow: isNarrow)
                    .id(pad)
                addButton
                if let chosen {
                    options(chosen)
                        .padding(.top, 4)
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .fileImporter(isPresented: $isPicking, allowedContentTypes: Self.soundTypes, allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result, let target = pickingFor else { return }
            Task { await vm.addSounds(urls.map(PackEditViewModel.SoundSource.init(picked:)), to: target) }
        }
        .sheet(isPresented: $showsPackSounds) { PackEditPackSounds(vm: vm) }
    }

    // MARK: - Adding

    @ViewBuilder
    private var addButton: some View {
        if vm.packSounds.isEmpty {
            Button(action: pick) { addLabel }
                .buttonStyle(PackEditButtonStyle())
                .accessibilityIdentifier("editAddSound")
        } else {
            Menu {
                Button(action: pick) { Label(String(localized: "pack_edit_from_device"), systemImage: "folder") }
                Button { showsPackSounds = true } label: { Label(String(localized: "pack_edit_from_pack"), systemImage: "music.note.list") }
            } label: { addLabel }
                .accessibilityIdentifier("editAddSound")
        }
    }

    private var addLabel: some View {
        Label(String(localized: "pack_edit_add_sound"), systemImage: "plus")
            .font(.subheadline)
            .foregroundStyle(AppColors.textPrimary)
            .frame(maxWidth: .infinity, minHeight: PackEditLayout.touch)
            .overlay {
                RoundedRectangle(cornerRadius: 8).strokeBorder(AppColors.divider, style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
            }
            .contentShape(Rectangle())
    }

    private func pick() {
        pickingFor = vm.pad
        isPicking = true
    }

    // MARK: - The chosen sound

    @ViewBuilder
    private func options(_ sound: DraftSound) -> some View {
        let loop = sound.mapped.loop
        VStack(spacing: 0) {
            Button { asksRepeat = true } label: {
                PackEditValueRow(icon: "repeat", name: String(localized: "pack_edit_repeat"), value: Self.repeatText(loop))
                    .frame(minHeight: PackEditLayout.touch)
            }
            .buttonStyle(PackEditButtonStyle())
            .accessibilityIdentifier("editRepeat")
            .packEditNumberAlert(
                String(localized: "pack_edit_repeat"), isPresented: $asksRepeat, initial: loop + 1, range: 1...999,
                other: (String(localized: "pack_edit_repeat_held"), { vm.setLoop(-1, of: sound.id) })
            ) { vm.setLoop($0 - 1, of: sound.id) }

            if vm.grid.chains > 1 {
                let stay = String(localized: "pack_edit_stay")
                Menu {
                    Picker(String(localized: "pack_edit_then_chain"), selection: Binding(
                        get: { sound.mapped.wormhole }, set: { vm.setWormhole($0, of: sound.id) }
                    )) {
                        Text(stay).tag(Sound.noWormhole)
                        ForEach(0..<vm.grid.chains, id: \.self) { Text(String(localized: "pack_edit_chain \($0 + 1)")).tag($0) }
                    }
                } label: {
                    PackEditValueRow(icon: "arrow.right", name: String(localized: "pack_edit_then_chain"),
                                     value: sound.mapped.wormhole == Sound.noWormhole ? stay : "\(sound.mapped.wormhole + 1)")
                        .frame(minHeight: PackEditLayout.touch)
                }
                .accessibilityIdentifier("editThenChain")
            }
        }
    }

    private static func repeatText(_ loop: Int) -> String {
        switch SoundRepeat(storedLoop: loop) {
        case .endless: String(localized: "pack_edit_repeat_held")
        case .plays(let count): String(localized: "pack_edit_repeat_times \(count)")
        }
    }
}

/// The rows change places by dragging a row's handle, or by its screen reader actions.
private struct PackEditSoundList: View {
    let vm: PackEditViewModel
    let sounds: [DraftSound]
    let isNarrow: Bool

    @State private var dragged: Int?
    @State private var offset: CGFloat = 0
    @State private var rowHeight: CGFloat = PackEditLayout.touch

    private static let gap: CGFloat = 6

    /// Where the dragged row was and would land now.
    private var places: (from: Int, to: Int)? {
        guard let from = sounds.firstIndex(where: { $0.id == dragged }) else { return nil }
        let to = from + Int((offset / (rowHeight + Self.gap)).rounded())
        return (from, min(max(to, 0), sounds.count - 1))
    }

    var body: some View {
        let places = self.places
        VStack(spacing: Self.gap) {
            ForEach(Array(sounds.enumerated()), id: \.element.id) { index, sound in
                row(sound, at: index)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { rowHeight = $0 }
                    .offset(y: shift(of: index, places))
                    .zIndex(index == places?.from ? 1 : 0)
            }
        }
        .padding(.bottom, sounds.isEmpty ? 0 : Self.gap)
        .animation(.easeOut(duration: 0.15), value: places?.to)
    }

    /// Rows between where the dragged one was and where it would land step aside for it.
    private func shift(of index: Int, _ places: (from: Int, to: Int)?) -> CGFloat {
        guard let places else { return 0 }
        if index == places.from { return offset }
        if index > places.from, index <= places.to { return -(rowHeight + Self.gap) }
        if index < places.from, index >= places.to { return rowHeight + Self.gap }
        return 0
    }

    private func row(_ sound: DraftSound, at index: Int) -> some View {
        let name = PackEditGrid.label(sound.mapped.name)
        let isChosen = sound.id == vm.soundID
        let problem: String? = if let file = sound.file {
            vm.unplayable.contains(file) ? String(localized: "sound_load_reason_unreadable") : nil
        } else {
            String(localized: "pack_edit_sound_missing")
        }
        let seconds = sound.file.flatMap { vm.durations[$0] ?? nil }.map {
            String(localized: "pack_edit_seconds \((Double($0) / 1000).formatted(.number.precision(.fractionLength(2))))")
        }
        return HStack(spacing: 0) {
            if sounds.count > 1 { handle(sound, at: index) }
            Button { vm.choose(sound: sound.id) } label: {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 8) {
                        Text(name)
                            .font(.subheadline)
                            .foregroundStyle(AppColors.white)
                        if let seconds, !isNarrow, problem == nil { secondary(seconds).layoutPriority(1) }
                    }
                    if let problem {
                        Text(problem).font(.caption).foregroundStyle(AppColors.red)
                    } else if isNarrow, let seconds {
                        secondary(seconds)
                    }
                }
                .lineLimit(1)
                .padding(.leading, sounds.count > 1 ? 0 : 12)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, minHeight: PackEditLayout.touch, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(PackEditButtonStyle())
            .accessibilityAddTraits(isChosen ? .isSelected : [])
            .accessibilityIdentifier("editSound.\(index + 1)")
            .accessibilityActions {
                if index > 0 { Button(String(localized: "pack_edit_move_up")) { vm.moveSound(from: index, to: index - 1) } }
                if index < sounds.count - 1 { Button(String(localized: "pack_edit_move_down")) { vm.moveSound(from: index, to: index + 1) } }
            }
            PackEditIconButton(icon: "play.fill", label: String(localized: "pack_edit_listen \(name)"), id: "editListen.\(index + 1)",
                               tint: AppColors.white, size: 15) {
                vm.choose(sound: sound.id)
                if let file = sound.file { vm.listen(to: file) }
            }
            .disabled(problem != nil)
        }
        .background(AppColors.darkSurfaceHigh, in: RoundedRectangle(cornerRadius: 8))
        .packEditChosenBar(isChosen && sounds.count > 1)
    }

    private func secondary(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(AppColors.textPrimary).monospacedDigit()
    }

    private func handle(_ sound: DraftSound, at index: Int) -> some View {
        Image(systemName: "line.3.horizontal")
            .font(.system(size: 14))
            .foregroundStyle(AppColors.textPrimary)
            .frame(width: isNarrow ? 34 : 40)
            .frame(minHeight: PackEditLayout.touch, maxHeight: .infinity)
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .global)
                    .onChanged { value in
                        guard !vm.isBusy else { return }
                        dragged = sound.id
                        offset = value.translation.height
                    }
                    .onEnded { _ in
                        let places = self.places
                        dragged = nil
                        offset = 0
                        if let places, places.from != places.to { vm.moveSound(from: places.from, to: places.to) }
                    }
            )
            // The row itself offers the moves to a screen reader.
            .accessibilityHidden(true)
    }
}

/// Every sound the pack has: a press adds it, and each can be heard first.
private struct PackEditPackSounds: View {
    let vm: PackEditViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(vm.packSounds, id: \.name) { sound in
                        let name = PackEditGrid.label(sound.name)
                        HStack(spacing: 0) {
                            Button {
                                dismiss()
                                Task { await vm.addPackSound(sound) }
                            } label: {
                                Text(name)
                                    .font(.subheadline)
                                    .foregroundStyle(AppColors.white)
                                    .multilineTextAlignment(.leading)
                                    .padding(.vertical, 8)
                                    .frame(maxWidth: .infinity, minHeight: PackEditLayout.touch, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(PackEditButtonStyle())
                            .accessibilityIdentifier("editPackSound")
                            PackEditIconButton(icon: "play.fill", label: String(localized: "pack_edit_listen \(name)"),
                                               id: "editPackListen", tint: AppColors.white, size: 15) { vm.listen(to: sound.url) }
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
            .background(AppColors.darkSurface)
            .navigationTitle(String(localized: "pack_edit_from_pack"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(String(localized: "cancel")) { dismiss() }.tint(AppColors.white) }
            }
        }
        .preferredColorScheme(.dark)
    }
}

struct PackEditSoundActions: View {
    let vm: PackEditViewModel

    var body: some View {
        PackEditIconButton(icon: "trash", label: String(localized: "pack_edit_remove_sound"), id: "editRemoveSound") {
            if let id = vm.soundID { vm.removeSound(id) }
        }
        .disabled(vm.soundID == nil || vm.isBusy)
    }
}
