import SwiftUI

/// The words for folders: names of the built-in lists, counts and results.
enum PackFolderText {
    static var all: String { String(localized: "folder_all") }
    static var unfiled: String { String(localized: "folder_unfiled") }

    static func name(_ destination: PackFolderBrowser.Destination) -> String {
        destination.folder?.name ?? unfiled
    }

    static func message(_ content: PackFolderBrowser.Notice.Content) -> String {
        switch content {
        case .moved(let count, let destination):
            let isKorean = Bundle.main.preferredLocalizations.first == "ko"
            let name = isKorean ? withKoreanDirection(name(destination)) : name(destination)
            return String(localized: "folder_moved \(count) \(name)")
        case .deleted(kept: 0):
            return String(localized: "folder_deleted")
        case .deleted(let kept):
            return String(localized: "folder_deleted_kept \(kept)")
        case .restored(let count, kept: 0):
            return String(localized: "folder_restored \(count)")
        case .restored(let count, let kept):
            return String(localized: "folder_restored_kept \(count) \(kept)")
        case .imported(_, let title):
            return String(localized: "folder_imported \(title)")
        case .unverified(let count):
            return String(localized: "folder_unverified \(count)")
        }
    }

    /// "공연으로", "연습으로", "새 노래로": the particle follows the last sound of the name.
    nonisolated static func withKoreanDirection(_ name: String) -> String {
        guard let last = name.unicodeScalars.last(where: { $0.properties.isAlphabetic || $0.properties.numericType != nil }) else {
            return name + "로"
        }
        let endsInConsonant: Bool
        switch last.value {
        case 0xAC00...0xD7A3:
            let final = (last.value - 0xAC00) % 28
            // ㄹ takes 로 like a vowel does.
            endsInConsonant = final != 0 && final != 8
        case 0x30...0x39:
            // 영, 삼 and 육; the other digits end in a vowel or ㄹ.
            endsInConsonant = [0x30, 0x33, 0x36].contains(last.value)
        default:
            endsInConsonant = false
        }
        return name + (endsInConsonant ? "으로" : "로")
    }
}

// MARK: - The list's header

/// Where the list is, the way back to the folders, and what can be done with the packs in it.
struct PackListHeader: View {
    let folders: PackFolderBrowser

    var body: some View {
        HStack(spacing: 0) {
            if folders.location != .overview {
                HeaderIcon(icon: "chevron.left", label: String(localized: "folder_overview")) {
                    folders.open(.overview)
                }
                .accessibilityIdentifier("main.folder.back")
            }
            Text(title)
                .font(.title3.weight(.medium))
                .foregroundStyle(AppColors.white)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .padding(.leading, folders.location == .overview ? 14 : 4)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("main.folder.title")
            Spacer(minLength: 8)
            if folders.location != .overview { actions }
        }
        .frame(minHeight: MainLayout.touchSize)
        .avoidingWindowControls()
    }

    private var title: String {
        switch folders.location {
        case .overview: String(localized: "folder_packs")
        case .all: PackFolderText.all
        case .unfiled: PackFolderText.unfiled
        case .folder: folders.folder?.name ?? ""
        }
    }

    @ViewBuilder
    private var actions: some View {
        if !folders.store.isReadable {
            HeaderIcon(icon: "folder.badge.questionmark", label: String(localized: "folder_read_again")) {
                folders.open(.overview)
            }
            .accessibilityIdentifier("main.folder.readAgain")
        } else {
            let isChoosing = folders.selection != nil
            HeaderIcon(icon: isChoosing ? "checkmark.square.fill" : "checkmark.square",
                       label: String(localized: "folder_choose")) {
                if isChoosing { folders.endChoosing() } else { folders.choosePacks() }
            }
            .accessibilityAddTraits(isChoosing ? .isSelected : [])
            .accessibilityIdentifier("main.folder.choose")

            if folders.folder != nil {
                Menu {
                    Button(action: folders.askToRename) {
                        Label(String(localized: "folder_rename"), systemImage: "pencil")
                    }
                    .accessibilityIdentifier("main.folder.rename")
                    Button(role: .destructive, action: folders.askToDelete) {
                        Label(String(localized: "folder_delete"), systemImage: "trash")
                    }
                    .accessibilityIdentifier("main.folder.delete")
                } label: {
                    HeaderIcon.image("ellipsis")
                }
                .accessibilityLabel(String(localized: "folder_menu"))
                .accessibilityIdentifier("main.folder.menu")
            }
        }
    }
}

private struct HeaderIcon: View {
    let icon: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            // A check mark symbol is "selected" by itself; only the button's own state may say so.
            Self.image(icon).accessibilityRemoveTraits(.isSelected)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    static func image(_ icon: String) -> some View {
        Image(systemName: icon)
            .font(.system(size: 20))
            .foregroundStyle(AppColors.textPrimary)
            .frame(width: MainLayout.touchSize, height: MainLayout.touchSize)
            .contentShape(Rectangle())
    }
}

// MARK: - The folders

/// All packs and Unfiled, then the person's own folders by name.
struct PackFolderList: View {
    let folders: PackFolderBrowser

    var body: some View {
        ScrollView {
            // Without a readable record there is nothing true to list; the dialog over it says so.
            if folders.store.isReadable {
                let counts = folders.counts
                VStack(spacing: 2) {
                    PackPlaceRow(icon: "list.bullet", name: PackFolderText.all,
                                 trailing: "\(counts[.all, default: 0])") { folders.open(.all) }
                        .accessibilityIdentifier("main.folders.all")
                    PackPlaceRow(icon: "tray", name: PackFolderText.unfiled,
                                 trailing: "\(counts[.unfiled, default: 0])") { folders.open(.unfiled) }
                        .accessibilityIdentifier("main.folders.unfiled")

                    PackFolderSectionHeader(onCreate: folders.askForNewFolder)

                    ForEach(folders.store.folders) { folder in
                        PackPlaceRow(icon: "folder", name: folder.name,
                                     trailing: String(localized: "folder_count \(counts[.folder(folder.id), default: 0])")) {
                            folders.open(.folder(folder.id))
                        }
                        .accessibilityIdentifier("main.folders.folder")
                    }
                }
                .padding(.bottom, 8)
            }
        }
        .accessibilityIdentifier("main.folderList")
    }
}

private struct PackFolderSectionHeader: View {
    let onCreate: () -> Void

    var body: some View {
        HStack {
            Text(String(localized: "folder_section"))
                .font(.subheadline)
                .foregroundStyle(AppColors.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Button(action: onCreate) {
                Image(systemName: "plus")
                    .font(.system(size: 20))
                    .foregroundStyle(AppColors.white)
                    .frame(width: MainLayout.touchSize, height: MainLayout.touchSize)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "folder_create"))
            .accessibilityIdentifier("main.folders.create")
        }
        .padding(.leading, 14)
        .overlay(alignment: .top) {
            Rectangle().fill(AppColors.divider).frame(height: 1)
        }
        .padding(.top, 8)
    }
}

/// A folder or built-in list, as a way in or as a destination.
private struct PackPlaceRow: View {
    let icon: String
    let name: String
    var detail: String?
    var trailing: String?
    var isSelected = false
    var isEnabled = true
    let action: () -> Void

    @ScaledMetric(relativeTo: .subheadline) private var height: CGFloat = 48

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 18))
                    .foregroundStyle(isSelected ? AppColors.white : AppColors.textPrimary)
                    .frame(width: 24)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                        .font(.subheadline)
                        .foregroundStyle(AppColors.white)
                        .lineLimit(2)
                    if let detail {
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(AppColors.textPrimary)
                    }
                }
                Spacer(minLength: 8)
                if let trailing {
                    Text(trailing)
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(AppColors.textPrimary)
                        .layoutPriority(1)
                }
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(isSelected ? AppColors.darkSurfaceHigh : .clear, in: RoundedRectangle(cornerRadius: 8))
            .overlay(alignment: .leading) {
                if isSelected {
                    Capsule().fill(AppColors.logoCyan).frame(width: 4, height: 30)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A folder without packs, and Unfiled once everything has its place.
struct PackFolderEmptyView: View {
    var onChoose: (() -> Void)?

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: onChoose == nil ? "tray" : "folder")
                .font(.system(size: 36))
                .foregroundStyle(AppColors.textPrimary)
                .accessibilityHidden(true)
            Text(String(localized: "folder_empty"))
                .font(.subheadline)
                .foregroundStyle(AppColors.white)
            if let onChoose {
                PrimaryAction(title: String(localized: "folder_choose_for_empty"), icon: "plus", action: onChoose)
                    .accessibilityIdentifier("main.folder.fill")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Under the list

/// What to do with the ticked packs, or what just happened. A view of its own, so that a notice
/// running out redraws nothing else: a menu open at that moment would miss a tap.
struct PackListFooter: View {
    let folders: PackFolderBrowser

    var body: some View {
        Group {
            if folders.selection != nil {
                PackChoiceBar(folders: folders)
            } else if let notice = folders.notice {
                PackFolderNoticeView(folders: folders, notice: notice)
                    .id(notice.id)
            }
        }
        // Over the shade the list draws under its lower edge.
        .background(AppColors.background1)
    }
}

// MARK: - Choosing packs

struct PackChoiceRow: View {
    let title: String
    let subtitle: String
    let isChosen: Bool
    let onToggle: () -> Void

    @ScaledMetric(relativeTo: .subheadline) private var height: CGFloat = 56

    var body: some View {
        Button(action: onToggle) {
            HStack(spacing: 14) {
                Image(systemName: isChosen ? "checkmark.square.fill" : "square")
                    .font(.system(size: 22))
                    .foregroundStyle(isChosen ? AppColors.white : AppColors.textPrimary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline)
                        .foregroundStyle(AppColors.white)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(AppColors.textPrimary)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(isChosen ? AppColors.darkSurfaceHigh : .clear, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .accessibilityIdentifier("main.choice")
    }
}

/// How many are ticked, and the one thing to do with them.
private struct PackChoiceBar: View {
    let folders: PackFolderBrowser

    private var count: Int { folders.selection?.itemIDs.count ?? 0 }

    var body: some View {
        HStack(spacing: 4) {
            Text(String(localized: "folder_chosen \(count)"))
                .font(.subheadline)
                .monospacedDigit()
                .foregroundStyle(AppColors.white)
                .padding(.leading, 14)
                .accessibilityIdentifier("main.choice.count")
            PlainAction(title: String(localized: "cancel"), action: folders.endChoosing)
                .accessibilityIdentifier("main.choice.cancel")
            Spacer(minLength: 8)
            PrimaryAction(title: String(localized: "folder_move"), icon: "folder", isEnabled: count > 0,
                          action: folders.askWhereToMoveChosen)
                .accessibilityIdentifier("main.choice.move")
        }
        .padding(.vertical, 6)
        .overlay(alignment: .top) {
            Rectangle().fill(AppColors.divider).frame(height: 1)
        }
    }
}

// MARK: - Notices

/// What just happened, with the one thing that can still be done about it.
private struct PackFolderNoticeView: View {
    let folders: PackFolderBrowser
    let notice: PackFolderBrowser.Notice

    var body: some View {
        HStack(spacing: 12) {
            Text(PackFolderText.message(notice.content))
                .font(.subheadline)
                .foregroundStyle(AppColors.white)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 8)
                .accessibilityIdentifier("main.folder.notice")
            action
        }
        .padding(.leading, 14)
        .background(AppColors.divider, in: RoundedRectangle(cornerRadius: 8))
        .padding(.vertical, 6)
        .onAppear { AccessibilityNotification.Announcement(PackFolderText.message(notice.content)).post() }
    }

    @ViewBuilder
    private var action: some View {
        Group {
            switch notice.content {
            case .moved, .deleted:
                PlainAction(title: String(localized: "folder_undo"), action: folders.undo)
            case .restored:
                PlainAction(title: String(localized: "folder_dismiss"), action: folders.clearNotice)
            case .imported(let itemID, _):
                PlainAction(title: String(localized: "folder_move")) { folders.askWhereToMove([itemID]) }
            case .unverified:
                PlainAction(title: String(localized: "folder_show_unfiled")) { folders.open(.unfiled) }
            }
        }
        .accessibilityIdentifier("main.folder.notice.action")
    }
}

// MARK: - Buttons

private struct PrimaryAction: View {
    let title: String
    var icon: String?
    var isEnabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let icon {
                    Image(systemName: icon).accessibilityHidden(true)
                }
                Text(title)
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(AppColors.onLogoOrange)
            .padding(.horizontal, 16)
            .frame(minHeight: MainLayout.touchSize)
            .background(AppColors.logoOrange, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.4)
    }
}

private struct PlainAction: View {
    let title: String
    var color = AppColors.white
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(color)
                .padding(.horizontal, 14)
                .frame(minWidth: MainLayout.touchSize, minHeight: MainLayout.touchSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
    }
}

// MARK: - Dialogs

/// The dialog in turn, over the whole home screen: a failure covers the one it happened in.
struct PackFolderDialogs: View {
    let folders: PackFolderBrowser

    var body: some View {
        if let failure = folders.failure {
            failureDialog(failure)
        } else if let dialog = folders.dialogs.last {
            self.dialog(dialog)
        }
    }

    @ViewBuilder
    private func dialog(_ dialog: PackFolderBrowser.Dialog) -> some View {
        switch dialog {
        case .create(let name):
            nameDialog(String(localized: "folder_create"), name: name, confirm: String(localized: "folder_create_confirm"))
                .id("create")
        case .rename(_, let name):
            nameDialog(String(localized: "folder_rename"), name: name, confirm: String(localized: "folder_rename_confirm"))
                .id("rename")
        case .move(let move):
            PackDialog(title: String(localized: "folder_move")) {
                PackDestinationList(folders: folders, move: move)
            } footer: {
                cancel
                confirm(String(localized: "folder_move_confirm"))
            }
        case .delete(let folder, let members):
            PackDialog(title: String(localized: "folder_delete")) {
                deletion(of: folder, count: members.count)
            } footer: {
                cancel
                PlainAction(title: String(localized: "folder_delete"), color: AppColors.red, action: folders.confirm)
                    .accessibilityIdentifier("main.dialog.confirm")
            }
        }
    }

    private var cancel: some View {
        PlainAction(title: String(localized: "cancel"), action: folders.closeDialog)
            .accessibilityIdentifier("main.dialog.cancel")
    }

    private func confirm(_ title: String) -> some View {
        PrimaryAction(title: title, isEnabled: folders.canConfirm, action: folders.confirm)
            .accessibilityIdentifier("main.dialog.confirm")
    }

    private func nameDialog(_ title: String, name: String, confirm title2: String) -> some View {
        PackDialog(title: title) {
            PackFolderNameField(name: name, isTaken: folders.isNameTaken, onType: folders.type, onSubmit: folders.confirm)
        } footer: {
            cancel
            confirm(title2)
        }
    }

    private func deletion(of folder: PackFolder, count: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            deletionLine("folder", folder.name) {
                Text(String(localized: "folder_packs \(count)"))
                    .foregroundStyle(AppColors.textPrimary)
            }
            if count > 0 {
                deletionLine("arrow.right", String(localized: "folder_packs \(count)")) {
                    HStack(spacing: 8) {
                        Image(systemName: "tray").accessibilityHidden(true)
                        Text(PackFolderText.unfiled)
                    }
                    .foregroundStyle(AppColors.white)
                }
                Text(String(localized: "folder_packs_kept"))
                    .font(.footnote)
                    .foregroundStyle(AppColors.textPrimary)
            }
        }
    }

    private func deletionLine<End: View>(_ icon: String, _ text: String, @ViewBuilder end: () -> End) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .foregroundStyle(AppColors.textPrimary)
                .frame(width: 24)
                .accessibilityHidden(true)
            Text(text)
                .foregroundStyle(AppColors.white)
                .frame(maxWidth: .infinity, alignment: .leading)
            end()
        }
        .font(.subheadline)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(minHeight: MainLayout.touchSize)
        .background(AppColors.darkSurfaceHigh, in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func failureDialog(_ failure: PackFolderBrowser.Failure) -> some View {
        switch failure {
        case .notSaved:
            failureDialog(String(localized: "folder_not_saved_title"), String(localized: "folder_not_saved_body"),
                          primary: String(localized: "retry"), folders.retry, canDoPrimary: folders.canRetry,
                          secondary: String(localized: "close"), folders.closeFailure)
        case .unreadable:
            failureDialog(String(localized: "folder_unreadable_title"), String(localized: "folder_unreadable_body"),
                          primary: String(localized: "folder_show_all"), folders.showAllPacks,
                          secondary: String(localized: "retry"), folders.retry)
        case .outdated:
            failureDialog(String(localized: "folder_outdated_title"), String(localized: "folder_outdated_body"),
                          primary: String(localized: "folder_choose_again"), folders.chooseAgain,
                          secondary: String(localized: "close"), folders.closeFailure)
        }
    }

    private func failureDialog(_ title: String, _ message: String,
                               primary: String, _ onPrimary: @escaping () -> Void, canDoPrimary: Bool = true,
                               secondary: String, _ onSecondary: @escaping () -> Void) -> some View {
        PackDialog(title: title) {
            Text(message)
                .font(.subheadline)
                .foregroundStyle(AppColors.white)
                .frame(maxWidth: .infinity, alignment: .leading)
        } footer: {
            PlainAction(title: secondary, action: onSecondary)
                .accessibilityIdentifier("main.failure.secondary")
            PrimaryAction(title: primary, isEnabled: canDoPrimary, action: onPrimary)
                .accessibilityIdentifier("main.failure.primary")
        }
    }
}

/// A title, content that scrolls when the screen or keyboard leaves too little room, and the
/// answers, which always stay in view.
private struct PackDialog<Content: View, Footer: View>: View {
    let title: String
    @ViewBuilder let content: Content
    @ViewBuilder let footer: Footer

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var contentHeight: CGFloat = 0
    @State private var hasMoreBelow = false

    var body: some View {
        GeometryReader { proxy in
            // Above the keyboard of a phone on its side.
            let isShort = proxy.size.height < 260
            let margin: CGFloat = isShort ? 4 : 16
            // Larger text leaves no height there for a row of answers, so they go beside the title.
            let answersOnTop = isShort && dynamicTypeSize > .large
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Text(title)
                        .font(isShort ? .headline : .title3.weight(.medium))
                        .foregroundStyle(AppColors.white)
                        .lineLimit(answersOnTop ? 1 : nil)
                        .minimumScaleFactor(answersOnTop ? 0.7 : 1)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("main.dialog.title")
                    if answersOnTop {
                        Spacer(minLength: 0)
                        footer.layoutPriority(1)
                    }
                }
                .padding(EdgeInsets(top: answersOnTop ? 6 : isShort ? 10 : 20, leading: 24,
                                    bottom: isShort ? 6 : 12, trailing: 24))
                ScrollView {
                    content
                        .environment(\.isShortDialog, isShort)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 2)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
                        .onGeometryChange(for: Bool.self) { proxy in
                            guard let visible = proxy.bounds(of: .scrollView) else { return false }
                            return visible.maxY < proxy.size.height - 8
                        } action: { hasMoreBelow = $0 }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: contentHeight)
                // A row can end exactly at the edge, as in the pack's panel.
                .overlay(alignment: .bottom) {
                    if hasMoreBelow {
                        LinearGradient(colors: [AppColors.darkSurface.opacity(0), AppColors.darkSurface],
                                       startPoint: .top, endPoint: .bottom)
                            .frame(height: 16)
                            .overlay {
                                Image(systemName: "chevron.compact.down")
                                    .font(.system(size: 18, weight: .semibold))
                                    .foregroundStyle(AppColors.textPrimary)
                            }
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                if !answersOnTop {
                    HStack(spacing: 8) {
                        Spacer(minLength: 0)
                        footer
                    }
                    .padding(EdgeInsets(top: isShort ? 4 : 12, leading: 24, bottom: isShort ? 6 : 16, trailing: 24))
                }
            }
            .padding(.bottom, answersOnTop ? 8 : 0)
            .frame(maxWidth: 520)
            .background(AppColors.darkSurface, in: RoundedRectangle(cornerRadius: 12))
            .padding(margin)
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .background(Color.black.opacity(0.5).ignoresSafeArea().contentShape(Rectangle()).onTapGesture {})
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }
}

private extension EnvironmentValues {
    /// The dialog has only the few lines above a phone's keyboard.
    @Entry var isShortDialog = false
}

private struct PackFolderNameField: View {
    let name: String
    let isTaken: Bool
    let onType: (String) -> Void
    let onSubmit: () -> Void

    @Environment(\.isShortDialog) private var isShort
    @FocusState private var isFocused: Bool
    @State private var text = ""

    private var error: some View {
        Text(String(localized: "folder_name_taken"))
            .font(.footnote)
            .foregroundStyle(AppColors.red)
            .accessibilityIdentifier("main.dialog.nameTaken")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Below the field it would be out of sight where the dialog is short.
            if isTaken && isShort {
                error
            } else {
                Text(String(localized: "folder_name"))
                    .font(.footnote)
                    .foregroundStyle(AppColors.textPrimary)
                    .accessibilityHidden(true)
            }
            TextField("", text: $text)
                .font(.subheadline)
                .foregroundStyle(AppColors.white)
                .focused($isFocused)
                .submitLabel(.done)
                .onSubmit(onSubmit)
                .padding(.horizontal, 14)
                .frame(minHeight: MainLayout.touchSize)
                .background(AppColors.background1, in: RoundedRectangle(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(isTaken ? AppColors.red : AppColors.textPrimary, lineWidth: 1)
                }
                .accessibilityLabel(String(localized: "folder_name"))
                .accessibilityIdentifier("main.dialog.name")
            if isTaken && !isShort { error }
        }
        .onAppear {
            text = name
            isFocused = true
        }
        // Written back only when something was cut away, and from what was just typed: a kept copy
        // comes back late and takes away the letters typed since.
        .onChange(of: text) { _, typed in
            let kept = PackFolderName.limited(typed)
            if kept != typed { text = kept }
            onType(kept)
        }
    }
}

private struct PackDestinationList: View {
    let folders: PackFolderBrowser
    let move: PackFolderBrowser.Move

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(move.title ?? String(localized: "folder_chosen_packs \(move.targets.count)"))
                .font(.subheadline)
                .foregroundStyle(AppColors.textPrimary)
                .lineLimit(1)
            row(.unfiled, icon: "tray", place: .unfiled)
            PackFolderSectionHeader(onCreate: folders.askForNewFolder)
            ForEach(folders.store.folders) { folder in
                row(.folder(folder), icon: "folder", place: .folder(folder.id))
            }
        }
    }

    private func row(_ destination: PackFolderBrowser.Destination, icon: String, place: PackListLocation) -> some View {
        let isCurrent = move.current == place
        return PackPlaceRow(icon: icon, name: PackFolderText.name(destination),
                            detail: isCurrent ? String(localized: "folder_current") : nil,
                            isSelected: move.destination == destination, isEnabled: !isCurrent) {
            folders.choose(destination)
        }
        .accessibilityIdentifier("main.destination")
    }
}
