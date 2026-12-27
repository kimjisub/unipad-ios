//
//  FirstPackGuideTests.swift
//  unipadUITests
//
//  Walks an isolated empty library from the guide to a playing pack:
//  the guide in translated languages and German, its link opening the
//  browser, importing a generated archive through the file picker, the guide going away,
//  and the Play label in each language.
//
//  The shared fixture creates the archive in Documents for the system picker.
//

import XCTest
import Vision

final class FirstPackGuideTests: XCTestCase {

    private struct Language {
        let code: String
        let locale: String
        let title: String
        let noLaunchpad: String
        let link: String
        let play: String
    }

    private static let english = Language(
        code: "en", locale: "en_US", title: "Play your first UniPack",
        noLaunchpad: "No Launchpad? Just tap the pads on screen.", link: "Getting started guide", play: "Play")
    private static let korean = Language(
        code: "ko", locale: "ko_KR", title: "첫 유니팩을 연주해 보세요",
        noLaunchpad: "런치패드가 없어도 화면의 패드를 눌러 연주할 수 있어요.", link: "시작 안내 보기", play: "재생")
    private static let spanish = Language(
        code: "es", locale: "es_ES", title: "Toca tu primer UniPack",
        noLaunchpad: "¿No tienes Launchpad? Toca los pads en la pantalla.", link: "Guía de inicio", play: "Reproducir")
    /// German has no translation for these strings, so it shows the English text.
    private static let german = Language(
        code: "de", locale: "de_DE", title: english.title,
        noLaunchpad: english.noLaunchpad, link: english.link, play: english.play)
    private static let indonesian = Language(
        code: "id", locale: "id_ID", title: "Mainkan UniPack pertama Anda",
        noLaunchpad: "Tidak punya Launchpad? Cukup ketuk pad di layar.", link: "Panduan memulai", play: "Play")
    private static let portuguese = Language(
        code: "pt-BR", locale: "pt_BR", title: "Toque seu primeiro UniPack",
        noLaunchpad: "Não tem Launchpad? Basta tocar nos pads na tela.", link: "Guia para começar", play: "Play")
    private static let all = [english, korean, spanish, german]

    private let token = UUID().uuidString

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = true
        XCUIDevice.shared.orientation = .landscapeLeft
    }

    private var home: XCUIElement { app.buttons["gearshape"] }
    private var guideLink: XCUIElement { app.buttons["main.guide.getStarted"] }
    private var packTitles: XCUIElementQuery {
        app.scrollViews["main.packList"].staticTexts.matching(identifier: "Downloaded Fixture")
    }

    private func launch(_ language: Language, marksWebVisits: Bool = true) {
        app?.terminate()
        app = XCUIApplication()
        app.launchArguments += UITestSupport.launchArguments(language: language.code, locale: language.locale,
                                                              library: "empty", token: token, file: true)
        if !marksWebVisits, let flag = app.launchArguments.firstIndex(of: "-UniPadFirebaseLocalOnly") {
            app.launchArguments.removeSubrange(flag...flag + 1)
        }
        app.launch()
        UITestSupport.dismissSystemAlerts()
        XCTAssertTrue(home.waitForExistence(timeout: 30), "[\(language.code)] home never appeared")
    }

    private func shot(_ language: Language, _ name: String) {
        UITestSupport.attachScreenshot("\(language.code)-\(name)", to: self)
    }

    private func text(_ label: String) -> XCUIElement {
        app.staticTexts[label].firstMatch
    }

    private func assertGuide(_ language: Language) {
        XCTAssertTrue(text(language.title).waitForExistence(timeout: 10), "[\(language.code)] no guide title")
        XCTAssertFalse(text(language.noLaunchpad).exists, "[\(language.code)] the buttons are explained in a sentence again")
        XCTAssertTrue(guideLink.exists, "[\(language.code)] no guide link")
        XCTAssertTrue(guideLink.label.contains(language.link), "[\(language.code)] link reads \"\(guideLink.label)\"")
        XCTAssertTrue(app.buttons[UITestSupport.HomeCard.download.rawValue].exists, "[\(language.code)] download card is gone")
        XCTAssertTrue(app.buttons[UITestSupport.HomeCard.import.rawValue].exists, "[\(language.code)] import card is gone")
        XCTAssertFalse(app.staticTexts["main_empty_title"].exists, "[\(language.code)] shows the raw key")
    }

    /// Selects the first pack and returns the Play control that appears beside it.
    private func selectPackAndFindPlay(_ language: Language) -> XCUIElement? {
        let title = packTitles.element(boundBy: 0)
        guard title.waitForExistence(timeout: 10) else { return nil }
        title.tap()
        let label = app.buttons[language.play].firstMatch
        guard label.waitForExistence(timeout: 5) else { return nil }
        return label
    }

    private func requireEmptyLibrary() throws {
        launch(Self.english)
        XCTAssertTrue(text(Self.english.title).waitForExistence(timeout: 10), "the test must prepare an empty library")
        XCTAssertEqual(packTitles.count, 0)
    }

    // MARK: - Steps

    private func checkGuideInEveryLanguage() {
        for language in Self.all {
            launch(language)
            assertGuide(language)
            shot(language, "01-empty-guide")
        }
    }

    private func checkLinkOpensBrowser(_ language: Language = FirstPackGuideTests.english,
                                       checkPageText: Bool = true, marked: Bool = true) throws {
        launch(language, marksWebVisits: marked)
        XCTAssertTrue(guideLink.waitForExistence(timeout: 10))
        guideLink.tap()
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        XCTAssertTrue(safari.wait(for: .runningForeground, timeout: 20), "the guide link did not open Safari")
        let address = safari.descendants(matching: .any)
            .matching(NSPredicate(format: "value CONTAINS[c] 'unipad.io' OR label CONTAINS[c] 'unipad.io'"))
            .firstMatch
        XCTAssertTrue(address.waitForExistence(timeout: 10), "Safari does not show unipad.io")
        shot(language, "02-guide-link-browser")
        if checkPageText { checkBrowserGuideText(in: safari) }
        // Safari can still be expanding its toolbar after navigation. Wait for
        // each address control to settle before tapping it or reading its pixels.
        XCTAssertTrue(UITestSupport.waitForSettledFrame(timeout: 10,
            waitForArrival: { address.waitForExistence(timeout: $0) },
            frame: { UITestSupport.currentFrame(of: address) }), "Safari address control did not settle before focusing")
        // Editing the address exposes the path and query that Safari normally abbreviates.
        let field = try XCTUnwrap(editAddress(address, in: safari),
                                  "Safari did not start editing its address, so only the shortened address was visible")
        // Safari can expose only the host as its accessibility value even while
        // drawing the full URL. Read the rendered text inside the address field;
        // text elsewhere on the page must not satisfy the URL assertions.
        // Safari's application screenshot can be cropped to portrait bounds
        // after opening from our landscape app. Capture the whole display so
        // its coordinates match the landscape accessibility frames.
        let image = XCUIScreen.main.screenshot()
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["en-US"]
        request.usesLanguageCorrection = false
        request.minimumTextHeight = 0
        try VNImageRequestHandler(data: image.pngRepresentation, options: [:]).perform([request])
        let screen = safari.frame
        let fieldFrame = field.frame
        let lines = (request.results ?? []).filter { observation in
            let box = observation.boundingBox
            return fieldFrame.contains(CGPoint(x: screen.minX + box.midX * screen.width,
                                               y: screen.minY + (1 - box.midY) * screen.height))
        }.compactMap { $0.topCandidates(1).first?.string }
        let screenshot = XCTAttachment(screenshot: image)
        screenshot.name = marked ? "guide-address-marked" : "guide-address-ordinary"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        let editing = field.descendants(matching: .any).matching(Self.keyboardFocus).firstMatch
        let reading = XCTAttachment(string: "Accessibility: \(field.value as? String ?? "")\n" +
                                    "Editing: \(editing.exists ? editing.value as? String ?? "" : "(no focused text)")\nScreen: \(screen)\nField: \(fieldFrame)\nImage: \(image.image.size)\nRecognized: \(lines.joined(separator: "\n"))")
        reading.name = "guide-address-recognition"
        reading.lifetime = .keepAlways
        add(reading)
        let line = try XCTUnwrap(lines.first { $0.lowercased().contains("unipad.io") },
                                 "Safari's rendered address was not readable")
        // The editing field's magnifying glass can be read as a letter before the address.
        let value = try XCTUnwrap(RecognizedAddress.address(in: line, host: "unipad.io"))
        let components = URLComponents(string: value)
        XCTAssertEqual(components?.host, "unipad.io", "Unexpected guide address: \(value), recognized \(line)")
        XCTAssertTrue(components?.path.hasSuffix("/docs/get-started") == true, "Unexpected guide address: \(value)")
        let markers = components?.queryItems?.filter { $0.name == "no_analytics" } ?? []
        XCTAssertEqual(markers.map(\.value), marked ? ["1"] : [], "Unexpected analytics markers: \(value)")
        app.activate()
        XCTAssertTrue(home.waitForExistence(timeout: 10), "coming back from Safari never reached home")
        XCTAssertTrue(text(language.title).exists, "the guide went away after coming back from Safari")
    }

    /// Taps Safari's address and returns its text field once Safari is editing it.
    ///
    /// Safari keeps the address text field in the tree while it shows only the host, so
    /// a field that exists and holds still is not yet the full address. Editing is the
    /// field's text view holding keyboard focus with the keyboard up. A tap that Safari drops leaves
    /// the shortened address in place: its state is attached and the address is tapped
    /// once more within the same overall wait. Returns nil when editing never starts.
    private func editAddress(_ address: XCUIElement, in safari: XCUIApplication) -> XCUIElement? {
        let editor = safari.textFields.containing(Self.keyboardFocus).firstMatch
        let keyboard = safari.keyboards.firstMatch
        for attempt in 1...2 {
            address.tap()
            // Two attempts of 5 s each keep the 10 s the single tap used to have.
            let editing = UITestSupport.waitForSettledFrame(timeout: 5,
                waitForArrival: { editor.waitForExistence(timeout: $0) },
                frame: { keyboard.exists ? UITestSupport.currentFrame(of: editor) : nil })
            if editing { return editor }
            attachAddressState("guide-address-not-editing-\(attempt)", in: safari)
        }
        return nil
    }

    private static let keyboardFocus = NSPredicate(format: "hasKeyboardFocus == true")

    /// Records what Safari showed when its address did not enter editing: every text
    /// field with its value and frame, what has keyboard focus, whether a keyboard
    /// was up, Safari's element tree and the screen.
    private func attachAddressState(_ name: String, in safari: XCUIApplication) {
        let fields = safari.textFields.allElementsBoundByIndex.map { field in
            "\(field.identifier) value=\(field.value as? String ?? "") frame=\(UITestSupport.currentFrame(of: field) ?? .null)"
        }
        let focused = safari.descendants(matching: .any).matching(Self.keyboardFocus)
            .allElementsBoundByIndex.map { "type \($0.elementType.rawValue) \($0.identifier) value=\($0.value as? String ?? "")" }
        let state = XCTAttachment(string: "Keyboard shown: \(safari.keyboards.firstMatch.exists)\n" +
                                  "Keyboard focus: \(focused)\n" +
                                  "Text fields:\n\(fields.joined(separator: "\n"))\n\n\(safari.debugDescription)")
        state.name = name
        state.lifetime = .keepAlways
        add(state)
        UITestSupport.attachScreenshot(name, to: self)
    }

    /// The heading of unipad.io/docs/get-started in each language the site serves.
    private static let siteGuideTitles = ["Get Started", "시작하기"]

    /// Safari picks the page language, independently of our English app launch arguments:
    /// the site's saved language choice wins, otherwise the device language does.
    /// Accessibility can expose the correct title even when WebKit draws missing-glyph boxes.
    private func checkBrowserGuideText(in safari: XCUIApplication) {
        let diagnostic = "Safari가 이 시뮬레이터에서 웹 한글을 그리지 못할 수 있음: 같은 Safari로 다른 한글 사이트를 열어 비교"
        let title = safari.webViews.staticTexts
            .matching(NSPredicate(format: "label IN %@", Self.siteGuideTitles))
            .firstMatch
        guard title.waitForExistence(timeout: 30) else {
            UITestSupport.attachScreenshot("02-guide-body-missing", to: self)
            XCTFail("Safari guide body did not load a supported title. \(diagnostic)")
            return
        }
        guard UITestSupport.waitUntilHittable(title, timeout: 10) else {
            UITestSupport.attachScreenshot("02-guide-title-not-visible", to: self)
            XCTFail("Safari guide title is not visible. \(diagnostic)")
            return
        }

        let expected = title.label
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["ko-KR", "en-US"]
        request.usesLanguageCorrection = false
        let deadline = Date().addingTimeInterval(10)
        var recognized = ""
        var readable = false
        var titleScreenshot = title.screenshot()
        do {
            repeat {
                // Restrict OCR to the body title so browser chrome or a menu cannot satisfy it.
                titleScreenshot = title.screenshot()
                try VNImageRequestHandler(data: titleScreenshot.pngRepresentation, options: [:]).perform([request])
                recognized = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
                    .joined(separator: "\n")
                let compact = { (value: String) in
                    value.components(separatedBy: .whitespacesAndNewlines).joined().lowercased()
                }
                readable = compact(recognized).contains(compact(expected))
                if readable { break }
                Thread.sleep(forTimeInterval: 0.5)
            } while Date() < deadline
        } catch {
            XCTFail("Safari guide title text recognition failed: \(error). \(diagnostic)")
        }

        UITestSupport.attachScreenshot("02-guide-link-safari", to: self)
        let image = XCTAttachment(screenshot: titleScreenshot)
        image.name = "02-guide-title-rendered"
        image.lifetime = .keepAlways
        add(image)
        let result = XCTAttachment(string: "Expected: \(expected)\nRecognized: \(recognized)")
        result.name = "02-guide-title-recognition"
        result.lifetime = .keepAlways
        add(result)
        XCTAssertTrue(readable, "Safari guide title is not readable in the rendered screenshot; expected \(expected), recognized \(recognized). \(diagnostic)")
    }

    private func importPackThroughPicker(_ language: Language, success: String) throws {
        launch(language)
        UITestSupport.revealHomeCard(.import, in: app).tap()
        try UITestSupport.selectPreparedArchive(token: token, in: app)

        let done = text(success)
        XCTAssertTrue(done.waitForExistence(timeout: 60), "[\(language.code)] \"\(success)\" never appeared")
        shot(language, "05-import-done")
        app.buttons["main.importResult.ok"].tap()

        XCTAssertTrue(packTitles.element(boundBy: 0).waitForExistence(timeout: 10), "[\(language.code)] the pack is not listed")
        XCTAssertFalse(text(language.title).exists, "[\(language.code)] the guide is still shown with a pack")
        XCTAssertFalse(guideLink.exists, "[\(language.code)] the guide link is still shown with a pack")
        XCTAssertTrue(UITestSupport.revealHomeCard(.import, in: app).exists, "[\(language.code)] the cards went away")
        shot(language, "06-guide-gone")
    }

    private func checkPlay(_ language: Language, opens: Bool) {
        launch(language)
        guard let play = selectPackAndFindPlay(language) else {
            shot(language, "07-no-play")
            XCTFail("[\(language.code)] no \"\(language.play)\" beside the selected pack")
            return
        }
        shot(language, "07-pack-selected")
        guard opens else { return }
        play.tap()
        XCTAssertTrue(app.otherElements["playPadGrid"].waitForExistence(timeout: 30), "[\(language.code)] the pack never opened")
        sleep(2)
        shot(language, "08-play")
    }

    /// The picker can reopen on Recents instead of a folder, and a freshly created
    /// archive is often not listed there. Importing must still work from that state:
    /// the test opens Recents, leaves it for Browse (on iPad, for the sidebar's local
    /// storage) and chooses the archive in the app's folder. It does not check
    /// choosing a file from the Recents list itself.
    @MainActor
    func testPreparedArchiveImportsAfterLeavingRecentsForBrowse() throws {
        launch(Self.korean)
        UITestSupport.revealHomeCard(.import, in: app).tap()
        // Wait for the system picker to finish presenting before absence of a
        // back button can mean that we have reached Locations.
        _ = try XCTUnwrap(UITestSupport.settledFilePickerCancelButton(in: app, timeout: 20),
                          "the file picker must settle before navigating to Recents")
        var recents: XCUIElement?
        // iOS can restore a folder with no tab bar. Return to Locations before
        // selecting Recents, rather than assuming tabs are present in that folder.
        for _ in 0..<4 {
            recents = UITestSupport.waitForFilePickerRecents(in: app, timeout: 2)
            if recents != nil { break }
            let back = UITestSupport.filePickerBack(in: app)
            guard back.exists && back.isEnabled else { break }
            XCTAssertTrue(UITestSupport.waitUntilHittable(back, timeout: 5))
            back.tap()
        }
        let foundRecents = recents ?? UITestSupport.waitForFilePickerRecents(in: app, timeout: 20)
        if foundRecents == nil { shot(Self.korean, "picker-recents-missing") }
        let entry = try XCTUnwrap(foundRecents, "the picker must offer Recents at Locations")
        // The native tab can report isHittable == false while accepting taps.
        // Verify the selection after tapping instead of asserting that hint.
        entry.tap()
        // On iPhone the Locations row opens Recents with its selected tab.
        _ = try XCTUnwrap(UITestSupport.waitForFilePickerRecents(in: app, timeout: 5, selected: true),
                          "the picker must show Recents before selecting the prepared archive")
        shot(Self.korean, "picker-recents")
        let tree = XCTAttachment(string: app.debugDescription)
        tree.name = "picker-recents-tree"
        tree.lifetime = .keepAlways
        add(tree)
        // What Recents shows is recorded, not judged: the archive is not chosen there.
        let listed = app.cells.containing(.staticText, identifier: "ReleaseFixture-\(token).zip").firstMatch.exists
        XCTContext.runActivity(named: "Recents lists the prepared archive: \(listed) (not chosen from Recents)") { _ in }
        // Leave Recents for Browse, so a pass can only mean this path.
        if !UITestSupport.isPad {
            let browse = UITestSupport.filePickerBrowseTab(in: app)
            XCTAssertTrue(browse.waitForExistence(timeout: 5), "the phone picker must offer Browse beside Recents")
            browse.tap()
            let picker: XCUIApplication = app
            let content = UITestSupport.filePickerBrowseContent(in: app)
            // Browse can open a folder that hides the tabs. Then Browse's own folder or
            // Locations must be on screen; Recents merely disappearing is not enough.
            let switched = NSPredicate { _, _ in
                let recentsTab = UITestSupport.filePickerRecents(in: picker)
                if recentsTab.exists && recentsTab.isSelected { return false }
                return browse.exists ? browse.isSelected : content.exists
            }
            XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: switched, object: nil)],
                                            timeout: 10), .completed,
                           "the picker must leave Recents for Browse before choosing the prepared archive")
            let browseShown = browse.exists
            let browseSelection = browseShown ? String(browse.isSelected) : "not present"
            let arrival = "Browse tab shown: \(browseShown), selected: \(browseSelection); " +
                "Browse folder or Locations shown: \(content.exists)"
            XCTContext.runActivity(named: arrival) { _ in }
            shot(Self.korean, "picker-browse")
            let browseTree = XCTAttachment(string: app.debugDescription)
            browseTree.name = "picker-browse-tree"
            browseTree.lifetime = .keepAlways
            add(browseTree)
        }
        try UITestSupport.selectPreparedArchive(token: token, in: app)
        XCTAssertTrue(text("불러오기 성공!").waitForExistence(timeout: 60))
        app.buttons["main.importResult.ok"].tap()
        XCTAssertTrue(packTitles.element(boundBy: 0).waitForExistence(timeout: 10))
    }

    private func checkLocalizedGuideToPlaying(_ language: Language, success: String) throws {
        launch(language)
        assertGuide(language)
        shot(language, "01-empty-guide")
        try importPackThroughPicker(language, success: success)
        checkPlay(language, opens: true)
    }

    // Keep live web navigation separate from the app's local import and play flow.
    // The English flow also checks the live page text.
    @MainActor
    func testIndonesianGuideLinkOpensBrowser() throws {
        try checkLinkOpensBrowser(Self.indonesian, checkPageText: false)
    }

    @MainActor
    func testBrazilianPortugueseGuideLinkOpensBrowser() throws {
        try checkLinkOpensBrowser(Self.portuguese, checkPageText: false)
    }

    @MainActor
    func testIndonesianGuideToPlayingAPack() throws {
        try checkLocalizedGuideToPlaying(Self.indonesian, success: "Pack berhasil diimpor!")
    }

    @MainActor
    func testBrazilianPortugueseGuideToPlayingAPack() throws {
        try checkLocalizedGuideToPlaying(Self.portuguese, success: "Pack importado!")
    }

    @MainActor
    func testFromEmptyGuideToPlayingAPack() throws {
        try requireEmptyLibrary()
        checkGuideInEveryLanguage()
        // The unmarked path is opt-in for a one-off ordinary-launch check; routine UI
        // runs must never add an unmarked visit to the website's usage counts.
        let ordinaryLaunchCheck = ProcessInfo.processInfo.environment["UNIPAD_CHECK_UNMARKED_GUIDE"] == "1"
        try checkLinkOpensBrowser(marked: !ordinaryLaunchCheck)
        try importPackThroughPicker(Self.korean, success: "불러오기 성공!")
        checkPlay(Self.korean, opens: true)
        checkPlay(Self.english, opens: true)
        checkPlay(Self.spanish, opens: false)
        checkPlay(Self.german, opens: false)
    }
}
