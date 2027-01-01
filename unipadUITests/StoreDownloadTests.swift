import XCTest

/// `testDownloadingAStorePackInstallsIt` downloads a real pack from the real store into the
/// simulator's own library; the other checks download a fixture pack from fixture answers in a
/// library of their own.
final class StoreDownloadTests: XCTestCase {

    private static let installTimeout: TimeInterval = 300
    /// Store rows passed as already downloaded before the check gives up.
    private static let maxDownloadedRows = 40

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// Downloads a real pack from the store and waits until it is installed, so the downloader is
    /// checked end to end (network, progress on screen, extraction, validation). Needs network
    /// access. Packs that earlier runs downloaded stay in the library, so the first rows can
    /// already be downloaded and the pack to download can be below the visible part of the list.
    @MainActor
    func testDownloadingAStorePackInstallsIt() throws {
        if UITestSupport.isReleaseSuite {
            throw XCTSkip("real store not checked: UNIPAD_RELEASE_SUITE=1 answers from fixtures")
        }
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication()
        app.launchArguments += UITestSupport.englishLaunchArguments()
        app.launch()
        UITestSupport.dismissSystemAlerts()
        XCTAssertTrue(app.buttons["gearshape"].waitForExistence(timeout: 30), "home never appeared")

        let list = UITestSupport.openStore(in: app, testCase: self)
        XCTAssertFalse(UITestSupport.storeRows(in: list)
            .containing(NSPredicate(format: "label == %@", "Downloaded Fixture")).firstMatch.exists,
                       "the store answered from fixtures, not the real store")
        let downloadButton = app.buttons["Download"].firstMatch
        try selectFirstPackNotDownloaded(in: list, app: app)
        XCTAssertTrue(downloadButton.waitForExistence(timeout: 5), "the selected pack shows no Download button")
        UITestSupport.attachScreenshot("store-download-selected", to: self)
        downloadButton.tap()

        let progress = UITestSupport.downloadProgress(in: list)
        if progress.waitForExistence(timeout: 30) {
            UITestSupport.attachScreenshot("store-download-progress", to: self)
        }

        let installed = app.staticTexts["Downloaded"].firstMatch
        let done = installed.waitForExistence(timeout: Self.installTimeout)
        UITestSupport.attachScreenshot(done ? "store-download-installed" : "store-download-not-installed", to: self)
        XCTAssertTrue(done, "the pack was not installed within \(Int(Self.installTimeout)) s")
    }

    /// Selects store rows from the top until one is not downloaded yet. A row is found again by
    /// its title: the list builds rows lazily and drops those scrolled away, so an index names a
    /// different row after every scroll.
    @MainActor
    private func selectFirstPackNotDownloaded(in list: XCUIElement, app: XCUIApplication) throws {
        let rows = UITestSupport.storeRows(in: list)
        var passed = Set<String>()
        while passed.count < Self.maxDownloadedRows {
            guard let title = try storeRowTitles(in: list).first(where: { !passed.contains($0) }) else {
                // Every row built so far is downloaded: move the list on to build the next ones.
                list.swipeUp(velocity: .slow)
                if try storeRowTitles(in: list).allSatisfy(passed.contains) {
                    XCTFail("every store pack is already downloaded (\(passed.count) rows)")
                    return
                }
                continue
            }
            let row = rows.containing(NSPredicate(format: "label == %@", title)).firstMatch
            guard UITestSupport.scrollIntoView(row, in: list, app: app) else {
                XCTFail("store row \"\(title)\" never scrolled into view")
                return
            }
            row.tap()
            // The panel's round button downloads a pack not in the library yet and plays one that
            // is; the panel is read once it shows this row's title.
            let panelTitle = app.staticTexts.matching(NSPredicate(format: "identifier == %@ AND label == %@",
                                                                  "store.pack.title", title)).firstMatch
            let downloaded = app.buttons["store.pack.play"]
            let notDownloaded = app.buttons["store.pack.download"]
            let answered = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                panelTitle.exists && (downloaded.exists || notDownloaded.exists)
            }, object: nil)
            guard XCTWaiter().wait(for: [answered], timeout: 5) == .completed else {
                XCTFail("store row \"\(title)\" did not show whether it is downloaded")
                return
            }
            if notDownloaded.exists { return }
            passed.insert(title)
        }
        XCTFail("the first \(Self.maxDownloadedRows) store packs are all downloaded")
    }

    /// Titles of the store rows the list has built, top first. A row's title is its top line, above
    /// the download state and the producer.
    private func storeRowTitles(in list: XCUIElement) throws -> [String] {
        func rows(in snapshot: XCUIElementSnapshot) -> [XCUIElementSnapshot] {
            snapshot.identifier == "store.row" ? [snapshot] : snapshot.children.flatMap(rows(in:))
        }
        func texts(in snapshot: XCUIElementSnapshot) -> [XCUIElementSnapshot] {
            (snapshot.elementType == .staticText ? [snapshot] : []) + snapshot.children.flatMap(texts(in:))
        }
        return try rows(in: list.snapshot())
            .sorted { $0.frame.minY < $1.frame.minY }
            .compactMap { row in
                texts(in: row).filter { !$0.label.isEmpty }
                    .min { ($0.frame.minY, $0.frame.minX) < ($1.frame.minY, $1.frame.minX) }?.label
            }
    }

    @MainActor
    func testInterruptedDownloadRecovers() throws {
        try downloadSlowFixture(interrupt: true, visitHome: false)
    }

    @MainActor
    func testDownloadContinuesDuringBriefHomeVisit() throws {
        try downloadSlowFixture(interrupt: false, visitHome: true)
    }

    /// Screens opened over the store while it downloads (a play link, then the device screen from
    /// the connection banner) close onto the same download, and its progress stays.
    @MainActor
    func testDownloadStaysShownAfterScreensOverTheStoreClose() throws {
        // About 80 seconds of download, so it is still running when the screens are closed.
        let (app, row, progress) = startSlowDownload(extraArguments: [
            "-UniPadReleaseSlowDownloadMB", "24",
            "-UniPadReleaseMidiBanner", "YES",
        ])
        defer { app.terminate() }

        // The system hands the link to the running app; `app.open` would launch it again.
        XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: "unipad://play?path=/missing-store-return-pack")))
        let open = app.buttons["Open"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 15), "the connection banner is not shown")
        open.tap()
        let ok = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "OK")).firstMatch
        XCTAssertTrue(ok.waitForExistence(timeout: 10), "the device screen did not open")
        UITestSupport.attachScreenshot("store-return-device-screen", to: self)
        ok.tap()
        let quit = app.buttons["Quit"].firstMatch
        XCTAssertTrue(quit.waitForExistence(timeout: 15), "the play link did not open the play screen")
        quit.tap()

        XCTAssertTrue(UITestSupport.waitUntilSelected(UITestSupport.storeTab(in: app), timeout: 10),
                      "the store tab did not come back")
        let shown = progress.waitForExistence(timeout: 10)
        UITestSupport.attachScreenshot("store-return-after-return", to: self)
        XCTAssertTrue(shown, "the running download is no longer shown")
        let button = app.buttons["store.pack.download"]
        XCTAssertTrue(button.exists, "the panel lost its button")
        XCTAssertFalse(button.isEnabled, "the running pack can be downloaded again")

        let done = row.staticTexts["Downloaded"].waitForExistence(timeout: 180)
        UITestSupport.attachScreenshot(done ? "store-return-installed" : "store-return-not-installed", to: self)
        XCTAssertTrue(done, "the download did not finish after the return")
    }

    /// The store tab can be left while a pack downloads: the rail's store tab shows the download,
    /// the pack reaches the library, and the store shows it downloaded when it comes back.
    @MainActor
    func testDownloadContinuesOnTheLibraryTab() throws {
        let (app, row, _) = startSlowDownload(extraArguments: [])
        defer { app.terminate() }
        let store = UITestSupport.storeTab(in: app)
        XCTAssertTrue(UITestSupport.showLibrary(in: app), "the library tab did not come back")
        let value = store.value as? String ?? ""
        UITestSupport.attachScreenshot("library-while-downloading", to: self)
        XCTAssertTrue(value.hasPrefix("Downloading"), "the store tab does not show the download: \(value)")
        let inLibrary = app.scrollViews["main.packList"].staticTexts["Downloaded Fixture"].firstMatch
        XCTAssertTrue(inLibrary.waitForExistence(timeout: 60), "the pack never reached the library while it was shown")
        store.tap()
        XCTAssertTrue(UITestSupport.waitUntilSelected(store, timeout: 5), "the store tab did not come back")
        XCTAssertTrue(row.staticTexts["Downloaded"].waitForExistence(timeout: 10), "the store does not show the pack downloaded")
        XCTAssertTrue(app.buttons["store.pack.play"].waitForExistence(timeout: 5), "the panel cannot play the downloaded pack")
        UITestSupport.attachScreenshot("store-after-library", to: self)
    }

    /// While a pack downloads only its row says how far it is. The panel keeps its button in place,
    /// switched off, until it plays the pack.
    @MainActor
    func testRunningDownloadIsShownOnceAndTheButtonStays() throws {
        try checkShownOnce(extraArguments: [])
    }

    @MainActor
    func testRunningDownloadIsShownOnceWithLargeText() throws {
        try checkShownOnce(extraArguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL"])
    }

    @MainActor
    private func checkShownOnce(extraArguments: [String]) throws {
        let (app, row, progress) = startSlowDownload(extraArguments: ["-UniPadReleaseSlowDownloadMB", "8"] + extraArguments)
        defer { app.terminate() }
        let button = app.buttons["store.pack.download"]
        XCTAssertTrue(button.exists, "the panel lost its button")
        let percentShown = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in progress.label.hasSuffix("%") }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [percentShown], timeout: 10), .completed, "the row reads \(progress.label)")
        XCTAssertTrue(progress.isHittable)
        XCTAssertLessThanOrEqual(progress.frame.maxX, row.frame.maxX, "the row cuts its progress")
        let texts = try staticTexts(in: app.snapshot()).filter {
            $0.contains("%") || $0.contains(" / ") || $0.contains("Downloading") || $0.contains("Importing")
        }
        XCTAssertEqual(texts.count, 1, "the download is shown in \(texts)")
        XCTAssertFalse(button.isEnabled, "the running pack can be downloaded again")
        XCTAssertEqual(button.label, "Downloading")
        XCTAssertTrue((button.value as? String ?? "").hasSuffix("%"), "the button does not say how far it is")
        let place = button.frame
        UITestSupport.attachScreenshot("shown-once", to: self)

        XCTAssertTrue(row.staticTexts["Downloaded"].waitForExistence(timeout: 90), "the pack was not installed")
        let play = app.buttons["store.pack.play"]
        XCTAssertTrue(play.waitForExistence(timeout: 5), "the panel cannot play the downloaded pack")
        XCTAssertTrue(play.isEnabled)
        XCTAssertEqual(play.frame, place, "the button moved when the download ended")
        UITestSupport.attachScreenshot("shown-once-done", to: self)
    }

    /// Two packs downloading together each show their own progress in their own row.
    @MainActor
    func testTwoDownloadsEachShowInTheirRow() throws {
        let (app, row, progress) = startSlowDownload(extraArguments: ["-UniPadReleaseSlowDownloadMB", "12"])
        defer { app.terminate() }
        let other = UITestSupport.storeRows(in: app.scrollViews["store.list"])
            .containing(NSPredicate(format: "label == %@", "Store Fixture 2")).firstMatch
        XCTAssertTrue(other.waitForExistence(timeout: 5))
        other.tap()
        let ready = app.buttons.matching(NSPredicate(format: "identifier == %@ AND label == %@ AND enabled == true",
                                                     "store.pack.download", "Download")).firstMatch
        XCTAssertTrue(ready.waitForExistence(timeout: 5), "another pack cannot be downloaded meanwhile")
        ready.tap()
        XCTAssertTrue(UITestSupport.downloadProgress(in: other).waitForExistence(timeout: 15),
                      "the second row does not show its download")
        XCTAssertTrue(progress.exists, "the first row lost its progress")
        UITestSupport.attachScreenshot("two-downloads", to: self)
        XCTAssertTrue(row.staticTexts["Downloaded"].waitForExistence(timeout: 90))
        XCTAssertTrue(other.staticTexts["Downloaded"].waitForExistence(timeout: 90))
    }

    private func staticTexts(in snapshot: XCUIElementSnapshot) -> [String] {
        (snapshot.elementType == .staticText ? [snapshot.label] : []) + snapshot.children.flatMap(staticTexts(in:))
    }

    @MainActor
    private func downloadSlowFixture(interrupt: Bool, visitHome: Bool) throws {
        let (app, row, _) = startSlowDownload(extraArguments: [
            "-UniPadReleaseInterruptDownload", interrupt ? "YES" : "NO",
        ])
        defer { app.terminate() }
        if visitHome {
            XCUIDevice.shared.press(.home)
            // Stay away for five seconds while the fixture sends the remaining bytes.
            let unreachable = NSPredicate(value: false)
            _ = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: unreachable, object: app)], timeout: 5)
            app.activate()
        }
        let done = row.staticTexts["Downloaded"].waitForExistence(timeout: 30)
        UITestSupport.attachScreenshot(done ? "slow-download-installed" : "slow-download-failed", to: self)
        XCTAssertTrue(done, "download did not recover and install")
    }

    /// Launches on an isolated library whose store sends the fixture pack slowly, and starts
    /// downloading it. Returns the app, the pack's store row and its progress text.
    @MainActor
    private func startSlowDownload(extraArguments: [String]) -> (XCUIApplication, XCUIElement, XCUIElement) {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication()
        app.launchArguments = UITestSupport.isolatedLibraryLaunchArguments() + [
            "-UniPadReleaseSlowDownload", "YES",
        ] + extraArguments
        app.launch()
        UITestSupport.dismissSystemAlerts()
        XCTAssertTrue(app.buttons["gearshape"].waitForExistence(timeout: 30))
        let list = UITestSupport.openStore(in: app, testCase: self)
        let row = UITestSupport.storeRows(in: list)
            .containing(NSPredicate(format: "label == %@", "Downloaded Fixture")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        app.buttons["Download"].firstMatch.tap()
        let decline = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons
            .matching(NSPredicate(format: "label IN %@", ["Don't Allow", "허용 안 함"])).firstMatch
        if decline.waitForExistence(timeout: 3) { decline.tap() }
        let progress = UITestSupport.downloadProgress(in: row)
        XCTAssertTrue(progress.waitForExistence(timeout: 15))
        UITestSupport.attachScreenshot("slow-download-in-progress", to: self)
        return (app, row, progress)
    }
}
