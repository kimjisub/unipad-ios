import SwiftUI

/// A quarter ring that goes round once a second for work whose length is not known. It reads the
/// clock on each frame rather than starting an animation once, so it turns whenever it is on screen,
/// even when it was first built in a tab that was hidden. With Reduce Motion it stays in place and
/// fades out and back instead.
struct TurningArc: View {
    var lineWidth: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation) { context in
            let seconds = context.date.timeIntervalSinceReferenceDate
            let turn = seconds.truncatingRemainder(dividingBy: 1)
            Circle()
                .trim(from: 0, to: 0.25)
                .stroke(AppColors.logoCyan, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(reduceMotion ? -90 : -90 + 360 * turn))
                .opacity(reduceMotion ? Self.pulse(seconds) : 1)
        }
    }

    /// Between 0.35 and 1 and back every 1.6 seconds.
    nonisolated static func pulse(_ seconds: TimeInterval) -> Double {
        let phase = seconds.truncatingRemainder(dividingBy: 1.6) / 1.6
        return 0.35 + 0.65 * (0.5 + 0.5 * cos(phase * 2 * .pi))
    }
}
