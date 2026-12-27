import SwiftUI
import Testing
import UIKit
@testable import unipad

/// The play menu's colours: the app's own dark stage, or a theme's, kept readable.
@MainActor
struct PlayOptionThemeTests {
    private func colors(_ json: String?) throws -> PlayMenuColors {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try Data(##"{"name":"Options","author":"Tester"}"##.utf8)
            .write(to: directory.appending(path: "theme.json"))
        if let json {
            try Data(json.utf8).write(to: directory.appending(path: "colors.json"))
        }
        return PlayMenuColors(theme: try FolderThemeResources(themeDir: directory, fullLoad: true))
    }

    private func expectAppsOwn(_ colors: PlayMenuColors) {
        #expect(rgb(colors.board) == rgb(AppColors.background1))
        #expect(colors.accent == AppColors.logoCyan)
        #expect(colors.on == AppColors.white)
        #expect(colors.text == AppColors.white)
    }

    @Test func defaultThemeIsTheAppsDarkStageWithCyan() {
        expectAppsOwn(PlayMenuColors(theme: DefaultThemeResources()))
    }

    @Test(arguments: [nil, "{}", ##"{"checkbox":"#FF00D4"}"##, ##"{"option_window_checkbox":"invalid"}"##] as [String?])
    func themeWithoutValidOptionColorsKeepsTheAppsOwn(json: String?) throws {
        expectAppsOwn(try colors(json))
    }

    @Test func explicitReadableAccentReachesTheMenu() throws {
        let colors = try colors(##"{"option_window_checkbox":"#FFA726"}"##)
        #expect(rgb(colors.accent) == rgb(Color(hex: 0xFFA726)))
        #expect(rgb(colors.on) == rgb(Color(hex: 0xFFA726)))
        #expect(rgb(colors.board) == rgb(AppColors.background1))
    }

    @Test(arguments: ["#161E2B", "#FFFFFF", "#99AABB", "#20161E2B", "#808080", "#000000"], ["#161E2B", "#FFFFFF", "#99AABB", "#414F66", "#00B8D4"])
    func everythingReadsOnAnyThemesBoardAndPlayBackground(window: String, checkbox: String) throws {
        let colors = try colors("{\"option_window\":\"\(window)\",\"option_window_checkbox\":\"\(checkbox)\"}")
        for playBackground in [0.0, 1.0] {
            let stage = [playBackground, playBackground, playBackground]
            let board = drawn(colors.board, on: drawn(colors.scrim, on: stage))
            let fill = drawn(colors.fill, on: board)
            // On a mid grey, or a board that lets the play screen through, no colour reaches the full ratio
            // over both backgrounds; the stronger extreme is kept.
            let isMidGrey = window == "#808080" || window == "#20161E2B"
            #expect(contrast(colors.text, on: board) >= (isMidGrey ? 3.5 : 4.5))
            #expect(contrast(colors.muted, on: board) >= (isMidGrey ? 3.5 : 4.5))
            #expect(contrast(colors.onFill, on: fill) >= (isMidGrey ? 3 : 4.5))
            #expect(contrast(colors.accent, on: fill) >= 3)
            let on = drawn(colors.on, on: board)
            #expect(contrast(colors.on, on: board) >= 3)
            #expect(contrast(colors.onIcon, on: on) >= 3)
        }
    }

    private func rgb(_ color: Color) -> [Double] {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        return [r, g, b, a].map { (Double($0) * 1000).rounded() / 1000 }
    }

    private func drawn(_ color: Color, on background: [Double]) -> [Double] {
        let components = rgb(color)
        return zip(components.prefix(3), background).map { $0 * components[3] + $1 * (1 - components[3]) }
    }

    /// Independent measurement of the final drawn colors, including alpha.
    private func contrast(_ color: Color, on background: [Double]) -> Double {
        func luminance(_ channels: [Double]) -> Double {
            let linear = channels.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return linear[0] * 0.2126 + linear[1] * 0.7152 + linear[2] * 0.0722
        }
        let first = luminance(drawn(color, on: background)), second = luminance(background)
        return (max(first, second) + 0.05) / (min(first, second) + 0.05)
    }
}
