import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct MainView: View {
    @Environment(AppRouter.self) private var router
    @Environment(\.modelContext) private var modelContext
    @State private var vm = MainViewModel()
    /// The store lives with the home screen, not its tab, so a download keeps going on any tab.
    @State private var store = StoreViewModel()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showDeleteConfirmation = false
    @State private var showImportResult = false
    /// Which of the two failure alerts shows. A failure from "Try again" moves to the other one:
    /// the alert being tapped is still closing, so showing it again would show nothing.
    @State private var deleteFailureSlot = 0
    private let reviewRequests = ReviewRequestCoordinator.shared

    /// Names the pack, so the title says what goes and the button says what it does. Kept apart
    /// from `deleteTargetItem`, which empties while the alert is still closing.
    @State private var deleteConfirmationTitle = ""

    private func confirmDelete(_ item: UniPackItem) {
        vm.deleteTargetItem = item
        deleteConfirmationTitle = String(format: String(localized: "delete_pack_title"), item.unipack.displayTitle)
        showDeleteConfirmation = true
    }

    private func deleteFailureShown(slot: Int) -> Binding<Bool> {
        Binding(
            get: { vm.deleteFailed && deleteFailureSlot == slot },
            set: { shown in
                // The closing alert does not clear a failure that has moved to the other one.
                if !shown, deleteFailureSlot == slot { vm.deleteFailed = false }
            }
        )
    }

    @ViewBuilder private var deleteFailureButtons: some View {
        Button(String(localized: "close"), role: .cancel) {
            vm.deleteTargetItem = nil
        }
        Button(String(localized: "retry")) {
            vm.retryDelete()
            if vm.deleteFailed { deleteFailureSlot = 1 - deleteFailureSlot }
        }
    }

    /// Something of this screen's is over the list.
    private var isListCovered: Bool {
        vm.isImporting || vm.isImportingInProgress || showImportResult || showDeleteConfirmation || vm.deleteFailed
            || vm.folders.isCovering
    }

    var body: some View {
        GeometryReader { geometry in
            let layout = MainLayout(width: geometry.size.width)
            HStack(spacing: 0) {
                rail(layout)
                    .ignoresSafeArea(.keyboard)

                // Every tab stays built, so each keeps its scroll position and selection.
                ZStack {
                    content(layout, size: geometry.size, bottomInset: geometry.safeAreaInsets.bottom)
                        .homeTabLayer(.library, router: router, reduceMotion: reduceMotion,
                                      isCovered: vm.folders.isCovering)
                    StoreTabView(
                        vm: store,
                        layout: layout,
                        bottomInset: geometry.safeAreaInsets.bottom,
                        scrollToTop: router.homeTabReselections[.store, default: 0],
                        onPlay: playStorePack,
                        onShowInLibrary: showInLibrary,
                        onImport: { vm.isImporting = true }
                    )
                    .homeTabLayer(.store, router: router, reduceMotion: reduceMotion)
                    SettingsView(layout: layout)
                        .homeTabLayer(.settings, router: router, reduceMotion: reduceMotion)
                }
            }
        }
        .background(AppColors.background1)
        .overlay { PackFolderDialogs(folders: vm.folders) }
        .platformNavigationBarHidden(true)
        .onKeyPress(.escape) {
            if vm.folders.selection != nil {
                vm.folders.endChoosing()
                return .handled
            }
            if router.homeTab == .library, vm.selectedItem != nil {
                vm.toggleSelection(vm.selectedItem!)
                return .handled
            }
            return .ignored
        }
        .onAppear {
            vm.modelContainer = modelContext.container
            vm.refreshList()
            vm.updateStats()
            vm.versionCheck()
            vm.onLaunchpadPlay = { item in
                vm.recordOpen(item)
                router.navigate(to: .play(packPath: item.unipack.getPathString()))
            }
            vm.onControllerPress = { reviewRequests.interacted() }
            if router.isHomeListInView {
                vm.setupMidiController()
            }
            store.onInstalled = { folder in
                vm.packInstalled(at: folder)
                vm.updateStats()
            }
        }
        .onDisappear {
            vm.removeMidiController()
            vm.preview.stop()
        }
        .onChange(of: router.homeTab, initial: true) { _, tab in
            store.isInView = tab == .store
            if tab == .store {
                store.loadStore()
            } else {
                // The keyboard belongs to the tab that was left.
                isSearchFocused = false
            }
        }
        .onChange(of: router.homeTabReselections[.library, default: 0]) {
            if let first = vm.unipackItems.first { vm.scrollToItemId = first.id }
        }
        .onChange(of: isListCovered, initial: true) { _, isCovered in
            if isCovered { vm.preview.stop() }
            reviewRequests.setBlocked(.list, isCovered)
        }
        .onChange(of: ListChoices(vm, showSearch: showSearch)) {
            reviewRequests.interacted()
        }
        // The controller moves the list's selection, so it has the controller only while it shows.
        .onChange(of: router.isHomeListInView) { _, listInView in
            if listInView {
                vm.setupMidiController()
            } else {
                vm.preview.stop()
                vm.removeMidiController()
                vm.folders.leave()
            }
        }
        // Another list starts without the last one's search.
        .onChange(of: vm.folders.location) { left, _ in
            // Search opened from the folders goes to all packs, and stays open there.
            if left != .overview { showSearch = false }
        }
        #if canImport(UIKit)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            vm.folders.leave()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            vm.onPause(listInView: router.isHomeListInView)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            vm.onResume(listInView: router.isHomeListInView)
        }
        #endif
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("UniPadExternalFileImported"))) { notification in
            guard let importedFolder = notification.userInfo?["importedFolder"] as? URL else { return }
            Task {
                await completeImport(importedFolder: importedFolder)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("UniPadExternalFileImportFailed"))) { notification in
            if let errorMsg = notification.userInfo?["error"] as? String {
                vm.showImportError(errorMsg)
            }
            showImportResult = true
        }
        .fileImporter(
            isPresented: Binding(
                get: { vm.isImporting },
                set: { vm.isImporting = $0 }
            ),
            allowedContentTypes: [.zip],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }

                guard url.startAccessingSecurityScopedResource() else {
                    UsageAnalytics.shared.packImportFailed(source: .file, error: CocoaError(.fileReadNoPermission))
                    vm.showImportError(String(localized: "import_no_file_access"))
                    showImportResult = true
                    return
                }
                vm.isImportingInProgress = true

                // The importer copies the file from where it is; access lasts until it is done.
                Task {
                    defer { url.stopAccessingSecurityScopedResource() }
                    let workspace = WorkspaceManager.shared.downloadWorkspace.url
                    let importer = UniPackImporter()
                    let delegate = MainViewImportDelegate(viewModel: vm)
                    // The delegate already shows the error; the thrown value is only reported.
                    var importedFolder: URL?
                    do {
                        importedFolder = try await reviewRequests.transferring {
                            try await importer.importPack(from: url, to: workspace, delegate: delegate)
                        }
                        UsageAnalytics.shared.packImportSucceeded(source: .file)
                    } catch {
                        UsageAnalytics.shared.packImportFailed(source: .file, error: error)
                    }

                    await completeImport(importedFolder: importedFolder)
                }
            case .failure(let error):
                UsageAnalytics.shared.packImportFailed(source: .file, error: error)
                vm.showImportError(error.localizedDescription)
                showImportResult = true
            }
        }
        .alert(deleteConfirmationTitle, isPresented: $showDeleteConfirmation) {
            Button(String(localized: "delete"), role: .destructive) {
                if let item = vm.deleteTargetItem {
                    vm.deleteItem(item)
                }
            }
            Button(String(localized: "cancel"), role: .cancel) {
                vm.deleteTargetItem = nil
            }
        }
        .alert(String(localized: "delete_failed_title"), isPresented: deleteFailureShown(slot: 0)) {
            deleteFailureButtons
        }
        .alert(String(localized: "delete_failed_title"), isPresented: deleteFailureShown(slot: 1)) {
            deleteFailureButtons
        }
        .overlay {
            if showImportResult, let result = vm.importResult {
                ZStack {
                    Color.black.opacity(0.5).ignoresSafeArea()
                        .onTapGesture {
                            closeImportResult()
                        }

                    ImportResultDialog(
                        result: result,
                        onDismiss: closeImportResult,
                        onPlayNow: playImportedPack
                    )
                }
            }
        }
        .overlay {
            if vm.isImportingInProgress {
                ZStack {
                    Color.black.opacity(0.5).ignoresSafeArea()
                    VStack(spacing: 12) {
                        ProgressView()
                            .tint(.white)
                            .scaleEffect(1.5)
                        Text(String(localized: "importing"))
                            .font(.system(size: 14))
                            .foregroundStyle(.white)
                    }
                    .padding(32)
                    .background(AppColors.darkSurface)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }
            }
        }
    }

    private func completeImport(importedFolder: URL?) async {
        vm.updateStats()
        await vm.completeImport(importedFolder: importedFolder)
        showImportResult = true
    }

    private func dismissImportResult() {
        showImportResult = false
        vm.importResult = nil
    }

    private func closeImportResult() {
        dismissImportResult()
        vm.showImportedPack()
    }

    private func playImportedPack(_ unipack: UniPack) {
        dismissImportResult()
        vm.recordOpen(unipack)
        router.navigate(to: .play(packPath: unipack.getPathString()))
    }

    /// The library's entry for a pack the store put there, once the list has read it.
    private func libraryItem(for storeItem: StoreViewModel.StoreItem) -> UniPackItem? {
        vm.loadedItems.first { $0.unipack.id == storeItem.id }
    }

    private func playStorePack(_ storeItem: StoreViewModel.StoreItem) {
        guard let folder = storeItem.installedFolder else { return }
        if let item = libraryItem(for: storeItem) {
            vm.recordOpen(item)
            router.navigate(to: .play(packPath: item.unipack.getPathString()))
        } else {
            router.navigate(to: .play(packPath: folder.path))
        }
    }

    private func showInLibrary(_ storeItem: StoreViewModel.StoreItem) {
        router.selectHomeTab(.library)
        // Clears a search that would hide the pack.
        if showSearch { toggleSearch() }
        guard let item = libraryItem(for: storeItem) else { return }
        if vm.folders.selection != nil || !vm.folders.shows(item.id) { vm.folders.open(.all) }
        if vm.selectedItem?.id != item.id { vm.toggleSelection(item) }
        vm.scrollToItemId = item.id
    }

    // MARK: - Rail

    /// The three tabs stay reachable on every home state; sort and search only appear once there
    /// is a list.
    private func rail(_ layout: MainLayout) -> some View {
        MainRail(
            layout: layout,
            selectedTab: router.homeTab,
            showsListControls: !isLibraryEmpty,
            isSearching: showSearch,
            sortMethod: vm.sortMethod,
            sortAscending: vm.sortAscending,
            downloadsProgress: store.downloadsProgress,
            hasUnseenDownloadFailure: store.hasUnseenFailure,
            onSelectTab: { router.selectHomeTab($0) },
            onSearch: toggleSearch,
            onSort: { vm.chooseSort($0) },
            onImport: { vm.isImporting = true }
        )
    }

    private func toggleSearch() {
        // The folders have no packs to search in, so searching starts from all of them.
        if vm.folders.location == .overview { vm.folders.open(.all) }
        withAnimation(.easeInOut(duration: 0.2)) {
            showSearch.toggle()
            if !showSearch {
                vm.updateSearchQuery("")
            }
        }
    }

    // MARK: - Content

    @State private var showSearch = false
    @FocusState private var isSearchFocused: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// 100 at the default text size.
    @ScaledMetric(relativeTo: .headline) private var textPercent: CGFloat = 100

    private var isLibraryEmpty: Bool {
        vm.loadedItems.isEmpty && !vm.isRefreshing && vm.searchQuery.isEmpty
    }

    @ViewBuilder
    private func content(_ layout: MainLayout, size: CGSize, bottomInset: CGFloat) -> some View {
        if isLibraryEmpty {
            emptyStateView(layout)
        } else if vm.folders.selection != nil {
            listColumn(layout, bottomInset: bottomInset)
                .padding(.leading, 8)
                .padding(.trailing, layout.padding)
        } else if layout.isNarrow {
            let sidePadding: CGFloat = 8
            let panelLayout = NarrowPackPanelLayout(
                panelWidth: size.width - layout.railWidth - sidePadding * 2, screenHeight: size.height,
                textScale: textPercent / 100, hasLargeText: dynamicTypeSize >= .xxLarge)
            VStack(spacing: 8) {
                listColumn(layout, bottomInset: 0)
                panel(narrowLayout: panelLayout)
                    .frame(height: panelLayout.height)
            }
            .padding(.horizontal, sidePadding)
            .padding(.bottom, 8)
        } else {
            HStack(spacing: 8) {
                listColumn(layout, bottomInset: bottomInset)
                panel(narrowLayout: nil)
                    .frame(width: layout.panelWidth)
                    .padding(.vertical, layout.padding)
                    // The keyboard covers the panel instead of squeezing it.
                    .ignoresSafeArea(.keyboard)
            }
            .padding(.leading, 8)
            .padding(.trailing, layout.padding)
        }
    }

    private func listColumn(_ layout: MainLayout, bottomInset: CGFloat) -> some View {
        VStack(spacing: 0) {
            PackListHeader(folders: vm.folders)
                .padding(.top, layout.padding)
            if showSearch {
                SearchBar(
                    text: Binding(
                        get: { vm.searchQuery },
                        set: { vm.updateSearchQuery($0) }
                    ),
                    placeholder: String(localized: "main_search"),
                    isFocused: $isSearchFocused
                )
                .padding(.vertical, 4)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
            if vm.folders.location == .overview {
                PackFolderList(folders: vm.folders)
            } else if vm.unipackItems.isEmpty && !vm.searchQuery.isEmpty {
                searchEmptyView
            } else if vm.unipackItems.isEmpty && !vm.loadedItems.isEmpty {
                PackFolderEmptyView(onChoose: vm.folders.folder.map { folder in
                    { vm.folders.choosePacks(for: folder) }
                })
            } else {
                packList(bottomInset: bottomInset)
            }
            // Under the list, never over its last row.
            PackListFooter(folders: vm.folders)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Panel

    private func panel(narrowLayout: NarrowPackPanelLayout?) -> some View {
        let _ = vm.detailLoadVersion
        return Group {
            if let selected = vm.selectedItem {
                MainPackPanel(
                    item: selected,
                    narrowLayout: narrowLayout,
                    onBookmarkToggle: { vm.toggleBookmark(selected) },
                    onDelete: { confirmDelete(selected) },
                    onMoveToFolder: { vm.folders.askWhereToMove([selected.id]) },
                    onChoosePacks: { vm.folders.choosePacks(startingWith: selected.id) },
                    onYouTube: {
                        let query = "UniPad \(selected.unipack.title) \(selected.unipack.producerName)"
                            .addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
                        if let url = URL(string: "https://www.youtube.com/results?search_query=\(query)") {
                            PlatformHelpers.openURL(url)
                        }
                    },
                    onWebsite: selected.unipack.websiteURL.map { url in { PlatformHelpers.openURL(url) } },
                    onPlay: {
                        vm.recordOpen(selected)
                        router.navigate(to: .play(packPath: selected.unipack.getPathString()))
                    }
                )
                .id(selected.id)
                .transition(.opacity)
            } else {
                MainTotalPanel(
                    openCount: vm.totalOpenCount,
                    unipackCount: vm.unipackCount,
                    unipackCapacity: vm.unipackCapacity,
                    themeName: vm.currentThemeName,
                    updateAvailable: vm.updateAvailable,
                    recentPacks: vm.recentPacks,
                    isNarrow: narrowLayout != nil,
                    onRecentPackClick: vm.selectRecentPack,
                    onUpdateClick: openAppStore
                )
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppColors.darkSurface)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .animation(.easeInOut(duration: 0.2), value: vm.selectedItem?.id)
    }

    private func openAppStore() {
        PlatformHelpers.openURL(Self.appStoreURL)
    }

    // MARK: - Pack List

    private func packList(bottomInset: CGFloat) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(vm.unipackItems) { item in
                        packRow(item)
                    }

                    if vm.folders.selection == nil {
                        guidingActionsRow
                            .padding(.vertical, 8)
                    }
                }
                .padding(.vertical, 8)
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .scrollView).minY } action: { offset in
                    reviewRequests.listScrolled()
                    vm.listMoved(to: offset)
                }
            }
            .accessibilityIdentifier("main.packList")
            // Rows scroll under the home indicator; this keeps the indicator readable over them.
            .overlay(alignment: .bottom) {
                LinearGradient(colors: [AppColors.background1.opacity(0), AppColors.background1.opacity(0.9)],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: bottomInset)
                    .offset(y: bottomInset)
                    .allowsHitTesting(false)
            }
            .refreshable {
                vm.refreshList()
            }
            // At first too: the pack may be chosen where there is no list, which then opens at it.
            .onChange(of: vm.scrollToItemId, initial: true) { _, itemId in
                guard let itemId else { return }
                vm.listWillScrollItself()
                withAnimation {
                    proxy.scrollTo(itemId, anchor: .center)
                }
                vm.scrollToItemId = nil
            }
        }
    }

    /// The producer, and the pack's folder where packs of several are listed together.
    private func subtitle(_ item: UniPackItem) -> String {
        guard !item.unipack.criticalError else { return item.unipack.getPathString() }
        guard vm.folders.showsMembership else { return item.unipack.producerName }
        return [item.unipack.producerName, vm.folders.folder(of: item.id)?.name ?? PackFolderText.unfiled]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }

    @ViewBuilder
    private func packRow(_ item: UniPackItem) -> some View {
        let title = item.unipack.criticalError ? String(localized: "errOccur") : item.unipack.displayTitle
        if let selection = vm.folders.selection {
            PackChoiceRow(title: title, subtitle: subtitle(item), isChosen: selection.itemIDs.contains(item.id)) {
                isSearchFocused = false
                vm.folders.toggle(item.id)
            }
            .id(item.id)
        } else {
            let isSelected = vm.selectedItem?.id == item.id
            MainPackRow(
                title: title,
                subtitle: subtitle(item),
                hasLed: item.unipack.keyLedExist,
                hasAutoPlay: item.unipack.autoPlayExist,
                isBookmarked: item.isBookmarked,
                isSelected: isSelected,
                hasError: item.unipack.criticalError,
                canPreview: !vm.preview.silentPackIDs.contains(item.id),
                isListening: vm.preview.listeningPackID == item.id,
                onTap: {
                    isSearchFocused = false
                    vm.toggleSelection(item)
                },
                onPreview: { vm.togglePreview(item) }
            )
            .id(item.id)
            .swipeActions(edge: .trailing) {
                Button(role: .destructive) {
                    confirmDelete(item)
                } label: {
                    Label(String(localized: "delete"), systemImage: "trash")
                }
            }
            .swipeActions(edge: .leading) {
                Button {
                    vm.toggleBookmark(item)
                } label: {
                    Label(
                        item.isBookmarked ? String(localized: "remove_bookmark") : String(localized: "add_bookmark"),
                        systemImage: item.isBookmarked ? "bookmark.slash" : "bookmark.fill"
                    )
                }
                .tint(AppColors.logoCyan)
            }
        }
    }

    // MARK: - Empty State / Guiding Actions

    private var searchEmptyView: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "magnifyingglass")
                .font(.system(size: 40))
                .foregroundStyle(AppColors.textPrimary.opacity(0.5))
            Text(String(localized: "no_search_results"))
                .font(.subheadline)
                .foregroundStyle(AppColors.textPrimary)
            guidingActionsRow
                .padding(.top, 12)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    /// Centred when it fits; on short screens the same content scrolls instead of being clipped.
    private func emptyStateView(_ layout: MainLayout) -> some View {
        ViewThatFits(in: .vertical) {
            VStack {
                Spacer(minLength: 0)
                emptyStateContent
                Spacer(minLength: 0)
            }
            ScrollView {
                emptyStateContent
            }
        }
        .frame(maxWidth: .infinity)
        .overlay(alignment: .bottomTrailing) {
            Text(MainTotalPanel.versionString)
                .font(.caption2)
                .foregroundStyle(AppColors.textPrimary)
                .padding(.trailing, layout.padding)
                .padding(.bottom, 4)
        }
    }

    private var emptyStateContent: some View {
        VStack(spacing: 12) {
            if vm.updateAvailable {
                MainUpdateRow(action: openAppStore)
                    .frame(maxWidth: 280)
            }
            FirstPackGuide(
                onStore: { router.selectHomeTab(.store) },
                onImport: { vm.isImporting = true }
            )
        }
        .padding(16)
    }

    /// The end of the list repeats the rail's two ways to get a pack, in words.
    private var guidingActionsRow: some View {
        GuidingActions {
            GuidingChip(
                icon: "basket",
                text: String(localized: "guide_download_new")
            ) {
                router.selectHomeTab(.store)
            }
            .accessibilityIdentifier("main.guide.download")

            GuidingChip(
                icon: "square.and.arrow.down",
                text: String(localized: "guide_import_external")
            ) {
                vm.isImporting = true
            }
            .accessibilityIdentifier("main.guide.import")
        }
    }
}

/// What the person chose on the list, by touch, keyboard, controller or assistive technology.
private struct ListChoices: Equatable {
    let selectedID: String?
    let query: String
    let sort: MainViewModel.SortMethod
    let ascending: Bool
    let showSearch: Bool

    init(_ vm: MainViewModel, showSearch: Bool) {
        selectedID = vm.selectedItem?.id
        query = vm.searchQuery
        sort = vm.sortMethod
        ascending = vm.sortAscending
        self.showSearch = showSearch
    }
}

// MARK: - Getting packs

/// Shows someone with an empty library the ways to get a pack, without a list of steps.
private struct FirstPackGuide: View {
    static let getStartedURL = URL(string: "https://unipad.io/docs/get-started")!

    var onStore: () -> Void
    var onImport: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            padGrid

            Text(String(localized: "main_empty_title"))
                .font(.title3.weight(.semibold))
                .foregroundStyle(AppColors.white)

            GuidingActions(spacing: 10) {
                capsule("basket", String(localized: "guide_download_new"), prominent: true,
                        background: AppColors.logoOrange, foreground: AppColors.onLogoOrange, action: onStore)
                    .accessibilityIdentifier("main.guide.download")
                capsule("square.and.arrow.down", String(localized: "guide_import_external"),
                        background: AppColors.darkSurfaceHigh, foreground: AppColors.white, action: onImport)
                    .accessibilityIdentifier("main.guide.import")
            }

            Button {
                PlatformHelpers.openURL(Self.getStartedURL)
            } label: {
                HStack(spacing: 4) {
                    Text(String(localized: "main_empty_guide_link"))
                    Image(systemName: "arrow.up.right")
                        .accessibilityHidden(true)
                }
                .font(.footnote)
                .foregroundStyle(AppColors.logoCyan)
                .frame(minHeight: MainLayout.touchSize)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("main.guide.getStarted")
        }
        .multilineTextAlignment(.center)
    }

    /// The four lit pads of the logo on an otherwise dark grid.
    private var padGrid: some View {
        Grid(horizontalSpacing: 4, verticalSpacing: 4) {
            ForEach(0..<4, id: \.self) { row in
                GridRow {
                    ForEach(0..<4, id: \.self) { column in
                        RoundedRectangle(cornerRadius: 3)
                            .fill(padColor(row: row, column: column))
                            .frame(width: 18, height: 18)
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func padColor(row: Int, column: Int) -> Color {
        guard (1...2).contains(row), (1...2).contains(column) else { return AppColors.darkSurfaceHigh }
        return row == column ? AppColors.logoOrange : AppColors.logoCyan
    }

    /// The prominent one is the main way in; the other sits beside it at the usual size.
    private func capsule(_ icon: String, _ text: String, prominent: Bool = false, background: Color,
                         foreground: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .accessibilityHidden(true)
                Text(text)
            }
            .font(prominent ? .headline : .callout.weight(.semibold))
            .foregroundStyle(foreground)
            .padding(.horizontal, prominent ? 24 : 18)
            .padding(.vertical, 8)
            .frame(minHeight: prominent ? 56 : 48)
            .background(background, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Two buttons side by side, or one under the other where a language or text size needs more room.
private struct GuidingActions<Content: View>: View {
    var spacing: CGFloat = 8
    @ViewBuilder var content: Content

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: spacing) { content.fixedSize(horizontal: true, vertical: false) }
            VStack(alignment: .leading, spacing: spacing) { content }
        }
    }
}

private struct GuidingChip: View {
    let icon: String
    let text: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .accessibilityHidden(true)
                Text(text)
                    .multilineTextAlignment(.leading)
            }
            .font(.footnote)
            .foregroundStyle(AppColors.white)
            .padding(.horizontal, 12)
            .frame(minHeight: MainLayout.touchSize)
            .background(AppColors.darkSurface, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - MainViewImportDelegate

final class MainViewImportDelegate: UniPackImporter.Delegate, @unchecked Sendable {
    weak var viewModel: MainViewModel?

    init(viewModel: MainViewModel) {
        self.viewModel = viewModel
    }

    @MainActor func onImportStart() {}

    /// The result is shown by `MainViewModel.completeImport` once the reloaded list has the pack.
    @MainActor func onImportComplete(folder: URL) {}

    @MainActor func onImportError(_ error: Error) {
        viewModel?.showImportError(error.localizedDescription)
    }
}

extension MainView {
    static let appStoreURL = URL(string: "https://apps.apple.com/app/id6760479102")!
}

// MARK: - Tab layers

private extension View {
    /// One tab's content in the area beside the rail. The tab being left fades out; the one coming
    /// in fades in a moment later, settling a few points from the side of the rail it sits on.
    /// A dialog over the tab takes it out of the accessibility tree too, or its rows would answer
    /// for the dialog in front of them.
    func homeTabLayer(_ tab: HomeTab, router: AppRouter, reduceMotion: Bool, isCovered: Bool = false) -> some View {
        modifier(HomeTabLayer(tab: tab, selected: router.homeTab, reduceMotion: reduceMotion, isCovered: isCovered))
    }
}

private struct HomeTabLayer: ViewModifier {
    let tab: HomeTab
    let selected: HomeTab
    let reduceMotion: Bool
    let isCovered: Bool

    private var isShown: Bool { tab == selected }

    /// A hidden tab waits on the side of the shown one where it sits on the rail: below it if it is
    /// lower down, above it if higher up.
    private var offset: CGFloat {
        guard !isShown, !reduceMotion else { return 0 }
        return tab.rawValue > selected.rawValue ? HomeTabMotion.tabDistance : -HomeTabMotion.tabDistance
    }

    func body(content: Content) -> some View {
        content
            .animation(isShown ? HomeTabMotion.fadeIn : HomeTabMotion.fadeOut) {
                $0.opacity(isShown ? 1 : 0)
            }
            // The tab being left moves only once it has faded out.
            .animation(isShown ? HomeTabMotion.fadeIn : .linear(duration: 0).delay(0.1)) {
                $0.offset(y: offset)
            }
            .allowsHitTesting(isShown)
            // Hiding alone leaves a hidden tab's scroll views and labelled values in the tree.
            .accessibilityElement(children: isShown && !isCovered ? .contain : .ignore)
            .accessibilityHidden(!isShown || isCovered)
            .zIndex(isShown ? 1 : 0)
    }
}
