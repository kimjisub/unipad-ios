import SwiftUI

/// A fact in the home screen's panel: its icon and its value, named for VoiceOver.
struct MainPanelTile: View {
    let icon: String
    let label: String
    let value: String
    var identifier: String?

    @ScaledMetric(relativeTo: .callout) private var height: CGFloat = 36

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.subheadline)
                .foregroundStyle(AppColors.textPrimary)
                .accessibilityHidden(true)
            Text(value)
                .font(.callout)
                .foregroundStyle(AppColors.white)
                .lineLimit(2)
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
    @ViewBuilder var content: Content

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 8) {
            content
        }
    }
}
