import SwiftUI

/// Lives only in the margin outside the pads and chains. Growing text never changes pad layout.
struct SoundPreparationStatusView: View {
    let notice: SoundPreparationNotice
    let hint: String?
    let availableWidth: CGFloat
    let availableHeight: CGFloat
    @ScaledMetric(relativeTo: .caption) private var textSize: CGFloat = 12
    @State private var headingHeight: CGFloat = 0
    @State private var hintHeight: CGFloat = 1

    private var failureCount: Int { notice.preparation.report.entries.count }
    private var hasHeading: Bool { notice.progressVisible || failureCount > 0 }
    private static let padding: CGFloat = 12
    private var contentWidth: CGFloat { max(1, availableWidth - Self.padding * 2) }
    private var failureSummary: String {
        if notice.allSoundsFailed { return String(localized: "sound_preparation_all_failed") }
        return failureCount == 1 ? String(localized: "sound_preparation_failed_one")
            : String(localized: "sound_preparation_failed \(failureCount)")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if hasHeading {
                heading
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headingHeight = $0 }
            }
            if let hint {
                if hasHeading { Rectangle().fill(.white.opacity(0.2)).frame(height: 1).accessibilityHidden(true) }
                ScrollView(.vertical) {
                    Text(hint)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { hintHeight = $0 }
                }
                .frame(height: min(hintHeight, max(0, availableHeight - headingHeight - (hasHeading ? 17 : 0) - Self.padding * 2)))
                .scrollIndicators(.hidden)
                .accessibilityIdentifier("soundPreparationHint")
            }
        }
        .font(.system(size: textSize))
        .foregroundStyle(.white)
        .frame(width: contentWidth, alignment: .leading)
        .padding(Self.padding)
        .background(Color.black.opacity(0.7))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("soundPreparationStatus")
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 8) {
            if notice.progressVisible {
                let percent = notice.preparation.percent
                ViewThatFits(in: .horizontal) {
                    if availableWidth >= 110 {
                        Text(String(localized: "sound_preparation_loading \(percent)"))
                            .fixedSize()
                    }
                    Text("\(percent)%").fixedSize()
                }
                .accessibilityLabel(Text(String(localized: "sound_preparation_loading_accessibility \(percent)")))
                .accessibilityIdentifier("soundPreparationProgress")
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.25))
                        Capsule().fill(AppColors.playAccent)
                            .frame(width: geometry.size.width * CGFloat(percent) / 100)
                    }
                }
                .frame(height: 3)
                .accessibilityHidden(true)
            }
            if failureCount > 0 {
                HStack(alignment: .top, spacing: 5) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(AppColors.red)
                        .accessibilityHidden(true)
                    Text(failureSummary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("soundPreparationFailure")
            }
        }
    }
}
