import SwiftUI

/// The pack's loading window: the bar alone shows how far it has come.
struct LoadingView: View {
    var progress: Double = 0

    var body: some View {
        ProgressView(value: progress, total: 1.0)
            .tint(Color(hex: 0x4FC3F7))
            .background(Color(hex: 0x333333))
            .frame(maxWidth: .infinity, maxHeight: 6)
            .accessibilityLabel(Text(String(localized: "loading")))
            .accessibilityIdentifier("packLoadingProgress")
            .padding(24)
            .frame(width: 280)
            .background(Color.black.opacity(0.6))
            .clipShape(RoundedRectangle(cornerRadius: 16))
    }
}
