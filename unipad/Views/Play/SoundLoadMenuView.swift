import SwiftUI

/// File details and retry confirmation stay inside the existing menu. Merely opening either
/// page does not stop playback; only the explicit Load again action replaces the play model.
struct SoundLoadMenuView: View {
    let report: SoundLoadReport
    let onBack: () -> Void
    let onReload: () -> Void
    @State private var confirmingReload = false

    private var failureSummary: String {
        report.entries.count == 1 ? String(localized: "sound_preparation_failed_one")
            : String(localized: "sound_preparation_failed \(report.entries.count)")
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 8) {
                Button {
                    if confirmingReload { confirmingReload = false } else { onBack() }
                } label: {
                    Image(systemName: "chevron.left").frame(width: 44, height: 44)
                }
                .accessibilityLabel(Text(String(localized: "sound_preparation_back")))
                .accessibilityIdentifier("soundLoadDetailsBack")
                Text(confirmingReload ? String(localized: "sound_load_retry") : failureSummary)
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
            }
            if confirmingReload {
                Text(String(localized: "sound_preparation_retry_message"))
                    .fixedSize(horizontal: false, vertical: true)
                // Loading again stops the performance, so it is the one primary action here.
                action(String(localized: "sound_preparation_retry_confirm"), id: "soundLoadConfirmReload", role: .primary) {
                    onReload()
                }
                action(String(localized: "cancel"), id: "soundLoadCancelReload", role: .secondary) { confirmingReload = false }
            } else {
                ForEach(report.entries, id: \.file) { entry in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(entry.file.lastPathComponent)
                            .font(.body.weight(.medium))
                        Text(PlayViewModel.soundLoadReason(entry.failure))
                            .font(.caption)
                            .foregroundStyle(AppColors.textPrimary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
                }
                let memoryCount = report.count(.outOfMemory)
                if memoryCount > 0 {
                    Text(String(localized: "sound_load_out_of_memory \(memoryCount)"))
                        .font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                }
                action(String(localized: "sound_load_retry"), id: "soundLoadRetryButton") { confirmingReload = true }
            }
        }
        .font(.body)
        .foregroundStyle(.white)
        .padding(.horizontal, 20)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityIdentifier("soundLoadMenuPage")
    }

    private enum ActionRole { case only, primary, secondary }

    private func action(_ text: String, id: String, role: ActionRole = .only, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Text(text)
                .fontWeight(role == .primary ? .semibold : nil)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .padding(.horizontal, 12)
                .background(background(for: role))
                .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }

    private func background(for role: ActionRole) -> Color {
        switch role {
        case .only: .white.opacity(0.08)
        case .primary: AppColors.blue
        case .secondary: AppColors.background2
        }
    }
}
