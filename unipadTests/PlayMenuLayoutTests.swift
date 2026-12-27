import SwiftUI
import Testing
@testable import unipad

/// The open play menu's place at each window size, with the pads as the play screen lays them out.
struct PlayMenuLayoutTests {
    struct Screen: CustomTestStringConvertible {
        let name: String
        let size: CGSize
        var insets = EdgeInsets()
        var testDescription: String { name }

        init(_ name: String, _ width: CGFloat, _ height: CGFloat, _ insets: EdgeInsets = EdgeInsets()) {
            self.name = name
            size = CGSize(width: width, height: height)
            self.insets = insets
        }

        /// The safe area, the coordinates of the play screen's layout.
        var bounds: CGRect {
            CGRect(x: 0, y: 0, width: size.width - insets.leading - insets.trailing, height: size.height - insets.top - insets.bottom)
        }
    }

    private static let island = EdgeInsets(top: 0, leading: 62, bottom: 20, trailing: 62)
    private static let notch = EdgeInsets(top: 0, leading: 47, bottom: 21, trailing: 47)
    private static let bars = EdgeInsets(top: 24, leading: 0, bottom: 20, trailing: 0)

    static let screens = [
        Screen("iPhone 17 Pro", 874, 402, island), Screen("iPhone 17 Pro Max", 956, 440, island), Screen("iPhone 17e", 844, 390, notch),
        Screen("iPhone 13 mini", 812, 375, EdgeInsets(top: 0, leading: 50, bottom: 21, trailing: 50)),
        Screen("iPhone SE", 667, 375), Screen("iPhone 8 Plus", 736, 414),
        Screen("iPad Pro 13", 1376, 1032, bars), Screen("iPad Pro 11", 1210, 834, bars), Screen("iPad mini", 1133, 744, bars),
        Screen("iPad Pro 13 upright", 1032, 1376, bars), Screen("iPad Pro 11 upright", 834, 1210, bars), Screen("iPad mini upright", 744, 1133, bars),
        Screen("half of an iPad Pro 13", 688, 1032, bars), Screen("two thirds of an iPad", 800, 834, bars), Screen("square window", 700, 700),
        Screen("low window", 900, 420), Screen("tall window", 420, 900),
    ]

    /// The sizes the names take on iOS: short ones, English, and long Russian names at the largest text size.
    enum Names: CaseIterable {
        case korean, english, russianLarge
        var rowWidth: CGFloat { self == .russianLarge ? 200 : 132 }
        var rowHeight: CGFloat { self == .russianLarge ? 58 : 44 }
        var cells: [CGSize] {
            switch self {
            case .korean: [CGSize(width: 60, height: 63), CGSize(width: 52, height: 76)]
            case .english: [CGSize(width: 96, height: 63), CGSize(width: 54, height: 76)]
            case .russianLarge: [CGSize(width: 150, height: 68), CGSize(width: 92, height: 86), CGSize(width: 78, height: 104)]
            }
        }
    }

    private func needs(_ names: Names = .korean, rows: Int = 4, problems: [CGFloat] = [0, 0]) -> PlayMenuLayout.Needs {
        .init(bar: names == .russianLarge ? 48 : 44, titleWidth: 96, buttons: 2, problems: problems, rows: rows, rowWidth: names.rowWidth,
              rowHeight: names.rowHeight, switches: 8, cells: names.cells, margin: 6, gap: 4, maxListWidth: max(240, names.rowWidth),
              maxCellWidth: max(76, names.cells[0].width), comfortableHeight: 400, maxSwitchGap: 10)
    }

    private func stage(_ screen: Screen, chains: Int = 6, proLight: Bool = false) -> CGRect {
        let layout = PlayLayout(viewSize: screen.bounds.size, buttonX: 8, buttonY: 8, showAllSides: proLight, showsLeftChains: proLight,
                                reservedWidth: 56, reservedLeadingWidth: 0, safeAreaInsets: screen.insets)
        return layout.stage(top: proLight, right: proLight || chains > 1, bottom: proLight, left: proLight)
    }

    private func choose(_ screen: Screen, _ needs: PlayMenuLayout.Needs, proLight: Bool = false) -> PlayMenuLayout {
        PlayMenuLayout.choose(in: screen.bounds, stage: stage(screen, proLight: proLight), needs: needs)
    }

    private func screen(_ name: String) throws -> Screen { try #require(Self.screens.first { $0.name == name }) }

    private static func contains(_ outer: CGRect, _ inner: CGRect) -> Bool { outer.insetBy(dx: -0.01, dy: -0.01).contains(inner) }
    private static func overlap(_ a: CGRect, _ b: CGRect) -> Bool {
        let shared = a.intersection(b)
        return !shared.isNull && shared.width > 0.01 && shared.height > 0.01
    }
    private static func lines(_ count: Int, _ columns: Int) -> CGFloat { CGFloat((count + columns - 1) / columns) }

    /// Nothing is cut, covered or under a bar, and every target is at least 44 pt each way.
    private func expectUsable(_ what: String, _ screen: Screen, _ needs: PlayMenuLayout.Needs, _ menu: PlayMenuLayout) {
        #expect(Self.contains(screen.bounds, menu.list), "\(what): the list leaves the safe area")
        #expect(Self.contains(screen.bounds, menu.switches), "\(what): the switches leave the safe area")
        #expect(!Self.overlap(menu.list, menu.switches), "\(what): the parts overlap")
        if let stage = menu.stage {
            #expect(Self.contains(screen.bounds, stage), "\(what): the pads leave the safe area")
            #expect(!Self.overlap(stage, menu.list) && !Self.overlap(stage, menu.switches), "\(what): the menu covers the pads")
        }
        let stacked = menu.form.isStacked
        let listBars = stacked ? needs.bar : 2 * needs.bar
        let switchBars = stacked ? needs.bar : PlayMenuLayout.buttonsHeight(needs, width: menu.switches.width)
        #expect(menu.list.height >= listBars && menu.switches.height >= switchBars, "\(what): title, close or quit is cut")
        #expect(menu.list.width / CGFloat(menu.rowColumns) >= needs.rowWidth - 0.01, "\(what): a mode is narrower than its name")
        let cellWidth = menu.switches.width / CGFloat(menu.switchColumns)
        let cell = needs.cells.first { $0.width <= cellWidth + 0.01 }
        #expect(cell != nil && cellWidth >= 44, "\(what): a switch is narrower (\(cellWidth)) than its name")
        if menu.fits, let cell {
            let rows = needs.problems[menu.rowColumns - 1] + Self.lines(needs.rows, menu.rowColumns) * needs.rowHeight
            #expect(menu.list.height - listBars >= rows - 0.01, "\(what): modes are cut")
            let switches = Self.lines(needs.switches, menu.switchColumns) * (cell.height + menu.switchGap)
            #expect(menu.switches.height - switchBars >= switches - menu.switchGap - 0.01, "\(what): switches are cut")
        }
    }

    @Test(arguments: screens, Names.allCases)
    func everySizeShowsTheWholeMenuClearOfThePads(screen: Screen, names: Names) {
        for proLight in [false, true] {
            for (rows, problem) in [(4, 0.0), (1, 0.0), (4, 48.0)] {
                let needs = needs(names, rows: rows, problems: [problem, problem])
                let menu = choose(screen, needs, proLight: proLight)
                let what = "\(screen.name) \(names) pro=\(proLight) rows=\(rows) problem=\(problem)"
                expectUsable(what, screen, needs, menu)
                // The longest names at the largest text size scroll between the bars of a phone's side.
                if names != .russianLarge || screen.bounds.height > 440 { #expect(menu.fits, "\(what) has to scroll") }
            }
        }
    }

    @Test func aLongPhoneLeavesThePadsAloneWithTwoColumnsOfSwitches() throws {
        let phone = try screen("iPhone 17 Pro")
        let menu = choose(phone, needs())
        #expect(menu.form == .sides && menu.rowColumns == 1 && menu.switchColumns == 2)
        #expect(menu.stage == stage(phone), "the pads must not move")
        #expect(menu.list.maxX < stage(phone).minX && menu.switches.minX > stage(phone).maxX)
    }

    @Test(arguments: ["iPad Pro 13 upright", "iPad mini upright", "half of an iPad Pro 13", "tall window"])
    func tallWindowsPutTheMenuAboveAndBelow(name: String) throws {
        let menu = choose(try screen(name), needs())
        let stage = try #require(menu.stage)
        #expect(menu.form == .stacked)
        #expect(menu.list.maxY < stage.minY && menu.switches.minY > stage.maxY)
    }

    @Test(arguments: [(320, 360), (360, 320), (480, 320), (280, 653), (240, 240)])
    func aWindowTooSmallForBothCoversThePadsAndKeepsCloseAndQuit(width: Int, height: Int) {
        let tiny = Screen("\(width)x\(height)", CGFloat(width), CGFloat(height))
        let needs = needs()
        let menu = choose(tiny, needs)
        #expect(Self.contains(tiny.bounds, menu.list) && Self.contains(tiny.bounds, menu.switches))
        #expect(!Self.overlap(menu.list, menu.switches))
        #expect(menu.list.height >= needs.bar * (menu.form.isStacked ? 1 : 2) - 0.01 && menu.switches.height >= needs.bar - 0.01)
        if width == 360 { #expect(menu.stage == nil, "no room for pads beside the menu") }
    }

    @Test(arguments: screens, Names.allCases)
    func thePadsAreNeverDrawnSmallerThanTheLimitOrOutOfShape(screen: Screen, names: Names) {
        for proLight in [false, true] {
            let from = stage(screen, proLight: proLight)
            guard let to = choose(screen, needs(names), proLight: proLight).stage else { continue }
            let scale = to.width / from.width
            #expect(scale <= 1.0001 && scale >= PlayMenuLayout.minStageScale - 0.0001)
            #expect(abs(scale - to.height / from.height) < 0.001)
        }
    }

    // MARK: - With the app's own texts

    /// Every language's names, measured at the default and at the largest text size.
    @MainActor
    @Test(arguments: Bundle.main.localizations.filter { $0 != "Base" }, [DynamicTypeSize.large, .xxxLarge])
    func everyLanguagesNamesFitOnEveryScreen(language: String, textSize: DynamicTypeSize) throws {
        let table = try #require(LocalizationBundleTests.strings(for: language))
        func name(_ key: String) throws -> String { try #require(table[key]) }
        let rows = try ["play_menu_free_play", "autoPlay", "guidePlay", "stepPractice"].map(name)
        let switches = try ["led", "feedbackLight", "traceLog", "record", "hideUI", "watermark", "play_menu_pro_light", "slide_title"].map(name)
        let needs = PlayMenuContent.needs(rows: rows, switches: switches, problem: nil, hasTraceOptions: true, PlayMenuFonts(textSize))
        for screen in Self.screens {
            let menu = choose(screen, needs)
            expectUsable("\(language) \(textSize) \(screen.name)", screen, needs, menu)
            if textSize == .large { #expect(menu.fits, "\(language) \(screen.name) has to scroll") }
        }
    }

    // MARK: - Labels

    private let font = UIFont.systemFont(ofSize: 11)

    @Test func labelsBreakOnlyBetweenWords() {
        let label = PlayMenuLabel("끌어서 연주", font: font, maxLines: 3)
        #expect(label.choices.map(\.text) == ["끌어서 연주", "끌어서\n연주", "끌어서\n연주"])
        #expect(PlayMenuLabel("Wasserzeichen", font: font, maxLines: 2).choices.map(\.count) == [1, 1])
        #expect(PlayMenuLabel("a-b", font: font, maxLines: 2).choices[1].text == "a-\nb")
    }

    @Test func aLabelTakesTheFewestLinesThatFit() {
        let label = PlayMenuLabel("Slide between pads", font: font, maxLines: 3)
        #expect(label.lines(in: 500).count == 1)
        #expect(label.lines(in: label.choices[1].width).count == 2)
        #expect(label.choices[0].width > label.choices[1].width)
    }

    @Test(arguments: ["透かしを表示する", "ลายน้ำของแอป", "ရေစာကိုပြပါ"])
    func scriptsWithoutSpacesBreakAndKeepEveryLetter(text: String) {
        for lines in PlayMenuLabel(text, font: font, maxLines: 3).choices {
            #expect(lines.text.replacingOccurrences(of: "\n", with: "") == text)
        }
    }
}
