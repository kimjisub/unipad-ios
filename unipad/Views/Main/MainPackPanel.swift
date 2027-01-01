import SwiftUI

/// The panel under the list: the columns its tiles take and the height it gets. Neither depends on the
/// pack, so choosing another one moves nothing.
nonisolated struct NarrowPackPanelLayout: Equatable {
    let columns: Int
    let height: CGFloat

    /// Room for the icon and a short value such as "8 × 8" at full size.
    private static let minimumTileWidth: CGFloat = 96

    /// - Parameters:
    ///   - panelWidth: the width of the whole panel.
    ///   - screenHeight: what the list and the panel share.
    ///   - textScale: how much larger text is than at the default size.
    init(panelWidth: CGFloat, screenHeight: CGFloat, textScale: CGFloat, hasLargeText: Bool) {
        let spacing = MainPanelTile.spacing
        let padding = MainPackPanel.detailsPadding
        let tilesWidth = panelWidth - padding.leading - padding.trailing
            - MainLayout.playButtonSize - MainPackPanel.cornerPadding
        let third = (tilesWidth - spacing * 2) / 3
        columns = !hasLargeText && third >= Self.minimumTileWidth * textScale ? 3 : 2

        // A pack has at most five short facts, and its date has a row of its own.
        let rows = CGFloat((5 + columns - 1) / columns + 1)
        let heading = 40 * textScale
        let tiles = rows * MainPanelTile.height * textScale + (rows - 1) * spacing
        let everything = padding.top + heading + MainPackPanel.detailsSpacing + tiles + padding.bottom
        // A tall window shows every fact. A short one keeps the list its room, and the facts scroll.
        height = min(max(150 * textScale, min(everything, screenHeight / 3)), screenHeight / 2)
    }
}

/// The selected pack: what it is, and the one button that plays it.
struct MainPackPanel: View {
    let item: UniPackItem
    /// Set when the panel is under the list instead of beside it.
    let narrowLayout: NarrowPackPanelLayout?
    var onBookmarkToggle: () -> Void
    var onDelete: () -> Void
    var onMoveToFolder: () -> Void
    var onChoosePacks: () -> Void
    var onYouTube: () -> Void
    var onWebsite: (() -> Void)?
    var onPlay: () -> Void

    @State private var hasMoreBelow = false

    private var unipack: UniPack { item.unipack }
    private var isNarrow: Bool { narrowLayout != nil }

    /// Today and yesterday by name, other days by date: the tiles are small.
    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .none
        f.doesRelativeDateFormatting = true
        return f
    }()

    private func formatDate(_ date: Date?) -> String {
        guard let date else { return "-" }
        return Self.dateFormatter.string(from: date)
    }

    private var fileSizeString: String? {
        let bytes = unipack.getByteSize()
        guard bytes > 0 else { return nil }
        return FileManagerExtensions.byteToShortSize(bytes)
    }

    /// The facts the panel shows, at most six, in order.
    nonisolated enum Fact: Equatable {
        case padSize, chain, sounds, leds, playCount, lastPlayed, fileSize, downloaded

        var isDate: Bool { self == .lastPlayed || self == .downloaded }
    }

    /// A pack that was played shows how often and when; one that never was shows its size and when it arrived
    /// in those places instead, so no tile reads 0 or a dash. LED events show only for a pack that has LEDs.
    nonisolated static func facts(openCount: Int64, lastOpenedAt: Date?, hasLed: Bool,
                                  hasFileSize: Bool, createdAt: Date?) -> [Fact] {
        var facts: [Fact] = [.padSize, .chain, .sounds]
        if hasLed { facts.append(.leds) }
        if openCount > 0 {
            facts.append(.playCount)
            if lastOpenedAt != nil { facts.append(.lastPlayed) } else if hasFileSize { facts.append(.fileSize) }
        } else {
            if hasFileSize { facts.append(.fileSize) }
            if createdAt != nil { facts.append(.downloaded) }
        }
        return facts
    }

    var body: some View {
        if let narrowLayout {
            narrowBody(columns: narrowLayout.columns)
        } else {
            wideBody
        }
    }

    private var wideBody: some View {
        VStack(spacing: 0) {
            details {
                heading(titleLines: 2)
                features
                MainPanelTiles { tiles(shownFacts) }
            }

            HStack(spacing: 8) {
                bookmarkButton
                youTubeButton
                Spacer(minLength: 0)
                playButton
            }
            .padding(EdgeInsets(top: 8, leading: 8, bottom: 14, trailing: 14))
        }
        .overlay(alignment: .topTrailing) { moreMenu.padding(4) }
    }

    /// Under the list: the bookmark and YouTube move into the menu, and play stays in the corner.
    private func narrowBody(columns: Int) -> some View {
        let facts = shownFacts
        return HStack(alignment: .bottom, spacing: 0) {
            details {
                heading(titleLines: 1)
                VStack(spacing: MainPanelTile.spacing) {
                    MainPanelTiles(columns: columns) { tiles(facts.filter { !$0.isDate }) }
                    // A full date is longer than a column here, so it takes the whole row.
                    tiles(facts.filter(\.isDate))
                }
            }
            VStack {
                moreMenu
                Spacer(minLength: 0)
                playButton
            }
            .padding(EdgeInsets(top: 4, leading: 0, bottom: Self.cornerPadding, trailing: Self.cornerPadding))
        }
    }

    nonisolated static let detailsPadding = EdgeInsets(top: 12, leading: 14, bottom: 16, trailing: 14)
    nonisolated static let detailsSpacing: CGFloat = 10
    /// From the play button to the panel's edges when the panel is narrow.
    nonisolated static let cornerPadding: CGFloat = 12

    /// Scrolls only when it does not fit. A row can end exactly at the faded edge, so an arrow says
    /// that more follows.
    private func details<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Self.detailsSpacing) {
                content()
            }
            .padding(Self.detailsPadding)
            .onGeometryChange(for: Bool.self) { proxy in
                guard let visible = proxy.bounds(of: .scrollView) else { return false }
                return visible.maxY < proxy.size.height - Self.detailsPadding.bottom
            } action: { hasMoreBelow = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .overlay(alignment: .bottom) {
            LinearGradient(colors: [AppColors.darkSurface.opacity(0), AppColors.darkSurface],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: 16)
                .overlay {
                    if hasMoreBelow {
                        Image(systemName: "chevron.compact.down")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(AppColors.textPrimary)
                            .accessibilityHidden(true)
                    }
                }
                .allowsHitTesting(false)
        }
        .accessibilityIdentifier("main.pack.details")
    }

    private func heading(titleLines: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(unipack.displayTitle)
                .font(.headline)
                .foregroundStyle(AppColors.white)
                .lineLimit(titleLines)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("main.pack.title")
            Text(unipack.producerName)
                .font(.footnote)
                .foregroundStyle(AppColors.textPrimary)
                .lineLimit(1)
        }
        // Clear of the menu in the corner.
        .padding(.trailing, isNarrow ? 0 : 36)
    }

    @ViewBuilder
    private var features: some View {
        if unipack.keyLedExist || unipack.autoPlayExist {
            HStack(spacing: 12) {
                if unipack.keyLedExist {
                    feature("lightbulb", String(localized: "led"))
                }
                if unipack.autoPlayExist {
                    feature("livephoto.play", String(localized: "autoPlay"))
                }
            }
        }
    }

    private func feature(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .accessibilityHidden(true)
            Text(text)
                .lineLimit(1)
        }
        .font(.caption)
        .foregroundStyle(AppColors.textPrimary)
    }

    private var shownFacts: [Fact] {
        Self.facts(openCount: item.openCount, lastOpenedAt: item.lastOpenedAt,
                   hasLed: unipack.keyLedExist, hasFileSize: fileSizeString != nil,
                   createdAt: item.createdAt)
    }

    private func tiles(_ facts: [Fact]) -> some View {
        ForEach(facts, id: \.self) { tile($0) }
    }

    @ViewBuilder
    private func tile(_ fact: Fact) -> some View {
        switch fact {
        case .padSize:
            MainPanelTile(icon: "square.grid.3x3", label: String(localized: "MPP_padSize"),
                          value: "\(unipack.buttonX) × \(unipack.buttonY)", identifier: "main.pack.padSize")
        case .chain:
            MainPanelTile(icon: "link", label: String(localized: "MPP_chain"), value: "\(unipack.chain)")
        case .sounds:
            MainPanelTile(icon: "music.note", label: String(localized: "MPP_soundFiles"),
                          value: unipack.detailLoaded ? "\(unipack.soundCount)" : String(localized: "measuring"))
        case .leds:
            MainPanelTile(icon: "lightbulb", label: String(localized: "MPP_ledEvents"),
                          value: unipack.detailLoaded ? "\(unipack.ledTableCount)" : String(localized: "measuring"))
        case .playCount:
            MainPanelTile(icon: "play", label: String(localized: "MPP_playCount"),
                          value: "\(item.openCount)", identifier: "main.pack.playCount")
        case .lastPlayed:
            MainPanelTile(icon: "clock.arrow.circlepath", label: String(localized: "MPP_lastPlayed"),
                          value: formatDate(item.lastOpenedAt), identifier: "main.pack.lastPlayed")
        case .fileSize:
            MainPanelTile(icon: "internaldrive", label: String(localized: "MPP_fileSize"),
                          value: fileSizeString ?? "", identifier: "main.pack.fileSize")
        case .downloaded:
            MainPanelTile(icon: "arrow.down.to.line", label: String(localized: "MPP_downloadedDate"),
                          value: formatDate(item.createdAt), identifier: "main.pack.downloaded")
        }
    }

    // MARK: - Actions

    private var bookmarkIcon: String { item.isBookmarked ? "bookmark.fill" : "bookmark" }
    private var bookmarkLabel: String {
        String(localized: item.isBookmarked ? "remove_bookmark" : "add_bookmark")
    }

    private var bookmarkButton: some View {
        iconButton(bookmarkIcon, bookmarkLabel, action: onBookmarkToggle)
    }

    private var youTubeButton: some View {
        iconButton("play.rectangle", "YouTube", action: onYouTube)
    }

    private func iconButton(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 20))
                .foregroundStyle(AppColors.white)
                .frame(width: MainLayout.touchSize, height: MainLayout.touchSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(icon)
    }

    private var moreMenu: some View {
        Menu {
            if isNarrow {
                Button(action: onBookmarkToggle) {
                    Label(bookmarkLabel, systemImage: bookmarkIcon)
                }
                Button(action: onYouTube) {
                    Label("YouTube", systemImage: "play.rectangle")
                }
            }
            Button(action: onMoveToFolder) {
                Label(String(localized: "folder_move"), systemImage: "folder")
            }
            .accessibilityIdentifier("main.pack.move")
            Button(action: onChoosePacks) {
                Label(String(localized: "folder_choose"), systemImage: "checkmark.square")
            }
            // The symbol is "selected" by itself. Hiding it instead takes the whole item out of the menu.
            .accessibilityRemoveTraits(.isSelected)
            .accessibilityIdentifier("main.pack.choose")
            if let onWebsite {
                Button(action: onWebsite) {
                    Label(String(localized: "website"), systemImage: "globe")
                }
                .accessibilityIdentifier("main.pack.website")
            }
            Button(role: .destructive, action: onDelete) {
                Label(String(localized: "delete"), systemImage: "trash")
            }
            .accessibilityIdentifier("trash")
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 20))
                .foregroundStyle(AppColors.white)
                // The details scroll under it.
                .padding(4)
                .background(AppColors.darkSurface, in: Circle())
                .frame(width: MainLayout.touchSize, height: MainLayout.touchSize)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(String(localized: "main_more"))
        .accessibilityIdentifier("main.pack.more")
    }

    private var playButton: some View {
        Button(action: onPlay) {
            Image(systemName: "play.fill")
                .font(.system(size: 26))
                .foregroundStyle(AppColors.onLogoOrange)
                // The triangle's weight sits left of its box.
                .offset(x: 2)
                .frame(width: MainLayout.playButtonSize, height: MainLayout.playButtonSize)
                .background(AppColors.logoOrange, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "unipack_play"))
        .accessibilityValue(unipack.displayTitle)
        .accessibilityIdentifier("main.pack.play")
    }
}
