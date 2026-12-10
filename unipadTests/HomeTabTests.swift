import Foundation
import Testing
@testable import unipad

/// The rail's tabs: one is shown at a time, pressing it again takes it back to its start, and the
/// device screen opens inside the settings tab from home but over play.
@MainActor
struct HomeTabTests {
    @Test func homeStartsOnTheLibraryWithTheListInView() {
        let router = AppRouter()
        #expect(router.homeTab == .library)
        #expect(router.isHomeListInView)
    }

    @Test func anotherTabTakesTheListOutOfView() {
        let router = AppRouter()
        router.selectHomeTab(.store)
        #expect(router.homeTab == .store)
        #expect(router.previousHomeTab == .library)
        #expect(!router.isHomeListInView)

        router.selectHomeTab(.library)
        #expect(router.isHomeListInView)
    }

    @Test func pressingTheShownTabAgainAsksForTheTop() {
        let router = AppRouter()
        router.selectHomeTab(.store)
        router.selectHomeTab(.store)
        router.selectHomeTab(.store)
        #expect(router.homeTabReselections[.store] == 2)
        #expect(router.homeTab == .store)
    }

    @Test func pressingSettingsAgainClosesTheScreenOpenInIt() {
        let router = AppRouter()
        router.selectHomeTab(.settings)
        router.openSettingsScreen(.theme)
        router.selectHomeTab(.library)
        router.selectHomeTab(.settings)
        #expect(router.settingsScreen == .theme, "leaving the tab forgot the screen open in it")

        router.selectHomeTab(.settings)
        #expect(router.settingsScreen == nil)
        #expect(router.homeTabReselections[.settings] == nil, "closing the screen also asked for the top")
    }

    @Test func deviceScreenFromHomeOpensInTheSettingsTab() {
        let router = AppRouter()
        router.settingsCategory = .info
        router.navigateToMidiSelectIfNeeded()
        #expect(router.homeTab == .settings)
        #expect(router.settingsScreen == .midiSelect)
        #expect(router.settingsCategory == .device, "closing it would not come back to the device items")
        #expect(router.isShowingMidiSelect)
        #expect(router.routeStack.isEmpty)

        router.navigateToMidiSelectIfNeeded()
        #expect(router.settingsScreen == .midiSelect, "asking again closed it")
    }

    @Test func deviceScreenOverPlayOpensOnTop() {
        let router = AppRouter()
        router.navigate(to: .play(packPath: "test"))
        router.navigateToMidiSelectIfNeeded()
        #expect(router.currentRoute == .midiSelect)
        #expect(router.homeTab == .library)
        #expect(router.settingsScreen == nil)
    }
}
