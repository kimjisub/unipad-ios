import SwiftUI

/// A fact in the home screen's panel: its icon and its value, named for VoiceOver.
struct MainPanelTile: View {
    let icon: String
    let label: String
    let value: String
    var identifier: String?

    @ScaledMetric(relativeTo: .callout) private var height: CGFloat = 36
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
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(minHeight: height, maxHeight: .infinity)
        .background(AppColors.darkSurfaceHigh, in: RoundedRectangle(cornerRadius: 8))
    }
}

/// Lays tiles out in equal columns.
struct MainPanelTiles<Content: View>: View {
    var columns = 2
    /// Below this width a tile squeezes its value, so a column is dropped, down to two.
    var minimumTileWidth: CGFloat?
    @ViewBuilder var content: Content

    @State private var width: CGFloat?

    nonisolated private static var spacing: CGFloat { 8 }

    nonisolated static func columns(_ preferred: Int, width: CGFloat?, minimumTileWidth: CGFloat?) -> Int {
        guard let width, let minimumTileWidth else { return preferred }
        var count = preferred
        while count > 2 && (width - spacing * CGFloat(count - 1)) / CGFloat(count) < minimumTileWidth {
            count -= 1
        }
        return count
    }

    var body: some View {
        let count = Self.columns(columns, width: width, minimumTileWidth: minimumTileWidth)
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Self.spacing), count: count),
                  spacing: Self.spacing) {
            content
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}
