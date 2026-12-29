import CoreGraphics

/// Where everything of the pack editor goes, inside the safe area. `grid` is exactly the pads, each a
/// square of `cell` with its gap; `chains` is empty for a pack with one chain. `save` lies inside
/// `panel`, whose bottom row it ends.
nonisolated struct PackEditLayout: Equatable {
    static let touch: CGFloat = 44
    private static let edge: CGFloat = 10
    private static let gap: CGFloat = 8
    private static let shortPanel: CGFloat = 300
    private static let sideBySideWidth: CGFloat = 500
    /// An extra column of chain buttons may take this share of the pads' size before they scroll instead.
    private static let chainColumnCost: CGFloat = 0.88

    let isSideBySide: Bool
    let rail: CGRect
    let grid: CGRect
    let cell: CGFloat
    let chains: CGRect
    let chainColumns: Int
    let panel: CGRect
    let panelPadding: CGFloat
    let save: CGRect

    /// Too low for a list between fixed parts at this text size: everything above the bottom row scrolls
    /// together.
    func isShortPanel(textScale: CGFloat) -> Bool { panel.height < Self.shortPanel * textScale }

    /// A window at least as wide as tall has the rail, the pads and the panel side by side, where the
    /// lists get the whole height; an upright or very narrow one has the panel under the pads.
    init(size: CGSize, grid pack: PackGrid) {
        let (width, height) = (size.width, size.height)
        isSideBySide = width >= Self.sideBySideWidth && width >= height
        rail = CGRect(x: 0, y: 0, width: width < 640 ? 52 : 60, height: height)
        let edge = min(Self.edge, height / 20)
        let left = rail.maxX + 4
        if isSideBySide {
            let panelWidth = min(max(width * 0.32, width < 560 ? 184 : 204), 380)
            panel = CGRect(x: width - edge - panelWidth, y: edge, width: panelWidth, height: height - 2 * edge)
        } else {
            // Tall enough for a list over the bottom row, but never more than half of a low window.
            let panelHeight = min(max(height * 0.42, min(216, height * 0.52)), 460)
            panel = CGRect(x: left, y: height - edge - panelHeight, width: max(0, width - edge - left), height: panelHeight)
        }
        let areaRight = isSideBySide ? panel.minX - Self.gap : width - edge
        let areaBottom = isSideBySide ? height - edge : panel.minY - Self.gap
        let area = CGSize(width: areaRight - left, height: areaBottom - edge)

        let rows = CGFloat(max(1, pack.rows)), columns = CGFloat(max(1, pack.columns))
        func chainWidth(_ chainColumns: Int) -> CGFloat { chainColumns == 0 ? 0 : Self.gap + CGFloat(chainColumns) * Self.touch }
        func cell(_ chainColumns: Int) -> CGFloat {
            max(min((area.width - chainWidth(chainColumns)) / columns, area.height / rows), 1)
        }
        let visibleRows = max(1, Int(area.height / Self.touch))
        var chainColumns = 0
        if pack.chains > 1 {
            let wanted = (pack.chains + visibleRows - 1) / visibleRows
            chainColumns = stride(from: wanted, to: 1, by: -1).first { cell($0) >= cell(1) * Self.chainColumnCost } ?? 1
        }
        self.chainColumns = chainColumns
        self.cell = cell(chainColumns)
        let gridSize = CGSize(width: self.cell * columns, height: self.cell * rows)
        grid = CGRect(x: left + (area.width - gridSize.width - chainWidth(chainColumns)) / 2,
                      y: edge + (area.height - gridSize.height) / 2, width: gridSize.width, height: gridSize.height)
        if chainColumns == 0 {
            chains = CGRect(x: grid.maxX, y: grid.minY, width: 0, height: 0)
        } else {
            let needed = CGFloat((pack.chains + chainColumns - 1) / chainColumns) * Self.touch
            // Beside the pads from their top; a column taller than the pads uses the whole height.
            let chainHeight = min(needed, area.height)
            chains = CGRect(x: grid.maxX + Self.gap, y: chainHeight <= grid.height ? grid.minY : edge + (area.height - chainHeight) / 2,
                            width: CGFloat(chainColumns) * Self.touch, height: chainHeight)
        }
        panelPadding = panel.width < 230 || panel.height < 230 ? 12 : 16
        let saveSize: CGFloat = panel.width < 230 || panel.height < 260 ? 52 : 60
        save = CGRect(x: panel.maxX - panelPadding - saveSize, y: panel.maxY - panelPadding - saveSize, width: saveSize, height: saveSize)
    }
}
