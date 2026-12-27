import SwiftUI
import UIKit

/// The play menu's colours: the app's dark stage with its cyan and white. A theme that sets
/// `option_window` replaces the board and what is written on it follows, kept readable;
/// `option_window_checkbox` takes the place of the cyan and of the white of a switch that is on.
struct PlayMenuColors {
    let board: Color
    /// Under a theme's slightly translucent board, so a bright play screen does not show through it.
    let scrim: Color
    let text: Color
    let muted: Color
    /// Marks the chosen mode.
    let accent: Color
    /// Under the chosen mode and the switches that are off.
    let fill: Color
    let onFill: Color
    let onFillMuted: Color
    /// A switch that is on, with `onIcon` on it.
    let on: Color
    let onIcon: Color

    private static let themeBoardOpacity = 0.94
    private static let scrimOpacity = 0.5
    private static let fillOpacity = 0.08
    private static let mutedOpacity = 0.65
    // WCAG AA: body text, and icons and marks that stand for a control.
    private static let textContrast = 4.5
    private static let markContrast = 3.0

    init(theme: ThemeResourcesProtocol) {
        let window = RGBA(theme.optionWindowColor)
        guard window != RGBA(AppColors.optionWindow) else {
            board = AppColors.background1
            scrim = .clear
            text = AppColors.white
            muted = AppColors.textPrimary
            fill = AppColors.darkSurfaceHigh
            onFill = AppColors.white
            onFillMuted = AppColors.textPrimary
            guard let custom = theme.optionWindowCheckboxColor else {
                accent = AppColors.logoCyan
                on = AppColors.white
                onIcon = AppColors.background1
                return
            }
            accent = Self.readable(RGBA(custom), on: [RGBA(fill)], minimum: Self.markContrast).color
            let on = Self.readable(RGBA(custom), on: [RGBA(board)], minimum: Self.markContrast)
            self.on = on.color
            onIcon = Self.content(on: on.over(RGBA(board))).color
            return
        }
        let board = window.multiplyingAlpha(Self.themeBoardOpacity)
        let backdrops = [RGBA.black, .white].map { board.over(RGBA.black.withAlpha(Self.scrimOpacity).over($0)) }
        // One direction for the whole menu, so it never mixes dark and light text.
        let extreme = Self.stronger(on: backdrops)
        let fill = extreme.withAlpha(Self.fillOpacity)
        let fills = backdrops.map { fill.over($0) }
        func shade(_ color: RGBA, on backgrounds: [RGBA]) -> Color {
            Self.readable(color, on: backgrounds, minimum: Self.textContrast, towards: extreme).color
        }
        let start = extreme == .white ? RGBA.white : RGBA(AppColors.background1)
        self.board = board.color
        scrim = .black.opacity(Self.scrimOpacity)
        text = shade(start, on: backdrops)
        muted = shade(start.withAlpha(Self.mutedOpacity), on: backdrops)
        self.fill = fill.color
        onFill = shade(start, on: fills)
        onFillMuted = shade(start.withAlpha(Self.mutedOpacity), on: fills)
        let custom = theme.optionWindowCheckboxColor.map(RGBA.init)
        accent = Self.readable(custom ?? RGBA(AppColors.logoCyan), on: fills, minimum: Self.markContrast).color
        let on = custom.map { Self.readable($0, on: backdrops, minimum: Self.markContrast) } ?? RGBA(text)
        self.on = on.color
        onIcon = Self.content(on: on.over(backdrops[0])).color
    }

    // MARK: - Contrast

    private static func worst(_ color: RGBA, on backgrounds: [RGBA]) -> Double {
        backgrounds.map { color.over($0).contrast(with: $0) }.min() ?? 1
    }

    private static func stronger(on backgrounds: [RGBA]) -> RGBA {
        worst(.black, on: backgrounds) >= worst(.white, on: backgrounds) ? .black : .white
    }

    private static func content(on background: RGBA) -> RGBA {
        let dark = RGBA(AppColors.background1)
        return dark.contrast(with: background) >= RGBA.white.contrast(with: background) ? dark : .white
    }

    /// Keeps `color` when it already reads on every background; otherwise moves it towards black or
    /// white only as far as needed, as on Android.
    private static func readable(_ color: RGBA, on backgrounds: [RGBA], minimum: Double, towards: RGBA? = nil) -> RGBA {
        guard worst(color, on: backgrounds) < minimum else { return color }
        let target = towards ?? stronger(on: backgrounds)
        let drawn = color.over(backgrounds[0])
        for step in 1...50 {
            let candidate = drawn.mixed(with: target, by: Double(step) / 50)
            if worst(candidate, on: backgrounds) >= minimum { return candidate }
        }
        // Extremely translucent or middle-gray panels may have no color meeting the requested ratio on
        // both backdrops; keep the stronger extreme.
        return target
    }

    private struct RGBA: Equatable {
        var red: Double
        var green: Double
        var blue: Double
        var alpha: Double = 1

        static let black = RGBA(red: 0, green: 0, blue: 0)
        static let white = RGBA(red: 1, green: 1, blue: 1)

        init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
            self.red = red
            self.green = green
            self.blue = blue
            self.alpha = alpha
        }

        init(_ color: Color) {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
            self.init(red: Double(r), green: Double(g), blue: Double(b), alpha: Double(a))
        }

        var color: Color { Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha) }

        func withAlpha(_ alpha: Double) -> RGBA { RGBA(red: red, green: green, blue: blue, alpha: alpha) }
        func multiplyingAlpha(_ factor: Double) -> RGBA { withAlpha(alpha * factor) }

        /// Over an opaque background.
        func over(_ background: RGBA) -> RGBA { background.mixed(with: withAlpha(1), by: alpha) }

        func mixed(with other: RGBA, by amount: Double) -> RGBA {
            RGBA(red: red + (other.red - red) * amount, green: green + (other.green - green) * amount,
                 blue: blue + (other.blue - blue) * amount)
        }

        private var luminance: Double {
            func linear(_ channel: Double) -> Double {
                channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
            }
            return linear(red) * 0.2126 + linear(green) * 0.7152 + linear(blue) * 0.0722
        }

        func contrast(with other: RGBA) -> Double {
            (max(luminance, other.luminance) + 0.05) / (min(luminance, other.luminance) + 0.05)
        }
    }
}
