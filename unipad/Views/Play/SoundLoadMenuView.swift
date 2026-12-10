import SwiftUI

/// File details and retry confirmation stay inside the existing menu: the file list's Try again
/// leads to the confirmation, which opens first when no file is listed. Merely opening either page
/// does not stop playback; only the confirmation's Stop and load again replaces the play model.
/// Both pages say what is wrong in the menu row's words and let the buttons name what they do.
struct SoundLoadMenuView: View {
    let report: SoundLoadReport
    /// Why playback stopped, else how many sounds failed: the menu row's words, kept as the title.
    let summary: String
    let onBack: () -> Void
    let onReload: () -> Void
    /// With no failed file to list, as when only the output stopped, the page opens on the
    /// confirmation and going back leaves the page instead of showing an empty list.
    @State private var confirmingReload: Bool

    init(report: SoundLoadReport, summary: String, onBack: @escaping () -> Void, onReload: @escaping () -> Void) {
        self.report = report
        self.summary = summary
        self.onBack = onBack
        self.onReload = onReload
        _confirmingReload = State(initialValue: report.entries.isEmpty)
    }

    private var hasFileList: Bool { !report.entries.isEmpty }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 8) {
                Button {
                    if confirmingReload && hasFileList { confirmingReload = false } else { onBack() }
                } label: {
                    Image(systemName: "chevron.left").frame(width: 44, height: 44)
                }
                .accessibilityLabel(Text(String(localized: "sound_preparation_back")))
                .accessibilityIdentifier("soundLoadDetailsBack")
                Text(summary)
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
            }
            if confirmingReload {
                // Loading again stops the performance, so it is the one primary action here and its
                // name says so.
                action(String(localized: "sound_preparation_retry_confirm"), id: "soundLoadConfirmReload", role: .primary) {
                    onReload()
                }
                action(String(localized: "cancel"), id: "soundLoadCancelReload", role: .secondary) {
                    if hasFileList { confirmingReload = false } else { onBack() }
                }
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
