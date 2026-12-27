import CoreGraphics
import Testing
@testable import unipad

/// The numbers are the ones a resized iPad window reports on iPadOS 27: the controls' corner
/// ends 66pt from the window's leading edge, and the rail beside the screens inside the settings
/// tab is 52pt wide.
struct WindowControlsCornerTests {
    @Test func headerAtTheWindowEdgeBordersTheControls() {
        #expect(BorderedCorner(width: 54, leading: 12).bordersControls)
    }

    /// The header of a screen inside the settings tab starts 64pt in, so only the controls'
    /// last 2pt reach it, and the controls still take touches past them.
    @Test(arguments: [2, 0.5, 18] as [CGFloat])
    func headerBesideTheRailBordersTheControls(width: CGFloat) {
        #expect(BorderedCorner(width: width, leading: 64).bordersControls)
    }

    /// A window without controls reports only its rounded corner, a few points wide.
    @Test(arguments: [3, 6, 19] as [CGFloat])
    func roundedCornerIsNotTheControls(width: CGFloat) {
        #expect(!BorderedCorner(width: width, leading: 0).bordersControls)
    }

    @Test func headerPastTheCornerBordersNothing() {
        #expect(!BorderedCorner(width: 0, leading: 64).bordersControls)
        #expect(!BorderedCorner().bordersControls)
    }
}
