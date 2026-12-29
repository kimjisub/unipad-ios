import CoreGraphics

/// Where the open play menu goes, in the play screen's safe area. The menu has two parts: the list (pack
/// title, a problem, play modes) and the round switches. They take the free space on both sides of the
/// pads, or above and below them in a tall window. Where that space is too small the pads are drawn
/// smaller while the menu is open, and where they would get too small to follow, the menu takes the whole
/// window. The close and quit controls are in fixed bars of the two parts, never in what scrolls.
nonisolated struct PlayMenuLayout: Equatable {
    enum Form {
        /// The list left of the pads with quit at its bottom, the switches right of them under close.
        case sides
        /// The list above the pads with close in its title bar, the switches below them over quit.
        case stacked
        /// As `sides`, with nothing of the pads between the parts.
        case fullSides
        /// As `stacked`, with nothing of the pads between the parts.
        case fullStacked

        var isStacked: Bool { self == .stacked || self == .fullStacked }
    }

    /// What the menu's content needs, measured with the texts and text size in use.
    struct Needs: Equatable {
        /// Height of the title, close and quit bars, and the side of one of their buttons.
        var bar: CGFloat
        /// The least width of the title beside the buttons.
        var titleWidth: CGFloat
        /// Buttons in the close bar: close, and the trace options where the pack has them.
        var buttons: Int
        /// Height of the problem row between the title and the modes, with the modes in one column of
        /// `rowWidth` and in two.
        var problems: [CGFloat]
        var rows: Int
        var rowWidth: CGFloat
        var rowHeight: CGFloat
        var switches: Int
        /// The sizes one round switch with its name can have, from the widest (names on one line) to the
        /// narrowest, which wraps them.
        var cells: [CGSize]
        /// Between the menu and the safe area's edges.
        var margin: CGFloat
        /// Between the menu and the pads.
        var gap: CGFloat
        var maxListWidth: CGFloat
        var maxCellWidth: CGFloat
        /// Beside the pads of a large window the parts are at least this high where they can be.
        var comfortableHeight: CGFloat
        var maxSwitchGap: CGFloat
    }

    let form: Form
    let list: CGRect
    let switches: CGRect
    /// Where the pads and their visible chains are drawn while the menu is open, nil where it covers them.
    let stage: CGRect?
    let rowColumns: Int
    let switchColumns: Int
    let switchGap: CGFloat
    /// False where a part has to scroll between its bars.
    let fits: Bool

    /// The pads are never drawn smaller than this for the menu; below it the menu takes the window.
    static let minStageScale: CGFloat = 0.6

    private static let maxRowColumns = 2
    private static let maxSideSwitchColumns = 4

    // Preferences between forms that keep the pads about the same size: the pads left untouched, then
    // one column of modes, names on one line, two columns of switches beside the pads or four below.
    private static let untouchedBonus: CGFloat = 0.05
    private static let rowColumnCost: CGFloat = 0.06
    private static let wrapCost: CGFloat = 0.02
    private static let switchColumnCost: CGFloat = 0.03

    /// `stage` is the pads with their visible chains, as laid out with the menu closed.
    static func choose(in bounds: CGRect, stage: CGRect, needs: Needs) -> PlayMenuLayout {
        let safe = bounds.insetBy(dx: min(needs.margin, bounds.width / 2), dy: min(needs.margin, bounds.height / 2))
        var best: (menu: PlayMenuLayout, score: CGFloat)?
        func offer(_ candidate: (menu: PlayMenuLayout, scale: CGFloat)?, cost: CGFloat) {
            guard let candidate else { return }
            let score = candidate.scale - cost
            if best.map({ score > $0.score }) ?? true { best = (candidate.menu, score) }
        }
        for rowColumns in 1...maxRowColumns {
            for (wrap, cell) in needs.cells.enumerated() {
                let cost = CGFloat(rowColumns - 1) * rowColumnCost + CGFloat(wrap) * wrapCost
                for columns in 1...maxSideSwitchColumns {
                    offer(sides(safe, stage, needs, rowColumns, cell, columns), cost: cost + CGFloat(abs(columns - 2)) * switchColumnCost)
                }
                for columns in 1...max(1, needs.switches) {
                    offer(stacked(safe, stage, needs, rowColumns, cell, columns), cost: cost + CGFloat(abs(columns - 4)) * switchColumnCost)
                }
            }
        }
        return best?.menu ?? full(safe, needs)
    }

    private static func lines(_ count: Int, _ columns: Int) -> CGFloat { CGFloat((count + columns - 1) / columns) }

    private static func rowsHeight(_ needs: Needs, _ columns: Int) -> CGFloat {
        needs.problems[columns - 1] + lines(needs.rows, columns) * needs.rowHeight
    }

    /// Buttons that do not fit side by side over the switches are put one under the other.
    static func buttonsHeight(_ needs: Needs, width: CGFloat) -> CGFloat {
        width >= CGFloat(needs.buttons) * needs.bar ? needs.bar : CGFloat(needs.buttons) * needs.bar
    }

    private static func sideListHeight(_ needs: Needs, _ rowColumns: Int) -> CGFloat { 2 * needs.bar + rowsHeight(needs, rowColumns) }

    private static func switchGap(_ needs: Needs, spare: CGFloat, rows: CGFloat) -> CGFloat {
        min(max(spare / max(1, rows), 0), needs.maxSwitchGap)
    }

    private static func clamp(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat { max(low, min(value, high)) }

    /// Moves `stage` into `room`, smaller if it must be and otherwise as near to its place as it can be.
    private static func fit(_ stage: CGRect, into room: CGRect) -> (stage: CGRect, scale: CGFloat)? {
        guard room.width > 0, room.height > 0, stage.width > 0, stage.height > 0 else { return nil }
        let scale = min(1, room.width / stage.width, room.height / stage.height)
        guard scale >= minStageScale else { return nil }
        let size = CGSize(width: stage.width * scale, height: stage.height * scale)
        return (CGRect(origin: CGPoint(x: clamp(stage.midX - size.width / 2, room.minX, room.maxX - size.width),
                                       y: clamp(stage.midY - size.height / 2, room.minY, room.maxY - size.height)), size: size), scale)
    }

    private static func rect(_ left: CGFloat, _ top: CGFloat, _ right: CGFloat, _ bottom: CGFloat) -> CGRect {
        CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    private static func sides(
        _ safe: CGRect, _ stage: CGRect, _ needs: Needs, _ rowColumns: Int, _ cell: CGSize, _ columns: Int
    ) -> (menu: PlayMenuLayout, scale: CGFloat)? {
        let listWidth = CGFloat(rowColumns) * needs.rowWidth
        let switchWidth = max(CGFloat(columns) * cell.width, needs.bar)
        let switchRows = lines(needs.switches, columns)
        let switchHeight = buttonsHeight(needs, width: switchWidth) + switchRows * cell.height
        let needed = max(sideListHeight(needs, rowColumns), switchHeight)
        guard needed <= safe.height, safe.width > listWidth + switchWidth + 2 * needs.gap else { return nil }
        let untouched = stage.minX - needs.gap - safe.minX >= listWidth && safe.maxX - stage.maxX - needs.gap >= switchWidth
        let room = rect(safe.minX + listWidth + needs.gap, safe.minY, safe.maxX - switchWidth - needs.gap, safe.maxY)
        guard let (target, scale) = untouched ? (stage, 1 + untouchedBonus) : fit(stage, into: room) else { return nil }
        let height = min(max(needed, needs.comfortableHeight), safe.height)
        let top = clamp(target.midY - height / 2, safe.minY, safe.maxY - height)
        let listRight = target.minX - needs.gap
        let switchLeft = target.maxX + needs.gap
        return (PlayMenuLayout(
            form: .sides,
            list: rect(max(safe.minX, listRight - max(listWidth, needs.maxListWidth)), top, listRight, top + height),
            switches: rect(switchLeft, top, min(safe.maxX, switchLeft + max(switchWidth, CGFloat(columns) * needs.maxCellWidth)), top + height),
            stage: target, rowColumns: rowColumns, switchColumns: columns,
            switchGap: switchGap(needs, spare: height - switchHeight, rows: switchRows), fits: true
        ), scale)
    }

    private static func stacked(
        _ safe: CGRect, _ stage: CGRect, _ needs: Needs, _ rowColumns: Int, _ cell: CGSize, _ columns: Int
    ) -> (menu: PlayMenuLayout, scale: CGFloat)? {
        let needed = max(CGFloat(rowColumns) * needs.rowWidth, CGFloat(columns) * cell.width,
                         needs.titleWidth + CGFloat(needs.buttons) * needs.bar)
        guard needed <= safe.width else { return nil }
        let listHeight = needs.bar + rowsHeight(needs, rowColumns)
        let switchRows = lines(needs.switches, columns)
        let switchHeight = switchRows * cell.height + needs.bar
        guard safe.height > listHeight + switchHeight + 2 * needs.gap else { return nil }
        let untouched = stage.minY - needs.gap - safe.minY >= listHeight && safe.maxY - stage.maxY - needs.gap >= switchHeight
        let room = rect(safe.minX, safe.minY + listHeight + needs.gap, safe.maxX, safe.maxY - switchHeight - needs.gap)
        guard let (target, scale) = untouched ? (stage, 1 + untouchedBonus) : fit(stage, into: room) else { return nil }
        let width = min(max(needed, 2 * needs.maxListWidth), safe.width)
        let left = clamp(target.midX - width / 2, safe.minX, safe.maxX - width)
        let gap = switchGap(needs, spare: safe.maxY - target.maxY - needs.gap - switchHeight, rows: switchRows)
        let switchTop = target.maxY + needs.gap
        return (PlayMenuLayout(
            form: .stacked,
            list: rect(left, target.minY - needs.gap - listHeight, left + width, target.minY - needs.gap),
            switches: rect(left, switchTop, left + width, switchTop + switchHeight + switchRows * gap),
            stage: target, rowColumns: rowColumns, switchColumns: columns, switchGap: gap, fits: true
        ), scale)
    }

    /// The whole window: the arrangement that leaves the least to scroll.
    private static func full(_ safe: CGRect, _ needs: Needs) -> PlayMenuLayout {
        var best: (menu: PlayMenuLayout, shown: CGFloat, hidden: CGFloat, cost: CGFloat)?
        func offer(_ menu: PlayMenuLayout, hidden: CGFloat, cost: CGFloat) {
            // What shows of the modes under the problem, up to a line and the start of the next, which
            // tells that the list scrolls.
            let bars = menu.form.isStacked ? needs.bar : 2 * needs.bar
            let shown = min(menu.list.height - bars - needs.problems[menu.rowColumns - 1], needs.rowHeight * 1.25)
            if let best, (-best.shown, best.hidden, best.cost) <= (-shown, hidden, cost) { return }
            best = (menu, shown, hidden, cost)
        }
        for rowColumns in 1...maxRowColumns {
            for (wrap, cell) in needs.cells.enumerated() {
                let cost = CGFloat(rowColumns - 1) * rowColumnCost + CGFloat(wrap) * wrapCost
                for columns in 1...max(1, needs.switches) {
                    let switchWidth = max(CGFloat(columns) * cell.width, needs.bar)
                    let rows = lines(needs.switches, columns)
                    let minListWidth = CGFloat(rowColumns) * needs.rowWidth
                    if minListWidth + needs.gap + switchWidth <= safe.width {
                        let listWidth = min(safe.width - needs.gap - switchWidth, max(minListWidth, needs.maxListWidth))
                        let switchRoom = min(safe.width - needs.gap - listWidth, max(switchWidth, CGFloat(columns) * needs.maxCellWidth))
                        let listHeight = sideListHeight(needs, rowColumns)
                        let switchHeight = buttonsHeight(needs, width: switchRoom) + rows * cell.height
                        let height = min(max(listHeight, switchHeight, needs.comfortableHeight), safe.height)
                        let left = safe.minX + (safe.width - listWidth - needs.gap - switchRoom) / 2
                        let top = safe.minY + (safe.height - height) / 2
                        let hidden = max(0, listHeight - height) + max(0, switchHeight - height)
                        let switchLeft = left + listWidth + needs.gap
                        offer(PlayMenuLayout(
                            form: .fullSides,
                            list: rect(left, top, left + listWidth, top + height),
                            switches: rect(switchLeft, top, switchLeft + switchRoom, top + height),
                            stage: nil, rowColumns: rowColumns, switchColumns: columns,
                            switchGap: switchGap(needs, spare: height - switchHeight, rows: rows), fits: hidden == 0
                        ), hidden: hidden, cost: cost + CGFloat(abs(columns - 2)) * switchColumnCost)
                    }
                    if max(minListWidth, switchWidth, needs.titleWidth + CGFloat(needs.buttons) * needs.bar) <= safe.width {
                        let all = 2 * needs.bar + rowsHeight(needs, rowColumns) + rows * cell.height + needs.gap
                        offer(fullStacked(safe, needs, rowColumns, cell, columns), hidden: max(0, all - safe.height),
                              cost: cost + CGFloat(abs(columns - 4)) * switchColumnCost)
                    }
                }
            }
        }
        if let best { return best.menu }
        // Narrower than the menu's own rows: one column of each, cut to the window's width.
        let cell = needs.cells.last ?? CGSize(width: needs.bar, height: needs.bar)
        return fullStacked(safe, needs, 1, cell, max(1, Int(safe.width / cell.width)))
    }

    private static func fullStacked(_ safe: CGRect, _ needs: Needs, _ rowColumns: Int, _ cell: CGSize, _ columns: Int) -> PlayMenuLayout {
        let rows = lines(needs.switches, columns)
        let listHeight = needs.bar + rowsHeight(needs, rowColumns)
        let switchHeight = rows * cell.height + needs.bar
        let spare = safe.height - listHeight - switchHeight - needs.gap
        let width = min(max(2 * needs.maxListWidth, CGFloat(columns) * cell.width, CGFloat(rowColumns) * needs.rowWidth), safe.width)
        let left = safe.minX + (safe.width - width) / 2
        // What is missing is taken from what scrolls, in proportion, so each part keeps its bar whole.
        let scrolled = max(rowsHeight(needs, rowColumns) + rows * cell.height, 1)
        let room = max(safe.height - 2 * needs.bar - needs.gap, 0)
        let listEnd = spare >= 0 ? listHeight : needs.bar + room * rowsHeight(needs, rowColumns) / scrolled
        let gap = switchGap(needs, spare: max(0, spare), rows: rows)
        let switchTop = safe.minY + listEnd + needs.gap
        return PlayMenuLayout(
            form: .fullStacked,
            list: rect(left, safe.minY, left + width, safe.minY + listEnd),
            switches: rect(left, switchTop, left + width, spare >= 0 ? switchTop + switchHeight + rows * gap : max(switchTop, safe.maxY)),
            stage: nil, rowColumns: rowColumns, switchColumns: columns, switchGap: gap, fits: spare >= 0
        )
    }
}
