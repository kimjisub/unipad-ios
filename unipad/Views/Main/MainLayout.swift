import SwiftUI

/// Sizes of the home screen's columns, in points, for the width left inside the safe area.
struct MainLayout: Equatable {
    nonisolated static let touchSize: CGFloat = 44
    nonisolated static let playButtonSize: CGFloat = 64

    /// The panel goes under the list instead of beside it.
    let isNarrow: Bool
    let railWidth: CGFloat
    let panelWidth: CGFloat
    let padding: CGFloat

    init(width: CGFloat) {
        let isWide = width >= 1000
        isNarrow = width < 600
        railWidth = isWide ? 64 : 52
        panelWidth = isWide ? 360 : (width < 700 ? 248 : 280)
        padding = isWide ? 16 : 10
    }
}
