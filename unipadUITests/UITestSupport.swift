//
//  UITestSupport.swift
//  unipadUITests
//

import CryptoKit
import XCTest
import Vision

enum UITestSupport {

    static var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    static var isReleaseSuite: Bool { ProcessInfo.processInfo.environment["UNIPAD_RELEASE_SUITE"] == "1" }

    /// The home sort methods as the menu lists them in English.
    static let sortMethodNames = ["Title", "Producer", "Play Count", "Last Opened Date", "Download Date"]

    /// The method an English sort value names, such as "Title" for "Title, ascending", or nil when the value
    /// does not say both the method and the direction.
    static func sortMethod(in value: String) -> String? {
        sortMethodNames.first { value == "\($0), ascending" || value == "\($0), descending" }
    }

    /// The same English sort value with the order turned around.
    static func sortValueTurnedAround(_ value: String) -> String {
        value.hasSuffix(", ascending")
            ? String(value.dropLast(", ascending".count)) + ", descending"
            : String(value.dropLast(", descending".count)) + ", ascending"
    }

    /// Launch arguments for tests that find controls by their English text
    /// ("Information", "Theme", "Play", option names). The app follows the
    /// simulator's language, so these pin it to English to make the result the
    /// same whatever language the simulator was left in.
    static func englishLaunchArguments(library: String = "standard", token: String = UUID().uuidString,
                                       file: Bool = false, archive: Data? = nil,
                                       isolated: Bool? = nil, themeLoading: Bool = false) -> [String] {
        launchArguments(language: "en", locale: "en_US", library: library, token: token, file: file,
                        archive: archive, isolated: isolated, themeLoading: themeLoading)
    }

    /// Every launch argument a test passes to the app, each key once. An isolated launch
    /// prepares its own library under `token` (see ReleaseTestSupport). The whole suite always
    /// runs isolated; outside it, a launch is isolated when it asks for a particular library, a
    /// prepared file or an archive, so those requests are never dropped onto the real library.
    static func launchArguments(language: String, locale: String, library: String = "standard",
                                token: String = UUID().uuidString, file: Bool = false,
                                archive: Data? = nil, isolated: Bool? = nil,
                                themeLoading: Bool = false) -> [String] {
        let isolated = isolated ?? (isReleaseSuite || library != "standard" || file || archive != nil)
        var arguments = [
            "-UniPadFirebaseLocalOnly", "YES",
            "-AppleLanguages", "(\(language))",
            "-AppleLocale", locale,
        ]
        if isolated {
            arguments += ["-UniPadReleaseTest", token, "-UniPadUITestLibrary", library,
                          "-UniPadReleaseEmpty", library == "empty" ? "YES" : "NO",
                          "-UniPadReleaseFile", file ? "YES" : "NO"]
            if themeLoading { arguments += ["-UniPadReleaseThemeLoading", "YES"] }
            if let archive { arguments += ["-UniPadReleaseArchive", archive.base64EncodedString()] }
        }
        return arguments
    }

    /// For checks that need known packs whatever the simulator holds: the app gets a library of
    /// its own for this launch, filled with the fixture packs ReleaseTestSupport generates, and a
    /// store that answers from fixtures. The simulator's own packs are neither used nor changed.
    static func isolatedLibraryLaunchArguments(language: String = "en", locale: String = "en_US",
                                               library: String = "standard") -> [String] {
        launchArguments(language: language, locale: locale, library: library, isolated: true)
    }

    /// Creates a recent-play record through the same controls the user uses.
    static func playAndReturn(_ title: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(title.waitForExistence(timeout: 30), "the test pack must be prepared")
        title.tap()
        let play = app.buttons["Play"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 5))
        play.tap()
        XCTAssertTrue(app.otherElements["playPadGrid"].waitForExistence(timeout: 30))
        app.buttons["line.3.horizontal"].tap()
        let quit = app.buttons["rectangle.portrait.and.arrow.right"]
        XCTAssertTrue(quit.waitForExistence(timeout: 5))
        quit.tap()
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        // Close the selected-pack panel so its total and recent packs are visible.
        title.tap()
        XCTAssertTrue(app.staticTexts["main.total.playCount"].waitForExistence(timeout: 5))
    }

    /// Select the archive generated for this launch, through the system file picker.
    /// Browsing avoids relying on Spotlight to have indexed a freshly created file.
    static func selectPreparedArchive(token: String, in app: XCUIApplication) throws {
        _ = try XCTUnwrap(settledFilePickerCancelButton(in: app, timeout: 20))
        try stagePickerArchive(token: token)
        func reveal(_ row: XCUIElement, _ names: [String]) {
            let found = row.waitForExistence(timeout: 10)
            if !found { attachPickerDiagnostics(in: app, details: "missing row: \(names)") }
            XCTAssertTrue(found, "missing file picker row: \(names)")
            let viewport = app.windows.firstMatch.frame.insetBy(dx: 0, dy: 24)
            let deadline = Date().addingTimeInterval(20)
            while row.exists && !viewport.contains(row.frame) && Date() < deadline {
                // Locations may restore its scroll offset after a previous import.
                // isHittable also accepts a row clipped by the home indicator.
                // Application swipe directions can stay portrait-relative after
                // the picker rotates. Use vertical points in its current viewport.
                let distance = min(viewport.height * 0.5,
                                   max(100, abs(row.frame.midY - viewport.midY)))
                let high = app.coordinate(withNormalizedOffset: .zero)
                    .withOffset(CGVector(dx: viewport.midX, dy: viewport.midY - distance / 2))
                let low = app.coordinate(withNormalizedOffset: .zero)
                    .withOffset(CGVector(dx: viewport.midX, dy: viewport.midY + distance / 2))
                if row.frame.midY > viewport.midY {
                    low.press(forDuration: 0.1, thenDragTo: high, withVelocity: .slow, thenHoldForDuration: 0.2)
                } else {
                    high.press(forDuration: 0.1, thenDragTo: low, withVelocity: .slow, thenHoldForDuration: 0.2)
                }
            }
            let settled = waitForSettledFrame(timeout: 10,
                waitForArrival: { row.waitForExistence(timeout: $0) },
                frame: {
                    // Each frame read requests another accessibility snapshot.
                    // Reuse this sample for visibility and stability so a slow
                    // picker does not spend the bounded wait reading it twice.
                    guard let current = currentFrame(of: row) else { return nil }
                    return viewport.contains(current) ? current : nil
                })
            if !settled { attachPickerDiagnostics(in: app, details: "row \(row.frame), viewport \(viewport)") }
            XCTAssertTrue(settled, "the file picker row must be fully visible and stable")
            XCTAssertTrue(waitUntilHittable(row, timeout: 5))
        }
        // Grid folder titles can accept a synthetic tap without opening the folder.
        // Select its fully visible thumbnail, by its on-screen point.
        func openFolder(_ folder: XCUIElement, _ name: String) {
            reveal(folder, [name])
            let icon = folder.images.firstMatch
            let viewport = app.windows.firstMatch.frame.insetBy(dx: 0, dy: 24)
            XCTAssertTrue(waitForSettledFrame(timeout: 10,
                waitForArrival: { icon.waitForExistence(timeout: $0) },
                frame: {
                    guard icon.exists else { return nil }
                    let current = icon.frame
                    return viewport.contains(current) ? current : nil
                }), "the \(name) folder icon must be fully visible and stable")
            XCTAssertTrue(waitUntilHittable(icon, timeout: 5))
            tapOnScreen(icon, in: app)
        }
        let browse = app.buttons.matching(NSPredicate(format: "label IN %@", filePickerBrowseLabels)).firstMatch
        if browse.exists { browse.tap() }
        let localNames = ["On My iPhone", "나의 iPhone", "Auf meinem iPhone", "Di iPhone Saya", "No Meu iPhone",
                          "On My iPad", "나의 iPad", "Auf meinem iPad", "Di iPad Saya", "No Meu iPad"]
        let localStorage = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label IN %@", localNames)).firstMatch
        // Browse restores its last folder after switching from Recents (iOS 26 and 27).
        // Return through its navigation history to Locations before choosing the path.
        for _ in 0..<4 {
            if localStorage.waitForExistence(timeout: 2) { break }
            let back = filePickerBack(in: app)
            guard back.exists && back.isEnabled else { break }
            XCTAssertTrue(waitUntilHittable(back, timeout: 5))
            back.tap()
        }
        reveal(localStorage, localNames)
        localStorage.tap()
        // The archive waits in a plain folder of its own there (see stagePickerArchive),
        // which sorts before every other folder.
        let fixtureFolder = app.cells.containing(.staticText, identifier: pickerFolderName).firstMatch
        openFolder(fixtureFolder, "isolated picker")
        let cell = app.cells.containing(.staticText, identifier: "ReleaseFixture-\(token).zip").firstMatch
        let icon = cell.images.firstMatch
        // The sidebar of an iPad's picker is a collection view too, and it comes first.
        let list = isPad ? app.collectionViews["File View"] : app.collectionViews.firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 10))
        let tabs = app.tabBars.firstMatch
        let filesTop = isPad ? app.navigationBars[fullPickerBar] : app.searchFields.firstMatch
        var viewport = CGRect.null
        let controlsSettled = waitForSettledFrame(timeout: 20,
            waitForArrival: { filesTop.waitForExistence(timeout: $0) },
            frame: {
                guard let area = isPad ? filesInPadSheet(list, below: filesTop)
                                       : filesAbovePhoneTabs(tabs, below: filesTop, in: app) else { return nil }
                viewport = area
                return area
            })
        if !controlsSettled {
            attachPickerDiagnostics(in: app, details: "folder controls: top exists \(filesTop.exists), tabs exist \(tabs.exists)")
        }
        XCTAssertTrue(controlsSettled, "the unobscured file area must be visible and stable")
        func visible() -> Bool { icon.exists && viewport.contains(icon.frame) && icon.isHittable }
        let deadline = Date().addingTimeInterval(60)
        while !visible() && Date() < deadline {
            // The collection view also extends underneath the search bar and tabs.
            // Drag inside the unobscured viewport, towards its centre, rather than
            // using a fixed fraction of the covered collection view.
            let frame = icon.exists ? icon.frame : CGRect.null
            let moveDown = !frame.isNull && frame.midY < viewport.midY
            let distance = frame.isNull ? viewport.height * 0.65 :
                min(viewport.height * 0.65, max(16, abs(frame.midY - viewport.midY)))
            let x = viewport.minX + viewport.width * 0.8
            let high = app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: x, dy: viewport.midY - distance / 2))
            let low = app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: x, dy: viewport.midY + distance / 2))
            if moveDown {
                high.press(forDuration: 0.1, thenDragTo: low, withVelocity: .slow, thenHoldForDuration: 0.2)
            } else {
                low.press(forDuration: 0.1, thenDragTo: high, withVelocity: .slow, thenHoldForDuration: 0.2)
            }
        }
        if !visible() {
            attachPickerDiagnostics(in: app, details: "archive \(icon.frame), viewport \(viewport)")
        }
        XCTAssertTrue(cell.waitForExistence(timeout: 5))
        XCTAssertTrue(visible(), "the archive icon must be visible before selecting it")
        XCTContext.runActivity(named: "Select the fully visible prepared archive") { activity in
            let state = XCTAttachment(string: "tabs present: \(tabs.exists), icon: \(icon.frame), viewport: \(viewport)\n" + app.debugDescription)
            state.name = "prepared-archive-selection"
            activity.add(state)
            activity.add(XCTAttachment(screenshot: XCUIScreen.main.screenshot()))
        }
        icon.tap()
        // A busy picker can drop a tap on a settled, hittable icon and stay open with
        // nothing chosen. Choosing the file closes the picker, so tap the icon's screen
        // point again, at most twice, only while the picker still shows it where a tap
        // reaches it. A picker still open after that has not chosen the file.
        for retry in 0...2 {
            if cell.waitForNonExistence(timeout: 10) { return }
            guard retry < 2, visible() else { break }
            attachPickerDiagnostics(in: app, details: "the archive tap left the picker open")
            tapOnScreen(icon, in: app)
        }
        attachPickerDiagnostics(in: app, details: "the picker stayed open after choosing the archive")
        XCTFail("the file picker must close once the prepared archive is chosen")
    }

    /// The folder under On My iPhone/iPad that holds the archive a picker test chooses.
    static let pickerFolderName = "00-UniPadPickerTests"

    /// Copies the archive the app prepared for this launch (in its own Documents, see
    /// ReleaseTestSupport) into a plain folder under On My iPhone/iPad (see placePickerArchive).
    ///
    /// iOS 27.2 and 27.3 simulators open no app's own folder under On My iPhone, neither in a
    /// picker nor in the Files app: the tap logs "Cannot find source for location …
    /// FILocalAppContainerNode" and the list stays put, while ordinary folders there open.
    /// A file the user keeps outside the app, such as a download, is also the usual thing
    /// to import. The test runner shares the simulator's file system with the host, so it
    /// reaches both places directly.
    static func stagePickerArchive(token: String) throws {
        let fm = FileManager.default
        // <device>/data/Containers/Data/Application/<runner>
        let containers = URL(fileURLWithPath: NSHomeDirectory())
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        func container(in kind: String, identifier: String) -> URL? {
            let parent = containers.appendingPathComponent(kind)
            let children = (try? fm.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil)) ?? []
            return children.first { child in
                let plist = child.appendingPathComponent(".com.apple.mobile_container_manager.metadata.plist")
                guard let data = try? Data(contentsOf: plist),
                      let metadata = try? PropertyListSerialization.propertyList(from: data, format: nil)
                        as? [String: Any] else { return false }
                return metadata["MCMMetadataIdentifier"] as? String == identifier
            }
        }
        let name = "ReleaseFixture-\(token).zip"
        let appData = try XCTUnwrap(container(in: "Data/Application", identifier: "kim.jisub.unipad"),
                                    "the app's data folder must be on this simulator under \(containers.path)")
        let source = appData.appendingPathComponent("Documents/00-ReleaseTestImports/\(name)")
        XCTAssertTrue(fm.fileExists(atPath: source.path), "the app must have prepared \(source.path)")
        // The same storage ci/same-name-folder.sh writes to.
        let storage = try XCTUnwrap(container(in: "Shared/AppGroup", identifier: "group.com.apple.FileProvider.LocalStorage"),
                                    "On My iPhone/iPad must have its storage under \(containers.path)")
        try placePickerArchive(source, in: storage.appendingPathComponent("File Provider Storage/\(pickerFolderName)"))
    }

    /// The hidden file in the picker folder that records the archive these tests put there:
    /// one line per archive, its SHA-256 in hex, a space and its name. Records written before
    /// contents were recorded hold the name alone.
    static let pickerArchiveRecordName = ".unipad-picker-tests"

    /// Puts `source` into `folder` and removes the archive an earlier test put there.
    ///
    /// On My iPhone/iPad is the user's storage: a folder of that name may already hold other
    /// files, and a different file may later take the place of a test archive. An earlier
    /// archive is removed only while it is a plain file whose name and contents both match
    /// the folder's record; every other file and folder there is left as it is. A copy is
    /// recorded only once it is complete and matches its source, and the earlier record is
    /// removed before any archive it names, so a failed step leaves no record that could later
    /// point at another file. Anything at the record's path that is not a record these tests
    /// wrote stops the placement before any file is touched.
    static func placePickerArchive(_ source: URL, in folder: URL) throws {
        let fm = FileManager.default
        // nil for anything but a readable plain file; a link is not followed.
        func digest(of url: URL) -> String? {
            guard (try? fm.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType) == .typeRegular,
                  let data = try? Data(contentsOf: url) else { return nil }
            return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        }
        func isArchiveName<S: StringProtocol>(_ name: S) -> Bool {
            name.count > "ReleaseFixture-.zip".count && name.hasPrefix("ReleaseFixture-")
                && name.hasSuffix(".zip") && !name.contains("/")
        }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let record = folder.appendingPathComponent(pickerArchiveRecordName)
        // (SHA-256, name) per recorded archive; nil SHA-256 for a line holding the name alone.
        var entries: [(digest: String?, name: String)] = []
        if let kind = try? fm.attributesOfItem(atPath: record.path)[.type] as? FileAttributeType {
            func foreign(_ why: String) -> CocoaError {
                CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: record.path,
                    NSLocalizedDescriptionKey: "\(record.path) \(why), so it is not a record these tests wrote; it is left as it is"])
            }
            guard kind == .typeRegular else { throw foreign("is not a plain file") }
            guard let text = try? String(contentsOf: record, encoding: .utf8) else {
                throw foreign("cannot be read as UTF-8 text")
            }
            let hex = Set("0123456789abcdef")
            for line in text.split(separator: "\n") {
                let fields = line.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false)
                if fields.count == 2, fields[0].count == 64, fields[0].allSatisfy(hex.contains), isArchiveName(fields[1]) {
                    entries.append((String(fields[0]), String(fields[1])))
                } else if isArchiveName(line) {
                    entries.append((nil, String(line)))
                } else {
                    throw foreign("has a line that names no test archive")
                }
            }
            guard !entries.isEmpty else { throw foreign("names no test archive") }
        }
        // The record goes before any archive it names, so it can never name a file these tests
        // already removed: if a later step fails, nothing is left to remove a file that takes
        // that name next. The archives it named that stay are no longer recorded.
        if !entries.isEmpty { try fm.removeItem(at: record) }
        for entry in entries {
            let earlier = folder.appendingPathComponent(entry.name)
            if let recorded = entry.digest, digest(of: earlier) == recorded { try fm.removeItem(at: earlier) }
        }
        let name = source.lastPathComponent
        let destination = folder.appendingPathComponent(name)
        // Never replace a file of that name the tests did not put there.
        guard !fm.fileExists(atPath: destination.path) else {
            throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: destination.path])
        }
        try fm.copyItem(at: source, to: destination)
        guard let copied = digest(of: destination), copied == digest(of: source) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: destination.path,
                NSLocalizedDescriptionKey: "the copy at \(destination.path) does not match \(source.path)"])
        }
        try "\(copied) \(name)\n".write(to: record, atomically: true, encoding: .utf8)
    }

    private static let fullPickerBar = "FullDocumentManagerViewControllerNavigationBar"

    /// The part of an iPad picker's file list no bar covers. There the picker is a sheet in the
    /// middle of the screen whose folder bar holds search as a button, and it has no tabs, only
    /// an item count along the list's bottom edge.
    private static func filesInPadSheet(_ list: XCUIElement, below bar: XCUIElement) -> CGRect? {
        guard bar.exists, list.exists else { return nil }
        let top = bar.frame.maxY + 4
        let bottom = list.frame.maxY - 44
        guard bottom > top else { return nil }
        return CGRect(x: list.frame.minX, y: top, width: list.frame.width, height: bottom - top)
    }

    /// The part of an iPhone picker's file grid no bar covers.
    ///
    /// A folder can keep its search field and file grid while iOS hides the floating tabs.
    /// Reserve their entire 64-point bottom area in either layout, so a late tab bar cannot
    /// cover the icon or the drag path. Any visible tabs must still fit on screen and stay
    /// below the search.
    private static func filesAbovePhoneTabs(_ tabs: XCUIElement, below search: XCUIElement,
                                            in app: XCUIApplication) -> CGRect? {
        let screen = app.windows.firstMatch.frame
        guard search.exists, screen.contains(search.frame) else { return nil }
        var bottom = screen.maxY - 68
        if tabs.exists {
            guard screen.contains(tabs.frame), tabs.frame.minY > search.frame.maxY + 8 else { return nil }
            bottom = min(bottom, tabs.frame.minY - 4)
        }
        guard bottom > search.frame.maxY + 4 else { return nil }
        return CGRect(x: screen.minX, y: search.frame.maxY + 4, width: screen.width,
                      height: bottom - search.frame.maxY - 4)
    }

    /// The picker's Recents entry: a tab or a row in Locations/the iPad sidebar.
    static func filePickerRecents(in app: XCUIApplication) -> XCUIElement {
        let labels = ["Recents", "최근 항목"]
        let tab = app.tabBars.buttons.matching(NSPredicate(format: "label IN %@", labels)).firstMatch
        if tab.exists { return tab }
        // File cells can have the same label. Only the system's sidebar item is navigation.
        let identifiers = labels.map { "DOC.sidebar.item.\($0)" }
        return app.cells.matching(NSPredicate(format: "identifier IN %@ AND label IN %@", identifiers, labels)).firstMatch
    }

    /// A Locations row can disappear before the phone's Recents tab arrives.
    /// Rebuild the query while waiting instead of keeping the missing row's query.
    static func waitForFilePickerRecents(in app: XCUIApplication, timeout: TimeInterval,
                                         selected: Bool = false) -> XCUIElement? {
        var recents: XCUIElement?
        let ready = NSPredicate { _, _ in
            let candidate = filePickerRecents(in: app)
            guard candidate.exists else { return false }
            if selected {
                // A phone row opens the tab; only iPad sidebar rows stay selected.
                guard isPad || candidate.elementType == .button, candidate.isSelected else { return false }
            }
            recents = candidate
            return true
        }
        let expectation = XCTNSPredicateExpectation(predicate: ready, object: nil)
        guard XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed else { return nil }
        return recents
    }

    static let filePickerBrowseLabels = ["Browse", "둘러보기", "Durchsuchen", "Telusuri", "Explorar"]

    /// The phone picker's Browse tab, beside Recents. An iPad picker has no tabs.
    static func filePickerBrowseTab(in app: XCUIApplication) -> XCUIElement {
        app.tabBars.buttons.matching(NSPredicate(format: "label IN %@", filePickerBrowseLabels)).firstMatch
    }

    /// What a phone's Browse shows: a folder, whose browsing root is not Recents', or
    /// Locations with its storage rows. Recents shows neither.
    static func filePickerBrowseContent(in app: XCUIApplication) -> XCUIElement {
        let browsing = "(identifier BEGINSWITH 'DOC.browsingRoot' AND NOT (identifier CONTAINS 'RecentDocuments'))"
        return app.descendants(matching: .any)
            .matching(NSPredicate(format: browsing + " OR identifier BEGINSWITH 'DOC.sidebar.item.'")).firstMatch
    }

    /// The picker's control that returns to the previous folder. iOS 27 names it
    /// `DOC.navBarButton.backInHistory`. iOS 26 names it `BackButton`, labelled with the
    /// parent folder, so only the picker's own folder bar is searched for that name:
    /// a file, a tab or another bar's button is never pressed in its place.
    static func filePickerBack(in app: XCUIApplication) -> XCUIElement {
        let history = app.buttons["DOC.navBarButton.backInHistory"]
        if history.exists { return history }
        return app.navigationBars.matching(identifier: fullPickerBar)
            .buttons.matching(identifier: "BackButton").firstMatch
    }

    /// Clears system alerts left over the app when a test starts. The app itself
    /// asks for notification permission only when a store download starts, never
    /// at launch, so on a fresh install there is normally nothing to clear here.
    static func dismissSystemAlerts() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let labels = ["허용 안 함", "Don't Allow", "허용", "Allow", "OK", "확인"]
        for _ in 0..<3 {
            guard springboard.alerts.firstMatch.waitForExistence(timeout: 1) else { return }
            // An alert that is still sliding in lists its buttons before they take taps.
            let anyButton = springboard.buttons.matching(NSPredicate(format: "label IN %@", labels)).firstMatch
            guard anyButton.waitForExistence(timeout: 2),
                  let button = labels.lazy.map({ springboard.buttons[$0] }).first(where: { $0.exists }),
                  waitUntilHittable(button, timeout: 2) else { return }
            button.tap()
        }
    }

    /// The rail's tabs. The settings tab keeps the identifier tests find home by.
    static func libraryTab(in app: XCUIApplication) -> XCUIElement { app.buttons["main.rail.library"] }
    static func storeTab(in app: XCUIApplication) -> XCUIElement { app.buttons["main.rail.store"] }
    static func settingsTab(in app: XCUIApplication) -> XCUIElement { app.buttons["gearshape"] }

    /// Waits until the rail marks `tab` as the one shown.
    static func waitUntilSelected(_ tab: XCUIElement, timeout: TimeInterval) -> Bool {
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: tab)
        return XCTWaiter().wait(for: [selected], timeout: timeout) == .completed
    }

    /// Goes back to the pack list from another tab, and waits until it shows.
    @discardableResult
    static func showLibrary(in app: XCUIApplication) -> Bool {
        let tab = libraryTab(in: app)
        guard tab.waitForExistence(timeout: 10) else { return false }
        tab.tap()
        return waitUntilSelected(tab, timeout: 10)
    }

    /// Opens the settings tab and waits for its categories.
    @discardableResult
    static func openSettings(in app: XCUIApplication, information: String = "Information") -> Bool {
        settingsTab(in: app).tap()
        return app.buttons[information].waitForExistence(timeout: 10)
    }

    /// Opens a settings category by its name. In a window under 600pt wide the categories lead to
    /// their items instead of marking a choice.
    static func chooseSettingsCategory(_ name: String, in app: XCUIApplication) {
        let category = app.buttons[name].firstMatch
        XCTAssertTrue(category.waitForExistence(timeout: 10), "settings has no \"\(name)\" category")
        category.tap()
        _ = waitUntilSelected(category, timeout: 2)
    }

    /// The back chevron every pushed screen draws for itself (the navigation bar is hidden).
    static func backButton(in app: XCUIApplication) -> XCUIElement {
        backButtons(in: app).firstMatch
    }

    /// Every back chevron in the app's tree, including those of tabs kept built behind the one shown.
    static func backButtons(in app: XCUIApplication) -> XCUIElementQuery {
        app.buttons.matching(identifier: "chevron.left")
    }

    /// Taps the middle of the part of `element` that is on screen, the way a finger would.
    ///
    /// On a screen with no side safe area (iPhone SE in landscape) Settings' back
    /// button starts at x = -4 because its 44pt tap area reaches past the glyph.
    /// On iOS 27 `XCUIElement.tap()` on that button never reaches the app, while
    /// touches anywhere inside it (x = 2 to 46) go back home, so the tap is sent to
    /// a screen point instead.
    static func tapOnScreen(_ element: XCUIElement, in app: XCUIApplication) {
        tapOnScreen(frame: element.frame, in: app)
    }

    /// Taps the middle of the part of the screen-space `frame` that lies in the app's window.
    static func tapOnScreen(frame: CGRect, in app: XCUIApplication) {
        let visible = frame.intersection(app.windows.firstMatch.frame)
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: visible.midX, dy: visible.midY))
            .tap()
    }

    /// Where `element` is on screen.
    ///
    /// Accessibility reports an element reaching outside its window in the window's own
    /// coordinates instead, as it does for Settings' back chevron, whose tap area starts left of
    /// a window that fills an upright iPad. The app keeps its landscape layout there, so those
    /// coordinates are a quarter turn from the screen's, either way round. `reference`, an
    /// element inside the window, shows which: its snapshot frame is in the window's coordinates
    /// and its `frame` on screen.
    static func screenFrame(of element: XCUIElement, besides reference: XCUIElement, in app: XCUIApplication) throws -> CGRect {
        let window = app.windows.firstMatch.frame
        let reported = element.frame
        guard !window.contains(reported) else { return reported }
        let referenceInWindow = try reference.snapshot().frame
        let referenceOnScreen = reference.frame
        let turns: [(CGPoint) -> CGPoint] = [
            { CGPoint(x: window.minX + $0.x, y: window.minY + $0.y) },
            { CGPoint(x: window.maxX - $0.y, y: window.minY + $0.x) },
            { CGPoint(x: window.minX + $0.y, y: window.maxY - $0.x) },
        ]
        func miss(_ turn: (CGPoint) -> CGPoint) -> CGFloat {
            let point = turn(CGPoint(x: referenceInWindow.midX, y: referenceInWindow.midY))
            return hypot(point.x - referenceOnScreen.midX, point.y - referenceOnScreen.midY)
        }
        let turn = turns.min { miss($0) < miss($1) }!
        let corner = turn(reported.origin)
        let opposite = turn(CGPoint(x: reported.maxX, y: reported.maxY))
        return CGRect(x: min(corner.x, opposite.x), y: min(corner.y, opposite.y),
                      width: abs(opposite.x - corner.x), height: abs(opposite.y - corner.y))
    }

    static func tapBack(in app: XCUIApplication) {
        tapOnScreen(backButton(in: app), in: app)
    }

    /// Waits until `element` is on screen where a tap would reach it. An element
    /// is listed while a system sheet still covers it or while its screen is
    /// still settling; tapping it then makes XCUITest scroll to it first and the
    /// tap goes nowhere.
    static func waitUntilHittable(_ element: XCUIElement, timeout: TimeInterval) -> Bool {
        let hittable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == true"), object: element)
        return XCTWaiter().wait(for: [hittable], timeout: timeout) == .completed
    }

    /// The system file picker's cancel button, once the picker has settled.
    ///
    /// The picker runs in its own process and, on an iPhone, lays itself out several times as it
    /// opens: as a sheet, as a split view whose sidebar has a cancel button of its
    /// own, and with a phone-width bar, before it fills the screen. Its cancel
    /// button is listed at each of those places in turn, and XCUITest waits only
    /// for the app to go idle, not the picker, so a tap aimed at an earlier layout
    /// lands on empty space once the picker has moved on, and the picker stays
    /// open. The button is returned only once it sits in the full-width bar the
    /// picker ends in and has stopped moving. Its label is in the app's language.
    ///
    /// On an iPad the picker ends as a sheet in the middle of the screen with its
    /// sidebar shown, and the cancel button, drawn as an X, stays in the sidebar's bar.
    static func settledFilePickerCancelButton(in app: XCUIApplication, timeout: TimeInterval) -> XCUIElement? {
        let bar = app.navigationBars[isPad ? "DOCSidebarView" : fullPickerBar]
        let cancel = bar.buttons
            .matching(NSPredicate(format: "label IN %@", ["Cancel", "취소", "Cancelar", "Abbrechen", "Batalkan"]))
            .firstMatch
        let screenWidth = app.windows.firstMatch.frame.width
        let didSettle = waitForSettledFrame(timeout: timeout,
            waitForArrival: { cancel.waitForExistence(timeout: $0) },
            frame: {
                guard isPad || currentFrame(of: bar)?.width == screenWidth else { return nil }
                return currentFrame(of: cancel)
            })
        guard didSettle else {
            attachPickerDiagnostics(in: app, details:
                "initial window width \(screenWidth), window \(app.windows.firstMatch.frame), " +
                "navigation \(bar.exists ? bar.frame : .null), cancel exists \(cancel.exists)")
            return nil
        }
        return cancel
    }

    /// Requires two consecutive samples of the same final control frame.
    static func waitForSettledFrame(timeout: TimeInterval,
                                    waitForArrival: (TimeInterval) -> Bool,
                                    frame: @escaping () -> CGRect?) -> Bool {
        // Accessibility discovery can finish near its deadline on a hosted runner.
        // Give the two stable-frame samples their own bounded wait after arrival.
        guard waitForArrival(timeout) else { return false }
        var lastFrame = CGRect.null
        let settled = NSPredicate { _, _ in
            guard let current = frame() else {

                lastFrame = .null
                return false
            }
            defer { lastFrame = current }
            return current == lastFrame
        }
        let expectation = XCTNSPredicateExpectation(predicate: settled, object: nil)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }

    private static func attachPickerDiagnostics(in app: XCUIApplication, details: String) {
        XCTContext.runActivity(named: "File picker did not settle: " + details) { activity in
            let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            screenshot.lifetime = .keepAlways
            activity.add(screenshot)
            let tree = XCTAttachment(string: details + "\n" + app.debugDescription)
            tree.name = "file-picker-state"
            tree.lifetime = .keepAlways
            activity.add(tree)
        }
    }

    /// XCUITest can report offscreen rows as hittable in landscapeRight. Use
    /// the window and scroll viewport instead, and require the whole row so
    /// its activation point cannot still sit below the fold.
    /// The window's frame comes from a snapshot too: on an upright iPad its `frame` property is
    /// 834 by 1210 while every snapshot, the window's included, is 1210 by 834.
    static func isFullyVisible(_ element: XCUIElement, in app: XCUIApplication,
                               within scrollView: XCUIElement? = nil) -> Bool {
        guard let frame = currentFrame(of: element),
              var viewport = currentFrame(of: app.windows.firstMatch) else { return false }
        if let scrollView {
            guard let scrollFrame = currentFrame(of: scrollView) else { return false }
            viewport = viewport.intersection(scrollFrame)
        }
        return !viewport.isEmpty && !frame.isEmpty && viewport.contains(frame)
    }

    /// The element's frame, which may lie off screen, or nil when the accessibility tree no longer
    /// has it. Reading `frame` fails the test when the element is gone, and it can go right after
    /// `exists` saw it: a lazy list drops rows scrolled away, the home cards move below the packs
    /// as they load, and the empty-library scroll view is replaced by the pack list. `exists`
    /// comes first because a snapshot of a missing element retries for seconds before it gives up.
    static func currentFrame(of element: XCUIElement) -> CGRect? {
        guard element.exists else { return nil }
        do {
            return try element.snapshot().frame
        } catch {
            // Only a vanished element is an answer. Any other error, such as a query matching
            // several elements, fails the test through `frame` with XCTest's own message.
            return element.exists ? element.frame : nil
        }
    }

    /// Search exposes a fixture even when a large lazy library has not created its row yet.
    static func searchForPack(_ query: String, in app: XCUIApplication) {
        let toggle = app.buttons["magnifyingglass"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        toggle.tap()
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(query)
        field.typeText("\n")
    }

    @discardableResult
    static func scrollIntoView(_ element: XCUIElement, in scrollView: XCUIElement,
                               app: XCUIApplication, maxSwipes: Int = 6,
                               shortDragsOnly: Bool = false) -> Bool {
        for _ in 0..<maxSwipes {
            if isFullyVisible(element, in: app, within: scrollView) { return true }
            guard let scrollFrame = currentFrame(of: scrollView),
                  let frame = currentFrame(of: element) else { return false }
            let viewport = scrollFrame.intersection(app.windows.firstMatch.frame)
            guard !viewport.isEmpty else { return false }
            if let shift = nearbyShift(of: frame, into: viewport, shortDragsOnly: shortDragsOnly) {
                drag(in: app, by: shift, within: viewport)
            } else if frame.midY < viewport.midY {
                scrollView.swipeDown(velocity: .slow)
            } else {
                scrollView.swipeUp(velocity: .slow)
            }
        }
        return isFullyVisible(element, in: app, within: scrollView)
    }

    /// How far the content must move up (negative: down) to bring a partly hidden element fully
    /// into `viewport`, or nil when it is too far away for one short drag. Short help bodies can
    /// opt into bounded steps even for distant rows. A swipe moves a list
    /// by about a screen, so an element just past the edge jumps to the other side of the middle
    /// and the next swipe throws it back past the same edge.
    private static func nearbyShift(of frame: CGRect, into viewport: CGRect,
                                    shortDragsOnly: Bool = false) -> CGFloat? {
        // Center a nearly full-height row instead of alternating between its edges.
        let margin: CGFloat = shortDragsOnly ? min(16, max(0, (viewport.height - frame.height) / 2)) : 16
        let shift: CGFloat
        if frame.maxY > viewport.maxY {
            shift = frame.maxY - viewport.maxY + margin
        } else if frame.minY < viewport.minY {
            shift = frame.minY - viewport.minY - margin
        } else {
            return nil
        }
        let limit = viewport.height * 0.6
        if shortDragsOnly { return min(max(shift, -limit), limit) }
        return abs(shift) <= limit ? shift : nil
    }

    /// Drags the content shown in `viewport` up by `distance` points and holds before lifting the
    /// finger, so the list stops where it was dragged instead of coasting on. The points are
    /// placed from the app's origin, so a scroll view replaced meanwhile cannot fail the drag.
    private static func drag(in app: XCUIApplication, by distance: CGFloat, within viewport: CGRect) {
        // The list only starts to follow the finger after it has moved a few points.
        let touchSlop: CGFloat = 12
        let travel = distance + (distance > 0 ? touchSlop : -touchSlop)
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let start = origin.withOffset(CGVector(dx: viewport.midX, dy: viewport.midY + travel / 2))
        let end = origin.withOffset(CGVector(dx: viewport.midX, dy: viewport.midY - travel / 2))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
    }

    /// The home screen's download and import cards. They sit in the middle of an
    /// empty list and after the last pack of a full one, so a long list has to be
    /// scrolled before the card can be tapped. Packs load after home appears, so
    /// this keeps scrolling until the deadline rather than for a fixed count.
    enum HomeCard: String {
        case download = "main.guide.download"
        case `import` = "main.guide.import"
    }

    static func revealHomeCard(_ card: HomeCard, in app: XCUIApplication, timeout: TimeInterval = 60) -> XCUIElement {
        let element = app.buttons[card.rawValue].firstMatch
        // A short empty-library screen scrolls too, but has no pack-list ID.
        // Choose the card's enclosing scroll view rather than the left panel's.
        let list = app.scrollViews["main.packList"]
        let cardScrollView = app.scrollViews.containing(.button, identifier: card.rawValue).firstMatch
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            // Lazy stacks do not expose the card until the list is scrolled.
            let scrollView = list.exists ? list : cardScrollView
            let viewport = scrollView.exists ? scrollView : nil
            if isFullyVisible(element, in: app, within: viewport) { break }
            if let viewport {
                if element.exists {
                    _ = scrollIntoView(element, in: viewport, app: app, maxSwipes: 1)
                } else {
                    viewport.swipeUp(velocity: .slow)
                }
            } else {
                _ = element.waitForExistence(timeout: 1)
            }
        }
        return element
    }

    /// Opens the store tab from the home card and waits until its list has rows.
    static func openStore(in app: XCUIApplication, testCase: XCTestCase) -> XCUIElement {
        let tab = storeTab(in: app)
        for _ in 0..<3 where !tab.isSelected {
            revealHomeCard(.download, in: app).tap()
            _ = waitUntilSelected(tab, timeout: 5)
        }
        let list = app.scrollViews["store.list"]
        if !list.waitForExistence(timeout: 30) {
            attachScreenshot("store-not-loaded", to: testCase)
            XCTFail(tab.isSelected ? "store list never loaded" : "download card did not open the store")
        }
        XCTAssertTrue(storeRows(in: list).firstMatch.waitForExistence(timeout: 15), "store list has no rows")
        return list
    }

    static func storeRows(in list: XCUIElement) -> XCUIElementQuery {
        list.descendants(matching: .any).matching(identifier: "store.row")
    }

    /// The one text with which a store row shows its running download.
    static func downloadProgress(in row: XCUIElement) -> XCUIElement {
        row.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "[0-9]+%|Downloading|Importing( [0-9]+%)?"))
            .firstMatch
    }

    /// Sets a play option switch in the open option panel. The row is one combined
    /// accessibility element labelled with the option's name.
    /// The option panel scrolls on a landscape iPhone, so the switch is first brought into view.
    /// Each row carries a long-press gesture over its whole width, so only the toggle at the
    /// trailing edge flips the value.
    static func setPlayOption(_ label: String, on: Bool, in app: XCUIApplication) {
        let row = app.switches[label].firstMatch
        guard row.waitForExistence(timeout: 5) else {
            XCTFail("no \(label) option in the menu")
            return
        }
        guard scrollIntoPlayOptionPanel(row, in: app) else {
            XCTFail("\(label) option never scrolled into view")
            return
        }

        let isOn: () -> Bool = { (row.value as? String) == "1" }
        guard isOn() != on else { return }
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertEqual(isOn(), on, "\(label) option did not switch")
    }

    /// Drags the open option panel until the element is fully inside it. A swipe's fixed length can
    /// jump over a row that lands between two scroll positions, so each drag covers the row's own
    /// distance from the panel's centre and holds at the end to stop the panel coasting.
    @discardableResult
    static func scrollIntoPlayOptionPanel(_ element: XCUIElement, in app: XCUIApplication) -> Bool {
        let panel = app.scrollViews.firstMatch
        let inView = { panel.frame.contains(element.frame) }
        let centre = panel.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        for _ in 0..<6 where !inView() {
            let reach = panel.frame.height * 0.8
            let distance = min(max(element.frame.midY - panel.frame.midY, -reach), reach)
            centre.withOffset(CGVector(dx: 0, dy: distance / 2)).press(
                forDuration: 0.1,
                thenDragTo: centre.withOffset(CGVector(dx: 0, dy: -distance / 2)),
                withVelocity: .slow,
                thenHoldForDuration: 0.3
            )
        }
        return inView()
    }

    /// Closes the play screen's option panel by tapping the uncovered strip at the window's leading
    /// edge, then waits until the panel is gone and the menu button is back. The tap is placed in
    /// the app's window, not the whole screen: an iPad window can sit anywhere on the screen.
    static func closePlayMenu(in app: XCUIApplication) {
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).tap()
        let quit = app.buttons["rectangle.portrait.and.arrow.right"]
        let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: quit)
        XCTAssertEqual(XCTWaiter().wait(for: [closed], timeout: 5), .completed, "the play menu did not close")
        XCTAssertTrue(app.buttons["line.3.horizontal"].waitForExistence(timeout: 5), "no menu button after closing the menu")
    }

    /// Fails unless the app's window covers the whole landscape screen, the only setup the app
    /// lays out for. iPadOS can open an app in a smaller window (windowed apps), and a portrait
    /// or shrunk window would make layout checks pass or fail for the wrong reason.
    static func assertFullScreenLandscape(_ app: XCUIApplication) {
        let window = app.windows.firstMatch.frame
        let shot = XCUIScreen.main.screenshot().image
        let scale = shot.scale / UIScreen.main.scale
        let long = max(shot.size.width, shot.size.height) * scale
        let short = min(shot.size.width, shot.size.height) * scale
        XCTAssertEqual(window, CGRect(x: 0, y: 0, width: long, height: short),
                       "the app window \(window) does not fill the \(long)x\(short) landscape screen; " +
                       "set the simulator's multitasking to full screen apps")
    }

    /// Opens the Playback Stop fixture's play screen from home. Launch with
    /// `isolatedLibraryLaunchArguments`, whose library has the fixture; a missing fixture fails the check.
    static func openPlaybackStopFixture(in app: XCUIApplication, playButtonTitle: String = "Play") {
        openPack(titled: "Playback Stop Fixture", in: app, playButtonTitle: playButtonTitle,
                 missingMessage: "the Playback Stop fixture was not prepared")
    }

    /// Opens the play screen of the pack whose title contains `packTitle` from home.
    static func openPack(titled packTitle: String, in app: XCUIApplication, playButtonTitle: String = "Play",
                         missingMessage: String) {
        XCTAssertTrue(app.buttons["gearshape"].waitForExistence(timeout: 15))
        let title = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", packTitle)).firstMatch
        // A long lazy list may not have created the pack's row yet.
        if !title.exists { searchForPack(packTitle, in: app) }
        XCTAssertTrue(title.waitForExistence(timeout: 10), missingMessage)
        title.tap()
        let play = app.buttons[playButtonTitle].firstMatch
        if play.waitForExistence(timeout: 5) { play.tap() } else { title.tap() }
        XCTAssertTrue(app.otherElements["playPadGrid"].waitForExistence(timeout: 15))
    }

    /// iPadOS draws a "hidden windows / show all windows" pill after an app comes to the front.
    /// It can remain until an app interaction dismisses it. Screenshots include it, so callers
    /// dismiss it before waiting. Returns false when it is still there after the timeout.
    static func waitForHiddenWindowsPillToGo(timeout: TimeInterval) -> Bool {
        let pill = XCUIApplication(bundleIdentifier: "com.apple.springboard").images["macwindow.on.rectangle"]
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: pill)
        return XCTWaiter().wait(for: [gone], timeout: timeout) == .completed
    }

    static var screenSize: CGSize {
        let shot = XCUIScreen.main.screenshot().image
        let scale = shot.scale / UIScreen.main.scale
        return CGSize(width: shot.size.width * scale, height: shot.size.height * scale)
    }

    /// Full-screen restoration needs both dimensions and the screen's corner. The approximate
    /// resize helper can stop short, leaving a full-width window below the status bar.
    static func fillScreen(of app: XCUIApplication) {
        let screen = screenSize
        let origin = XCUIApplication(bundleIdentifier: "com.apple.springboard").coordinate(withNormalizedOffset: .zero)
        let window = app.windows.firstMatch
        for _ in 0..<3 {
            let frame = window.frame
            guard frame.width < screen.width - 1 || frame.height < screen.height - 1 else { return }
            origin.withOffset(CGVector(dx: frame.maxX - 6, dy: frame.maxY - 6))
                .press(forDuration: 0.6, thenDragTo: origin.withOffset(
                    CGVector(dx: screen.width - 6, dy: screen.height - 6)))
            sleep(2)
        }
    }

    /// Resizes an iPad app window to about `size` by dragging its bottom-right corner; the window
    /// stays centred, so both sides move. iPadOS remembers the size per orientation: give the
    /// screen's own size to fill it again.
    static func resizeWindow(of app: XCUIApplication, to size: CGSize) {
        if size == screenSize {
            fillScreen(of: app)
            return
        }
        let origin = XCUIApplication(bundleIdentifier: "com.apple.springboard").coordinate(withNormalizedOffset: .zero)
        let window = app.windows.firstMatch
        for _ in 0..<3 {
            let frame = window.frame
            guard abs(frame.width - size.width) > 20 || abs(frame.height - size.height) > 20 else { return }
            // The handle sits 6pt inside the corner, and so does the point it is dropped on.
            origin.withOffset(CGVector(dx: frame.maxX - 6, dy: frame.maxY - 6))
                .press(forDuration: 0.6, thenDragTo: origin.withOffset(
                    CGVector(dx: frame.midX + size.width / 2 - 6, dy: frame.midY + size.height / 2 - 6)))
            sleep(2)
        }
    }

    /// Accessibility retains the full label even when drawing an ellipsis, so inspect the pixels too.
    @MainActor static func assertDrawnEnglishText(_ expected: String, in app: XCUIApplication,
                                                  name: String, to testCase: XCTestCase,
                                                  file: StaticString = #filePath, line: UInt = #line) throws {
        try assertDrawnText(expected, in: app, languages: ["en-US"], name: name,
                            to: testCase, file: file, line: line)
    }

    @MainActor static func assertDrawnText(_ expected: String, in app: XCUIApplication,
                                           languages: [String], name: String, to testCase: XCTestCase,
                                           file: StaticString = #filePath, line: UInt = #line) throws {
        // Read the same encoded screen pixels as the attachments. Extracting cgImage
        // discards UIImage's display orientation on a rotated or resized iPad window.
        let screenshot = XCUIScreen.main.screenshot()
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = languages
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(data: screenshot.pngRepresentation, options: [:]).perform([request])
        let texts = request.results?.compactMap { $0.topCandidates(1).first?.string } ?? []
        attachText(texts.joined(separator: "\n"), name: name, to: testCase)
        func normalized(_ text: String) -> String {
            text.lowercased().filter { $0.isLetter || $0.isNumber }
        }
        XCTAssertTrue(texts.contains { normalized($0).contains(normalized(expected)) },
                      "the whole text must be drawn: \(expected); read \(texts)", file: file, line: line)
    }

    static func attachText(_ text: String, name: String, to testCase: XCTestCase) {
        let attachment = XCTAttachment(string: text)
        attachment.name = name
        attachment.lifetime = .keepAlways
        testCase.add(attachment)
    }

    static func attachScreenshot(_ name: String, to testCase: XCTestCase) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        testCase.add(a)
    }
}
