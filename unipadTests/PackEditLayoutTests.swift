import CoreGraphics
import Testing
@testable import unipad

/// The editor's parts in every window it must fit, in points left inside the safe area.
struct PackEditLayoutTests {
    struct Window: CustomTestStringConvertible {
        let name: String
        let size: CGSize
        let isSideBySide: Bool
        var testDescription: String { name }

        init(_ name: String, _ width: CGFloat, _ height: CGFloat, _ isSideBySide: Bool) {
            self.name = name
            size = CGSize(width: width, height: height)
            self.isSideBySide = isSideBySide
        }
    }

    static let windows = [
        Window("iPhone 17 Pro", 750, 382, true), Window("iPhone 17 Pro Max", 832, 420, true), Window("iPhone 17e", 750, 369, true),
        Window("iPhone 13 mini", 712, 354, true), Window("iPhone SE", 667, 375, true), Window("iPhone 8 Plus", 736, 414, true),
        Window("iPad Pro 13", 1376, 988, true), Window("iPad Pro 11", 1210, 790, true), Window("iPad mini", 1133, 700, true),
        Window("iPad Pro 13 upright", 1032, 1332, false), Window("iPad Pro 11 upright", 834, 1166, false), Window("iPad mini upright", 744, 1089, false),
        Window("half of an iPad Pro 13", 688, 988, false), Window("square window", 700, 700, true), Window("low window", 1024, 360, true),
        Window("tall window", 411, 914, false), Window("small tall window", 360, 640, false), Window("small window", 434, 411, false),
        Window("smaller window", 350, 360, false), Window("smallest window", 300, 336, false),
    ]
    private static let packs = [(8, 8), (8, 9), (10, 10), (4, 8), (8, 4), (1, 1), (1, 16), (16, 1), (64, 64)]
    private static let chainCounts = [1, 2, 6, 8, 16, 24]
    private static let tiny: CGFloat = 0.01

    private func forEachLayout(_ window: Window, _ check: (String, PackGrid, PackEditLayout) -> Void) {
        for (rows, columns) in Self.packs {
            for chains in Self.chainCounts {
                let grid = PackGrid(chains: chains, rows: rows, columns: columns)
                let layout = PackEditLayout(size: window.size, grid: grid)
                check("\(window.name), pads \(rows)x\(columns), chains \(chains): \(layout)", grid, layout)
            }
        }
    }

    private static func contains(_ outer: CGRect, _ inner: CGRect) -> Bool { outer.insetBy(dx: -tiny, dy: -tiny).contains(inner) }

    @Test(arguments: windows)
    func nothingOverlapsAndEverythingIsInTheWindow(window: Window) {
        forEachLayout(window) { what, _, layout in
            let parts = [layout.rail, layout.grid, layout.chains, layout.panel].filter { $0.width > 0 }
            for (index, part) in parts.enumerated() {
                #expect(Self.contains(CGRect(origin: .zero, size: window.size), part), "\(part) outside: \(what)")
                for other in parts[..<index] {
                    let shared = part.intersection(other)
                    #expect(shared.isNull || shared.width < Self.tiny || shared.height < Self.tiny, "\(part) on \(other): \(what)")
                }
            }
        }
    }

    @Test(arguments: windows)
    func wideWindowsPutThePanelBesideAndOthersUnder(window: Window) {
        forEachLayout(window) { what, _, layout in
            #expect(layout.isSideBySide == window.isSideBySide, "\(what)")
            #expect(layout.isSideBySide ? layout.panel.minX >= layout.grid.maxX : layout.panel.minY >= layout.grid.maxY, "\(what)")
        }
    }

    @Test(arguments: windows)
    func saveIsAlwaysWhollyInThePanelAndLeavesRoom(window: Window) {
        forEachLayout(window) { what, _, layout in
            #expect(Self.contains(layout.panel, layout.save), "\(what)")
            #expect(layout.save.width >= PackEditLayout.touch, "\(what)")
            #expect(layout.save.minY - layout.panel.minY >= 72, "nothing shows above the bottom row: \(what)")
            // The bottom row's two other buttons stand beside it, on the autoplay tab.
            #expect(layout.save.minX - layout.panel.minX - layout.panelPadding >= 2 * PackEditLayout.touch, "\(what)")
        }
    }

    @Test(arguments: windows)
    func railAndChainButtonsAreLargeEnoughToTouch(window: Window) {
        forEachLayout(window) { what, grid, layout in
            #expect(layout.rail.width >= PackEditLayout.touch, "\(what)")
            guard grid.chains > 1 else {
                #expect(layout.chains.width == 0, "\(what)")
                return
            }
            #expect(abs(layout.chains.width - CGFloat(layout.chainColumns) * PackEditLayout.touch) < Self.tiny, "\(what)")
            #expect(layout.chains.height >= 2 * PackEditLayout.touch - Self.tiny, "at least two chain buttons show: \(what)")
            // Either all of them show, or the column fills the height and scrolls.
            let rows = CGFloat((grid.chains + layout.chainColumns - 1) / layout.chainColumns)
            if rows * PackEditLayout.touch > layout.chains.height + Self.tiny {
                #expect(layout.chains.height >= layout.grid.height - Self.tiny, "\(what)")
            }
        }
    }

    @Test(arguments: windows)
    func padsAreSquareAndLargeEnoughToTellApart(window: Window) {
        forEachLayout(window) { what, grid, layout in
            #expect(abs(layout.grid.width - layout.cell * CGFloat(grid.columns)) < Self.tiny, "\(what)")
            #expect(abs(layout.grid.height - layout.cell * CGFloat(grid.rows)) < Self.tiny, "\(what)")
        }
        let cell = PackEditLayout(size: window.size, grid: PackGrid(chains: 8, rows: 8, columns: 8)).cell
        #expect(cell >= (window.isSideBySide ? 28 : 15), "\(window.name): \(cell)")
    }

    @Test func twentyFourChainsAllShowOnAnIPad() {
        let grid = PackGrid(chains: 24, rows: 8, columns: 8)
        #expect(PackEditLayout(size: CGSize(width: 1210, height: 790), grid: grid).chainColumns == 2)
    }
}
