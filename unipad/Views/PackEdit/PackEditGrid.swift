import SwiftUI

/// The pack's own grid; `buttonX` rows from the top and `buttonY` columns from the left.
struct PackEditGrid: View {
    let vm: PackEditViewModel
    let cell: CGFloat

    @State private var pressed: Set<PadPlace> = []

    /// A screen reader's press has no length; a sound that lasts while held is let go after this.
    private static let screenReaderHold = Duration.milliseconds(600)

    /// What one pad shows.
    private struct Look {
        var description: String
        var isChosen = false
        var label = ""
        var count = 0
        var isEmpty = false
        /// The step's index, and how many steps after the chosen one it comes.
        var step: (index: Int, after: Int)?
    }

    var body: some View {
        let grid = vm.grid
        let near = vm.tab == .autoPlay && !vm.isRecording ? vm.nearSteps : [:]
        let chosen = near.values.min()
        ZStack(alignment: .topLeading) {
            ForEach(0..<grid.rows, id: \.self) { x in
                ForEach(0..<grid.columns, id: \.self) { y in
                    let pad = PadPlace(chain: vm.chain, x: x, y: y)
                    let look = look(of: pad, near: near, chosen: chosen)
                    padView(look, isPressed: pressed.contains(PadPlace(chain: 0, x: x, y: y)))
                        .frame(width: cell, height: cell)
                        .contentShape(Rectangle())
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text(look.description))
                        .accessibilityAddTraits(look.isChosen ? [.isButton, .isSelected] : .isButton)
                        .accessibilityIdentifier("editPad.\(x + 1).\(y + 1)")
                        .accessibilityAction {
                            vm.padDown(x: x, y: y)
                            Task {
                                try? await Task.sleep(for: Self.screenReaderHold)
                                vm.padUp(x: x, y: y)
                            }
                        }
                        .offset(x: cell * CGFloat(y), y: cell * CGFloat(x))
                }
            }
            MultiTouchView(
                gridOrigin: .zero, cellWidth: cell, cellHeight: cell, rows: grid.rows, columns: grid.columns,
                inputResetVersion: vm.inputResetVersion,
                onPadTouch: { x, y, isDown, _ in
                    let place = PadPlace(chain: 0, x: x, y: y)
                    if isDown {
                        pressed.insert(place)
                        vm.padDown(x: x, y: y)
                    } else {
                        pressed.remove(place)
                        vm.padUp(x: x, y: y)
                    }
                }
            )
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("editGrid")
    }

    private func look(of pad: PadPlace, near: [PadPlace: Int], chosen: Int?) -> Look {
        let name = String(localized: "pack_edit_pad \(pad.x + 1) \(pad.y + 1)")
        if vm.tab == .sound {
            let sounds = vm.sounds(of: pad)
            guard let first = sounds.first.map({ Self.label($0.mapped.name) }) else {
                return Look(description: "\(name), \(String(localized: "pack_edit_no_sound"))", isChosen: pad == vm.pad, isEmpty: true)
            }
            // A sound whose file is missing takes no turn, so it is not counted.
            let turns = sounds.count { $0.file != nil }
            return Look(description: "\(name), \(first), \(String(localized: "pack_edit_sound_count \(turns)"))",
                        isChosen: pad == vm.pad, label: first, count: turns)
        }
        guard let step = near[pad], let chosen else { return Look(description: name) }
        return Look(description: String(localized: "pack_edit_step \(step + 1) \(pad.x + 1) \(pad.y + 1)"),
                    isChosen: step == chosen, step: (step, step - chosen))
    }

    /// A sound's name as a label: without its folder and extension.
    static func label(_ name: String) -> String {
        let last = String(name.split { $0 == "/" || $0 == "\\" }.last ?? name[...])
        guard let dot = last.lastIndex(of: "."), dot > last.startIndex else { return last }
        return String(last[..<dot])
    }

    private static let padWithSound = Color(hex: 0x283A54)
    private static let padPlain = Color(hex: 0x222E42)
    private static let padEmptyLine = Color(hex: 0x3A4B68)
    private static let padLabel = Color(hex: 0xC9D4E5)
    private static let smallestLabelledCell: CGFloat = 26

    private func padView(_ look: Look, isPressed: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: min(max(cell * 0.08, 1), 6))
        let fill: Color = if let step = look.step { step.after == 0 ? AppColors.playAccent : Self.padWithSound }
            else if !look.label.isEmpty { Self.padWithSound } else if look.isEmpty { .clear } else { Self.padPlain }
        return ZStack {
            shape.fill(fill)
            if look.isEmpty {
                shape.strokeBorder(Self.padEmptyLine, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
            if let step = look.step, step.after > 0 {
                shape.strokeBorder(AppColors.playAccent.opacity(max(1 - 0.2 * Double(step.after), 0.2)), lineWidth: 1.75)
            }
            if cell >= Self.smallestLabelledCell { labels(look) }
            if isPressed { shape.fill(.white.opacity(0.18)) }
            if look.isChosen, look.step == nil {
                // Around the pad, in the gap between pads, so it covers nothing of the label.
                shape.inset(by: -1.5).stroke(AppColors.logoCyan, lineWidth: 2.5)
            }
        }
        .padding(cell * 0.06)
    }

    /// Sized to the pad, not to the text size setting: it has to fit inside it.
    @ViewBuilder
    private func labels(_ look: Look) -> some View {
        if let step = look.step {
            let number = "\(step.index + 1)"
            Text(number)
                .font(.system(size: cell * 0.34 * min(1, 3 / CGFloat(number.count)), weight: step.after == 0 ? .bold : .regular))
                .foregroundStyle(step.after == 0 ? AppColors.onLogoOrange : AppColors.white)
                .fixedSize()
        } else if !look.label.isEmpty {
            Text(look.label)
                .font(.system(size: min(max(cell * 0.21, 8), 13)))
                .foregroundStyle(look.isChosen ? AppColors.white : Self.padLabel)
                .lineLimit(1)
                .padding(.horizontal, 2)
            if look.count > 1 {
                Text("×\(look.count)")
                    .font(.system(size: min(max(cell * 0.19, 8), 12), weight: .bold))
                    .foregroundStyle(AppColors.white)
                    .fixedSize()
                    .padding(.trailing, 3)
                    .padding(.top, 1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            }
        }
    }
}

/// The chain buttons, down each column as on a Launchpad; those that do not fit are scrolled to.
struct PackEditChains: View {
    let vm: PackEditViewModel
    let columns: Int

    var body: some View {
        let count = vm.grid.chains
        let rows = (count + columns - 1) / columns
        ScrollViewReader { proxy in
            ScrollView {
                HStack(alignment: .top, spacing: 0) {
                    ForEach(0..<columns, id: \.self) { column in
                        VStack(spacing: 0) {
                            ForEach(column * rows..<max(column * rows, min((column + 1) * rows, count)), id: \.self) { button($0) }
                        }
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
            .onChange(of: vm.chain) { _, chain in withAnimation { proxy.scrollTo(chain) } }
        }
        .accessibilityElement(children: .contain)
    }

    private func button(_ chain: Int) -> some View {
        let isChosen = chain == vm.chain
        return Button { vm.choose(chain: chain) } label: {
            Text("\(chain + 1)")
                .font(.subheadline)
                .minimumScaleFactor(0.6)
                .foregroundStyle(isChosen ? AppColors.white : AppColors.textPrimary)
                .padding(6)
                .frame(width: PackEditLayout.touch - 6, height: PackEditLayout.touch - 6)
                .overlay { Circle().strokeBorder(isChosen ? AppColors.white : AppColors.divider, lineWidth: isChosen ? 3.5 : 1.5) }
                .frame(width: PackEditLayout.touch, height: PackEditLayout.touch)
                .contentShape(Circle())
        }
        .buttonStyle(PackEditButtonStyle())
        .accessibilityLabel(Text(String(localized: "pack_edit_chain \(chain + 1)")))
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .accessibilityIdentifier("editChain.\(chain + 1)")
        .id(chain)
    }
}
