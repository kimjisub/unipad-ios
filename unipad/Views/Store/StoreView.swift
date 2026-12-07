import SwiftUI

/// The store tab: the packs on the server beside a panel for the chosen one, laid out like the
/// library. One round button in the panel's corner downloads the pack, shows the download, then
/// plays it.
struct StoreTabView: View {
    let vm: StoreViewModel
    let layout: MainLayout
    let bottomInset: CGFloat
    /// Changes when the store's tab is pressed again, which takes the list back to the top.
    let scrollToTop: Int
    var onPlay: (StoreViewModel.StoreItem) -> Void
    var onShowInLibrary: (StoreViewModel.StoreItem) -> Void
    var onImport: () -> Void

    @ScaledMetric(relativeTo: .headline) private var narrowPanelHeight: CGFloat = 150

    var body: some View {
        GeometryReader { geometry in
            if vm.storeItems.isEmpty && !vm.isLoading && vm.loadFailed {
                loadFailedView
            } else if layout.isNarrow {
                VStack(spacing: 8) {
                    list(bottomInset: 0)
                    panel
                        .frame(height: min(narrowPanelHeight, geometry.size.height / 2))
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            } else {
                HStack(spacing: 8) {
                    list(bottomInset: bottomInset)
                    panel
                        .frame(width: layout.panelWidth)
                        .padding(.vertical, layout.padding)
                }
                .padding(.leading, 8)
                .padding(.trailing, layout.padding)
            }
        }
        .background(AppColors.background1)
    }

    // MARK: - List

    private func list(bottomInset: CGFloat) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    Color.clear.frame(height: 0).id(ScrollTop.id)
                    if vm.storeItems.isEmpty {
                        ForEach(0..<8, id: \.self) { _ in StoreRowPlaceholder() }
                    } else {
                        ForEach(vm.storeItems) { item in
                            MainPackRow(
                                title: item.title,
                                subtitle: item.producerName,
                                hasLed: item.isLED,
                                hasAutoPlay: item.isAutoPlay,
                                isBookmarked: false,
                                isSelected: item.isToggle,
                                hasError: false,
                                status: rowStatus(item),
                                progress: item.downloading ? (item.installing ? 1 : item.progress ?? 0) : nil,
                                onTap: { vm.toggleSelection(item) }
                            )
                            .id(item.id)
                            .accessibilityIdentifier("store.row")
                        }
                    }
                }
                .padding(.vertical, 8)
            }
            .accessibilityIdentifier("store.list")
            .overlay(alignment: .bottom) {
                LinearGradient(colors: [AppColors.background1.opacity(0), AppColors.background1.opacity(0.9)],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: bottomInset)
                    .offset(y: bottomInset)
                    .allowsHitTesting(false)
            }
            .refreshable { vm.loadStore() }
            .onChange(of: scrollToTop) {
                withAnimation { proxy.scrollTo(ScrollTop.id, anchor: .top) }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private enum ScrollTop { static let id = "store.top" }

    private func rowStatus(_ item: StoreViewModel.StoreItem) -> MainPackRow.Status? {
        if item.downloading { return .progress(item.statusText ?? "") }
        if item.downloadFailed { return .failed }
        if item.downloaded { return .downloaded }
        return nil
    }

    // MARK: - Panel

    private var panel: some View {
        Group {
            if let selected = vm.selectedItem {
                StorePackPanel(
                    item: selected,
                    isNarrow: layout.isNarrow,
                    onDownload: { startDownload(selected) },
                    onPlay: { onPlay(selected) },
                    onYouTube: { vm.openYouTubeSearch(for: selected) },
                    onShowInLibrary: { onShowInLibrary(selected) },
                    onImport: onImport
                )
                .id(selected.id)
                .transition(.opacity)
            } else {
                StoreTotalPanel(
                    storeCount: vm.storeItems.isEmpty ? nil : vm.storeItems.count,
                    downloadedCount: vm.storeItems.isEmpty ? nil : vm.downloadedCount,
                    isNarrow: layout.isNarrow
                )
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppColors.darkSurface)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .animation(.easeInOut(duration: 0.2), value: vm.selectedItem?.id)
    }

    private func startDownload(_ item: StoreViewModel.StoreItem) {
        guard !item.downloaded, !item.downloading else { return }
        vm.startDownload(item)
        DownloadNotificationPermission.shared.requestIfUndetermined()
    }

    // MARK: - List not read

    private var loadFailedView: some View {
        VStack(spacing: 12) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 36))
                .foregroundStyle(AppColors.textPrimary)
                .accessibilityHidden(true)
            Text(String(localized: "UnableToAccessServer"))
                .font(.subheadline)
                .foregroundStyle(AppColors.white)
                .multilineTextAlignment(.center)
            Button {
                vm.loadStore()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.clockwise")
                        .accessibilityHidden(true)
                    Text(String(localized: "retry"))
                }
                .font(.callout.weight(.semibold))
                .foregroundStyle(AppColors.onLogoOrange)
                .padding(.horizontal, 18)
                .frame(minHeight: 44)
                .background(AppColors.logoOrange, in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("store.retry")
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A grey row where a pack will be while the list is read.
private struct StoreRowPlaceholder: View {
    @ScaledMetric(relativeTo: .subheadline) private var height: CGFloat = 56

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            RoundedRectangle(cornerRadius: 3)
                .fill(AppColors.darkSurfaceHigh)
                .frame(width: 170, height: 10)
            RoundedRectangle(cornerRadius: 3)
                .fill(AppColors.darkSurface)
                .frame(width: 100, height: 8)
        }
        .padding(.leading, 14)
        .frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
        .accessibilityHidden(true)
    }
}

// MARK: - Store Total Panel

/// What the store holds, before a pack is chosen. A dash stands for a number not read yet.
private struct StoreTotalPanel: View {
    let storeCount: Int?
    let downloadedCount: Int?
    let isNarrow: Bool

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                if !isNarrow {
                    Image(systemName: "basket")
                        .font(.system(size: 30))
                        .foregroundStyle(AppColors.logoCyan)
                        .accessibilityHidden(true)
                    Text(String(localized: "store"))
                        .font(.headline)
                        .foregroundStyle(AppColors.white)
                        .accessibilityAddTraits(.isHeader)
                }
                MainPanelTiles {
                    MainPanelTile(icon: "music.note.list", label: String(localized: "STP_count"),
                                  value: storeCount.map(String.init) ?? "-", identifier: "store.total.count")
                    MainPanelTile(icon: "checkmark.circle", label: String(localized: "STP_downloadedCount"),
                                  value: downloadedCount.map(String.init) ?? "-", identifier: "store.total.downloaded")
                }
            }
            .padding(14)
            .padding(.top, isNarrow ? 0 : 12)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

// MARK: - Store Pack Panel

/// The chosen pack: what it is, and the one round button that downloads it, shows the download,
/// plays it, or tries again.
private struct StorePackPanel: View {
    let item: StoreViewModel.StoreItem
    let isNarrow: Bool
    var onDownload: () -> Void
    var onPlay: () -> Void
    var onYouTube: () -> Void
    var onShowInLibrary: () -> Void
    var onImport: () -> Void

    private static let numberFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        return f
    }()

    private static func megabytes(_ bytes: Int64) -> String {
        String(format: "%.1f MB", Double(bytes) / 1_048_576.0)
    }

    var body: some View {
        if isNarrow {
            HStack(alignment: .bottom, spacing: 0) {
                details(titleLines: 1, columns: 3)
                VStack(spacing: 4) {
                    Spacer(minLength: 0)
                    actionButton
                }
                .padding(EdgeInsets(top: 4, leading: 0, bottom: 12, trailing: 12))
            }
        } else {
            VStack(spacing: 0) {
                details(titleLines: 2, columns: 2)
                HStack(spacing: 8) {
                    secondaryButtons
                    Spacer(minLength: 0)
                    actionButton
                }
                .padding(EdgeInsets(top: 8, leading: 8, bottom: 14, trailing: 14))
            }
        }
    }

    private func details(titleLines: Int, columns: Int) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.headline)
                        .foregroundStyle(AppColors.white)
                        .lineLimit(titleLines)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("store.pack.title")
                    Text(item.producerName)
                        .font(.footnote)
                        .foregroundStyle(AppColors.textPrimary)
                        .lineLimit(1)
                }
                if !isNarrow { features }
                MainPanelTiles(columns: isNarrow ? columns : 1) {
                    MainPanelTile(icon: "arrow.down.to.line", label: String(localized: "SPP_downloadCount"),
                                  value: Self.numberFormatter.string(from: NSNumber(value: item.downloadCount))
                                      ?? "\(item.downloadCount)")
                    if item.fileSize > 0 {
                        MainPanelTile(icon: "internaldrive", label: String(localized: "MPP_fileSize"),
                                      value: Self.megabytes(item.fileSize))
                    }
                }
                status
                if isNarrow {
                    HStack(spacing: 4) { secondaryButtons }
                }
            }
            .padding(EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14))
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    @ViewBuilder
    private var features: some View {
        if item.isLED || item.isAutoPlay {
            HStack(spacing: 12) {
                if item.isLED { feature("lightbulb", String(localized: "led")) }
                if item.isAutoPlay { feature("livephoto.play", String(localized: "autoPlay")) }
            }
        }
    }

    private func feature(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .accessibilityHidden(true)
            Text(text)
                .lineLimit(1)
        }
        .font(.caption)
        .foregroundStyle(AppColors.textPrimary)
    }

    /// The download's state in a line, under the facts.
    @ViewBuilder
    private var status: some View {
        if item.downloading {
            statusLine("arrow.down", item.installing ? String(localized: "importing") : String(localized: "downloading"),
                       detail: item.totalBytes > 0 && !item.installing
                           ? "\(Self.megabytes(item.receivedBytes)) / \(Self.megabytes(item.totalBytes))" : nil,
                       color: AppColors.logoCyan)
        } else if item.downloadFailed {
            statusLine("exclamationmark.circle", String(localized: "failed"), detail: nil, color: AppColors.red)
        } else if item.downloaded {
            statusLine("checkmark.circle", String(localized: "downloaded"), detail: nil, color: AppColors.logoCyan)
        }
    }

    private func statusLine(_ icon: String, _ text: String, detail: String?, color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: icon)
                .foregroundStyle(color)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(text)
                    .foregroundStyle(color == AppColors.red ? color : AppColors.white)
                if let detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(AppColors.textPrimary)
                        .monospacedDigit()
                }
            }
        }
        .font(.footnote.weight(.semibold))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("store.pack.status")
    }

    @ViewBuilder
    private var secondaryButtons: some View {
        iconButton("play.rectangle", "YouTube", identifier: "store.pack.youtube", action: onYouTube)
        if item.downloaded && !item.downloading {
            iconButton("music.note.list", String(localized: "store_show_in_library"),
                       identifier: "store.pack.showInLibrary", action: onShowInLibrary)
        } else if item.downloadFailed && !item.downloading {
            iconButton("folder", String(localized: "guide_import_external"),
                       identifier: "store.pack.import", action: onImport)
        }
    }

    private func iconButton(_ icon: String, _ label: String, identifier: String,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 20))
                .foregroundStyle(AppColors.white)
                .frame(width: MainLayout.touchSize, height: MainLayout.touchSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }

    // MARK: - The round button

    @ViewBuilder
    private var actionButton: some View {
        if item.downloading {
            DownloadRing(progress: item.installing ? nil : item.progress, percent: item.installing ? nil : item.percent)
                .frame(width: MainLayout.playButtonSize, height: MainLayout.playButtonSize)
                .accessibilityElement()
                .accessibilityLabel(String(localized: item.installing ? "importing" : "downloading"))
                .accessibilityValue(item.percent.map { "\($0)%" } ?? "")
                .accessibilityIdentifier("store.pack.progress")
        } else if item.downloaded {
            roundButton("play.fill", label: String(localized: "unipack_play"), identifier: "store.pack.play",
                        nudge: 2, action: onPlay)
                .accessibilityValue(item.title)
        } else if item.downloadFailed {
            roundButton("arrow.clockwise", label: String(localized: "retry"), identifier: "store.pack.download",
                        action: onDownload)
                .accessibilityValue(item.title)
        } else {
            roundButton("arrow.down", label: String(localized: "download"), identifier: "store.pack.download",
                        action: onDownload)
                .accessibilityValue(item.title)
        }
    }

    private func roundButton(_ icon: String, label: String, identifier: String, nudge: CGFloat = 0,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(AppColors.onLogoOrange)
                .offset(x: nudge)
                .frame(width: MainLayout.playButtonSize, height: MainLayout.playButtonSize)
                .background(AppColors.logoOrange, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }
}

/// A download's progress round the corner button's place, with its percent inside; a turning arc
/// before the size is known and while the pack goes into the library.
private struct DownloadRing: View {
    let progress: Double?
    let percent: Int?

    var body: some View {
        ZStack {
            Circle()
                .stroke(AppColors.darkSurfaceHigh, lineWidth: 5)
            if let progress {
                Circle()
                    .trim(from: 0, to: max(progress, 0.02))
                    .stroke(AppColors.logoCyan, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeInOut(duration: 0.3), value: progress)
            } else {
                TurningArc()
            }
            if let percent {
                Text("\(percent)%")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(AppColors.white)
                    .monospacedDigit()
                    .minimumScaleFactor(0.6)
            }
        }
        .padding(4)
    }
}

private struct TurningArc: View {
    @State private var turning = false

    var body: some View {
        Circle()
            .trim(from: 0, to: 0.25)
            .stroke(AppColors.logoCyan, style: StrokeStyle(lineWidth: 5, lineCap: .round))
            .rotationEffect(.degrees(turning ? 270 : -90))
            .animation(.linear(duration: 1).repeatForever(autoreverses: false), value: turning)
            .onAppear { turning = true }
    }
}
