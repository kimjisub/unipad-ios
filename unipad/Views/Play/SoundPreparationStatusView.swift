import SwiftUI

/// Lives only in the margin outside the pads and chains: a percentage over a bar while sounds load,
/// and one icon once a sound failed or playback stopped. The words are for VoiceOver only; the
/// failure details are in the play menu.
struct SoundPreparationStatusView: View {
    let notice: SoundPreparationNotice
    /// Why playback stopped, when it did; shown as the failure icon.
    let stopReason: String?
    let availableWidth: CGFloat
    @ScaledMetric(relativeTo: .caption) private var textSize: CGFloat = 12

    private var failureCount: Int { notice.preparation.report.entries.count }
    private var showsFailure: Bool { failureCount > 0 || stopReason != nil }
    private static let padding: CGFloat = 8
    /// Wide enough for "100%" and the icon at the largest allowed text size.
    private static let contentMaximumWidth: CGFloat = 96
    private var contentWidth: CGFloat { max(1, min(Self.contentMaximumWidth, availableWidth - Self.padding * 2)) }
    private var failureDescription: String {
        var parts: [String] = []
        if let stopReason { parts.append(stopReason) }
        if notice.allSoundsFailed {
            parts.append(String(localized: "sound_preparation_all_failed"))
        } else if failureCount > 0 {
            parts.append(failureCount == 1 ? String(localized: "sound_preparation_failed_one")
                         : String(localized: "sound_preparation_failed \(failureCount)"))
        }
        return parts.joined(separator: "\n")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if notice.progressVisible {
                let percent = notice.preparation.percent
                HStack(spacing: 6) {
                    Text("\(percent)%")
                        .monospacedDigit()
                        .fixedSize()
                        .accessibilityLabel(Text(String(localized: "sound_preparation_loading_accessibility \(percent)")))
                        .accessibilityIdentifier("soundPreparationProgress")
                    Spacer(minLength: 0)
                    if showsFailure { failureIcon }
                }
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.25))
                        Capsule().fill(AppColors.playAccent)
                            .frame(width: geometry.size.width * CGFloat(percent) / 100)
                    }
                }
                .frame(width: contentWidth, height: 3)
                .accessibilityHidden(true)
            } else if showsFailure {
                failureIcon
            }
        }
        .font(.system(size: textSize))
        .foregroundStyle(.white)
        .frame(maxWidth: notice.progressVisible ? contentWidth : nil, alignment: .leading)
        .padding(Self.padding)
        .background(Color.black.opacity(0.7))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("soundPreparationStatus")
    }

    private var failureIcon: some View {
        Image(systemName: "exclamationmark.circle.fill")
            .foregroundStyle(AppColors.red)
            .accessibilityLabel(Text(failureDescription))
            .accessibilityIdentifier("soundPreparationFailure")
    }
}
