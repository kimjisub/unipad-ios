import SwiftUI

/// The selected pack: what it is, and the one button that plays it.
struct MainPackPanel: View {
    let item: UniPackItem
    let isNarrow: Bool
    var onBookmarkToggle: () -> Void
    var onDelete: () -> Void
    var onYouTube: () -> Void
    var onWebsite: (() -> Void)?
    var onPlay: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var hasMoreBelow = false

    private var unipack: UniPack { item.unipack }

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
        return String(format: "%.1f MB", Double(bytes) / 1_048_576.0)
    }

    var body: some View {
        if isNarrow {
            narrowBody
        } else {
            wideBody
        }
    }

    private var wideBody: some View {
        VStack(spacing: 0) {
            details {
                heading(titleLines: 2)
                features
                MainPanelTiles { facts }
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
    private var narrowBody: some View {
        HStack(alignment: .bottom, spacing: 0) {
            details {
                heading(titleLines: 1)
                MainPanelTiles(columns: dynamicTypeSize >= .xxLarge ? 2 : 3) { facts }
            }
            VStack {
                moreMenu
                Spacer(minLength: 0)
                playButton
            }
            .padding(EdgeInsets(top: 4, leading: 0, bottom: 12, trailing: 12))
        }
    }

    private static let detailsBottomPadding: CGFloat = 16

    /// Scrolls only when it does not fit. A row can end exactly at the faded edge, so an arrow says
    /// that more follows.
    private func details<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                content()
            }
            .padding(EdgeInsets(top: 12, leading: 14, bottom: Self.detailsBottomPadding, trailing: 14))
            .onGeometryChange(for: Bool.self) { proxy in
                guard let visible = proxy.bounds(of: .scrollView) else { return false }
                return visible.maxY < proxy.size.height - Self.detailsBottomPadding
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

    @ViewBuilder
    private var facts: some View {
        MainPanelTile(icon: "square.grid.3x3", label: String(localized: "MPP_padSize"),
                      value: "\(unipack.buttonX) × \(unipack.buttonY)")
        MainPanelTile(icon: "link", label: String(localized: "MPP_chain"), value: "\(unipack.chain)")
        MainPanelTile(icon: "music.note", label: String(localized: "MPP_soundFiles"),
                      value: unipack.detailLoaded ? "\(unipack.soundCount)" : String(localized: "measuring"))
        MainPanelTile(icon: "lightbulb", label: String(localized: "MPP_ledEvents"),
                      value: unipack.detailLoaded ? "\(unipack.ledTableCount)" : String(localized: "measuring"))
        MainPanelTile(icon: "play", label: String(localized: "MPP_playCount"),
                      value: "\(item.openCount)", identifier: "main.pack.playCount")
        MainPanelTile(icon: "clock.arrow.circlepath", label: String(localized: "MPP_lastPlayed"),
                      value: formatDate(item.lastOpenedAt), identifier: "main.pack.lastPlayed")
        if let fileSizeString {
            MainPanelTile(icon: "internaldrive", label: String(localized: "MPP_fileSize"), value: fileSizeString)
        }
        MainPanelTile(icon: "arrow.down.to.line", label: String(localized: "MPP_downloadedDate"),
                      value: formatDate(item.createdAt))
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
