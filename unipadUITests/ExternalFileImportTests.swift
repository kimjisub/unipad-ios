import XCTest

/// Exercises iOS document opening, without substituting a notification or calling
/// the router directly. Fixtures are the three ZIPs in ExternalImportFixtures.
@MainActor
final class ExternalFileImportTests: XCTestCase {
    private var app: XCUIApplication!
    private var token: String!
    private var title: XCUIElement { app.staticTexts["main.importResult.title"] }
    private var ok: XCUIElement { app.buttons["main.importResult.ok"] }
    private var play: XCUIElement { app.buttons["main.importResult.playNow"] }

    override func setUpWithError() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        token = UUID().uuidString
        app = XCUIApplication()
        app.launchArguments = UITestSupport.englishLaunchArguments(library: "empty", token: token, file: true,
                                                                   isolated: true)
        app.launchEnvironment["XCTestConfigurationFilePath"] = "external-import-local-only"
        app.launch()
        XCTAssertTrue(app.buttons["gearshape"].waitForExistence(timeout: 30))
        XCTAssertTrue(UITestSupport.waitUntilHittable(app.buttons["gearshape"], timeout: 20))
    }

    override func tearDownWithError() throws {
        if let app, app.state != .notRunning {
            UITestSupport.attachScreenshot("external-import-final", to: self)
            let hierarchy = XCTAttachment(string: app.debugDescription)
            hierarchy.name = "external-import-final-hierarchy"
            hierarchy.lifetime = .keepAlways
            add(hierarchy)
        }
        app?.terminate()
    }

    private func open(_ name: String) throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: name, withExtension: "zip"))
        app.open(url)
        XCTAssertTrue(title.waitForExistence(timeout: 30), "external \(name) import produced no result")
        UITestSupport.attachScreenshot("external-\(name)-result", to: self)
    }

    private func importWithPicker() throws {
        UITestSupport.revealHomeCard(.import, in: app).tap()
        // Every launch generates this same silent picker fixture in its isolated import folder.
        // The imported title below validates its content.
        try UITestSupport.selectPreparedArchive(token: token, in: app)

        XCTAssertTrue(title.waitForExistence(timeout: 30))
        XCTAssertEqual(title.label, "Pack imported!")
        XCTAssertEqual(app.staticTexts["main.importResult.packTitle"].label, "Downloaded Fixture")
        UITestSupport.attachScreenshot("internal-picker-result", to: self)
        ok.tap()
        XCTAssertFalse(title.exists)
    }

    private func assertNormal() {
        XCTAssertEqual(title.label, "Pack imported!")
        XCTAssertEqual(app.staticTexts["main.importResult.packTitle"].label, "External Import - Normal")
        XCTAssertTrue(play.isHittable)
        play.tap()
        XCTAssertTrue(app.descendants(matching: .any)["playPadGrid"].waitForExistence(timeout: 30))
        XCTAssertFalse(title.exists)
        UITestSupport.attachScreenshot("external-normal-play-now", to: self)
    }

    private func assertMissing() {
        XCTAssertEqual(title.label, "Warning")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "missing.wav")).firstMatch.exists)
        XCTAssertFalse(play.exists)
        XCTAssertTrue(ok.isHittable)
    }

    private func assertBroken() {
        XCTAssertEqual(title.label, "Import failed")
        XCTAssertFalse(play.exists)
        XCTAssertTrue(ok.isHittable)
        ok.tap()
        XCTAssertTrue(app.buttons["gearshape"].exists)
    }

    func testNormalFromEmptyLibrary() throws { try open("Normal"); assertNormal() }

    func testWindowsPathsWithDotsImportAndOpenForPlay() throws {
        try open("WindowsPaths")
        XCTAssertEqual(title.label, "Pack imported!")
        XCTAssertEqual(app.staticTexts["main.importResult.packTitle"].label, "Archive Paths")
        XCTAssertTrue(play.isHittable)
        play.tap()
        let grid = app.descendants(matching: .any)["playPadGrid"]
        XCTAssertTrue(grid.waitForExistence(timeout: 30))
        grid.coordinate(withNormalizedOffset: CGVector(dx: 0.125, dy: 0.125)).tap()
        UITestSupport.attachScreenshot("windows-paths-ready-to-play", to: self)
    }

    func testAnEmptyWebsiteDoesNotShowAButton() throws {
        try open("EmptyWebsite")
        XCTAssertEqual(title.label, "Pack imported!")
        ok.tap()
        let list = app.scrollViews["main.packList"]
        XCTAssertTrue(list.waitForExistence(timeout: 30))
        let pack = list.staticTexts["Empty Website"].firstMatch
        XCTAssertTrue(pack.waitForExistence(timeout: 15))
        pack.tap()
        XCTAssertTrue(app.buttons["Play"].firstMatch.waitForExistence(timeout: 15))
        app.buttons["main.pack.more"].tap()
        XCTAssertTrue(app.buttons["trash"].waitForExistence(timeout: 5), "the pack's menu did not open")
        XCTAssertFalse(app.buttons["main.pack.website"].exists)
        UITestSupport.attachScreenshot("empty-website-pack-panel", to: self)
    }

    func testAWebsiteWithoutASchemeOpensItsHTTPSAddress() throws {
        try open("SchemeLessWebsite")
        XCTAssertEqual(title.label, "Pack imported!")
        ok.tap()
        let list = app.scrollViews["main.packList"]
        XCTAssertTrue(list.waitForExistence(timeout: 30))
        let pack = list.staticTexts["Website Address"].firstMatch
        XCTAssertTrue(pack.waitForExistence(timeout: 15))
        pack.tap()
        let more = app.buttons["main.pack.more"]
        XCTAssertTrue(more.waitForExistence(timeout: 15))
        more.tap()
        let website = app.buttons["main.pack.website"]
        XCTAssertTrue(website.waitForExistence(timeout: 15))
        website.tap()
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        XCTAssertTrue(safari.wait(for: .runningForeground, timeout: 20))
        defer { safari.terminate(); app.activate() }
        let addressDeadline = Date().addingTimeInterval(10)
        // Activate the browser before sending address-editing events.
        safari.activate()
        // .invalid needs no live website. Read the active tab's editor: the collapsed
        // address hides the scheme, and a browser-wide match can find another tab.
        let expected = "https://example.invalid"
        let destination = try currentSafariAddress(in: safari, deadline: addressDeadline)
        XCTAssertEqual(destination.address, expected)
        let capture = XCTAttachment(screenshot: safari.screenshot())
        capture.name = "scheme-less-website-browser-destination"
        capture.lifetime = .keepAlways
        add(capture)

        // Keep the correct destination in its existing tab. Neither an old tab nor
        // an address containing the expected host as a substring may satisfy the check.
        // The tab is named by the address field, because Safari shows no tab strip
        // while it has a single tab.
        let wrongHost = "https://example.invalid.wrong.invalid"
        try openInSafari(wrongHost, safari)
        let shownWrongHost = try currentSafariAddress(in: safari)
        XCTAssertEqual(shownWrongHost.address, wrongHost)
        XCTAssertNotEqual(shownWrongHost.address, expected)
        XCTAssertNotEqual(shownWrongHost.tab, destination.tab, "The other address must open in a new tab")
        let previousTab = safari.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND identifier CONTAINS %@",
            "TabBarTab?isActive=false&", "&UUID=\(destination.tab)&"
        )).element
        XCTAssertTrue(previousTab.waitForExistence(timeout: 10),
                      "The previous destination must remain in an inactive tab")

        let wrongPath = "https://example.invalid/wrong-path?source=other#wrong-fragment"
        try openInSafari(wrongPath, safari)
        let shownWrongPath = try currentSafariAddress(in: safari)
        XCTAssertEqual(shownWrongPath.address, wrongPath)
        XCTAssertNotEqual(shownWrongPath.address, expected)
    }

    /// Opens an address in Safari after returning to UniPad, as a pack's website button does.
    /// When an address opened while Safari still edited the previous one, Safari at times never
    /// reported its animations as finished, and every later step waited 60 s for it.
    private func openInSafari(_ address: String, _ safari: XCUIApplication) throws {
        let url = try XCTUnwrap(URL(string: address))
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 20))
        safari.open(url)
    }

    /// The selected tab's full address and the identifier of the control that opened its editor.
    private func currentSafariAddress(
        in safari: XCUIApplication, deadline: Date = Date().addingTimeInterval(10)
    ) throws -> (address: String, tab: String) {
        // Both controls use what remains of the same address deadline.
        let activeAddress = NSPredicate(format: "identifier BEGINSWITH %@", "SearchFieldItemView?isActive=true&")
        let collapsed = safari.buttons.matching(activeAddress).element
        XCTAssertTrue(collapsed.waitForExistence(timeout: max(0, deadline.timeIntervalSinceNow)))
        XCTAssertTrue(collapsed.isSelected, "Only the selected tab's address may be edited")
        let tab = try XCTUnwrap(collapsed.identifier.split(separator: "&").first { $0.hasPrefix("UUID=") }
            .map { String($0.dropFirst("UUID=".count)) }, "No tab in \(collapsed.identifier)")
        XCTAssertFalse(tab.isEmpty, "No tab in \(collapsed.identifier)")
        collapsed.tap()
        let legacyField = safari.textFields.matching(activeAddress).element
        // Newer Safari uses the same identifier for tab titles and the address editor.
        // Only the editor contains a text view with the complete URL.
        let modernField = safari.textFields.matching(identifier: "TabBarItemTitleContainer")
            .containing(.textView, identifier: nil).element
        let appeared = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            legacyField.exists || modernField.exists
        }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [appeared], timeout: max(0, deadline.timeIntervalSinceNow)), .completed)
        let field = legacyField.exists ? legacyField : modernField
        let editor: XCUIElement
        if field.identifier == "TabBarItemTitleContainer" {
            // The container hides the scheme; its nested editor retains the complete URL.
            editor = field.textViews.element
            XCTAssertTrue(editor.waitForExistence(timeout: max(0, deadline.timeIntervalSinceNow)))
        } else {
            XCTAssertTrue(field.identifier.contains("&UUID=\(tab)&"), "The editor must belong to the selected tab")
            editor = field
        }
        let address = try XCTUnwrap(editor.value as? String)
        let tabs = safari.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "TabBarTab?"))
            .allElementsBoundByIndex.map(\.identifier)
        let diagnostic = XCTAttachment(string: """
            Current address: \(address)
            Selected tab: \(tab)
            Address field: \(field.identifier)
            Editor type: \(editor.elementType.rawValue)
            Tab strip: \(tabs.isEmpty ? "none" : tabs.joined(separator: "\n  "))
            """)
        diagnostic.name = "current-safari-address"
        diagnostic.lifetime = .keepAlways
        add(diagnostic)
        return (address, tab)
    }

    /// The pack folder sits next to a readme.txt at the top of the archive.
    func testPackFolderBesideAReadmeImports() throws {
        try open("BesideReadme")
        XCTAssertEqual(title.label, "Pack imported!")
        XCTAssertEqual(app.staticTexts["main.importResult.packTitle"].label, "External Import - Beside Readme")
        XCTAssertTrue(play.isHittable)
    }
    func testOggOpusPackImportsAndOpens() throws {
        try open("Opus")
        XCTAssertEqual(title.label, "Pack imported!")
        XCTAssertEqual(app.staticTexts["main.importResult.packTitle"].label, "External Import - Opus")
        XCTAssertTrue(play.isHittable)
        play.tap()
        let grid = app.otherElements["playPadGrid"]
        XCTAssertTrue(grid.waitForExistence(timeout: 30))
        UITestSupport.attachScreenshot("opus-before-pad", to: self)
        grid.coordinate(withNormalizedOffset: CGVector(dx: 0.0625, dy: 0.0625)).press(forDuration: 0.4)
        UITestSupport.attachScreenshot("opus-after-pad", to: self)
    }

    /// Two packs without a title, alike but for their folder names, are told apart by those names in
    /// the list and the detail heading; a titled pack keeps its title. Play still opens after the
    /// missing-title warning.
    func testPacksWithoutATitleShowTheirFolderNames() throws {
        for (archive, warns) in [("INF-008", true), ("INF-008-B", true), ("INF-001", false)] {
            try open(archive)
            XCTAssertEqual(title.label, warns ? "Warning" : "Pack imported!", archive)
            ok.tap()
            XCTAssertFalse(title.exists)
        }
        let list = app.scrollViews["main.packList"]
        XCTAssertTrue(list.waitForExistence(timeout: 30))
        UITestSupport.attachScreenshot("untitled-pack-list", to: self)
        let names = ["INF-008", "INF-008-B", "Conformance Pack"]
        for name in names {
            XCTAssertTrue(list.staticTexts[name].firstMatch.waitForExistence(timeout: 15), "no list row shows \(name)")
        }

        let heading = app.descendants(matching: .any)["main.pack.title"]
        for name in names {
            list.staticTexts[name].firstMatch.tap()
            let shown = expectation(for: NSPredicate(format: "label == %@", name), evaluatedWith: heading)
            wait(for: [shown], timeout: 15)
            UITestSupport.attachScreenshot("untitled-pack-detail-\(name)", to: self)
        }

        list.staticTexts["INF-008"].firstMatch.tap()
        let playButton = app.buttons["Play"].firstMatch
        XCTAssertTrue(playButton.waitForExistence(timeout: 15))
        playButton.tap()
        let warning = app.alerts["Warning"]
        XCTAssertTrue(warning.waitForExistence(timeout: 15), "the missing-title warning did not appear")
        XCTAssertTrue(warning.staticTexts["info : title was missing\ninfo : producerName was missing"].exists,
                      "warning content: \(warning.debugDescription)")
        UITestSupport.attachScreenshot("untitled-pack-play-warning", to: self)
        warning.buttons["Accept"].tap()
        XCTAssertTrue(app.otherElements["playPadGrid"].waitForExistence(timeout: 30))
        UITestSupport.attachScreenshot("untitled-pack-ready-to-play", to: self)
    }

    func testMissingFromEmptyLibrary() throws { try open("Missing"); assertMissing() }
    func testBrokenFromEmptyLibrary() throws { try open("Broken"); assertBroken() }
    func testNormalAfterPickerResult() throws { try importWithPicker(); try open("Normal"); assertNormal() }
    func testMissingAfterPickerResult() throws { try importWithPicker(); try open("Missing"); assertMissing() }
    func testBrokenAfterPickerResult() throws { try importWithPicker(); try open("Broken"); assertBroken() }

    func testNormalWhenExternalOpenLaunchesTheApp() throws {
        app.terminate()
        try open("Normal")
        assertNormal()
    }

    func testConsecutiveExternalImportsReplaceTheResult() throws {
        try open("Normal")
        XCTAssertEqual(app.staticTexts["main.importResult.packTitle"].label, "External Import - Normal")
        ok.tap()
        try open("Missing"); assertMissing()
        ok.tap()
        try open("Broken"); assertBroken()
        try open("Normal"); assertNormal()
    }
}
