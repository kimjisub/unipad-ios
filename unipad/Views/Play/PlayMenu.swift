import SwiftUI

/// What the play menu lists for the open pack.
struct PlayMenuContent {
    struct Row: Identifiable {
        let id: String
        let label: String
        let icon: String
        let isChosen: Bool
        let action: () -> Void
    }

    struct Switch: Identifiable {
        let id: String
        let label: String
        let icon: String
        let isOn: Bool
        let isLocked: Bool
        let toggle: () -> Void
        var onLongPress: (() -> Void)?
    }

    let title: String
    let producer: String
    /// The pad grid and chain count, shown in the producer's place when the title is pressed.
    let size: String
    let problem: String?
    let rows: [Row]
    let switches: [Switch]
    /// The pack can record traces, so the menu has their options.
    let hasTraceOptions: Bool

    init(vm: PlayViewModel, slideEnabled: Binding<Bool>) {
        let unipack = vm.unipack
        title = unipack?.displayTitle ?? ""
        producer = unipack?.producerName ?? ""
        size = "\(unipack?.buttonX ?? 0) × \(unipack?.buttonY ?? 0) · \(String(localized: "MPP_chain")) \(unipack?.chain ?? 0)"
        problem = vm.soundProblemSummary
        hasTraceOptions = vm.scbTraceLog.visible

        func row(_ mode: PlayMode, _ label: String, _ icon: String) -> Row {
            Row(id: "play_mode_\(mode)", label: label, icon: icon, isChosen: vm.playMode == mode) {
                if mode != .none || vm.playMode != .none { vm.switchPlayMode(mode) }
                vm.toggleOptionWindow(false)
            }
        }
        var rows = [row(.none, String(localized: "play_menu_free_play"), "hand.tap")]
        if vm.scbAutoPlay.visible, !vm.scbAutoPlay.locked {
            rows += [
                row(.autoPlay, String(localized: "autoPlay"), "livephoto.play"),
                row(.guidePlay, String(localized: "guidePlay"), "shoeprints.fill"),
                row(.stepPractice, String(localized: "stepPractice"), "forward.end"),
            ]
        }
        self.rows = rows

        func option(_ state: PlayViewModel.CheckBoxState, _ label: String, _ icon: String, id: String? = nil,
                    onLongPress: (() -> Void)? = nil) -> Switch? {
            guard state.visible else { return nil }
            return Switch(id: id ?? label, label: label, icon: icon, isOn: state.checked, isLocked: state.locked,
                          toggle: { state.toggleChecked() }, onLongPress: onLongPress)
        }
        switches = [
            option(vm.scbLed, String(localized: "led"), vm.scbLed.checked ? "lightbulb.fill" : "lightbulb"),
            option(vm.scbFeedbackLight, String(localized: "feedbackLight"), "smallcircle.filled.circle"),
            option(vm.scbTraceLog, String(localized: "traceLog"), "point.topleft.down.to.point.bottomright.curvepath",
                   id: "Trace Log", onLongPress: { vm.clearTraceLog() }),
            option(vm.scbRecord, String(localized: "record"), "record.circle"),
            option(vm.scbHideUI, String(localized: "hideUI"), "eye.slash"),
            option(vm.scbWatermark, String(localized: "watermark"), "rectangle.inset.bottomright.filled"),
            option(vm.scbProLightMode, String(localized: "play_menu_pro_light"), "sun.max", id: "Pro Light Mode"),
            Switch(id: "SlideEnabled", label: String(localized: "slide_title"), icon: "hand.draw", isOn: slideEnabled.wrappedValue,
                   isLocked: false, toggle: { slideEnabled.wrappedValue.toggle() }),
        ].compactMap { $0 }
    }
}

enum PlayMenuMetrics {
    static let bar: CGFloat = 44
    static let circle: CGFloat = 44
    static let circleLabelGap: CGFloat = 3
    static let cellPadding: CGFloat = 2
    static let rowLeading: CGFloat = 14
    static let rowIcon: CGFloat = 24
    static let rowIconGap: CGFloat = 10
    static let rowTrailing: CGFloat = 6
    static let rowTextPadding: CGFloat = 6
    static let rowLines = 2
    static let cellLines = 3
    static let titlePadding: CGFloat = 8
    /// The widest a page of the menu that covers the window gets.
    static let pageWidth: CGFloat = 480

    static var besideRowLabel: CGFloat { rowLeading + rowIcon + rowIconGap + rowTrailing }
}

extension PlayMenuContent {
    func needs(_ fonts: PlayMenuFonts) -> PlayMenuLayout.Needs {
        Self.needs(rows: rows.map(\.label), switches: switches.map(\.label), problem: problem, hasTraceOptions: hasTraceOptions, fonts)
    }

    static func needs(rows: [String], switches: [String], problem: String?, hasTraceOptions: Bool, _ fonts: PlayMenuFonts) -> PlayMenuLayout.Needs {
        typealias M = PlayMenuMetrics
        let bar = max(M.bar, ceil(fonts.title.lineHeight + fonts.subtitle.lineHeight) + 2)
        let labels = rows.map { PlayMenuLabel($0, font: fonts.row, maxLines: M.rowLines) }
        let rowWidth = max(132, (labels.compactMap(\.choices.last?.width).max() ?? 0) + M.besideRowLabel)
        func rowHeight(_ lines: Int) -> CGFloat { max(M.bar, ceil(CGFloat(lines) * fonts.row.lineHeight) + 2 * M.rowTextPadding) }
        let problems = [1, 2].map { columns -> CGFloat in
            guard let problem else { return 0 }
            let width = CGFloat(columns) * rowWidth - M.besideRowLabel
            let height = (problem as NSString).boundingRect(
                with: CGSize(width: width, height: .greatestFiniteMagnitude), options: .usesLineFragmentOrigin,
                attributes: [.font: fonts.row], context: nil).height
            return max(M.bar, ceil(height) + 2 * M.rowTextPadding)
        }
        let names = switches.map { PlayMenuLabel($0, font: fonts.cell, maxLines: M.cellLines) }
        var cells: [CGSize] = []
        for most in 0..<M.cellLines {
            let width = max(52, (names.map { $0.choices[most].width }.max() ?? 0) + 2 * M.cellPadding)
            let lines = names.map { $0.lines(in: width - 2 * M.cellPadding).count }.max() ?? 1
            let cell = CGSize(width: width, height: M.circle + M.circleLabelGap + ceil(CGFloat(lines) * fonts.cell.lineHeight) + M.cellPadding)
            if cells.last?.width != width { cells.append(cell) }
        }
        return PlayMenuLayout.Needs(
            bar: bar, titleWidth: 96, buttons: hasTraceOptions ? 2 : 1, problems: problems,
            rows: rows.count, rowWidth: rowWidth,
            rowHeight: rowHeight(labels.map { $0.lines(in: rowWidth - M.besideRowLabel).count }.max() ?? 1),
            switches: switches.count, cells: cells, margin: 6, gap: 4,
            maxListWidth: max(rowWidth, 240), maxCellWidth: max(cells[0].width, 76),
            comfortableHeight: 400, maxSwitchGap: 10
        )
    }
}

/// The open play menu, drawn over the whole play screen: `layout` says where its parts go. Between them
/// nothing is drawn and nothing takes a touch, so the pads stay in view and a press there closes it.
struct PlayMenu: View {
    let content: PlayMenuContent
    let needs: PlayMenuLayout.Needs
    let layout: PlayMenuLayout
    let fonts: PlayMenuFonts
    let colors: PlayMenuColors
    let size: CGSize
    let safeAreaInsets: EdgeInsets
    let soundReport: SoundLoadReport
    let onClearTraces: () -> Void
    let onClose: () -> Void
    let onQuit: () -> Void
    let onReload: () -> Void

    @AppStorage(PreferenceManager.Keys.traceLogClassic) private var traceLogClassic = true
    @State private var showsSize = false
    @State private var showsTraceOptions = false
    @State private var showsSoundDetails = false

    private typealias M = PlayMenuMetrics

    var body: some View {
        ZStack(alignment: .topLeading) {
            boards
            // Output that recovers takes its row away; the page goes with it.
            if showsSoundDetails, let problem = content.problem {
                ScrollView {
                    SoundLoadMenuView(report: soundReport, summary: problem, onBack: { showsSoundDetails = false }, onReload: onReload)
                        .padding(.vertical, 8)
                }
                .frame(maxWidth: M.pageWidth)
                .frame(maxWidth: .infinity)
            } else {
                list.placed(layout.list)
                switches.placed(layout.switches)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .onChange(of: content.problem == nil) { _, isSolved in
            if isSolved { showsSoundDetails = false }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("playMenu")
        .accessibilityAction(.escape, onClose)
    }

    // MARK: - Boards

    /// The menu's background: the sides of the window up to the pads, or all of it where the pads are
    /// covered. A press on it neither closes the menu nor reaches a pad.
    @ViewBuilder
    private var boards: some View {
        let window = CGRect(x: -safeAreaInsets.leading, y: -safeAreaInsets.top,
                            width: size.width + safeAreaInsets.leading + safeAreaInsets.trailing,
                            height: size.height + safeAreaInsets.top + safeAreaInsets.bottom)
        if let stage = layout.stage, !showsSoundDetails {
            if layout.form.isStacked {
                board(CGRect(x: window.minX, y: window.minY, width: window.width, height: stage.minY - needs.gap - window.minY))
                board(CGRect(x: window.minX, y: stage.maxY + needs.gap, width: window.width, height: window.maxY - stage.maxY - needs.gap))
            } else {
                board(CGRect(x: window.minX, y: window.minY, width: stage.minX - needs.gap - window.minX, height: window.height))
                board(CGRect(x: stage.maxX + needs.gap, y: window.minY, width: window.maxX - stage.maxX - needs.gap, height: window.height))
            }
        } else {
            board(window)
        }
    }

    private func board(_ rect: CGRect) -> some View {
        Rectangle()
            .fill(colors.board)
            .background(colors.scrim)
            .contentShape(Rectangle())
            .onTapGesture {}
            .accessibilityHidden(true)
            .placed(rect)
    }

    // MARK: - List

    private var list: some View {
        VStack(spacing: 0) {
            if showsTraceOptions {
                traceOptions
            } else {
                HStack(spacing: 0) {
                    title
                    if layout.form.isStacked { buttons }
                }
                .frame(height: needs.bar)
                ScrollView {
                    VStack(spacing: 0) {
                        if let problem = content.problem { problemRow(problem) }
                        rows
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .accessibilityIdentifier("playMenuList")
                if !layout.form.isStacked { quit }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilitySortPriority(1)
    }

    /// The pack's name on one line with its maker under it; a press shows the pad grid and chain count
    /// there instead.
    private var title: some View {
        Button { showsSize.toggle() } label: {
            VStack(alignment: .leading, spacing: 0) {
                Text(content.title)
                    .font(Font(fonts.title))
                    .foregroundStyle(colors.text)
                Text(showsSize || content.producer.isEmpty ? content.size : content.producer)
                    .font(Font(fonts.subtitle))
                    .foregroundStyle(colors.muted)
            }
            .lineLimit(1)
            .padding(.horizontal, M.titlePadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("menuPackTitle")
    }

    private func problemRow(_ problem: String) -> some View {
        Button { showsSoundDetails = true } label: {
            HStack(spacing: M.rowIconGap) {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(AppColors.red)
                    .frame(width: M.rowIcon)
                Text(problem)
                    .font(Font(fonts.row))
                    .foregroundStyle(colors.text)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.leading, M.rowLeading)
            .padding(.trailing, M.rowTrailing)
            .frame(maxWidth: .infinity)
            .frame(height: needs.problems[layout.rowColumns - 1])
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(problem))
        .accessibilityIdentifier("soundLoadDetailsButton")
    }

    /// The play modes. Pressing the chosen mode again turns it off.
    private var rows: some View {
        ForEach(Array(stride(from: 0, to: content.rows.count, by: layout.rowColumns)), id: \.self) { start in
            HStack(spacing: 0) {
                ForEach(start..<(start + layout.rowColumns), id: \.self) { index in
                    if let row = content.rows[safe: index] {
                        Button(action: row.action) {
                            rowLabel(row.label, icon: row.icon, isChosen: row.isChosen, width: layout.list.width / CGFloat(layout.rowColumns))
                                .frame(height: needs.rowHeight)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(row.label))
                        .accessibilityAddTraits(row.isChosen ? .isSelected : [])
                        .accessibilityIdentifier(row.id)
                    } else {
                        Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                    }
                }
            }
        }
    }

    private func rowLabel(_ label: String, icon: String, isChosen: Bool = false, width: CGFloat) -> some View {
        let lines = PlayMenuLabel(label, font: fonts.row, maxLines: M.rowLines).lines(in: width - M.besideRowLabel)
        return HStack(spacing: M.rowIconGap) {
            Image(systemName: icon)
                .font(.system(size: 18))
                .foregroundStyle(isChosen ? colors.accent : colors.muted)
                .frame(width: M.rowIcon)
            Text(lines.text)
                .font(Font(fonts.row))
                .foregroundStyle(isChosen ? colors.onFill : colors.muted)
                .lineLimit(lines.count)
                .minimumScaleFactor(0.7)
            Spacer(minLength: 0)
        }
        .padding(.leading, M.rowLeading)
        .padding(.trailing, M.rowTrailing)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(isChosen ? colors.fill : .clear, in: RoundedRectangle(cornerRadius: 8))
        .overlay(alignment: .leading) {
            if isChosen {
                Capsule().fill(colors.accent).frame(width: 4, height: 26).padding(.leading, 3)
            }
        }
        .contentShape(Rectangle())
    }

    private var quit: some View {
        Button(action: onQuit) {
            rowLabel(String(localized: "quit"), icon: "rectangle.portrait.and.arrow.right",
                     width: layout.form.isStacked ? layout.switches.width : layout.list.width)
                .frame(height: needs.bar)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(String(localized: "quit")))
        .accessibilityIdentifier("rectangle.portrait.and.arrow.right")
    }

    /// Takes the list's place; the switches stay beside it.
    private var traceOptions: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                barButton("chevron.left", String(localized: "pack_edit_back"), colors.text, id: "traceOptionsBack") { showsTraceOptions = false }
                Text(String(localized: "trace_display"))
                    .font(Font(fonts.title))
                    .foregroundStyle(colors.text)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: needs.bar)
            ScrollView {
                VStack(spacing: 0) {
                    traceStyle(String(localized: "trace_numbers"), "number", classic: true)
                    traceStyle(String(localized: "trace_lines"), "point.topleft.down.to.point.bottomright.curvepath", classic: false)
                    traceRow(String(localized: "trace_clear_all"), "trash", action: onClearTraces)
                        .accessibilityIdentifier("clearTraceLog")
                }
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private func traceStyle(_ label: String, _ icon: String, classic: Bool) -> some View {
        traceRow(label, icon, isChosen: traceLogClassic == classic) { traceLogClassic = classic }
            .accessibilityAddTraits(traceLogClassic == classic ? .isSelected : [])
    }

    private func traceRow(_ label: String, _ icon: String, isChosen: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            rowLabel(label, icon: icon, isChosen: isChosen, width: layout.list.width)
                .frame(height: max(M.bar, ceil(2 * fonts.row.lineHeight) + 2 * M.rowTextPadding))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
    }

    // MARK: - Switches

    private var switches: some View {
        VStack(spacing: 0) {
            if !layout.form.isStacked {
                let isInRow = PlayMenuLayout.buttonsHeight(needs, width: layout.switches.width) == needs.bar
                if isInRow {
                    buttons.frame(maxWidth: .infinity, alignment: .trailing)
                } else {
                    VStack(spacing: 0) {
                        close
                        if content.hasTraceOptions { traceButton }
                    }
                }
            }
            ScrollView {
                VStack(spacing: layout.switchGap) {
                    ForEach(Array(stride(from: 0, to: content.switches.count, by: layout.switchColumns)), id: \.self) { start in
                        HStack(alignment: .top, spacing: 0) {
                            ForEach(start..<(start + layout.switchColumns), id: \.self) { index in
                                if let option = content.switches[safe: index] {
                                    PlayMenuSwitch(option: option, colors: colors, font: fonts.cell,
                                                   width: layout.switches.width / CGFloat(layout.switchColumns))
                                } else {
                                    Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                                }
                            }
                        }
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .accessibilityIdentifier("playMenuSwitches")
            if layout.form.isStacked { quit }
        }
        .accessibilityElement(children: .contain)
    }

    private var buttons: some View {
        HStack(spacing: 0) {
            if content.hasTraceOptions { traceButton }
            close
        }
    }

    private var close: some View {
        barButton("xmark", String(localized: "close"), colors.text, id: "menuClose", action: onClose)
    }

    private var traceButton: some View {
        barButton("slider.horizontal.3", String(localized: "trace_display"), showsTraceOptions ? colors.accent : colors.muted,
                  id: "traceOptions") { showsTraceOptions.toggle() }
    }

    private func barButton(_ icon: String, _ label: String, _ color: Color, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(color)
                .frame(width: needs.bar, height: needs.bar)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
        .accessibilityIdentifier(id)
    }
}

private struct PlayMenuSwitch: View {
    let option: PlayMenuContent.Switch
    let colors: PlayMenuColors
    let font: UIFont
    let width: CGFloat

    @State private var isPressed = false

    private typealias M = PlayMenuMetrics

    var body: some View {
        let lines = PlayMenuLabel(option.label, font: font, maxLines: M.cellLines).lines(in: width - 2 * M.cellPadding)
        VStack(spacing: M.circleLabelGap) {
            Image(systemName: option.icon)
                .font(.system(size: 19))
                .foregroundStyle(option.isOn ? colors.onIcon : colors.onFillMuted)
                .frame(width: M.circle, height: M.circle)
                .background(option.isOn ? colors.on : colors.fill, in: Circle())
                .opacity(isPressed ? 0.7 : 1)
            Text(lines.text)
                .font(Font(font))
                .foregroundStyle(option.isOn ? colors.text : colors.muted)
                .multilineTextAlignment(.center)
                .lineLimit(lines.count)
                .minimumScaleFactor(0.7)
        }
        .padding(.horizontal, M.cellPadding)
        .padding(.bottom, M.cellPadding)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .onTapGesture(perform: option.toggle)
        .onLongPressGesture(minimumDuration: 0.5) { option.onLongPress?() } onPressingChanged: { isPressed = $0 }
        .disabled(option.isLocked)
        .opacity(option.isLocked ? PlayViewModel.lockedAlpha : 1)
        .accessibilityRepresentation {
            Toggle(option.label, isOn: Binding(get: { option.isOn }, set: { _ in option.toggle() }))
                .disabled(option.isLocked)
                .accessibilityIdentifier(option.id)
        }
    }
}

extension View {
    /// Puts the view exactly at `rect` of a top-leading stack.
    func placed(_ rect: CGRect) -> some View {
        frame(width: max(0, rect.width), height: max(0, rect.height))
            .offset(x: rect.minX, y: rect.minY)
    }
}
