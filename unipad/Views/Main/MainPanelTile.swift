import SwiftUI

/// A fact in the home screen's panel: its icon and its value, named for VoiceOver.
struct MainPanelTile: View {
    let icon: String
    let label: String
    let value: String
    var identifier: String?

    nonisolated static let height: CGFloat = 36
    /// Between tiles.
    nonisolated static let spacing: CGFloat = 8

    @ScaledMetric(relativeTo: .callout) private var height: CGFloat = MainPanelTile.height
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// One line, so tiles of the same kind stay the same height; a second line only at the largest sizes.
    private var valueLines: Int { dynamicTypeSize >= .xxLarge ? 2 : 1 }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.subheadline)
                .foregroundStyle(AppColors.textPrimary)
                .accessibilityHidden(true)
            Text(value)
                .font(.callout)
                .foregroundStyle(AppColors.white)
                .lineLimit(valueLines)
                .minimumScaleFactor(0.6)
                .accessibilityLabel(label)
                .accessibilityValue(value)
                .accessibilityIdentifier(identifier ?? "")
                // A spacer here would take another gap from the value.
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 10)
        .frame(minHeight: height, maxHeight: .infinity)
        .background(AppColors.darkSurfaceHigh, in: RoundedRectangle(cornerRadius: 8))
    }
}

/// Lays tiles out in equal columns.
struct MainPanelTiles<Content: View>: View {
    var columns = 2
    @ViewBuilder var content: Content

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: MainPanelTile.spacing), count: columns),
                  spacing: MainPanelTile.spacing) {
            content
        }
    }
}
