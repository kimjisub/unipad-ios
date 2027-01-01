import SwiftUI
import QuartzCore
import os
import AVFoundation
#if canImport(MediaPlayer)
import MediaPlayer
#endif

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "UniPad", category: "PlayViewModel")

enum PlayMode {
    case none
    case autoPlay
    case guidePlay
    case stepPractice
}

@Observable
final class PlayViewModel {
    // MARK: - Constants

    static let circleArraySize = 32
    static let chainIndexOffset = 8
    static let topBarCount = 8
    static let maxChainButtons = 24
    static let functionKeyCount = 36
    /// Round-button index of the Launchpad logo (`l` in keyLED).
    static let logoIndex = 32
    static let volumeLevels = 7
    static let lockedAlpha: Double = 0.3

    // MARK: - Checkbox State

    @Observable
    final class CheckBoxState: Identifiable {
        let id = UUID()
        var checked: Bool
        var locked = false
        var visible = true
        @ObservationIgnored var onCheckedChange: ((Bool) -> Void)?

        init(checked: Bool = false) {
            self.checked = checked
        }

        func setChecked(_ value: Bool, notify: Bool = true) {
            guard !locked else { return }
            if notify {
                forceSetChecked(value)
            } else {
                setCheckedSilently(value)
            }
        }

        func forceSetChecked(_ value: Bool) {
            checked = value
            onCheckedChange?(value)
        }

        func toggleChecked() {
            guard !locked else { return }
            forceSetChecked(!checked)
        }

        func setCheckedSilently(_ value: Bool) {
            checked = value
        }
    }

    // MARK: - State

    var unipack: UniPack?
    var uiLoaded = false
    var enable = true
    let chain = ChainObserver()

    // Checkbox states
    let scbFeedbackLight = CheckBoxState()
    let scbLed = CheckBoxState()
    let scbAutoPlay = CheckBoxState()
    let scbTraceLog = CheckBoxState()
    let scbRecord = CheckBoxState()
    let scbHideUI = CheckBoxState()
    let scbWatermark = CheckBoxState(checked: true)
    let scbProLightMode = CheckBoxState()

    // UI state
    var autoPlayControlVisible = false
    var autoPlayProgress = 0
    var autoPlayProgressMax = 0
    var isAutoPlayPlaying = false
    var isPracticeMode = false

    var playMode: PlayMode {
        if !scbAutoPlay.checked { return .none }
        if let suspendedPlayMode { return suspendedPlayMode }
        if !isPracticeMode { return .autoPlay }
        if isAutoPlayPlaying { return .guidePlay }
        return .stepPractice
    }

    var optionViewVisible = true
    var isOptionWindowVisible = false
    var startReady = false
    var proLightModeEnabled = false
    /// Invalidates fingers that were already down before the screen was covered.
    var inputResetVersion = 0

    // Loading state
    var unipackLoading = true
    var unipackLoadError: String?
    var unipackWarning: String?
    var loadingPhase = ""
    var loadingPhaseIndex = 0
    var loadingPhaseTotal = 1
    /// True from the start of sound preparation until its first pass is reported finished (or the
    /// engine fails), then while a later pass is visibly in progress. Snapshots alone can look
    /// settled before the finish is handled, which still decides the review request and notices.
    var soundLoadingActive = false
    @ObservationIgnored private var soundPreparationReported = false
    var soundLoadingProgress = 0
    var soundLoadingMax = 0
    var soundOutputPrepared = false
    var preparationNotice = SoundPreparationNotice()
    /// The sound files that will not play, told once over the play screen; nil once seen.
    var soundLoadNotice: SoundLoadReport?
    /// The pack uses sounds and none can play; pads, chains and lights stay available.
    var soundLoadFailure: SoundLoadReport?
    /// The report whose files and reasons are listed in detail.
    var soundLoadDetails: SoundLoadReport?

    // LED color grid for SwiftUI rendering
    var padColors: [[Color]] = []
    var padLedColors: [[Color]] = []
    var padItems: [[ChannelManager.Item?]] = []
    var padGuideTargets: [[Int64]] = []  // target wall time per pad for guide animation
    var padRenderVersion: Int = 0
    var chainColors: [Color] = []
    var chainItems: [ChannelManager.Item?] = []

    // Channel-based LED management
    var channelManager: ChannelManager?

    // Auto Mapping state
    var autoMappingActive = false
    var autoMappingProgress = 0
    var autoMappingMax = 0
    /// Whether the pack holds a previous autoPlay to swap back to.
    var autoPlayBackupExists = false
    var canRestoreAutoPlay: Bool { autoPlayBackupExists && !autoMappingActive }

    // Toast
    /// The one-line notice at the bottom of the screen. Setting a new one, even with the same
    /// words, restarts its time on screen.
    var toast: PlayToast?
    var toastMessage: String? {
        get { toast?.message }
        set { toast = newValue.map { PlayToast(message: $0) } }
    }

    // Recording state
    private var recPrevEventMs: UInt64 = 0
    private var logBuilder = ""

    // MARK: - Runners

    var soundEngine: SoundEngine?
    var ledRunner: LedRunner?
    private var ledListenerAdapter: LedListenerAdapter?
    private var autoPlayListenerAdapter: AutoPlayListenerAdapter?
    var autoPlayRunner: AutoPlayRunner?
    @ObservationIgnored private var suspendedPlayMode: PlayMode?
    @ObservationIgnored private var isAppAway = false
    @ObservationIgnored private var playbackResumeRequest: UUID?
#if DEBUG || UNIPAD_RELEASE_TESTS
    /// A UI test's way into the stopped states; see ReleaseTestSoundStop.
    @ObservationIgnored private var releaseTestSoundStop: ReleaseTestSoundStop?
#endif
    @ObservationIgnored private var userPausedTimedPlayback = false

    @ObservationIgnored private let usageSession: PlaySessionTracker
    @ObservationIgnored private let reviewSession: ReviewPlaySession
    @ObservationIgnored private let crashKeys: PlayCrashKeys

    init(usageAnalytics: UsageAnalytics = .shared, reviewRequests: ReviewRequestCoordinator = .shared,
         crashKeys: PlayCrashKeys? = nil) {
        usageSession = usageAnalytics.makePlaySession()
        reviewSession = reviewRequests.makePlaySession()
        self.crashKeys = crashKeys ?? PlayCrashKeys(crashlytics: FirebaseManager.shared.crashlytics)
        scbWatermark.setCheckedSilently(PreferenceManager.shared.watermark)
    }

    /// Builds the reader for a pack folder; a test swaps in a pack whose reads it can observe and hold.
    @ObservationIgnored var makePack: (URL) -> UniPack = { UniPackFolder(rootFolder: $0) }
    /// Builds the sound engine; a test swaps in one whose audio session it can refuse.
    @ObservationIgnored var makeSoundEngine: (UniPack, ChainObserver, SoundEngine.LoadingListener) -> SoundEngine = {
#if DEBUG || UNIPAD_RELEASE_TESTS
        if let gate = ReleaseTestSupport.preparationGate {
            return SoundEngine(unipack: $0, chain: $1, loadingListener: $2, observeLoading: gate.holdingFiles())
        }
        if let gate = ReleaseTestSupport.soundLoadGate {
            return SoundEngine(unipack: $0, chain: $1, loadingListener: $2, observeLoading: gate.observe)
        }
#endif
        return SoundEngine(unipack: $0, chain: $1, loadingListener: $2)
    }
    /// Builds the light runner; a test swaps in one on a clock it controls.
    @ObservationIgnored var makeLedRunner: (UniPack, LedRunner.Listener, ChainObserver) -> LedRunner = {
        LedRunner(unipack: $0, listener: $1, chain: $2)
    }
    /// Builds the autoplay runner; a test swaps in one on a clock it controls.
    @ObservationIgnored var makeAutoPlayRunner: @MainActor (UniPack, AutoPlayRunner.Listener, ChainObserver) -> AutoPlayRunner = {
        AutoPlayRunner(unipack: $0, listener: $1, chain: $2)
    }

    // MARK: - Load

    func loadUnipack(path: String) async throws {
        // PlayView starts this again when the screen is shown again after another one covered it;
        // a pack already built for this screen goes on as it was.
        guard unipack == nil else { return }
        logger.info("loadUnipack: path=\(path)")
        usageSession.loadStarted()
        reviewSession.opened()
        unipackLoading = true
        loadingPhase = "info"
        loadingPhaseIndex = 0
        loadingPhaseTotal = 4

        let url = URL(fileURLWithPath: path)
        logger.info("loadUnipack: url=\(url.path), exists=\(FileManager.default.fileExists(atPath: url.path))")

        // The folder reads run off the main actor so the loading screen keeps drawing. The screen
        // may be left meanwhile: whatever a read returns after that must not build an engine,
        // which nothing would destroy, or touch state.
        let pack = makePack(url)
        _ = await Task.detached(priority: .userInitiated) { pack.load() }.value
        if isLoadAbandoned { return }

        if pack.criticalError {
            logger.error("loadUnipack: critical error - \(pack.errorDetail ?? "unknown")")
            unipackLoadError = pack.errorDetail
            unipackLoading = false
            usageSession.loadFailed(.invalidPack)
            reviewSession.failed()
            return
        }

        logger.info("loadUnipack: info loaded - title=\(pack.title), buttonX=\(pack.buttonX), buttonY=\(pack.buttonY), chain=\(pack.chain)")

        loadingPhase = "detail"
        loadingPhaseIndex = 1
        // Phase updates are queued to main in read order.
        _ = await Task.detached(priority: .userInitiated) { [weak self] in
            pack.loadDetailWithProgress { phase, index, total in
                DispatchQueue.main.async {
                    self?.loadingPhase = phase
                    self?.loadingPhaseIndex = index + 1
                    self?.loadingPhaseTotal = total + 1
                }
            }
        }.value
        if isLoadAbandoned { return }

        unipackWarning = pack.errorDetail

        logger.info("loadUnipack: detail loaded - soundCount=\(pack.soundCount), ledCount=\(pack.ledTableCount), keyLedExist=\(pack.keyLedExist), autoPlayExist=\(pack.autoPlayExist)")

        unipack = pack
        initState()
        setupCheckBoxVisibility()
        setupCheckBoxListeners()
        scbHideUI.forceSetChecked(false)
        optionViewVisible = true
        isOptionWindowVisible = false

        loadingPhase = "sound"
        loadingPhaseIndex = loadingPhaseTotal - 1
        soundLoadingActive = true
        soundPreparationReported = false

        soundEngine = makeSoundEngine(pack, chain, SoundLoadingAdapter(viewModel: self))
        soundEngine?.onInterruption = { [weak self] in self?.handleAudioInterruption($0) }
        soundEngine?.onOutputRecovery = { [weak self] in self?.handleOutputRecovery($0) }
#if DEBUG || UNIPAD_RELEASE_TESTS
        releaseTestSoundStop = ReleaseTestSoundStop.configured { [weak self] kind in
            Task { @MainActor [weak self] in self?.stopForReleaseTest(kind) }
        }
#endif
        if let snapshot = soundEngine?.preparationSnapshot { onSoundPreparationUpdate(snapshot) }

        if pack.keyLedExist {
            let adapter = LedListenerAdapter(viewModel: self)
            ledListenerAdapter = adapter
            ledRunner = makeLedRunner(pack, adapter, chain)
            logger.info("loadUnipack: LedRunner created")
        }

        if pack.autoPlayExist {
            initAutoPlayRunner(pack: pack)
        }
        refreshAutoPlayBackup()

        setupChainObserver()
        makePlayControlsReady()

        unipackLoading = false
        logger.info("loadUnipack: loading phase complete, waiting for sound buffers")
    }

    /// cleanup() runs when the route changes; the task is cancelled only once the screen has
    /// disappeared, more than half a second later, so a closed screen can see an uncancelled task.
    private var isLoadAbandoned: Bool { Task.isCancelled || !enable }

    func initState() {
        guard let unipack else { return }
        chain.range = 0...max(0, unipack.chain - 1)
        padColors = Array(
            repeating: Array(repeating: .clear, count: unipack.buttonY),
            count: unipack.buttonX
        )
        padLedColors = Array(
            repeating: Array(repeating: .clear, count: unipack.buttonY),
            count: unipack.buttonX
        )
        padItems = Array(
            repeating: Array(repeating: nil, count: unipack.buttonY),
            count: unipack.buttonX
        )
        padGuideTargets = Array(
            repeating: Array(repeating: 0, count: unipack.buttonY),
            count: unipack.buttonX
        )
        chainColors = Array(repeating: .clear, count: Self.circleArraySize)
        chainItems = Array(repeating: nil, count: Self.circleArraySize)
        channelManager = ChannelManager(x: unipack.buttonX, y: unipack.buttonY)
        scbTraceLog.setCheckedSilently(false)
        traceLogInit()
    }

    func setupCheckBoxVisibility() {
        guard let unipack else { return }

        // Reset every time to avoid carrying state from previous packs.
        [scbFeedbackLight, scbLed, scbAutoPlay, scbTraceLog, scbRecord, scbHideUI, scbWatermark, scbProLightMode].forEach {
            $0.visible = true
            $0.locked = false
        }

        if !unipack.keyLedExist {
            scbLed.visible = false
            scbLed.locked = true
        }
        if !unipack.autoPlayExist {
            scbAutoPlay.visible = false
            scbAutoPlay.locked = true
        }
        if !unipack.squareButton {
            // Hide and lock user controls; internal initialization still applies light defaults.
            [scbFeedbackLight, scbLed, scbAutoPlay, scbTraceLog, scbRecord].forEach {
                $0.visible = false
                $0.locked = true
            }
        }
    }

    /// Wire checkbox state changes to start/stop runners (mirrors Android setupCheckBoxListeners)
    func setupCheckBoxListeners() {
        scbFeedbackLight.onCheckedChange = { [weak self] _ in
            self?.padInit()
            self?.refreshWatermark()
        }

        scbLed.onCheckedChange = { [weak self] checked in
            guard let self, let unipack = self.unipack, unipack.keyLedExist else { return }
            if checked {
                self.ledRunner?.launch()
                logger.info("LedRunner launched via checkbox")
            } else {
                self.ledRunner?.stop()
                self.ledRunner?.discardAll()
                self.discardPendingDeviceLights()
                self.ledInit()
            }
            self.refreshWatermark()
        }

        scbAutoPlay.onCheckedChange = { [weak self] checked in
            guard let self else { return }
            if !checked && self.playMode != .none {
                self.switchPlayMode(.none)
            }
            self.refreshWatermark()
        }

        scbHideUI.onCheckedChange = { [weak self] checked in
            self?.optionViewVisible = !checked
            self?.refreshWatermark()
        }

        scbRecord.onCheckedChange = { [weak self] checked in
            guard let self else { return }
            if checked {
                self.recPrevEventMs = Self.currentTimeMs()
                self.logBuilder = ""
                self.logBuilder.append("c \(self.chain.value + 1)")
            } else {
                PlatformPasteboard.copyString(self.logBuilder)
                self.logBuilder = ""
                self.toastMessage = String(localized: "copied")
            }
            self.refreshWatermark()
        }

        scbTraceLog.onCheckedChange = { [weak self] _ in
            self?.refreshWatermark()
        }

        scbWatermark.onCheckedChange = { [weak self] checked in
            PreferenceManager.shared.watermark = checked
            self?.refreshWatermark()
        }

        scbProLightMode.onCheckedChange = { [weak self] checked in
            guard let self else { return }
            self.proLightModeEnabled = checked
            self.proLightMode(checked)
            self.refreshWatermark()
        }
    }

    private static func currentTimeMs() -> UInt64 {
        UInt64(ProcessInfo.processInfo.systemUptime * 1000)
    }

    private func addRecordLog(_ msg: String) {
        logBuilder.append("\n\(msg)")
    }

    // MARK: - Auto Play Runner

    private func initAutoPlayRunner(pack: UniPack) {
        let apAdapter = AutoPlayListenerAdapter(viewModel: self)
        autoPlayListenerAdapter = apAdapter
        autoPlayRunner = makeAutoPlayRunner(pack, apAdapter, chain)
        autoPlayProgressMax = pack.autoPlayTable?.elements.count ?? 0
        preparationNotice.require(AutoPlaySoundRequirements.collect(pack)
            ?? Set(preparationNotice.preparation.files.map(\.identity)))
        logger.info("initAutoPlayRunner: AutoPlayRunner created, elements=\(self.autoPlayProgressMax)")
    }

    // MARK: - Auto Mapping

    private var autoMapper: UniPackAutoMapper?
    /// The mapper holds its listener weakly, so the adapter is kept alive here for the mapping's lifetime.
    private var autoMappingListenerAdapter: AutoMappingListenerAdapter?
    /// Changes the pack's autoPlay file; a test swaps in one whose writes fail.
    @ObservationIgnored var autoPlayReplacer = AutoPlayFileReplacer()

    func autoMapping() {
        guard let pack = unipack as? UniPackFolder else { return }
        guard !autoMappingActive else { return }

        autoMappingActive = true
        autoMappingProgress = 0
        autoMappingMax = 0

        releaseAutoPlayRunner()

        let adapter = AutoMappingListenerAdapter(viewModel: self)
        autoMappingListenerAdapter = adapter
        let mapper = UniPackAutoMapper(unipack: pack, listener: adapter, replacer: autoPlayReplacer)
        autoMapper = mapper
        mapper.start()
    }

    /// Swaps the pack's autoPlay with its previous version. A failed swap changes neither file.
    func restoreAutoPlay() {
        guard canRestoreAutoPlay, let pack = unipack as? UniPackFolder, let file = pack.autoPlayFile else { return }

        releaseAutoPlayRunner()
        do {
            try autoPlayReplacer.restore(file)
            pack.reloadAutoPlay()
            toast = PlayToast(message: String(localized: "autoPlayRestored"), offersUndo: true)
        } catch {
            logger.error("restoreAutoPlay: \(error.localizedDescription)")
            toastMessage = String(localized: "autoPlayRestoreFailed")
        }
        rebuildAutoPlayRunner()
    }

    /// The notice's undo: swaps straight back, without asking, since it reverses what was just done.
    func undoAutoPlayChange() {
        restoreAutoPlay()
    }

    fileprivate func finishAutoMapping() {
        releaseAutoMapper()
        rebuildAutoPlayRunner()
    }

    /// Reloading replaces autoPlayTable; a runner still iterating the old elements on its own
    /// thread would race that swap, so it is stopped before the file changes.
    private func releaseAutoPlayRunner() {
        if playMode != .none { switchPlayMode(.none) }
        autoPlayRunner?.stop()
        autoPlayRunner = nil
        autoPlayListenerAdapter = nil
    }

    private func rebuildAutoPlayRunner() {
        guard let pack = unipack as? UniPackFolder else { return }
        if pack.autoPlayExist {
            initAutoPlayRunner(pack: pack)
        }
        refreshAutoPlayBackup()
    }

    private func refreshAutoPlayBackup() {
        autoPlayBackupExists = (unipack as? UniPackFolder)?.autoPlayFile.map(AutoPlayFileReplacer.hasBackup(of:)) ?? false
    }

    private func releaseAutoMapper() {
        autoMapper?.cancel()
        autoMapper = nil
        autoMappingListenerAdapter = nil
        autoMappingActive = false
    }

    // MARK: - Trace Log

    var traceLogSequence: [[(x: Int, y: Int)]] = []

    func traceLogInit() {
        guard let unipack else { return }
        traceLogSequence = Array(repeating: [], count: unipack.chain)
    }

    func clearTraceLog() {
        traceLogInit()
        refreshWatermark()
    }

    private func traceLogLog(x: Int, y: Int) {
        let c = chain.value
        guard c >= 0, c < traceLogSequence.count else { return }
        traceLogSequence[c].append((x: x, y: y))
    }

    /// Set initial checkbox states after loading (mirrors Android initSetting)
    func initSetting() {
        guard let unipack else { return }
        logger.info("initSetting: squareButton=\(unipack.squareButton), keyLedExist=\(unipack.keyLedExist), autoPlayExist=\(unipack.autoPlayExist)")

        // Always restore visible UI state when entering Play.
        scbHideUI.forceSetChecked(false)
        optionViewVisible = true
        isOptionWindowVisible = false

        if unipack.keyLedExist {
            scbFeedbackLight.forceSetChecked(false)
            scbLed.forceSetChecked(true)
        } else {
            scbFeedbackLight.forceSetChecked(true)
        }
        logger.info("initSetting: visible feedback=\(self.scbFeedbackLight.visible), led=\(self.scbLed.visible), autoplay=\(self.scbAutoPlay.visible), trace=\(self.scbTraceLog.visible), record=\(self.scbRecord.visible)")
        proLightMode(scbProLightMode.checked)
        chainBtnsRefresh()
    }

    /// Android parity: toggles chain visibility mode and LED circle channel filtering.
    /// - true: show all chain circles and allow LED channel on circles
    /// - false: show only valid chain range (handled in view) and ignore LED channel on circles
    func proLightMode(_ enabled: Bool) {
        guard let cm = channelManager else { return }
        proLightModeEnabled = enabled
        cm.setCirIgnore(channel: .led, ignore: !enabled)
        refreshLogoFromChannel()
        chainBtnsRefresh()
    }

    /// Register chain change observer to reset multi-mapping indices and refresh chain buttons
    func setupChainObserver() {
        chain.addObserver { [weak self] curr, _ in
            guard let self, let unipack = self.unipack else { return }

            self.chainBtnsRefresh()

            for i in 0..<unipack.buttonX {
                for j in 0..<unipack.buttonY {
                    unipack.soundPush(c: curr, x: i, y: j, num: 0)
                    unipack.ledPush(c: curr, x: i, y: j, num: 0)
                }
            }

            if self.scbRecord.checked {
                let currTime = Self.currentTimeMs()
                self.addRecordLog("d \(currTime - self.recPrevEventMs)")
                self.addRecordLog("chain \(curr + 1)")
                self.recPrevEventMs = currTime
            }

            self.padRenderVersion &+= 1
        }
    }

    /// Update chain button LED states based on current selection
    func chainBtnsRefresh() {
        guard let cm = channelManager else { return }
        for c in 0..<Self.maxChainButtons {
            let y = Self.chainIndexOffset + c
            if c == chain.value {
                cm.add(x: -1, y: y, channel: .chain, color: ChannelManager.noColor, code: Self.LED_RED)
            } else {
                cm.remove(x: -1, y: y, channel: .chain)
            }
            refreshChainFromChannel(index: y)
        }
    }

    func selectChain(_ c: Int) {
        guard chain.range.contains(c) else { return }
        soundEngine?.cancelPendingWormholes()
        chain.setValue(c)
    }

    /// Clears the press light of every pad nobody holds. A held pad goes on sounding and lighting
    /// until its own release.
    func padInit() {
        guard let unipack else { return }
        for i in 0..<unipack.buttonX {
            for j in 0..<unipack.buttonY where !isHeld(x: i, y: j) {
                clearPressedLight(x: i, y: j)
            }
        }
    }

    /// Releases every held pad, for when the touches that hold them will never end here.
    private func releaseAllPads() {
        for hold in Array(padHolds.keys) { releaseHold(hold) }
        padInit()
    }

    /// Clears the pack's lights and ends their endless animations, except those of pads a player
    /// still holds: a player's light goes on until that player's own release, whatever autoplay does.
    func ledInit() {
        guard let unipack, let cm = channelManager else { return }
        let held = ledRunner?.eventOffAll(keeping: playerHoldOwners) ?? LedRunner.Lights()
        for i in 0..<unipack.buttonX {
            for j in 0..<unipack.buttonY where !held.contains(x: i, y: j) {
                cm.remove(x: i, y: j, channel: .led)
                refreshPadFromChannel(x: i, y: j)
            }
        }
        for i in 0..<Self.functionKeyCount where !held.contains(x: -1, y: i) {
            cm.remove(x: -1, y: i, channel: .led)
            if i < Self.circleArraySize {
                refreshChainFromChannel(index: i)
            } else {
                launchpad?.sendFunctionKeyLed(f: i, velocity: 0)
            }
        }
    }

    // MARK: - Pad Touch

    private static let pressedVelocity = 3 // LED_RED

    /// Groups the inputs pressing a pad, keeping autoplay identities separate from player inputs.
    private struct PadHold: Hashable {
        let x: Int
        let y: Int
        let byAutoPlay: Bool
    }
    /// A screen input may omit its identity; its source still distinguishes it from a controller.
    private struct PadInput: Hashable {
        let id: UUID?
        let isController: Bool
    }
    /// Each input owns its sounds and lights across chains. Only press feedback waits for the
    /// last input; repeated presses by the same input keep one owner until its release.
    private var padHolds: [PadHold: [PadInput: UUID]] = [:]

    /// The identities the player's held inputs own their sounds and lights by.
    private var playerHoldOwners: Set<UUID> {
        Set(padHolds.filter { !$0.key.byAutoPlay }.values.flatMap(\.values))
    }

    private func isHeld(x: Int, y: Int) -> Bool {
        padHolds.keys.contains { $0.x == x && $0.y == y }
    }

    /// What the on-screen pad grid (`PadGridView.onPadTouch`) calls for each finger.
    var screenPadTouch: (Int, Int, Bool, UUID) -> Void {
        { x, y, isDown, inputID in
            self.padTouch(x: x, y: y, isDown: isDown, trigger: .pad(.screen), inputID: inputID)
        }
    }

    /// Settings consume new controller presses. A release always passes through; it finds nothing
    /// to end if the options opened after its press, since opening them releases held pads.
    func controllerPadTouch(x: Int, y: Int, isDown: Bool) {
        guard !isDown || !isOptionWindowVisible else { return }
        padTouch(x: x, y: y, isDown: isDown, trigger: .pad(.midi))
    }

    /// `trigger` and `inputID` identify the input whose sounds and lights its release will end.
    func padTouch(x: Int, y: Int, isDown: Bool, trigger: PlayTrigger, inputID: UUID? = nil, ledTimeMs: Int64? = nil) {
        let ledTimeMs = ledTimeMs ?? Int64(CACurrentMediaTime() * 1000)
        guard let unipack, x >= 0, x < unipack.buttonX, y >= 0, y < unipack.buttonY else { return }

        let input = PadInput(id: inputID, isController: trigger == .pad(.midi))
        if isDown {
            guard enable, !isAppAway, !isCovered else { return }
            if trigger == .autoplay, !checkAutoPlaySound(x: x, y: y) { return }
            let hold = PadHold(x: x, y: y, byAutoPlay: trigger == .autoplay)
            let owner = padHolds[hold]?[input] ?? UUID()
            padHolds[hold, default: [:]][input] = owner
            usageSession.playTriggered(trigger)
            reviewSession.triggered(trigger)
            logger.debug("padTouch DOWN x=\(x) y=\(y) chain=\(self.chain.value)")

            if autoPlayRunner?.stepMode == true {
                autoPlayRunner?.stepPadPressed(x: x, y: y)
            }

            // The engine chooses readiness and the buffer atomically for this exact press.
            soundEngine?.soundOn(x: x, y: y, inputID: owner, followWormhole: trigger != .autoplay)

            if scbRecord.checked {
                let currTime = Self.currentTimeMs()
                addRecordLog("d \(currTime - recPrevEventMs)")
                addRecordLog("t \(x + 1) \(y + 1)")
                recPrevEventMs = currTime
            }

            if scbTraceLog.checked {
                traceLogLog(x: x, y: y)
            }
            if scbFeedbackLight.checked {
                if let cm = channelManager {
                    cm.add(x: x, y: y, channel: .pressed, color: ChannelManager.noColor, code: Self.pressedVelocity)
                    refreshPadFromChannel(x: x, y: y)
                } else {
                    setPadColor(x: x, y: y, color: .red)
                }
            }
            ledRunner?.eventOn(x: x, y: y, pressedAt: ledTimeMs, owner: owner)
        } else {
            padRelease(x: x, y: y, byAutoPlay: trigger == .autoplay,
                       input: input, ledTimeMs: ledTimeMs)
        }
    }

    /// `x` and `y` must be a pad of the loaded pack.
    private func padRelease(x: Int, y: Int, byAutoPlay: Bool, input: PadInput, ledTimeMs: Int64? = nil) {
        // An ended touch can be reported again after a fresh press: an input that holds nothing
        // releases nothing, on this pad or another.
        let hold = PadHold(x: x, y: y, byAutoPlay: byAutoPlay)
        guard let owner = padHolds[hold]?.removeValue(forKey: input) else { return }
        if padHolds[hold]?.isEmpty == true { padHolds.removeValue(forKey: hold) }
        soundEngine?.soundOff(x: x, y: y, inputID: owner)
        if !isHeld(x: x, y: y) { clearPressedLight(x: x, y: y) }
        ledRunner?.eventOff(x: x, y: y, releasedAt: ledTimeMs, owner: owner)
    }

    /// Lets go of held controller pads when the options open, which consume new presses, or when the
    /// controller detaches, after which no release arrives.
    /// Autoplay and fingers are not touched here; opening options releases fingers through `inputResetVersion`.
    fileprivate func releaseControllerPads() {
        for hold in Array(padHolds.keys) where !hold.byAutoPlay {
            guard let inputs = padHolds[hold] else { continue }
            for input in inputs.keys where input.isController {
                padRelease(x: hold.x, y: hold.y, byAutoPlay: false, input: input)
            }
        }
    }

    private func releaseHold(_ hold: PadHold, ledTimeMs: Int64? = nil) {
        guard let inputs = padHolds[hold] else { return }
        for input in inputs.keys {
            padRelease(x: hold.x, y: hold.y, byAutoPlay: hold.byAutoPlay,
                       input: input, ledTimeMs: ledTimeMs)
        }
    }

    private func clearPressedLight(x: Int, y: Int) {
        if let cm = channelManager {
            cm.remove(x: x, y: y, channel: .pressed)
            refreshPadFromChannel(x: x, y: y)
        } else {
            clearPadColor(x: x, y: y)
        }
    }

    // MARK: - LED

    func setPadColor(x: Int, y: Int, color: Color) {
        guard x >= 0, x < padColors.count, y >= 0, y < padColors[x].count else { return }
        padColors[x][y] = color
        padRenderVersion &+= 1
    }

    func clearPadColor(x: Int, y: Int) {
        setPadColor(x: x, y: y, color: .clear)
    }

    /// Convert a 32-bit ARGB value to a SwiftUI Color
    private static func colorFromARGB(_ argb: UInt32) -> Color {
        let a = Double((argb >> 24) & 0xFF) / 255.0
        let r = Double((argb >> 16) & 0xFF) / 255.0
        let g = Double((argb >> 8) & 0xFF) / 255.0
        let b = Double(argb & 0xFF) / 255.0
        if a == 0 { return .clear }
        return Color(red: r, green: g, blue: b, opacity: a)
    }

    /// Refresh the displayed pad color from ChannelManager's priority resolution
    func refreshPadFromChannel(x: Int, y: Int) {
        guard enable, let cm = channelManager else { return }
        guard x >= 0, x < padItems.count, y >= 0, y < padItems[x].count else { return }
        if let item = cm.get(x: x, y: y) {
            padItems[x][y] = item
            let color = Self.colorFromARGB(item.color)
            setPadColor(x: x, y: y, color: color)
            launchpad?.sendPadLed(x: x, y: y, velocity: item.code)
        } else {
            padItems[x][y] = nil
            clearPadColor(x: x, y: y)
            launchpad?.sendPadLed(x: x, y: y, velocity: 0)
        }

        // The screen and controller show the same winning channel. A pressed image must not
        // have a lower-priority pack light painted over it.
        if let winner = padItems[x][y], winner.channel == .guide || winner.channel == .led {
            padLedColors[x][y] = Self.colorFromARGB(winner.color)
        } else {
            padLedColors[x][y] = .clear
        }
    }

    /// Refresh the displayed chain color from ChannelManager's priority resolution
    func refreshChainFromChannel(index: Int) {
        guard enable, let cm = channelManager, index >= 0, index < chainColors.count, index < chainItems.count else { return }
        if let item = cm.get(x: -1, y: index) {
            chainItems[index] = item
            chainColors[index] = Self.colorFromARGB(item.color)
            launchpad?.sendFunctionKeyLed(f: index, velocity: item.code)
        } else {
            chainItems[index] = nil
            chainColors[index] = .clear
            launchpad?.sendFunctionKeyLed(f: index, velocity: 0)
        }
    }

    /// The Launchpad logo shows a pack's light only in pro light mode (`cirIgnore` hides it otherwise).
    func refreshLogoFromChannel() {
        guard enable, let cm = channelManager else { return }
        launchpad?.sendFunctionKeyLed(f: Self.logoIndex, velocity: cm.get(x: -1, y: Self.logoIndex)?.code ?? 0)
    }

    /// Remove all guide LEDs from pads and chain indicators, with the pads' countdowns
    func removeAllGuide() {
        guard let unipack, let cm = channelManager else { return }
        padGuideTargets = padGuideTargets.map { $0.map { _ in 0 } }
        for i in 0..<unipack.buttonX {
            for j in 0..<unipack.buttonY {
                cm.remove(x: i, y: j, channel: .guide)
                refreshPadFromChannel(x: i, y: j)
            }
        }
        for i in 0..<Self.circleArraySize {
            cm.remove(x: -1, y: i, channel: .guide)
            refreshChainFromChannel(index: i)
        }
    }

    // MARK: - LED Velocity Constants (matches Android)

    private static let LED_RED_DIM = 1
    private static let LED_RED = 3
    private static let LED_RED_BRIGHT = 5
    private static let LED_WARM = 11
    private static let LED_ORANGE = 17
    private static let LED_YELLOW = 19
    private static let LED_BLUE = 40
    private static let LED_LAVENDER = 43
    private static let LED_CYAN = 52
    private static let LED_LIGHT_BLUE = 55
    private static let LED_GREEN = 61

    // MARK: - Option Window

    func toggleOptionWindow(_ show: Bool? = nil) {
        let showing = show ?? !isOptionWindowVisible
        if showing {
            inputResetVersion += 1
            releaseControllerPads()
        }
        withAnimation(.easeInOut(duration: 0.3)) {
            isOptionWindowVisible = showing
        }
        refreshWatermark()
    }

    // MARK: - Watermark

    func refreshWatermark() {
        guard let cm = channelManager else { return }

        var topBar = [Int](repeating: 0, count: Self.topBarCount)
        let showUi: Bool
        let showUiUnipad: Bool
        let showChain: Bool

        if !isOptionWindowVisible {
            if scbWatermark.checked {
                showUi = false
                showUiUnipad = true
                showChain = true
            } else {
                showUi = false
                showUiUnipad = false
                showChain = false
            }
        } else {
            if !scbHideUI.checked {
                showUi = true
                showUiUnipad = false
                showChain = false
            } else {
                showUi = false
                showUiUnipad = false
                showChain = false
            }
        }

        cm.setCirIgnore(channel: .ui, ignore: !showUi)
        cm.setCirIgnore(channel: .uiUnipad, ignore: !showUiUnipad)
        cm.setCirIgnore(channel: .chain, ignore: !showChain)

        if !isOptionWindowVisible {
            topBar[4] = Self.LED_GREEN
            topBar[5] = Self.LED_BLUE
            topBar[6] = Self.LED_GREEN
            topBar[7] = Self.LED_BLUE
            for i in 0..<Self.topBarCount {
                if topBar[i] != 0 {
                    cm.add(x: -1, y: i, channel: .uiUnipad, color: ChannelManager.noColor, code: topBar[i])
                } else {
                    cm.remove(x: -1, y: i, channel: .uiUnipad)
                }
                refreshChainFromChannel(index: i)
            }
        } else {
            topBar[0] = scbFeedbackLight.locked ? 0 : (scbFeedbackLight.checked ? Self.LED_RED : Self.LED_RED_DIM)
            topBar[1] = scbLed.locked ? 0 : (scbLed.checked ? Self.LED_CYAN : Self.LED_LIGHT_BLUE)
            topBar[2] = scbAutoPlay.locked ? 0 : (scbAutoPlay.checked ? Self.LED_ORANGE : Self.LED_YELLOW)
            topBar[3] = 0
            topBar[4] = scbHideUI.locked ? 0 : (scbHideUI.checked ? Self.LED_RED : Self.LED_RED_DIM)
            topBar[5] = scbWatermark.locked ? 0 : (scbWatermark.checked ? Self.LED_GREEN : Self.LED_WARM)
            topBar[6] = scbProLightMode.locked ? 0 : (scbProLightMode.checked ? Self.LED_BLUE : Self.LED_LAVENDER)
            topBar[7] = Self.LED_RED_BRIGHT
            for i in 0..<Self.topBarCount {
                if topBar[i] != 0 {
                    cm.add(x: -1, y: i, channel: .ui, color: ChannelManager.noColor, code: topBar[i])
                } else {
                    cm.remove(x: -1, y: i, channel: .ui)
                }
                refreshChainFromChannel(index: i)
            }
        }
        chainBtnsRefresh()
    }

    // MARK: - AutoPlay Controls

    func switchPlayMode(_ mode: PlayMode) {
        playbackResumeRequest = nil
        userPausedTimedPlayback = false
        guard let runner = autoPlayRunner else { return }
        let currentMode = playMode

        if mode == currentMode {
            switchPlayMode(.none)
            return
        }

        runner.cancelSuspension()
        suspendedPlayMode = nil

        if mode == .none {
            preparationNotice.closeAutoPlay()
            runner.practiceGuide = false
            runner.stepMode = false
            runner.resetStepState()
            runner.playmode = false
            removeAllGuide()
            if runner.active { runner.stop() }
            ledInit()
            isPracticeMode = false
            isAutoPlayPlaying = false
            scbAutoPlay.setCheckedSilently(false)
            autoPlayControlVisible = false
            restorePlaybackLights()
            refreshWatermark()
            return
        }

        if mode == .autoPlay {
            preparationNotice.openAutoPlay()
            if !canStartAutoPlay || preparationNotice.hint == .outputStopped {
                // Choosing autoplay leaves the performance out even before Play starts it.
                reviewSession.autoPlayTurnedOn()
                // The stopped runner is not paused: the later Play sets every flag and launch()
                // samples the song clock. Toggling `playmode` here would read the clock now.
                runner.stop()
                runner.practiceGuide = false
                runner.stepMode = false
                isPracticeMode = false
                isAutoPlayPlaying = false
                autoPlayProgress = 0
                scbAutoPlay.setCheckedSilently(true)
                autoPlayControlVisible = unipack?.squareButton == true
                removeAllGuide()
                refreshWatermark()
                return
            }
            preparationNotice.startAutoPlay()
        } else {
            preparationNotice.closeAutoPlay()
        }

        if currentMode == .none || !runner.active {
            restorePlaybackLights()
            applyModeFlags(runner, mode)
            scbAutoPlay.setCheckedSilently(true)
            if let unipack {
                autoPlayControlVisible = unipack.squareButton
            }
            runner.launch()
        } else {
            applyModeFlags(runner, mode)
        }
        if isAppAway || isCovered || soundEngine?.isPlaybackSuppressed == true { suspendPlayback() }
        refreshWatermark()
    }

    private func applyModeFlags(_ runner: AutoPlayRunner, _ mode: PlayMode) {
        switch mode {
        case .autoPlay:
            reviewSession.autoPlayTurnedOn()
            runner.prepareStepForAutoplay()
            runner.practiceGuide = false
            runner.stepMode = false
            runner.resetStepState(preservingPendingAutoplay: true)
            removeAllGuide()
            runner.playmode = true
            isPracticeMode = false
            isAutoPlayPlaying = true
            runner.beforeStartPlaying = true
        case .guidePlay:
            runner.prepareStepForGuide()
            runner.practiceGuide = true
            removeAllGuide()
            runner.playmode = true
            isPracticeMode = true
            isAutoPlayPlaying = true
            runner.beforeStartPlaying = true
        case .stepPractice:
            runner.leaveTimedGuide()
            runner.practiceGuide = true
            runner.playmode = false
            isPracticeMode = true
            isAutoPlayPlaying = false
            runner.stepMode = true
        case .none:
            break
        }
    }

    func cyclePlayMode() {
        guard !scbAutoPlay.locked else { return }
        switch playMode {
        case .none: switchPlayMode(.autoPlay)
        case .autoPlay: switchPlayMode(.guidePlay)
        case .guidePlay: switchPlayMode(.stepPractice)
        case .stepPractice: switchPlayMode(.none)
        }
    }

    func autoPlayResume() {
        resumeAutoPlay()
    }

    func autoPlayPause() {
        pauseAutoPlay()
    }

    fileprivate func restorePlaybackLights() {
        let hasLED = unipack?.keyLedExist == true
        if hasLED { scbLed.forceSetChecked(true) }
        // Preserve held inputs without invoking the feedback callback's padInit.
        scbFeedbackLight.setCheckedSilently(!hasLED)
    }

    private func resumeAutoPlay() {
        guard enable, !isAppAway, !isCovered, let engine = soundEngine,
              let runner = autoPlayRunner else { return }
        if !runner.practiceGuide, !canStartAutoPlay {
            preparationNotice.openAutoPlay()
            return
        }
        let request = UUID()
        playbackResumeRequest = request
        engine.requestPlayback { [weak self, weak engine, weak runner] ready in
            guard let self, self.playbackResumeRequest == request else { return }
            self.playbackResumeRequest = nil
            guard ready, self.enable, !self.isAppAway, !self.isCovered,
                  let engine, self.soundEngine === engine,
                  let runner, self.autoPlayRunner === runner else { return }
            if !runner.practiceGuide, !self.preparationNotice.startAutoPlay() { return }
            self.resumeAutoPlayWithSound(runner)
        }
    }

    private func resumeAutoPlayWithSound(_ runner: AutoPlayRunner) {
        if !runner.active {
            suspendedPlayMode = nil
            userPausedTimedPlayback = false
            runner.practiceGuide = isPracticeMode
            runner.stepMode = false
            runner.playmode = true
            runner.beforeStartPlaying = true
            isAutoPlayPlaying = true
            runner.launch()
            restorePlaybackLights()
            refreshWatermark()
            return
        }
        if let mode = suspendedPlayMode {
            // Play is an explicit request to start, even if the user paused before leaving. A
            // paused guide returns to timed guidance before the suspension ends, so its step
            // guides are not shown again first. Step practice instead resumes listening for a
            // fresh pad in the same mode.
            if userPausedTimedPlayback && mode == .stepPractice {
                runner.prepareStepForGuide()
                removeAllGuide()
            }
            runner.resumeFromSuspension()
            runner.playmode = mode != .stepPractice || userPausedTimedPlayback
            userPausedTimedPlayback = false
            suspendedPlayMode = nil
            isAutoPlayPlaying = runner.playmode
            refreshWatermark()
            return
        }
        userPausedTimedPlayback = false
        if runner.practiceGuide {
            runner.prepareStepForGuide()
        } else {
            runner.stepMode = false
            runner.resetStepState(preservingPendingAutoplay: true)
        }
        removeAllGuide()
        ledInit()
        runner.playmode = true
        isAutoPlayPlaying = true
        restorePlaybackLights()
        refreshWatermark()
        runner.beforeStartPlaying = true
    }

    private func pauseAutoPlay() {
        preparationNotice.pauseAutoPlay()
        playbackResumeRequest = nil
        guard let runner = autoPlayRunner else { return }
        userPausedTimedPlayback = userPausedTimedPlayback || runner.playmode
        runner.playmode = false
        ledInit()
        isAutoPlayPlaying = false
        if playMode == .stepPractice {
            runner.stepMode = true
        }
    }

    /// Every interruption requires a new user request, even when audio becomes available again.
    private func handleAudioInterruption(_ interruption: SoundEngine.Interruption) {
        guard enable else { return }
        if case .began = interruption { suspendPlayback() }
    }

    private func suspendPlayback() {
        preparationNotice.pauseAutoPlay()
        playbackResumeRequest = nil
        guard enable else { return }
        inputResetVersion += 1
        if suspendedPlayMode == nil, playMode != .none {
            suspendedPlayMode = playMode
            autoPlayRunner?.suspend()
        }
        isAutoPlayPlaying = false
        releaseAllPads()
        soundEngine?.stopAllPlayback()
        ledRunner?.discardAll()
        discardPendingDeviceLights(repaintCurrentScreen: true)
        ledInit()
        removeAllGuide()
    }

    private func discardPendingDeviceLights(repaintCurrentScreen: Bool = false) {
        guard !isCovered, ownsMidiController || repaintCurrentScreen else { return }
        let manager = MidiManager.shared
        let nextScreen = ownsMidiController ? nil : manager.controller
        manager.discardPendingLights()
        // A new screen may have attached before Play disappears. Drop the old pack's backlog,
        // then recreate that screen's clear and watermark after the cancellation in the same FIFO.
        nextScreen?.onAttach()
    }

    func autoPlayPrev() {
        ledInit()
        removeAllGuide()
        autoPlayRunner?.progressOffset(-40)
    }

    func autoPlayNext() {
        ledInit()
        removeAllGuide()
        autoPlayRunner?.progressOffset(40)
    }

    // MARK: - MIDI Controller

    private var midiControllerAdapter: PlayMidiControllerAdapter?

    func setupMidiController() {
        let adapter = PlayMidiControllerAdapter(viewModel: self)
        midiControllerAdapter = adapter
        MidiManager.shared.controller = adapter
        if MidiManager.shared.isConnected {
            adapter.onAttach()
        }
    }

    func redrawAllLaunchpadLeds() {
        guard let unipack, let cm = channelManager, let driver = launchpad else { return }
        driver.sendClearLed()
        for x in 0..<unipack.buttonX {
            for y in 0..<unipack.buttonY {
                if let item = cm.get(x: x, y: y) {
                    driver.sendPadLed(x: x, y: y, velocity: item.code)
                } else {
                    driver.sendPadLed(x: x, y: y, velocity: 0)
                }
            }
        }
        for i in 0..<Self.circleArraySize {
            if let item = cm.get(x: -1, y: i) {
                driver.sendFunctionKeyLed(f: i, velocity: item.code)
            } else {
                driver.sendFunctionKeyLed(f: i, velocity: 0)
            }
        }
        // sendClearLed turned the logo off already.
        if let logo = cm.get(x: -1, y: Self.logoIndex) {
            driver.sendFunctionKeyLed(f: Self.logoIndex, velocity: logo.code)
        }
    }

    func handleFunctionKeyTouch(f: Int, upDown: Bool) {
        guard upDown else { return }

        if !isOptionWindowVisible {
            switch f {
            case 0: scbFeedbackLight.toggleChecked()
            case 1: scbLed.toggleChecked()
            case 2: cyclePlayMode()
            case 3: toggleOptionWindow()
            case 4, 5, 6, 7: scbWatermark.toggleChecked()
            default: break
            }
        } else {
            if f < Self.topBarCount {
                switch f {
                case 0: scbFeedbackLight.toggleChecked()
                case 1: scbLed.toggleChecked()
                case 2: cyclePlayMode()
                case 3: toggleOptionWindow()
                case 4: scbHideUI.toggleChecked()
                case 5: scbWatermark.toggleChecked()
                case 6: scbProLightMode.toggleChecked()
                case 7: requestQuit(byPerson: true)
                default: break
                }
            } else if f >= Self.chainIndexOffset, f < Self.chainIndexOffset + Self.topBarCount {
                setVolume(level: Self.chainIndexOffset + Self.volumeLevels - f)
            }
        }
    }

    /// Asks the play screen to close; `quitIsByPerson` tells a person's choice from a failure.
    private(set) var quitRequested = false
    private(set) var quitIsByPerson = false

    private func requestQuit(byPerson: Bool) {
        quitIsByPerson = byPerson
        quitRequested = true
    }

    /// The person chose to leave the performance; the screen closes next.
    func leftByPerson() {
        reviewSession.quitByPerson()
    }

    /// The play screen finished leaving; the screen under it is in full view.
    func screenLeft() {
        reviewSession.screenLeft()
    }

    // MARK: - Volume Control

    func setVolume(level: Int) {
        #if canImport(UIKit)
        let maxLevel = Float(Self.volumeLevels)
        let newVolume = Float(max(0, min(level, Self.volumeLevels))) / maxLevel
        MPVolumeViewHelper.setVolume(newVolume)
        updateVolumeUI()
        #endif
    }

    func updateVolumeUI() {
        guard let cm = channelManager else { return }
        #if canImport(UIKit)
        let volume = AVAudioSession.sharedInstance().outputVolume
        var level = Int((volume * Float(Self.volumeLevels)).rounded()) + 1
        if level == 1 { level = 0 }
        for c in 0..<Self.topBarCount {
            let y = Self.chainIndexOffset + c
            let threshold = Self.topBarCount - level
            if c >= threshold {
                cm.add(x: -1, y: y, channel: .ui, color: ChannelManager.noColor, code: Self.LED_BLUE)
            } else {
                cm.remove(x: -1, y: y, channel: .ui)
            }
            refreshChainFromChannel(index: y)
        }
        #endif
    }

    // MARK: - Volume Observer

    private var volumeObservation: NSKeyValueObservation?

    var isWatchingVolume: Bool { volumeObservation != nil }

    func startVolumeObserver() {
        #if canImport(UIKit)
        // SoundEngine keeps the session active: it takes it back after an interruption and activates
        // it again, off the main thread, when the app comes back.
        volumeObservation = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.updateVolumeUI()
            }
        }
        #endif
    }

    func stopVolumeObserver() {
        volumeObservation?.invalidate()
        volumeObservation = nil
    }

    // MARK: - Lifecycle

    func onPause() {
        isAppAway = true
        reviewSession.setInFront(false)
        suspendPlayback()
        autoPlayRunner?.appWentAway()
        ledRunner?.appWentAway()
        launchpad?.sendClearLed()
        if let adapter = midiControllerAdapter {
            MidiManager.shared.removeController(adapter)
        }
        stopVolumeObserver()
    }

    func onResume() {
        guard enable else { return }
        isAppAway = false
        reviewSession.setInFront(!isCovered)
        autoPlayRunner?.appReturned()
        ledRunner?.appReturned()
        soundEngine?.appBecameActive()
        // A covered screen leaves the launchpad and the volume to the screen on top until it is shown.
        guard uiLoaded, !isCovered else { return }
        setupMidiController()
        redrawAllLaunchpadLeds()
        startVolumeObserver()
    }

    /// Keeps the window layout that crash reports and the next `pack_load`, `play_start` or
    /// `play_end` carry.
    func screenLayoutChanged(_ layout: ScreenLayout?) {
        usageSession.screenLayoutChanged(layout)
        crashKeys.screenLayoutChanged(layout)
    }

    // MARK: - Covered by another screen

    /// Another screen was pushed over this one (the device screen opened from the connection banner).
    @ObservationIgnored private var isCovered = false
    @ObservationIgnored private var quitsWhenShown = false

    /// The performance stays, paused, for when this screen is shown again: held pads are released,
    /// a playing autoplay pauses, and the launchpad and the volume buttons go to the screen on top.
    func screenCovered() {
        guard enable, !isCovered else { return }
        onPause()
        isCovered = true
        crashKeys.screenCovered()
#if DEBUG || UNIPAD_RELEASE_TESTS
        ReleaseTestSupport.soundLoadGate?.playScreenCovered()
#endif
    }

    /// Restore the controller connection; playback still waits for an explicit user request.
    func screenShown() {
        guard enable, isCovered else { return }
        isCovered = false
        crashKeys.screenShown()
        onResume()
        if quitsWhenShown { requestQuit(byPerson: false) }
    }

    /// The launchpad this screen lights; none while another screen covers it and has the launchpad.
    private var ownsMidiController: Bool {
        guard let adapter = midiControllerAdapter else { return false }
        return MidiManager.shared.controller === adapter
    }

    fileprivate var launchpad: MidiDriver? {
        isCovered || !ownsMidiController ? nil : MidiManager.shared.driver
    }

    // MARK: - Cleanup

    /// The screen is gone for good. Safe to call more than once.
    func cleanup() {
        playbackResumeRequest = nil
        userPausedTimedPlayback = false
        guard enable else { return }
        discardPendingDeviceLights(repaintCurrentScreen: true)
        suspendedPlayMode = nil
        inputResetVersion += 1
        traceLogSequence = []
        scbTraceLog.setCheckedSilently(false)
        padHolds.removeAll()
        startReady = false
        uiLoaded = false
        isAutoPlayPlaying = false
        soundOutputPrepared = false
        soundLoadingActive = false
        soundPreparationReported = false
        soundLoadingProgress = 0
        soundLoadingMax = 0
        soundLoadFailure = nil
        soundLoadNotice = nil
        soundLoadDetails = nil
        preparationNotice = SoundPreparationNotice()
        scbLed.setCheckedSilently(false)
        usageSession.ended()
        reviewSession.closed()
        enable = false
        stopVolumeObserver()
        if let adapter = midiControllerAdapter {
            MidiManager.shared.removeController(adapter)
            midiControllerAdapter = nil
        }
        releaseAutoMapper()
        autoPlayRunner?.stop()
        ledRunner?.stop()
        soundEngine?.destroy()
#if DEBUG || UNIPAD_RELEASE_TESTS
        ReleaseTestSupport.soundLoadGate?.cancel()
        ReleaseTestSupport.preparationGate?.cancel()
        releaseTestSoundStop = nil
#endif
        chain.clearObservers()
        // Last, so a crash in the teardown on this thread still reports the play window. The
        // sound engine stops on its worker, which nothing here waits for.
        crashKeys.screenClosed()
    }

    func startLedRunner() {
        ledRunner?.launch()
    }

    func startAutoPlay() {
        if playMode == .none { switchPlayMode(.autoPlay) } else { resumeAutoPlay() }
    }

    func stopAutoPlay() {
        preparationNotice.closeAutoPlay()
        playbackResumeRequest = nil
        userPausedTimedPlayback = false
        autoPlayRunner?.stop()
        autoPlayControlVisible = false
        isAutoPlayPlaying = false
        removeAllGuide()
    }

    /// Structure, lights, MIDI and settings are ready before the first decode. Finishing sound
    /// preparation must not reset an option, held pad or chain the player changed meanwhile.
    private func makePlayControlsReady() {
        guard enable, !startReady else { return }
        startReady = true
        uiLoaded = true
        initSetting()
        updateVolumeUI()
        guard !isCovered, !isAppAway else { return }
        setupMidiController()
        startVolumeObserver()
    }

    func onSoundPreparationStarted(soundCount: Int) {
        guard enable else { return }
        soundOutputPrepared = true
        soundLoadingMax = max(soundLoadingMax, soundCount)
        // The structure and a usable engine are available. File failures can still leave a
        // playable light-only performance; they are reported separately from opening the pack.
        usageSession.loadSucceeded()
    }

    func onSoundPreparationUpdate(_ snapshot: SoundPreparation) {
        guard enable, snapshot.revision >= preparationNotice.preparation.revision else { return }
        let lost = preparationNotice.autoPlayPlaying
            ? preparationNotice.successfulAtStart.first { snapshot.states[$0] != .ready } : nil
        let previousChainState = preparationNotice.preparation.state(chain: chain.value)
        preparationNotice.update(snapshot)
        let nextChainState = snapshot.state(chain: chain.value)
        if previousChainState != nextChainState, nextChainState == .ready || nextChainState == .failed,
           !(snapshot.isSettled && snapshot.report.entries.isEmpty) {
            #if canImport(UIKit)
            let announcement = NSAttributedString(string: String(localized:
                "sound_preparation_chain \(chain.value + 1) \(snapshot.percent(chain: chain.value))"),
                attributes: [.accessibilitySpeechQueueAnnouncement: true])
            UIAccessibility.post(notification: .announcement, argument: announcement)
            #endif
        }
        soundLoadingMax = preparationNotice.preparation.total
        soundLoadingProgress = preparationNotice.preparation.successful
        soundLoadingActive = !soundPreparationReported || preparationNotice.progressVisible
        let report = snapshot.report
        soundLoadFailure = snapshot.isSettled && report.nothingPlays ? report : nil
        soundLoadNotice = !report.entries.isEmpty && soundLoadFailure == nil ? report : nil
        if let lost, preparationNotice.neededSoundLost(lost) { stopAutoPlayAfterSoundLoss() }
    }

    func onSoundLoadingComplete(_ report: SoundLoadReport = SoundLoadReport()) {
        guard enable else { return }
        soundPreparationReported = true
        var result = report
        if let snapshot = soundEngine?.preparationSnapshot {
            onSoundPreparationUpdate(snapshot)
            result = snapshot.report
        }
        soundLoadingActive = false
        soundLoadFailure = result.nothingPlays ? result : nil
        soundLoadNotice = !result.entries.isEmpty && !result.nothingPlays ? result : nil
#if DEBUG || UNIPAD_RELEASE_TESTS
        defer { ReleaseTestSupport.soundLoadGate?.completed(failed: soundLoadFailure != nil, covered: isCovered) }
#endif
        usageSession.loadSucceeded()
        // Only a pack none of whose sounds can play is a failed pack; one missing file is not.
        if result.nothingPlays { reviewSession.failed() } else { reviewSession.ready() }
        makePlayControlsReady()
    }

    var canStartAutoPlay: Bool { soundOutputPrepared && preparationNotice.autoPlaySettled }

    var soundFailureSummary: String {
        let count = preparationNotice.preparation.report.entries.count
        return count == 1 ? String(localized: "sound_preparation_failed_one")
            : String(localized: "sound_preparation_failed \(count)")
    }

    /// What the menu's sound row says and its red mark stands for: why playback stopped, else how
    /// many sounds failed; nil when nothing went wrong.
    var soundProblemSummary: String? {
        if let soundStopReason { return soundStopReason }
        return preparationNotice.preparation.report.entries.isEmpty ? nil : soundFailureSummary
    }

    var autoPlayPreparationHint: String? { localizedPreparationHint(preparationNotice.hint) }

    /// Why playback stopped, while it stays stopped; the status shows it as its failure icon and the
    /// menu spells it out.
    var soundStopReason: String? {
        switch preparationNotice.hint {
        case .autoStopped, .outputStopped: autoPlayPreparationHint
        default: nil
        }
    }

    private func localizedPreparationHint(_ hint: SoundPreparationNotice.Hint?) -> String? {
        switch hint {
        case .autoLoading: String(localized: "sound_preparation_auto_loading")
        case .autoReady: String(localized: "sound_preparation_auto_ready")
        case .autoPartial: String(localized: "sound_preparation_auto_partial")
        case .autoSilent: String(localized: "sound_preparation_auto_silent")
        case .autoNeeded: String(localized: "sound_preparation_auto_needed")
        case .autoPlayingPartial: String(localized: "sound_preparation_auto_playing_partial")
        case .autoPlayingSilent: String(localized: "sound_preparation_auto_playing_silent")
        case .autoStopped: String(localized: "sound_preparation_auto_stopped")
        case .outputStopped: String(localized: "sound_preparation_output_stopped")
        case nil: nil
        }
    }

    private func checkAutoPlaySound(x: Int, y: Int) -> Bool {
        guard let pack = unipack, let engine = soundEngine,
              let sound = pack.soundGet(c: chain.value, x: x, y: y) else { return true }
        let identity = engine.identity(for: sound)
        guard preparationNotice.successfulAtStart.contains(identity), !engine.hasPreparedSound(sound) else { return true }
        engine.invalidatePreparedFile(identity)
        if preparationNotice.neededSoundLost(identity) { stopAutoPlayAfterSoundLoss() }
        return false
    }

    private func stopAutoPlayAfterSoundLoss() {
        playbackResumeRequest = nil
        autoPlayRunner?.stop()
        isAutoPlayPlaying = false
        autoPlayProgress = 0
        removeAllGuide()
        ledInit()
    }

#if DEBUG || UNIPAD_RELEASE_TESTS
    /// Takes the path a real stop takes: an output that failed to restart, or the first sound
    /// autoplay started with going missing while it plays, which, as in checkAutoPlaySound, marks
    /// that file failed before the song stops.
    private func stopForReleaseTest(_ kind: ReleaseTestSoundStop.Kind) {
        switch kind {
        case .output:
            handleOutputRecovery(false)
        case .autoplay:
            guard let engine = soundEngine,
                  let identity = preparationNotice.successfulAtStart.sorted().first else { return }
            engine.invalidatePreparedFile(identity)
            if preparationNotice.neededSoundLost(identity) { stopAutoPlayAfterSoundLoss() }
        }
    }
#endif

    private func handleOutputRecovery(_ recovered: Bool) {
        guard enable else { return }
        if recovered {
            preparationNotice.outputRecovered()
            return
        }
        // A press retries the restart about once a second while the output stays stopped. Only the
        // first failure clears inputs and lights; later ones would wipe a silent performance again.
        guard !preparationNotice.isOutputStopped else { return }
        playbackResumeRequest = nil
        userPausedTimedPlayback = false
        suspendedPlayMode = nil
        autoPlayRunner?.stop()
        isAutoPlayPlaying = false
        autoPlayProgress = 0
        inputResetVersion += 1
        releaseAllPads()
        soundEngine?.stopAllPlayback()
        ledRunner?.discardAll()
        discardPendingDeviceLights(repaintCurrentScreen: true)
        ledInit()
        removeAllGuide()
        preparationNotice.outputFailed()
    }

    func onSoundLoadingFailed() {
        guard enable else { return }
        soundPreparationReported = true
        soundLoadingActive = false
        usageSession.loadFailed(.soundEngine)
        reviewSession.failed()
        toastMessage = String(localized: "outOfCPU")
        // PlayView closes the screen on top, which is not this one while another covers it.
        if isCovered { quitsWhenShown = true } else { requestQuit(byPerson: false) }
    }

    /// One line per reason, with how many files it covers, in a fixed order.
    static func soundLoadSummary(_ report: SoundLoadReport) -> [String] {
        SoundLoadReport.Failure.allCases.compactMap { failure in
            let count = report.count(failure)
            guard count > 0 else { return nil }
            switch failure {
            case .tooLarge: return String(localized: "sound_load_too_large \(count)")
            case .unreadable: return String(localized: "sound_load_unreadable \(count)")
            case .undecodable: return String(localized: "sound_load_undecodable \(count)")
            case .outOfMemory: return String(localized: "sound_load_out_of_memory \(count)")
            }
        }
    }

    static func soundLoadReason(_ failure: SoundLoadReport.Failure) -> String {
        switch failure {
        case .tooLarge: String(localized: "sound_load_reason_too_large")
        case .unreadable: String(localized: "sound_load_reason_unreadable")
        case .undecodable: String(localized: "sound_load_reason_undecodable")
        case .outOfMemory: String(localized: "sound_load_reason_out_of_memory")
        }
    }

    func onLoadFailed(_ error: Error) {
        unipackLoadError = error.localizedDescription
        usageSession.loadFailed(UsageErrorType.classify(error))
        if !error.isPersonCancellation { reviewSession.failed() }
    }
}

// MARK: - Sound Loading Adapter

final class SoundLoadingAdapter: SoundEngine.LoadingListener {
    // Only weak storage is released here; no callback or UI work needs the main actor.
    // Implicit isolated destruction enters Swift's task-local cleanup crash on older runtimes
    // (swift#88036), including when SoundEngine releases this listener during its own teardown.
    nonisolated deinit {}

    private weak var viewModel: PlayViewModel?

    init(viewModel: PlayViewModel) {
        self.viewModel = viewModel
    }

    func onStart(soundCount: Int) {
        Task { @MainActor [weak self] in
            self?.viewModel?.onSoundPreparationStarted(soundCount: soundCount)
        }
    }

    // Absolute snapshots own progress; a failed file must not increment the success count.
    func onProgressTick() {}

    func onPreparationUpdate(_ preparation: SoundPreparation) {
        Task { @MainActor [weak self] in self?.viewModel?.onSoundPreparationUpdate(preparation) }
    }

    func onEnd(_ report: SoundLoadReport) {
        Task { @MainActor [weak self] in
            self?.viewModel?.onSoundLoadingComplete(report)
        }
    }

    func onException(_ error: Error) {
        Task { @MainActor [weak self] in
            self?.viewModel?.onSoundLoadingFailed()
        }
    }
}

// MARK: - LED Listener Adapter

/// Internal so the LED timing test can record what LedRunner hands over before passing it on.
final class LedListenerAdapter: LedRunner.Listener {
    private weak var viewModel: PlayViewModel?

    init(viewModel: PlayViewModel) {
        self.viewModel = viewModel
    }

    nonisolated func onLedBatch(_ events: [LedRunner.LedEvent]) {
        deliver(events, generation: nil)
    }

    nonisolated func onLedBatch(_ events: [LedRunner.LedEvent], generation: UInt64) {
        deliver(events, generation: generation)
    }

    nonisolated private func deliver(_ events: [LedRunner.LedEvent], generation: UInt64?) {
        Task { @MainActor [weak self] in
            // A batch the runner worked out just before it was stopped (lights turned off, the screen
            // left) arrives after the lights were cleared, and must not light them again.
            guard let vm = self?.viewModel, let cm = vm.channelManager, vm.ledRunner?.active == true else { return }
            if let generation, vm.ledRunner?.isCurrentGeneration(generation) != true { return }
            for event in events {
                switch event {
                case .padOn(let x, let y, let color, let velocity):
                    cm.add(x: x, y: y, channel: .led, color: color, code: velocity)
                    vm.refreshPadFromChannel(x: x, y: y)
                case .padOff(let x, let y):
                    cm.remove(x: x, y: y, channel: .led)
                    vm.refreshPadFromChannel(x: x, y: y)
                case .chainOn(let c, let color, let velocity):
                    if c == PlayViewModel.logoIndex {
                        cm.add(x: -1, y: c, channel: .led, color: color, code: velocity)
                        if vm.proLightModeEnabled { vm.refreshLogoFromChannel() }
                        continue
                    }
                    guard c >= 0, c < vm.chainColors.count else { continue }
                    cm.add(x: -1, y: c, channel: .led, color: color, code: velocity)
                    vm.refreshChainFromChannel(index: c)
                case .chainOff(let c):
                    if c == PlayViewModel.logoIndex {
                        cm.remove(x: -1, y: c, channel: .led)
                        if vm.proLightModeEnabled { vm.refreshLogoFromChannel() }
                        continue
                    }
                    guard c >= 0, c < vm.chainColors.count else { continue }
                    cm.remove(x: -1, y: c, channel: .led)
                    vm.refreshChainFromChannel(index: c)
                }
            }
        }
    }
}

// MARK: - AutoPlay Listener Adapter

@MainActor
private final class AutoPlayListenerAdapter: AutoPlayRunner.Listener {
    private weak var viewModel: PlayViewModel?

    init(viewModel: PlayViewModel) {
        self.viewModel = viewModel
    }

    func onStart() {
        guard let vm = viewModel else { return }
        vm.autoPlayProgress = 0
        if let unipack = vm.unipack, unipack.squareButton {
            vm.autoPlayControlVisible = true
        }
    }

    func onPadTouchOn(x: Int, y: Int, inputID: UUID) {
        viewModel?.padTouch(x: x, y: y, isDown: true, trigger: .autoplay, inputID: inputID)
    }

    func onPadTouchOff(x: Int, y: Int, inputIDs: [UUID]) {
        for inputID in inputIDs {
            onPadTouchCancel(x: x, y: y, inputID: inputID)
        }
    }

    func onPadTouchOn(x: Int, y: Int, inputID: UUID, scheduledAtMs: Int64) {
        viewModel?.padTouch(x: x, y: y, isDown: true, trigger: .autoplay, inputID: inputID, ledTimeMs: scheduledAtMs)
    }

    func onPadTouchOff(x: Int, y: Int, inputIDs: [UUID], scheduledAtMs: Int64) {
        for inputID in inputIDs {
            viewModel?.padTouch(x: x, y: y, isDown: false, trigger: .autoplay, inputID: inputID, ledTimeMs: scheduledAtMs)
        }
    }

    func onPadTouchCancel(x: Int, y: Int, inputID: UUID) {
        viewModel?.padTouch(x: x, y: y, isDown: false, trigger: .autoplay, inputID: inputID)
    }

    func onInputTimeThrough(_ at: Int64?) {
        viewModel?.ledRunner?.setInputTimeThrough(at)
    }

    func onChainChange(c: Int) {
        viewModel?.chain.setValue(c)
    }

    private static let guideVelocity = 17 // LED_ORANGE

    func onGuidePadOn(x: Int, y: Int, targetWallTimeMs: Int64) {
        guard let vm = viewModel, let cm = vm.channelManager else { return }
        cm.add(x: x, y: y, channel: .guide, color: ChannelManager.noColor, code: Self.guideVelocity)
        vm.refreshPadFromChannel(x: x, y: y)
        if x >= 0, x < vm.padGuideTargets.count, y >= 0, y < vm.padGuideTargets[x].count {
            vm.padGuideTargets[x][y] = targetWallTimeMs
        }
    }

    func onGuidePadOff(x: Int, y: Int) {
        guard let vm = viewModel, let cm = vm.channelManager else { return }
        cm.remove(x: x, y: y, channel: .guide)
        vm.refreshPadFromChannel(x: x, y: y)
        if x >= 0, x < vm.padGuideTargets.count, y >= 0, y < vm.padGuideTargets[x].count {
            vm.padGuideTargets[x][y] = 0
        }
    }

    func onGuideLedUpdate(x: Int, y: Int, velocity: Int) {
        // The countdown ramp (1, 2, 3, 21) goes to the launchpad only, as on Android; writing it
        // into the GUIDE channel faded the on-screen guide pad from orange to white and green.
        viewModel?.launchpad?.sendPadLed(x: x, y: y, velocity: velocity)
    }

    func onGuideChainOn(c: Int) {
        guard let vm = viewModel, let cm = vm.channelManager else { return }
        let index = PlayViewModel.chainIndexOffset + c
        cm.add(x: -1, y: index, channel: .guide, color: ChannelManager.noColor, code: Self.guideVelocity)
        vm.refreshChainFromChannel(index: index)
    }

    func onRemoveGuide() {
        viewModel?.removeAllGuide()
    }

    func chainButsRefresh() {
        viewModel?.chainBtnsRefresh()
    }

    func onProgressUpdate(progress: Int) {
        viewModel?.autoPlayProgress = progress
    }

    func onEnd() {
        guard let vm = viewModel else { return }
        vm.preparationNotice.closeAutoPlay()
        vm.isAutoPlayPlaying = false
        vm.autoPlayRunner?.practiceGuide = false
        vm.autoPlayRunner?.stepMode = false
        vm.isPracticeMode = false
        vm.scbAutoPlay.setCheckedSilently(false)
        vm.autoPlayControlVisible = false
        vm.restorePlaybackLights()
        vm.refreshWatermark()
    }
}

// MARK: - MIDI Controller Adapter

private final class PlayMidiControllerAdapter: MidiController {
    private weak var viewModel: PlayViewModel?

    init(viewModel: PlayViewModel) {
        self.viewModel = viewModel
    }

    func onAttach() {
        Task { @MainActor [weak self] in
            guard let vm = self?.viewModel else { return }
            // A connection is not a chain change: each pad keeps its place in its sounds and lights.
            vm.redrawAllLaunchpadLeds()
            vm.refreshWatermark()
        }
    }

    func onDetach() {
        Task { @MainActor [weak self] in
            self?.viewModel?.releaseControllerPads()
        }
    }

    func onPadTouch(x: Int, y: Int, upDown: Bool, velocity: Int) {
        Task { @MainActor [weak self] in
            self?.viewModel?.controllerPadTouch(x: x, y: y, isDown: upDown)
        }
    }

    func onChainTouch(c: Int, upDown: Bool) {
        Task { @MainActor [weak self] in
            guard let vm = self?.viewModel else { return }
            if !vm.isOptionWindowVisible && upDown {
                if let unipack = vm.unipack, unipack.chain > c {
                    vm.selectChain(c)
                }
            }
        }
    }

    func onFunctionKeyTouch(f: Int, upDown: Bool) {
        Task { @MainActor [weak self] in
            self?.viewModel?.handleFunctionKeyTouch(f: f, upDown: upDown)
        }
    }

    func onUnknownEvent(cmd: Int, sig: Int, note: Int, velocity: Int) {
        Task { @MainActor [weak self] in
            guard let vm = self?.viewModel else { return }
            // Launchpad Pro went back to Live mode: draw the current lights on it again.
            if cmd == 7 && sig == 46 && note == 0 && velocity == -9 {
                vm.redrawAllLaunchpadLeds()
                vm.refreshWatermark()
            }
        }
    }
}

/// A notice on the play screen, with an undo for a change to the pack's autoPlay.
nonisolated struct PlayToast: Equatable {
    let message: String
    var offersUndo = false
    private let id = UUID()

    init(message: String, offersUndo: Bool = false) {
        self.message = message
        self.offersUndo = offersUndo
    }
}

private final class AutoMappingListenerAdapter: UniPackAutoMapperListener {
    private weak var viewModel: PlayViewModel?

    init(viewModel: PlayViewModel) {
        self.viewModel = viewModel
    }

    func onStart() {
        viewModel?.autoMappingActive = true
    }

    func onGetWorkSize(_ size: Int) {
        viewModel?.autoMappingMax = size
    }

    func onProgress(_ progress: Int) {
        viewModel?.autoMappingProgress = progress
    }

    func onDone() {
        viewModel?.toast = PlayToast(message: String(localized: "autoMappingSaved"), offersUndo: true)
        viewModel?.finishAutoMapping()
    }

    func onException(_ error: Error) {
        viewModel?.toastMessage = (error as? AutoMapperError)?.localizedDescription ?? String(localized: "autoMappingFailed")
        viewModel?.finishAutoMapping()
    }
}
