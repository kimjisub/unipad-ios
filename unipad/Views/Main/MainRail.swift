import SwiftUI

/// The app's tab bar, down the left side: the library and the store at the top, settings at the
/// bottom. The library's own tools (search, sort, import) sit under its tabs while it is shown.
struct MainRail: View {
    let layout: MainLayout
    let selectedTab: HomeTab
    /// Search and sort only appear once there is a list.
    let showsListControls: Bool
    let isSearching: Bool
    let sortMethod: MainViewModel.SortMethod
    let sortAscending: Bool
    /// How far the store's downloads are, or nil when none runs.
    let downloadsProgress: StoreViewModel.DownloadsProgress?
    /// A download failed while the store was not shown.
    let hasUnseenDownloadFailure: Bool
    var onSelectTab: (HomeTab) -> Void
    var onSearch: () -> Void
    var onSort: (MainViewModel.SortMethod) -> Void
    var onImport: () -> Void

    var body: some View {
        ViewThatFits(in: .vertical) {
            VStack(spacing: 8) {
                logo
                actions
                Spacer(minLength: 0)
                settings
            }
            // The logo gives way before any icon does.
            VStack(spacing: 8) {
                actions
                Spacer(minLength: 0)
                settings
            }
            // A window too short for every icon scrolls them, with settings always in view.
            VStack(spacing: 8) {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 8) { actions }
                }
                settings
            }
        }
        .padding(.top, layout.padding)
        .padding(.bottom, 2)
        .frame(width: layout.railWidth)
        .frame(maxHeight: .infinity)
        .belowWindowControls()
        .backgroundPreferenceValue(RailTabBounds.self) { tabs in
            selectionMark(tabs)
        }
        .background(AppColors.rail.ignoresSafeArea())
    }

    /// One mark for the whole rail, drawn behind the selected tab, so it slides from tab to tab.
    private func selectionMark(_ tabs: [HomeTab: Anchor<CGRect>]) -> some View {
        GeometryReader { proxy in
            if let anchor = tabs[selectedTab] {
                let frame = proxy[anchor]
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(AppColors.darkSurfaceHigh)
                    Capsule()
                        .fill(AppColors.logoCyan)
                        .frame(width: 3, height: 20)
                        .offset(x: -3)
                }
                .frame(width: frame.width, height: frame.height)
                .position(x: frame.midX, y: frame.midY)
                .animation(HomeTabMotion.railSelection, value: selectedTab)
            }
        }
        .accessibilityHidden(true)
    }

    private var logo: some View {
        Image("UniPadIcon")
            .resizable()
            .aspectRatio(contentMode: .fit)
            .frame(width: 28, height: 28)
            .frame(width: MainLayout.touchSize, height: MainLayout.touchSize)
            .accessibilityHidden(true)
            .padding(.bottom, 4)
    }

    @ViewBuilder
    private var actions: some View {
        tab(.library, icon: "music.note.list", label: String(localized: "main_tab_library"))
            .accessibilityIdentifier("main.rail.library")

        tab(.store, icon: "basket", label: String(localized: "store"))
            .overlay { downloadMark }
            .accessibilityValue(downloadsValue)
            .accessibilityIdentifier("main.rail.store")

        if selectedTab == .library {
            Rectangle()
                .fill(AppColors.divider)
                .frame(width: 24, height: 1)
                .padding(.vertical, 2)
                .accessibilityHidden(true)

            if showsListControls {
                RailButton(
                    icon: isSearching ? "xmark" : "magnifyingglass",
                    label: String(localized: isSearching ? "main_search_close" : "main_search"),
                    isActive: isSearching,
                    action: onSearch
                )
                // Stays the same while the icon turns into a close mark.
                .accessibilityIdentifier("magnifyingglass")

                sortMenu
            }

            RailButton(icon: "square.and.arrow.down", label: String(localized: "guide_import_external"), action: onImport)
                .accessibilityIdentifier("main.rail.import")
        }
    }

    private var settings: some View {
        tab(.settings, icon: "gearshape", label: String(localized: "setting"))
            // UI tests find the home screen through this identifier.
            .accessibilityIdentifier("gearshape")
    }

    private func tab(_ tab: HomeTab, icon: String, label: String) -> some View {
        let isSelected = tab == selectedTab
        return Button {
            onSelectTab(tab)
        } label: {
            RailIcon(icon: icon, isActive: isSelected, drawsBackground: false)
        }
        .buttonStyle(.plain)
        .anchorPreference(key: RailTabBounds.self, value: .bounds) { [tab: $0] }
        .accessibilityLabel(label)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    enum DownloadMark: Equatable {
        case ring(StoreViewModel.DownloadsProgress)
        case failure
    }

    /// A ring round the basket while downloads run, and a red dot after one failed out of sight.
    /// No ring while the store is shown: its rows say how far each download is.
    nonisolated static func downloadMark(progress: StoreViewModel.DownloadsProgress?, hasUnseenFailure: Bool,
                                         selectedTab: HomeTab) -> DownloadMark? {
        if let progress { return selectedTab == .store ? nil : .ring(progress) }
        return hasUnseenFailure ? .failure : nil
    }

    @ViewBuilder
    private var downloadMark: some View {
        switch Self.downloadMark(progress: downloadsProgress, hasUnseenFailure: hasUnseenDownloadFailure,
                                 selectedTab: selectedTab) {
        case .ring(let downloadsProgress):
            ZStack {
                Circle()
                    .stroke(AppColors.darkSurfaceHigh, lineWidth: 2.5)
                switch downloadsProgress {
                case .known(let share):
                    Circle()
                        .trim(from: 0, to: max(share, 0.04))
                        .stroke(AppColors.logoCyan, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.easeInOut(duration: 0.3), value: share)
                case .unknown:
                    TurningArc(lineWidth: 2.5)
                }
            }
            .frame(width: 34, height: 34)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        case .failure:
            Circle()
                .fill(AppColors.red)
                .frame(width: 9, height: 9)
                .offset(x: 11, y: -11)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        case nil:
            EmptyView()
        }
    }

    private var downloadsValue: String {
        switch downloadsProgress {
        case .known(let share):
            return "\(String(localized: "downloading")) \(Int((share * 100).rounded(.down)))%"
        case .unknown:
            return String(localized: "downloading")
        case nil:
            break
        }
        return hasUnseenDownloadFailure ? String(localized: "failed") : ""
    }

    private var sortMenu: some View {
        Menu {
            Section(String(localized: "main_sort_hint")) {
                ForEach(MainViewModel.SortMethod.allCases, id: \.rawValue) { method in
                    // The set always picks the method: for the one in use that flips the order.
                    Toggle(isOn: Binding(get: { method == sortMethod }, set: { _ in onSort(method) })) {
                        if method == sortMethod {
                            // The arrow shows the direction; VoiceOver says it in words. Inside a menu
                            // section the system keeps only the text's own label: one on the Label or the
                            // Toggle is dropped.
                            Label {
                                Text(method.displayName)
                                    .accessibilityLabel(Text(Self.sortValue(method.displayName, ascending: sortAscending)))
                            } icon: {
                                Image(systemName: sortAscending ? "arrow.up" : "arrow.down")
                            }
                        } else {
                            Text(method.displayName)
                        }
                    }
                }
            }
        } label: {
            RailIcon(icon: "arrow.up.arrow.down", isActive: false)
        }
        .accessibilityLabel(String(localized: "main_sort"))
        .accessibilityValue(Self.sortValue(sortMethod.displayName, ascending: sortAscending))
        .accessibilityIdentifier("main.rail.sort")
    }

    /// The sort in use as it is spoken and listed: the method and which way it runs.
    nonisolated static func sortValue(_ method: String, ascending: Bool, bundle: Bundle = .main) -> String {
        String(format: String(localized: ascending ? "main_sort_ascending %@" : "main_sort_descending %@",
                              bundle: bundle), method)
    }
}

private struct RailButton: View {
    let icon: String
    let label: String
    var isActive = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            RailIcon(icon: icon, isActive: isActive)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

private struct RailIcon: View {
    let icon: String
    let isActive: Bool
    /// Tabs leave their mark to the rail, which slides one mark between them.
    var drawsBackground = true

    var body: some View {
        Image(systemName: icon)
            .font(.system(size: 20))
            .foregroundStyle(isActive ? AppColors.logoCyan : AppColors.white)
            .frame(width: MainLayout.touchSize, height: MainLayout.touchSize)
            .background(isActive && drawsBackground ? AppColors.darkSurfaceHigh : .clear,
                        in: RoundedRectangle(cornerRadius: 12))
            .overlay(alignment: .leading) {
                if isActive && drawsBackground {
                    Capsule()
                        .fill(AppColors.logoCyan)
                        .frame(width: 3, height: 20)
                        .offset(x: -3)
                }
            }
            .contentShape(Rectangle())
    }
}

/// Where each tab is on the rail.
private struct RailTabBounds: PreferenceKey {
    static let defaultValue: [HomeTab: Anchor<CGRect>] = [:]

    static func reduce(value: inout [HomeTab: Anchor<CGRect>], nextValue: () -> [HomeTab: Anchor<CGRect>]) {
        value.merge(nextValue()) { _, new in new }
    }
}
