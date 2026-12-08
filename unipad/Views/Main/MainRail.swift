import SwiftUI

/// The home screen's icon column: search and sort for the list, the two ways to get a pack, and settings.
struct MainRail: View {
    let layout: MainLayout
    /// Search and sort only appear once there is a list.
    let showsListControls: Bool
    let isSearching: Bool
    let sortMethod: MainViewModel.SortMethod
    let sortAscending: Bool
    var onSearch: () -> Void
    var onSort: (MainViewModel.SortMethod) -> Void
    var onStore: () -> Void
    var onImport: () -> Void
    var onSettings: () -> Void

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
        .background(AppColors.rail.ignoresSafeArea())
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

        RailButton(icon: "basket", label: String(localized: "guide_download_new"), action: onStore)
            .accessibilityIdentifier("main.rail.store")

        RailButton(icon: "folder", label: String(localized: "guide_import_external"), action: onImport)
            .accessibilityIdentifier("main.rail.import")
    }

    private var settings: some View {
        RailButton(icon: "gearshape", label: String(localized: "setting"), action: onSettings)
            // UI tests find the home screen through this identifier.
            .accessibilityIdentifier("gearshape")
    }

    private var sortMenu: some View {
        Menu {
            Section(String(localized: "main_sort_hint")) {
                ForEach(MainViewModel.SortMethod.allCases, id: \.rawValue) { method in
                    // The set always picks the method: for the one in use that flips the order.
                    Toggle(isOn: Binding(get: { method == sortMethod }, set: { _ in onSort(method) })) {
                        if method == sortMethod {
                            Label(Self.sortValue(method.displayName, ascending: sortAscending),
                                  systemImage: sortAscending ? "arrow.up" : "arrow.down")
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
    nonisolated static func sortValue(_ method: String, ascending: Bool) -> String {
        String(format: String(localized: ascending ? "main_sort_ascending %@" : "main_sort_descending %@"), method)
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

    var body: some View {
        Image(systemName: icon)
            .font(.system(size: 20))
            .foregroundStyle(isActive ? AppColors.logoCyan : AppColors.white)
            .frame(width: MainLayout.touchSize, height: MainLayout.touchSize)
            .background(isActive ? AppColors.darkSurfaceHigh : .clear, in: RoundedRectangle(cornerRadius: 12))
            .overlay(alignment: .leading) {
                if isActive {
                    Capsule()
                        .fill(AppColors.logoCyan)
                        .frame(width: 3, height: 20)
                        .offset(x: -3)
                }
            }
            .contentShape(Rectangle())
    }
}
