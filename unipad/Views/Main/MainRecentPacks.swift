import SwiftUI

/// Packs the user has played on this device, newest first. Only packs with a recorded
/// play and no load error qualify, so a library that was never played shows nothing.
enum MainRecentPacks {
    static let maxCount = 3

    static func select(from items: [UniPackItem], limit: Int = maxCount) -> [UniPackItem] {
        let played = items.compactMap { item -> (UniPackItem, Date)? in
            guard !item.unipack.criticalError, let lastOpenedAt = item.lastOpenedAt else { return nil }
            return (item, lastOpenedAt)
        }
        return played
            .sorted { $0.1 > $1.1 }
            .prefix(max(limit, 0))
            .map(\.0)
    }
}

struct MainRecentPacksSection: View {
    let items: [UniPackItem]
    var onSelect: (UniPackItem) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(String(localized: "MPP_lastPlayed"))
                .font(.caption)
                .foregroundStyle(AppColors.textPrimary)
                .accessibilityAddTraits(.isHeader)

            ForEach(items) { item in
                Button {
                    onSelect(item)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.footnote)
                            .foregroundStyle(AppColors.textPrimary)
                            .accessibilityHidden(true)
                        Text(item.unipack.displayTitle)
                            .font(.footnote)
                            .foregroundStyle(AppColors.white)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: MainLayout.touchSize)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel([item.unipack.displayTitle, item.unipack.producerName].filter { !$0.isEmpty }.joined(separator: ", "))
                .accessibilityIdentifier("main.recentPack")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
