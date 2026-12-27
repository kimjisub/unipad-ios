import SwiftUI

struct PlayView: View {
    let packPath: String
    @Environment(AppRouter.self) private var router
    @State private var vm = PlayViewModel()
    /// Raised to open the pack again from the start, on a fresh model.
    @State private var loadAttempt = 0
    /// The window's layout as last reported, handed to the model a retry builds.
    @State private var lastLayout: ScreenLayout?
    /// How many screens the navigation stack held with this one on top. Fewer means it was closed;
    /// as many or more, another screen covers it.
    @State private var stackDepth = 0
    @AppStorage(PreferenceManager.Keys.traceLogClassic) private var traceLogClassic = true
    @AppStorage(PreferenceManager.Keys.slideEnabled) private var slideEnabled = false

    private var theme: ThemeResourcesProtocol { ThemeManager.shared.activeResources }

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// How far a resized iPad window's controls reach down over the menu's title.
    @State private var windowControlsHeight: CGFloat = 0

    private let chromeStripWidth: CGFloat = 56

    var body: some View {
        ZStack {
            playContent
            loadingOverlay
            errorOverlay
        }
        .background {
            Color.black.ignoresSafeArea()
        }
        #if os(iOS)
        .background {
            WindowLayoutReader {
                lastLayout = $0
                vm.screenLayoutChanged($0)
            }
        }
        #endif
        .platformNavigationBarHidden(true)
        #if canImport(UIKit)
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        #endif
        #if os(iOS)
        // Near an edge the system holds a touch for about 0.75 s to see if it is a system swipe, so
        // a pad pressed there would sound late. Deferring hands the touch over at once; a second
        // swipe right after the first still reaches the system.
        .defersSystemGestures(on: .all)
        #endif
        .alert(String(localized: "warning"), isPresented: Binding(
            get: { vm.unipackWarning != nil },
            set: { if !$0 { vm.unipackWarning = nil } }
        )) {
            Button(String(localized: "accept"), role: .cancel) {
                vm.unipackWarning = nil
            }
        } message: {
            Text(vm.unipackWarning ?? "")
        }
        .overlay {
            // In the corner left of the pads, where the preparation status also sits, so a notice
            // never covers a pad. The open menu has its controls there; the pads are not in use then.
            GeometryReader { geometry in
                if let toast = vm.toast {
                    let layout = playLayout(for: vm.unipack, in: geometry)
                    let isMenuOpen = vm.isOptionWindowVisible
                    toastView(toast)
                        .frame(maxWidth: isMenuOpen ? 260 : layout.preparationWidth, alignment: isMenuOpen ? .center : .leading)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isMenuOpen ? .center : .bottomLeading)
                        .allowsHitTesting(false)
                        .padding(PlayLayout.preparationInset)
                        .transition(.opacity)
                        // Keyed by the notice, so a new one gets its full time.
                        .task(id: toast) {
                            try? await Task.sleep(for: .seconds(2))
                            guard !Task.isCancelled else { return }
                            withAnimation { vm.toast = nil }
                        }
                }
            }
        }
        .animation(.easeInOut(duration: 0.2), value: vm.toast)
        .onChange(of: vm.preparationNotice.progressVisible) { wasVisible, isVisible in
            if wasVisible, !isVisible, vm.preparationNotice.preparation.total > 0,
               vm.preparationNotice.preparation.report.entries.isEmpty {
                #if canImport(UIKit)
                let announcement = NSAttributedString(string: String(localized: "sound_preparation_complete"),
                    attributes: [.accessibilitySpeechQueueAnnouncement: true])
                UIAccessibility.post(notification: .announcement, argument: announcement)
                #endif
            }
        }
        .onKeyPress(.escape) {
            handleBackAction()
            return .handled
        }
        .onChange(of: vm.quitRequested) { _, quit in
            if quit { leave(vm.quitIsByPerson ? .person : .failure) }
        }
        .onAppear {
            stackDepth = router.path.count
            vm.screenShown()
            ThemeManager.shared.reloadActiveTheme()
            if let themeError = ThemeManager.shared.lastLoadError {
                vm.toastMessage = themeError
                ThemeManager.shared.lastLoadError = nil
            }
            #if canImport(UIKit)
            UIApplication.shared.isIdleTimerDisabled = true
            #endif
        }
        .task(id: loadAttempt) {
            do {
                try await vm.loadUnipack(path: packPath)
            } catch {
                vm.onLoadFailed(error)
            }
        }
        .onDisappear {
            #if canImport(UIKit)
            UIApplication.shared.isIdleTimerDisabled = false
            #endif
            if router.path.count >= stackDepth {
                vm.screenCovered()
            } else {
                vm.cleanup()
                vm.screenLeft()
            }
        }
        .onChange(of: router.path.count) { _, count in
            // Closed while covered, with no disappearance left to report it.
            if count < stackDepth { vm.cleanup() }
        }
        #if canImport(UIKit)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            vm.onPause()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            vm.onResume()
        }
        #endif
    }

    // MARK: - Background

    /// The theme image centred on the pads, so the body it paints in the middle sits under them.
    /// The pads keep to the safe area, which ends above the home indicator, so this centre is a
    /// little above the screen's and the image grows just enough to still cover the screen.
    /// It is drawn from the same layout while the pack loads, so it holds still when the pads appear.
    private func themeBody(_ playbg: PlatformImage, layout: PlayLayout, in geometry: GeometryProxy) -> some View {
        let insets = geometry.safeAreaInsets
        let size = PlayLayout.coverSize(
            of: playbg.size,
            centredOn: CGPoint(x: layout.padCenterX + insets.leading, y: layout.padCenterY + insets.top),
            in: CGSize(width: geometry.size.width + insets.leading + insets.trailing, height: geometry.size.height + insets.top + insets.bottom)
        )
        return Image(platformImage: playbg)
            .resizable()
            .frame(width: size.width, height: size.height)
            .allowsHitTesting(false)
            .accessibilityIdentifier("playBackground")
            .position(x: layout.padCenterX, y: layout.padCenterY)
    }

    // MARK: - Play Content

    private var playContent: some View {
        // The reader keeps to the safe area, so the pads, menu and logo stay clear of the notch
        // and the home indicator.
        GeometryReader { geometry in
            let showAllSides = vm.scbProLightMode.checked
            let layout = playLayout(for: vm.unipack, in: geometry)

            if let playbg = theme.playbg {
                themeBody(playbg, layout: layout, in: geometry)
            }
            if vm.startReady, let unipack = vm.unipack {
                let padLeft = layout.padCenterX - layout.gridWidth / 2
                let menu = vm.isOptionWindowVisible ? openMenu(unipack: unipack, layout: layout, in: geometry) : nil
                let shift = menu?.stageShift ?? .none
                ZStack {
                    playContentGrid(unipack: unipack, layout: layout, centerX: layout.padCenterX, centerY: layout.padCenterY, padLeft: padLeft, showAllSides: showAllSides)
                }
                .scaleEffect(shift.scale, anchor: .topLeading)
                .offset(shift.offset)
                playContentRightColumn(layout: layout, viewWidth: geometry.size.width, viewHeight: geometry.size.height, centerY: geometry.size.height / 2)
                let showsPreparation = vm.preparationNotice.progressVisible
                    || !vm.preparationNotice.preparation.report.entries.isEmpty || vm.soundStopReason != nil
                Group {
                    if showsPreparation {
                        SoundPreparationStatusView(notice: vm.preparationNotice, stopReason: vm.soundStopReason,
                                                   availableWidth: layout.preparationWidth)
                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                            // A resized iPad window has its controls in this corner.
                            .belowWindowControls()
                            .offset(x: PlayLayout.preparationInset, y: PlayLayout.preparationInset)
                            .transition(.opacity)
                    }
                }
                .animation(.easeOut(duration: 0.2), value: showsPreparation)
                if let menu {
                    // Whatever the menu leaves in view, the pads included, closes it.
                    Color.clear
                        .contentShape(Rectangle())
                        .ignoresSafeArea()
                        .onTapGesture { vm.toggleOptionWindow(false) }
                        .accessibilityHidden(true)
                    playMenu(menu, in: geometry)
                        .transition(.opacity)
                }
            }
        }
        .reportingWindowControlsHeight { windowControlsHeight = $0 }
    }

    // MARK: - Menu

    private struct OpenMenu {
        let content: PlayMenuContent
        let fonts: PlayMenuFonts
        let needs: PlayMenuLayout.Needs
        let layout: PlayMenuLayout
        let stageShift: StageShift
    }

    /// Where the pads are drawn while the menu is open, from where they are with it closed.
    private struct StageShift {
        var scale: CGFloat = 1
        var offset = CGSize.zero
        static let none = StageShift()
    }

    private func openMenu(unipack: UniPack, layout: PlayLayout, in geometry: GeometryProxy) -> OpenMenu {
        let content = PlayMenuContent(vm: vm, slideEnabled: $slideEnabled)
        let fonts = PlayMenuFonts(min(dynamicTypeSize, TextSizeCap.largest))
        let needs = content.needs(fonts)
        let visible = visibleChainIndices(chainCount: unipack.chain, proLightModeEnabled: vm.scbProLightMode.checked)
        let stage = layout.stage(top: !visible.isDisjoint(with: topIndices), right: !visible.isDisjoint(with: rightIndices),
                                 bottom: !visible.isDisjoint(with: bottomIndices), left: !visible.isDisjoint(with: leftIndices))
        let bounds = CGRect(x: 0, y: windowControlsHeight, width: geometry.size.width, height: max(0, geometry.size.height - windowControlsHeight))
        let menu = PlayMenuLayout.choose(in: bounds, stage: stage, needs: needs)
        var shift = StageShift.none
        if let target = menu.stage, target != stage, stage.width > 0 {
            shift.scale = target.width / stage.width
            shift.offset = CGSize(width: target.minX - stage.minX * shift.scale, height: target.minY - stage.minY * shift.scale)
        }
        return OpenMenu(content: content, fonts: fonts, needs: needs, layout: menu, stageShift: shift)
    }

    private func playMenu(_ menu: OpenMenu, in geometry: GeometryProxy) -> some View {
        PlayMenu(
            content: menu.content, needs: menu.needs, layout: menu.layout, fonts: menu.fonts, colors: PlayMenuColors(theme: theme),
            size: geometry.size, safeAreaInsets: geometry.safeAreaInsets,
            soundReport: vm.preparationNotice.preparation.report,
            onClearTraces: { vm.clearTraceLog() },
            onClose: { vm.toggleOptionWindow(false) },
            onQuit: { leave(.person) },
            onReload: { retryLoad() }
        )
    }

    /// Lays out `unipack`'s pads, or an 8x8 pack's until the pack has been read.
    private func playLayout(for unipack: UniPack?, in geometry: GeometryProxy) -> PlayLayout {
        // Android shows the bottom row whenever the pack has more than 8 chains; here
        // chains 9-16 were unreachable on screen without Pro Light Mode.
        let showBottomRow = vm.scbProLightMode.checked || (unipack?.chain ?? 0) > PlayViewModel.chainIndexOffset
        // The left column holds chains 17-24.
        let showsLeftChains = vm.scbProLightMode.checked || (unipack?.chain ?? 0) > PlayViewModel.chainIndexOffset * 2
        let natural = PlayLayout(viewSize: geometry.size, buttonX: unipack?.buttonX ?? 8, buttonY: unipack?.buttonY ?? 8, showAllSides: showBottomRow, showsLeftChains: showsLeftChains, reservedWidth: chromeStripWidth, safeAreaInsets: geometry.safeAreaInsets)
        if natural.preparationWidth >= 110 { return natural }
        // Reserve the same margin for the whole visit, including after progress disappears.
        return PlayLayout(viewSize: geometry.size, buttonX: unipack?.buttonX ?? 8, buttonY: unipack?.buttonY ?? 8, showAllSides: showBottomRow, showsLeftChains: showsLeftChains, reservedWidth: chromeStripWidth, reservedLeadingWidth: 140, safeAreaInsets: geometry.safeAreaInsets)
    }

    @ViewBuilder
    private func playContentGrid(unipack: UniPack, layout: PlayLayout, centerX: CGFloat, centerY: CGFloat, padLeft: CGFloat, showAllSides: Bool) -> some View {
        let visibleChains = visibleChainIndices(chainCount: unipack.chain, proLightModeEnabled: vm.scbProLightMode.checked)
        let padTop = centerY - layout.gridHeight / 2

        let top = topIndices
        let right = rightIndices
        let bottom = bottomIndices
        let left = leftIndices

        if showAllSides {
            ChainBarView(
                axis: .horizontal,
                chainIndices: top,
                chainColors: vm.chainColors,
                chainItems: vm.chainItems,
                visibleChainIndices: visibleChains,
                cellSize: layout.chainWidth,
                selectedChain: vm.chain.value,
                theme: theme,
                inputResetVersion: vm.inputResetVersion,
                soundPreparation: (state: vm.preparationNotice.preparation, chainCount: unipack.chain),
                onChainTap: { vm.selectChain($0) }
            )
            .frame(width: layout.chainWidth * CGFloat(PlayViewModel.topBarCount), height: layout.chainHeight)
            .position(x: centerX, y: padTop - layout.chainHeight / 2)
        }

        ChainBarView(
            axis: .vertical,
            chainIndices: left,
            chainColors: vm.chainColors,
            chainItems: vm.chainItems,
            visibleChainIndices: visibleChains,
            cellSize: layout.chainWidth,
            selectedChain: vm.chain.value,
            theme: theme,
            inputResetVersion: vm.inputResetVersion,
            soundPreparation: (state: vm.preparationNotice.preparation, chainCount: unipack.chain),
            onChainTap: { vm.selectChain($0) }
        )
        .frame(width: layout.chainWidth, height: layout.chainHeight * CGFloat(PlayViewModel.topBarCount))
        .position(x: padLeft - layout.chainWidth / 2, y: centerY)

        PadGridView(
            columns: unipack.buttonY,
            rows: unipack.buttonX,
            isSquareButton: unipack.squareButton,
            padColors: vm.padColors,
            padLedColors: vm.padLedColors,
            padItems: vm.padItems,
            btnImage: theme.btn,
            btnPressedImage: theme.btnPressed,
            phantomImage: theme.phantom,
            phantomVariantImage: theme.phantomVariant,
            padGuideTargets: vm.padGuideTargets,
            traceLogSequence: vm.chain.value >= 0 && vm.chain.value < vm.traceLogSequence.count ? vm.traceLogSequence[vm.chain.value] : nil,
            traceLogColor: theme.traceLogColor,
            traceLogClassic: traceLogClassic,
            slideEnabled: slideEnabled,
            inputResetVersion: vm.inputResetVersion,
            onPadTouch: vm.screenPadTouch
        )
        .frame(width: layout.gridWidth, height: layout.gridHeight)
        .accessibilityIdentifier("playPadGrid")
        .position(x: centerX, y: centerY)

        ChainBarView(
            axis: .vertical,
            chainIndices: right,
            chainColors: vm.chainColors,
            chainItems: vm.chainItems,
            visibleChainIndices: visibleChains,
            cellSize: layout.chainWidth,
            selectedChain: vm.chain.value,
            theme: theme,
            inputResetVersion: vm.inputResetVersion,
            soundPreparation: (state: vm.preparationNotice.preparation, chainCount: unipack.chain),
            onChainTap: { vm.selectChain($0) }
        )
        .frame(width: layout.chainWidth, height: layout.chainHeight * CGFloat(PlayViewModel.topBarCount))
        .position(x: padLeft + layout.gridWidth + layout.chainWidth / 2, y: centerY)

        if showAllSides || unipack.chain > PlayViewModel.chainIndexOffset {
            ChainBarView(
                axis: .horizontal,
                chainIndices: bottom,
                chainColors: vm.chainColors,
                chainItems: vm.chainItems,
                visibleChainIndices: visibleChains,
                cellSize: layout.chainWidth,
                selectedChain: vm.chain.value,
                theme: theme,
                inputResetVersion: vm.inputResetVersion,
                soundPreparation: (state: vm.preparationNotice.preparation, chainCount: unipack.chain),
                onChainTap: { vm.selectChain($0) }
            )
            .frame(width: layout.chainWidth * CGFloat(PlayViewModel.topBarCount), height: layout.chainHeight)
            .position(x: centerX, y: padTop + layout.gridHeight + layout.chainHeight / 2)
        }
    }

    @ViewBuilder
    private func playContentRightColumn(layout: PlayLayout, viewWidth: CGFloat, viewHeight: CGFloat, centerY: CGFloat) -> some View {
        // "Hide UI" (optionViewVisible) was written by the view model and read nowhere; it hides
        // the logo and the chrome column, as Android and web do.
        if vm.optionViewVisible, let customLogo = theme.customLogo, layout.logoFrame.width > 0 {
            let logo = layout.logoFrame
            Image(platformImage: customLogo)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: logo.width, height: logo.height)
                .position(x: logo.midX, y: logo.midY)
                .accessibilityIdentifier("playLogo")
        }

        if !vm.isOptionWindowVisible && vm.optionViewVisible {
            chromeColumn
                .position(x: viewWidth - chromeStripWidth / 2, y: centerY)
        }
    }

    // MARK: - Chrome Column (Right-side unified chrome: Menu + Transport + Progress)

    private var chromeColumn: some View {
        let showTransport = vm.autoPlayControlVisible
        let progress: Double = vm.autoPlayProgressMax > 0
            ? Double(vm.autoPlayProgress) / Double(vm.autoPlayProgressMax)
            : 0

        return VStack(spacing: 6) {
            Button {
                vm.toggleOptionWindow(true)
            } label: {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 22))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .overlay(alignment: .topTrailing) {
                        if vm.soundProblemSummary != nil {
                            Image(systemName: "exclamationmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(AppColors.red)
                                .accessibilityHidden(true)
                        }
                    }
            }
            .accessibilityLabel(Text(vm.soundProblemSummary.map { String(localized: "menu") + ", " + $0 }
                ?? String(localized: "menu")))
            .accessibilityIdentifier("line.3.horizontal")

            if showTransport {
                RoundedRectangle(cornerRadius: 1)
                    .fill(Color.white.opacity(0.25))
                    .frame(width: 24, height: 2)
                    .padding(.vertical, 6)

                Button { vm.autoPlayPrev() } label: {
                    Image(systemName: "backward.end.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(.white)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }

                Button {
                    if vm.isAutoPlayPlaying { vm.autoPlayPause() }
                    else { vm.autoPlayResume() }
                } label: {
                    Image(systemName: vm.isAutoPlayPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(.white.opacity(!vm.isAutoPlayPlaying && vm.playMode == .autoPlay && !vm.canStartAutoPlay ? 0.35 : 1))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(Text(vm.isAutoPlayPlaying ? String(localized: "sound_preparation_pause") : String(localized: "sound_preparation_play")))
                .accessibilityHint(Text(vm.autoPlayPreparationHint ?? ""))
                .accessibilityIdentifier(vm.isAutoPlayPlaying ? "pause.fill" : "play.fill")

                Button { vm.autoPlayNext() } label: {
                    Image(systemName: "forward.end.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(.white)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }

                // Vertical progress (fills top -> bottom)
                ZStack(alignment: .top) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.white.opacity(0.15))
                        .frame(width: 3, height: 72)
                    RoundedRectangle(cornerRadius: 2)
                        .fill(theme.checkboxColor)
                        .frame(width: 3, height: 72 * max(0, min(1, progress)))
                }
                .padding(.top, 4)
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 6)
        .background(Color.black.opacity(0.6))
        .clipShape(RoundedRectangle(cornerRadius: 22))
        .animation(.easeInOut(duration: 0.2), value: showTransport)
    }

    // MARK: - Toast

    private func toastView(_ toast: PlayToast) -> some View {
        let message = Text(toast.message)
            .font(.system(size: 13))
            .foregroundStyle(.white)
            .fixedSize(horizontal: false, vertical: true)
        return message
            .padding(.vertical, 8)
            .padding(.horizontal, 14)
            .background(Color.black.opacity(0.75))
            .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    // MARK: - Loading / Error Overlays

    @ViewBuilder
    private var loadingOverlay: some View {
        if vm.unipackLoading {
            ZStack {
                Color.black.opacity(0.5).ignoresSafeArea()
                LoadingView(progress: loadingProgress)
            }
        }
    }

    @ViewBuilder
    private var errorOverlay: some View {
        if let error = vm.unipackLoadError {
            ZStack {
                Color.black.opacity(0.7).ignoresSafeArea()
                VStack(spacing: 16) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 40))
                        .foregroundStyle(.yellow)
                    Text(error)
                        .font(.system(size: 14))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                    Button {
                        leave(.failure)
                    } label: {
                        Text(String(localized: "quit"))
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 32)
                            .padding(.vertical, 12)
                            .background(Color(hex: 0xFF6B6B))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                }
            }
        }
    }

    /// Opens the pack again on a fresh model: the same files, the same selection, nothing rewritten.
    private func retryLoad() {
        vm.cleanup()
        vm = PlayViewModel()
        vm.screenLayoutChanged(lastLayout)
        loadAttempt += 1
    }

    // MARK: - Back Action

    private enum LeaveCause {
        /// The quit control, on this screen's menu or on the controller.
        case person
        /// The pack or its sounds could not be opened.
        case failure
    }

    private func leave(_ cause: LeaveCause) {
        if cause == .person { vm.leftByPerson() }
        router.pop()
    }

    private func handleBackAction() {
        vm.toggleOptionWindow(!vm.isOptionWindowVisible)
    }

    // MARK: - Chain Indices (상→우→하→좌, 0-31)

    private var topIndices: [Int] { Array(0..<8) }
    private var rightIndices: [Int] { Array(8..<16) }
    private var bottomIndices: [Int] { Array((16...23).reversed()) }
    private var leftIndices: [Int] { Array((24...31).reversed()) }

    private func visibleChainIndices(chainCount: Int, proLightModeEnabled: Bool) -> Set<Int> {
        if proLightModeEnabled {
            return Set(0..<PlayViewModel.circleArraySize)
        }
        guard chainCount > 1 else { return [] }
        let available = Set((0..<chainCount).map { $0 + PlayViewModel.chainIndexOffset })
        return Set((rightIndices + bottomIndices + leftIndices).filter { available.contains($0) })
    }

    // MARK: - Loading Helpers

    private var loadingProgress: Double {
        if vm.soundLoadingActive {
            return vm.soundLoadingMax > 0
                ? Double(vm.soundLoadingProgress) / Double(vm.soundLoadingMax)
                : 0
        }
        return vm.loadingPhaseTotal > 0
            ? Double(vm.loadingPhaseIndex) / Double(vm.loadingPhaseTotal)
            : 0
    }
}

// MARK: - Layout Calculation

struct PlayLayout {
    let cellSize: CGFloat
    let gridWidth: CGFloat
    let gridHeight: CGFloat
    let chainWidth: CGFloat
    let chainHeight: CGFloat
    /// The pad grid sits on the screen's centre line, like Android, and in the middle of the safe
    /// area's height, clear of the home indicator. It moves left only as far as needed to keep the
    /// right chain column clear of the trailing strip reserved for the menu. Both are in
    /// `viewSize`'s coordinates, the safe area, which the screen overhangs by `safeAreaInsets`.
    let padCenterX: CGFloat
    let padCenterY: CGFloat
    /// The theme logo's place in the top-right corner, left of the reserved strip: up to 90pt wide,
    /// narrowed to stay clear of the chains, including a top or bottom chain row that reaches past
    /// a narrow grid's chain columns. Empty when no width is left.
    let logoFrame: CGRect
    /// The preparation status's width, from `preparationInset` to `preparationClearance` short of the
    /// nearest pad or chain on its left side, up to 240pt. It does not depend on current text or
    /// progress. Without a left chain column the status reaches past where that column would be.
    let preparationWidth: CGFloat
    /// The status's distance from the safe area's leading and top edges.
    static let preparationInset: CGFloat = 8
    /// The least gap between the status and a pad or chain.
    static let preparationClearance: CGFloat = 16
    static let preparationMaximumWidth: CGFloat = 240

    init(viewSize: CGSize, buttonX: Int, buttonY: Int, showAllSides: Bool = false, showsLeftChains: Bool = true, reservedWidth: CGFloat = 0, reservedLeadingWidth: CGFloat = 0, safeAreaInsets: EdgeInsets = EdgeInsets()) {
        let chainColumns = 2
        let chainRows = showAllSides ? 2 : 0
        let totalWidth = max(viewSize.width - reservedWidth - reservedLeadingWidth, 0)
        let totalHeight = max(viewSize.height, 0)

        cellSize = min(
            totalHeight / CGFloat(max(buttonX + chainRows, 1)),
            totalWidth / CGFloat(max(buttonY + chainColumns, 1))
        )
        gridWidth = cellSize * CGFloat(buttonY)
        gridHeight = cellSize * CGFloat(buttonX)
        // Keep the pads' size. Eight chains may extend past a short side, but they must
        // fit the safe area and at least one grid dimension to keep adjacent strips apart.
        let chainsPerSide = CGFloat(PlayViewModel.topBarCount)
        chainWidth = min(cellSize, totalWidth / chainsPerSide, totalHeight / chainsPerSide,
                         max(gridWidth, gridHeight) / chainsPerSide)
        chainHeight = chainWidth
        let screenCenterX = (viewSize.width + safeAreaInsets.trailing - safeAreaInsets.leading) / 2
        let halfWidth = max(gridWidth / 2 + chainWidth, showAllSides ? chainWidth * chainsPerSide / 2 : 0)
        padCenterX = max(reservedLeadingWidth + halfWidth, min(screenCenterX, reservedLeadingWidth + totalWidth - halfWidth))
        // A top or bottom chain row can reach past a narrow grid's sides.
        let leftReach = showsLeftChains ? halfWidth
            : max(gridWidth / 2, showAllSides ? chainWidth * chainsPerSide / 2 : 0)
        preparationWidth = max(0, min(Self.preparationMaximumWidth,
                                      padCenterX - leftReach - Self.preparationClearance - Self.preparationInset))
        padCenterY = viewSize.height / 2
        let logoMargin: CGFloat = 8
        let logoRight = viewSize.width - reservedWidth - logoMargin
        let logoWidth = max(0, min(90, logoRight - (padCenterX + halfWidth) - logoMargin))
        logoFrame = CGRect(x: logoRight - logoWidth, y: logoMargin, width: logoWidth, height: 40)
    }

    /// The pads with the chain bars that show a button.
    func stage(top: Bool, right: Bool, bottom: Bool, left: Bool) -> CGRect {
        let pads = CGRect(x: padCenterX - gridWidth / 2, y: padCenterY - gridHeight / 2, width: gridWidth, height: gridHeight)
        let bar = chainWidth * CGFloat(PlayViewModel.topBarCount)
        let column = CGRect(x: 0, y: padCenterY - bar / 2, width: chainWidth, height: bar)
        let row = CGRect(x: padCenterX - bar / 2, y: 0, width: bar, height: chainHeight)
        var stage = pads
        if top { stage = stage.union(row.offsetBy(dx: 0, dy: pads.minY - chainHeight)) }
        if bottom { stage = stage.union(row.offsetBy(dx: 0, dy: pads.maxY)) }
        if left { stage = stage.union(column.offsetBy(dx: pads.minX - chainWidth, dy: 0)) }
        if right { stage = stage.union(column.offsetBy(dx: pads.maxX, dy: 0)) }
        return stage
    }

    /// The size at which an image of `imageSize`, centred on `center`, covers all of `screenSize`
    /// without being stretched.
    static func coverSize(of imageSize: CGSize, centredOn center: CGPoint, in screenSize: CGSize) -> CGSize {
        guard imageSize.width > 0, imageSize.height > 0 else { return screenSize }
        let halfWidth = max(center.x, screenSize.width - center.x)
        let halfHeight = max(center.y, screenSize.height - center.y)
        let scale = max(halfWidth * 2 / imageSize.width, halfHeight * 2 / imageSize.height)
        return CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
    }
}
