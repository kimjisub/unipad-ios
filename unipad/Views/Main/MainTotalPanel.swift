import SwiftUI

/// The library as a whole, shown while no pack is selected.
struct MainTotalPanel: View {
    let openCount: Int
    let unipackCount: Int?
    let unipackCapacity: String?
    let themeName: String?
    let updateAvailable: Bool
    let recentPacks: [UniPackItem]
    let isNarrow: Bool
    var onRecentPackClick: (UniPackItem) -> Void
    var onUpdateClick: () -> Void

    static var versionString: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
    }

    /// Short screens drop recent packs one at a time rather than clipping the stats, and scroll
    /// everything once even the stats do not fit.
    var body: some View {
        Group {
            if isNarrow {
                scrolling
            } else {
                ViewThatFits(in: .vertical) {
                    ForEach((0...recentPacks.count).reversed(), id: \.self) { shown in
                        content(recentPacks: Array(recentPacks.prefix(shown)))
                            .frame(maxHeight: .infinity, alignment: .top)
                    }
                    scrolling
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var scrolling: some View {
        ScrollView {
            content(recentPacks: recentPacks)
        }
    }

    private func content(recentPacks: [UniPackItem]) -> some View {
        VStack(spacing: 8) {
            heading

            if updateAvailable {
                MainUpdateRow(action: onUpdateClick)
            }

            MainPanelTiles {
                MainPanelTile(icon: "rectangle.stack", label: String(localized: "MTP_count"),
                              value: unipackCount.map(String.init) ?? "-")
                MainPanelTile(icon: "internaldrive", label: String(localized: "MTP_size"),
                              value: unipackCapacity.map { "\($0) MB" } ?? "-")
                MainPanelTile(icon: "play", label: String(localized: "MPT_playCount"),
                              value: "\(openCount)", identifier: "main.total.playCount")
                if let themeName {
                    MainPanelTile(icon: "paintpalette", label: String(localized: "MPT_theme"), value: themeName)
                }
            }

            if !recentPacks.isEmpty {
                MainRecentPacksSection(items: recentPacks, onSelect: onRecentPackClick)
            }
        }
        .padding(14)
    }

    @ViewBuilder
    private var heading: some View {
        let logo = Image("UniPadIconTextIntro")
            .resizable()
            .aspectRatio(contentMode: .fit)
            .frame(height: isNarrow ? 24 : 34)
            .accessibilityHidden(true)
        let version = Text(Self.versionString)
            .font(.caption)
            .foregroundStyle(AppColors.textPrimary)
        if isNarrow {
            HStack(spacing: 12) {
                logo
                version
                Spacer(minLength: 0)
            }
        } else {
            VStack(spacing: 4) {
                logo
                version
            }
        }
    }
}

struct MainUpdateRow: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.up.circle")
                    .accessibilityHidden(true)
                Text(String(localized: "update_available"))
                    .accessibilityIdentifier("main.updateAvailable")
                Spacer(minLength: 0)
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(AppColors.onLogoOrange)
            .padding(.horizontal, 12)
            .frame(minHeight: MainLayout.touchSize)
            .background(AppColors.logoOrange, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
