import SwiftUI

/// One pack in the home list. Choosing it is all the row does; the panel has the play button.
struct MainPackRow: View {
    let title: String
    let subtitle: String
    let hasLed: Bool
    let hasAutoPlay: Bool
    let isBookmarked: Bool
    let isSelected: Bool
    let hasError: Bool
    var isListening = false
    var onTap: () -> Void
    var onPreview: () -> Void = {}

    @ScaledMetric(relativeTo: .subheadline) private var height: CGFloat = 56

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        if hasError {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(AppColors.red)
                        }
                        if isBookmarked {
                            Image(systemName: "bookmark.fill")
                                .font(.caption)
                                .foregroundStyle(AppColors.textPrimary)
                        }
                        Text(title)
                            .font(.subheadline)
                            .foregroundStyle(hasError ? AppColors.red : AppColors.white)
                    }
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(AppColors.textPrimary)
                }
                .lineLimit(1)

                Spacer(minLength: 6)

                // Each feature keeps its own place, so a missing one leaves a gap rather than a shift.
                featureIcon("lightbulb", isShown: hasLed)
                featureIcon("livephoto.play", isShown: hasAutoPlay && !showsPreview)
            }
            .padding(.leading, 14)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(isSelected ? AppColors.darkSurfaceHigh : .clear, in: RoundedRectangle(cornerRadius: 8))
            .overlay(alignment: .leading) {
                if isSelected {
                    Capsule()
                        .fill(AppColors.logoCyan)
                        .frame(width: 4, height: 30)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        // Beside the row's button, not inside it, so each can be pressed and read on its own.
        .overlay(alignment: .trailing) {
            if showsPreview { previewButton }
        }
    }

    /// The chosen pack's autoplay mark is the button for its preview.
    private var showsPreview: Bool { isSelected && hasAutoPlay }

    private var previewButton: some View {
        Button(action: onPreview) {
            Image(systemName: isListening ? "waveform" : "livephoto.play")
                .font(.system(size: 18))
                .foregroundStyle(isListening ? AppColors.background1 : AppColors.white)
                .frame(width: 34, height: 34)
                .background(isListening ? AppColors.logoCyan : AppColors.background2, in: Circle())
                .frame(width: MainLayout.touchSize, height: MainLayout.touchSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: isListening ? "main_preview_stop" : "main_preview_play"))
        .accessibilityIdentifier("main.pack.preview")
    }

    private var accessibilityText: String {
        var parts = [title, subtitle]
        if isBookmarked { parts.append(String(localized: "add_bookmark")) }
        if hasLed { parts.append(String(localized: "led")) }
        if hasAutoPlay { parts.append(String(localized: "autoPlay")) }
        return parts.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    private func featureIcon(_ name: String, isShown: Bool) -> some View {
        Image(systemName: name)
            .font(.system(size: 18))
            .foregroundStyle(AppColors.textPrimary)
            .opacity(isShown ? 1 : 0)
            .frame(width: MainLayout.touchSize, height: MainLayout.touchSize)
            .accessibilityHidden(true)
    }
}
