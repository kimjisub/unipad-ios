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
    /// Only library rows opt in; store rows have no local pack to preview.
    var canPreview = false
    var isListening = false
    /// A store download's state, read before the subtitle.
    var status: Status?
    /// How far a running download is, from 0 to 1, drawn as a line under the row; nil while it is
    /// not known, when the line moves instead.
    var progress: Double?
    var onTap: () -> Void
    var onPreview: () -> Void = {}

    enum Status: Equatable {
        case downloaded
        case progress(String)
        case failed

        var text: String {
            switch self {
            case .downloaded: String(localized: "downloaded")
            case .progress(let text): text
            case .failed: String(localized: "failed")
            }
        }

        var icon: String {
            switch self {
            case .downloaded: "checkmark.circle"
            case .progress: "arrow.down"
            case .failed: "exclamationmark.circle"
            }
        }
    }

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
                    HStack(spacing: 4) {
                        if let status {
                            Image(systemName: status.icon)
                                .accessibilityHidden(true)
                            Text(status.text)
                                .monospacedDigit()
                                .layoutPriority(1)
                            Text(verbatim: "·")
                                .accessibilityHidden(true)
                        }
                        Text(subtitle)
                            .foregroundStyle(AppColors.textPrimary)
                    }
                    .font(.caption)
                    .foregroundStyle(statusColor)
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
            .overlay(alignment: .bottomLeading) {
                if case .progress = status {
                    GeometryReader { proxy in
                        if let progress {
                            Capsule()
                                .fill(AppColors.logoCyan)
                                .frame(width: max(proxy.size.width * progress, 4), height: 2)
                                .animation(.easeInOut(duration: 0.3), value: progress)
                        } else {
                            MovingLine(width: proxy.size.width)
                        }
                    }
                    .frame(height: 2)
                    .padding(.horizontal, 14)
                    .accessibilityHidden(true)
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
    private var showsPreview: Bool { isSelected && hasAutoPlay && canPreview }

    private var previewButton: some View {
        Button(action: onPreview) {
            Image(systemName: isListening ? "waveform" : "livephoto.play")
                .font(.system(size: 18))
                // No fill: the row's bar is its one cyan mark and play stays the brightest thing.
                .foregroundStyle(isListening ? AppColors.white : AppColors.textPrimary)
                .frame(width: MainLayout.touchSize, height: MainLayout.touchSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: isListening ? "main_preview_stop" : "main_preview_play"))
        .accessibilityIdentifier("main.pack.preview")
    }

    private var statusColor: Color {
        switch status {
        case .failed: AppColors.red
        case .downloaded: AppColors.white
        case .progress: AppColors.logoCyan
        case nil: AppColors.textPrimary
        }
    }

    private var accessibilityText: String {
        var parts = [title, status?.text ?? "", subtitle]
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

/// `TurningArc` as a line: a quarter of it passes from left to right for a download whose length is
/// not known. With Reduce Motion the whole line stays in place and fades out and back instead.
private struct MovingLine: View {
    let width: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation) { context in
            let seconds = context.date.timeIntervalSinceReferenceDate
            let pass = seconds.truncatingRemainder(dividingBy: 1.5) / 1.5
            Capsule()
                .fill(AppColors.logoCyan)
                .frame(width: reduceMotion ? width : width / 4, height: 2)
                .offset(x: reduceMotion ? 0 : width * (1.25 * pass - 0.25))
                .opacity(reduceMotion ? TurningArc.pulse(seconds) : 1)
        }
        .frame(width: width, height: 2, alignment: .leading)
        .clipped()
    }
}
