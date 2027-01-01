//
//  PackFoldersUITests.swift
//  unipadUITests
//
//  Folders on the home list, over an isolated library of eight generated packs: making one, moving
//  one pack and several, searching inside it, renaming, deleting with undo, and what is shown while
//  the folder record cannot be written or read. Failures are real ones: the test takes away the
//  permission on the record in the app's own container.
//

import XCTest

final class PackFoldersUITests: XCTestCase {

    private var app: XCUIApplication!
    private let token = UUID().uuidString
    private var record: URL!

    override func setUpWithError() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        launch()
    }

    override func tearDownWithError() throws {
        try? setPermissions(folder: 0o755, file: 0o644)
        app.terminate()
    }

    private func launch() {
        app = XCUIApplication()
        app.launchArguments = UITestSupport.englishLaunchArguments(library: "folders", token: token,
                                                                   file: name.contains("Import"))
        app.launch()
        UITestSupport.dismissSystemAlerts()
        XCTAssertTrue(app.buttons["gearshape"].waitForExistence(timeout: 30), "home never appeared")
    }

    // MARK: - Elements

    private func row(_ title: String) -> XCUIElement {
        app.scrollViews["main.packList"].staticTexts[title].firstMatch
    }

    private func button(_ identifier: String) -> XCUIElement { app.buttons[identifier].firstMatch }

    private func folderRow(_ name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == 'main.folders.folder' AND label BEGINSWITH %@", name)).firstMatch
    }

    private func choice(_ title: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == 'main.choice' AND label BEGINSWITH %@", title)).firstMatch
    }

    private func destination(_ name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == 'main.destination' AND label BEGINSWITH %@", name)).firstMatch
    }

    private func tap(_ element: XCUIElement, _ what: String) {
        XCTAssertTrue(element.waitForExistence(timeout: 10), "no \(what)")
        XCTAssertTrue(UITestSupport.waitUntilHittable(element, timeout: 10), "\(what) is covered")
        element.tap()
    }

    /// A row of the pack list, which may be below the fold.
    private func tapInList(_ element: XCUIElement, _ what: String) {
        let list = app.scrollViews["main.packList"]
        XCTAssertTrue(list.waitForExistence(timeout: 10), "no pack list")
        reveal(element, in: list, what)
        element.tap()
    }

    /// The list is lazy, so a row further down is not there until it is scrolled to.
    private func reveal(_ element: XCUIElement, in list: XCUIElement, _ what: String) {
        for _ in 0..<6 where !element.exists { list.swipeUp(velocity: .slow) }
        for _ in 0..<6 where !element.exists { list.swipeDown(velocity: .slow) }
        XCTAssertTrue(element.exists, "\(what) is not in the list")
        XCTAssertTrue(UITestSupport.scrollIntoView(element, in: list, app: app), "\(what) never scrolled into view")
    }

    private func expectTitle(_ title: String) {
        let shown = expectation(for: NSPredicate(format: "label == %@", title), evaluatedWith: app.staticTexts["main.folder.title"])
        wait(for: [shown], timeout: 10)
    }

    private func expectNotice(_ text: String) {
        let shown = expectation(for: NSPredicate(format: "label == %@", text), evaluatedWith: app.staticTexts["main.folder.notice"])
        wait(for: [shown], timeout: 5)
    }

    private func expectDialog(_ title: String) {
        let shown = expectation(for: NSPredicate(format: "label == %@", title), evaluatedWith: app.staticTexts["main.dialog.title"])
        wait(for: [shown], timeout: 10)
    }

    private func expectNoDialog() {
        XCTAssertTrue(app.staticTexts["main.dialog.title"].waitForNonExistence(timeout: 5), "a dialog stayed open")
    }

    /// Exactly these packs, of the fixture's eight, are in the list shown.
    private func expectPacks(_ titles: [String], _ step: String) {
        for title in titles { XCTAssertTrue(row(title).waitForExistence(timeout: 10), "\(step): \(title) is missing") }
        for title in Self.packs where !titles.contains(title) {
            XCTAssertFalse(row(title).exists, "\(step): \(title) should not be listed")
        }
        UITestSupport.attachScreenshot(step, to: self)
    }

    private static let packs = ["Pulse Study", "Night Session", "Warm Up", "Quiet Pattern", "Morning Loop",
                                "Soft Steps", "Blue Hour", "First Set"]

    // MARK: - Steps

    private func openFolders() {
        tap(button("main.folder.back"), "way back to the folders")
        XCTAssertTrue(button("main.folders.create").waitForExistence(timeout: 10), "the folders never opened")
    }

    private func createFolder(_ name: String) {
        tap(button("main.folders.create"), "create button")
        expectDialog("Create folder")
        let field = app.textFields["main.dialog.name"]
        field.typeText(name)
        XCTAssertEqual(field.value as? String, name, "typed letters were lost")
        tap(button("main.dialog.confirm"), "Create")
        expectNoDialog()
        expectTitle(name)
    }

    private func move(_ titles: [String], to name: String) {
        tap(button("main.folder.choose"), "Select packs")
        for title in titles { tapInList(choice(title), title) }
        XCTAssertEqual(app.staticTexts["main.choice.count"].label, "\(titles.count) selected")
        tap(button("main.choice.move"), "Move to folder")
        tap(destination(name), name)
        tap(button("main.dialog.confirm"), "Move")
    }

    // MARK: - Tests

    /// Large enough for a finger.
    private func expectTouchable(_ identifiers: [String]) {
        for identifier in identifiers {
            let frame = button(identifier).frame
            // 44 points can read as a hair less where a view starts at a fraction.
            XCTAssertGreaterThanOrEqual(frame.width, 44 - 1e-9, "\(identifier) is too narrow")
            XCTAssertGreaterThanOrEqual(frame.height, 44 - 1e-9, "\(identifier) is too short")
        }
    }

    @MainActor
    func testFolderLifecycleSurvivesRelaunch() throws {
        expectTitle("All packs")
        XCTAssertTrue(app.scrollViews["main.packList"].buttons.firstMatch.waitForExistence(timeout: 30))
        expectTouchable(["main.folder.back", "main.folder.choose"])
        openFolders()
        createFolder("Practice")
        XCTAssertTrue(app.staticTexts["No packs yet"].exists)
        XCTAssertFalse(button("main.pack.play").exists)
        openFolders()
        createFolder("Live set")

        // An empty folder offers every pack, with itself as the destination.
        tap(button("main.folder.fill"), "Choose packs")
        tapInList(choice("Quiet Pattern"), "Quiet Pattern")
        tap(button("main.choice.move"), "Move to folder")
        tap(button("main.dialog.confirm"), "Move")
        expectNotice("Moved 1 pack to Live set")
        expectPacks(["Quiet Pattern"], "one-moved")

        openFolders()
        tap(button("main.folders.unfiled"), "Unfiled")
        move(["Pulse Study", "Night Session"], to: "Practice")
        expectNotice("Moved 2 packs to Practice")
        XCTAssertFalse(row("Pulse Study").exists)

        // One pack, from its own menu.
        tapInList(row("Warm Up"), "Warm Up")
        tap(button("main.pack.more"), "the pack's menu")
        tap(button("main.pack.move"), "Move to folder")
        tap(destination("Practice"), "Practice")
        tap(button("main.dialog.confirm"), "Move")
        expectNotice("Moved 1 pack to Practice")

        openFolders()
        XCTAssertEqual(folderRow("Practice").label, "Practice, 3 packs")
        XCTAssertEqual(folderRow("Live set").label, "Live set, 1 pack")
        UITestSupport.attachScreenshot("folders", to: self)
        tap(folderRow("Practice"), "Practice")
        expectPacks(["Pulse Study", "Night Session", "Warm Up"], "practice")

        // Search looks inside the folder only.
        tap(button("magnifyingglass"), "search")
        app.textFields.firstMatch.tap()
        app.textFields.firstMatch.typeText("s\n")
        expectPacks(["Pulse Study", "Night Session"], "search-in-folder")
        tap(button("magnifyingglass"), "search")

        // A taken name is said while typing; another one is saved.
        tap(button("main.folder.menu"), "Folder menu")
        tap(button("main.folder.rename"), "Rename folder")
        let field = app.textFields["main.dialog.name"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        replaceText(of: field, with: "LIVE SET")
        let taken = app.staticTexts["main.dialog.nameTaken"]
        XCTAssertTrue(taken.waitForExistence(timeout: 5))
        let shownAbove = min(app.keyboards.firstMatch.exists ? app.keyboards.firstMatch.frame.minY : .infinity,
                             button("main.dialog.confirm").frame.minY)
        XCTAssertLessThanOrEqual(taken.frame.maxY, shownAbove, "the reason is out of sight")
        XCTAssertFalse(button("main.dialog.confirm").isEnabled)
        UITestSupport.attachScreenshot("name-taken", to: self)
        replaceText(of: field, with: "Weekend practice")
        XCTAssertFalse(app.staticTexts["main.dialog.nameTaken"].exists)
        tap(button("main.dialog.confirm"), "Save")
        expectNoDialog()
        expectTitle("Weekend practice")

        app.terminate()
        launch()
        openFolders()
        XCTAssertEqual(folderRow("Weekend practice").label, "Weekend practice, 3 packs")
        tap(folderRow("Weekend practice"), "the renamed folder")
        expectPacks(["Pulse Study", "Night Session", "Warm Up"], "after-relaunch")

        // A pack in a folder still plays.
        tapInList(row("Pulse Study"), "Pulse Study")
        tap(button("main.pack.play"), "Play")
        XCTAssertTrue(app.otherElements["playPadGrid"].waitForExistence(timeout: 30))
        UITestSupport.attachScreenshot("play", to: self)
        tap(button("line.3.horizontal"), "the play menu")
        tap(button("rectangle.portrait.and.arrow.right"), "quit")
        expectTitle("Weekend practice")
    }

    /// VoiceOver says whether packs are being chosen only by "selected" on the button. Its check mark
    /// icon carries that trait of its own, which must not reach the button.
    @MainActor
    func testChooseButtonIsSelectedOnlyWhileChoosing() throws {
        let choose = button("main.folder.choose")
        XCTAssertTrue(choose.waitForExistence(timeout: 10), "no Select packs button")
        expectChoosing(false, "before choosing")
        tap(choose, "Select packs")
        expectChoosing(true, "while choosing")
        tap(choose, "Select packs")
        expectChoosing(false, "after choosing")

        // Cancel ends it too.
        tap(choose, "Select packs")
        expectChoosing(true, "choosing again")
        tap(button("main.choice.cancel"), "Cancel")
        expectChoosing(false, "after Cancel")
    }

    /// The same icon in a pack's own menu, where nothing can be chosen yet.
    @MainActor
    func testChooseInThePackMenuIsNotSelected() throws {
        tapInList(row("Warm Up"), "Warm Up")
        tap(button("main.pack.more"), "the pack's menu")
        let choose = button("main.pack.choose")
        XCTAssertTrue(choose.waitForExistence(timeout: 10), "no Select packs in the menu")
        UITestSupport.attachScreenshot("pack-menu", to: self)
        XCTAssertEqual(choose.label, "Select packs")
        XCTAssertFalse(choose.isSelected, "Select packs reads as selected")
        tap(choose, "Select packs")
        expectChoosing(true, "chosen from the menu")
    }

    @MainActor
    private func expectChoosing(_ isChoosing: Bool, _ step: String) {
        let bar = app.staticTexts["main.choice.count"]
        XCTAssertTrue(isChoosing ? bar.waitForExistence(timeout: 5) : bar.waitForNonExistence(timeout: 5),
                      "\(step): the choosing bar is wrong")
        UITestSupport.attachScreenshot("choose-button-\(step)", to: self)
        let choose = button("main.folder.choose")
        XCTAssertEqual(choose.label, "Select packs", step)
        XCTAssertEqual(choose.isSelected, isChoosing, "\(step): Select packs reads as selected: \(choose.isSelected)")
        expectTouchable(["main.folder.choose"])
    }

    @MainActor
    func testDeletedFolderComesBackWithUndo() throws {
        openFolders()
        createFolder("Practice")
        openFolders()
        tap(button("main.folders.unfiled"), "Unfiled")
        move(["Pulse Study", "Night Session"], to: "Practice")
        openFolders()
        tap(folderRow("Practice"), "Practice")

        tap(button("main.folder.menu"), "Folder menu")
        tap(button("main.folder.delete"), "Delete folder only")
        expectDialog("Delete folder only")
        UITestSupport.attachScreenshot("delete", to: self)
        tap(button("main.dialog.confirm"), "Delete folder only")
        expectTitle("Unfiled")
        expectNotice("Folder deleted · 2 packs kept in Unfiled")
        UITestSupport.attachScreenshot("deleted", to: self)

        tap(button("main.folder.notice.action"), "Undo")
        expectTitle("Practice")
        expectNotice("Restored 2 packs")
        expectPacks(["Pulse Study", "Night Session"], "restored")

        // Leaving ends the offer.
        move(["Pulse Study"], to: "Unfiled")
        expectNotice("Moved 1 pack to Unfiled")
        openFolders()
        XCTAssertFalse(app.staticTexts["main.folder.notice"].exists)
        tap(folderRow("Practice"), "Practice")
        XCTAssertFalse(app.staticTexts["main.folder.notice"].exists)
        expectPacks(["Night Session"], "undo-gone")
    }

    @MainActor
    func testFailedSaveAndUnreadableRecordKeepEverything() throws {
        openFolders()
        createFolder("Practice")
        openFolders()
        tap(button("main.folders.unfiled"), "Unfiled")
        let saved = try Data(contentsOf: recordURL())

        try setPermissions(folder: 0o555, file: 0o444)
        move(["Pulse Study", "Night Session"], to: "Practice")
        expectDialog("Couldn't save folder changes")
        UITestSupport.attachScreenshot("not-saved", to: self)
        tap(button("main.failure.secondary"), "Close")
        expectDialog("Move to folder")
        XCTAssertTrue(destination("Practice").isSelected, "the destination was not kept")
        tap(button("main.dialog.confirm"), "Move")
        expectDialog("Couldn't save folder changes")
        XCTAssertEqual(try Data(contentsOf: recordURL()), saved)
        try setPermissions(folder: 0o755, file: 0o644)
        tap(button("main.failure.primary"), "Try again")
        expectNoDialog()
        expectNotice("Moved 2 packs to Practice")

        // The record cannot be read at the next launch: no empty folders, and every pack opens.
        app.terminate()
        let kept = try Data(contentsOf: recordURL())
        try setPermissions(folder: 0o755, file: 0o000)
        launch()
        expectTitle("All packs")
        tap(button("main.folder.back"), "way back to the folders")
        expectDialog("Can't read folder organization")
        XCTAssertFalse(button("main.folders.unfiled").exists, "Unfiled is listed although nothing was read")
        UITestSupport.attachScreenshot("unreadable", to: self)
        tap(button("main.failure.secondary"), "Try again")
        expectDialog("Can't read folder organization")
        tap(button("main.failure.primary"), "Show all packs")
        expectNoDialog()
        UITestSupport.attachScreenshot("unreadable-all", to: self)
        tapInList(row("Pulse Study"), "Pulse Study")
        tap(button("main.pack.play"), "Play")
        XCTAssertTrue(app.otherElements["playPadGrid"].waitForExistence(timeout: 30))
        tap(button("line.3.horizontal"), "the play menu")
        tap(button("rectangle.portrait.and.arrow.right"), "quit")

        try setPermissions(folder: 0o755, file: 0o644)
        XCTAssertEqual(try Data(contentsOf: recordURL()), kept, "the unreadable record was written over")
        tap(button("main.folder.back"), "way back to the folders")
        XCTAssertTrue(folderRow("Practice").waitForExistence(timeout: 10))
        XCTAssertEqual(folderRow("Practice").label, "Practice, 2 packs")
    }

    /// The name field is whole above a phone's keyboard at the largest text size, also where the
    /// reason under a taken name needs two lines.
    @MainActor
    func testNameFieldIsWholeAtTheLargestTextSize() throws {
        for (language, locale) in [("en", "en_US"), ("de", "de_DE")] {
            app.terminate()
            app.launchArguments = UITestSupport.launchArguments(language: language, locale: locale, library: "folders",
                                                                token: UUID().uuidString)
                + ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL"]
            app.launch()
            UITestSupport.dismissSystemAlerts()
            openFolders()
            tap(button("main.folders.create"), "create button")
            app.textFields["main.dialog.name"].typeText("Live")
            expectWholeNameField("\(language)-large-create")
            tap(button("main.dialog.confirm"), "Create")
            expectNoDialog()
            openFolders()
            tap(button("main.folders.create"), "create button")
            app.textFields["main.dialog.name"].typeText("live")
            XCTAssertTrue(app.staticTexts["main.dialog.nameTaken"].waitForExistence(timeout: 5))
            expectWholeNameField("\(language)-large-taken")
            tap(button("main.dialog.cancel"), "Cancel")
        }
    }

    @MainActor
    private func expectWholeNameField(_ state: String) {
        let field = app.textFields["main.dialog.name"]
        let screen = app.windows.firstMatch.frame
        XCTAssertTrue(UITestSupport.waitForSettledFrame(
            timeout: 10,
            waitForArrival: { timeout in
                let risen = NSPredicate { [app] _, _ in
                    UITestSupport.currentFrame(of: app!.keyboards.firstMatch).map { $0.maxY <= screen.maxY + 1 } ?? false
                }
                return XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: risen, object: nil)], timeout: timeout) == .completed
            },
            frame: { UITestSupport.currentFrame(of: field) }), "\(state): the keyboard never came up")
        UITestSupport.attachScreenshot(state, to: self)
        let content = app.scrollViews.containing(.textField, identifier: "main.dialog.name").firstMatch.frame
        var parts = [("field", field.frame)]
        let taken = app.staticTexts["main.dialog.nameTaken"]
        if taken.exists { parts.append(("reason", taken.frame)) }
        for (name, frame) in parts {
            XCTAssertGreaterThanOrEqual(frame.minY, content.minY - 0.5, "\(state): the \(name) is cut at the top")
            XCTAssertLessThanOrEqual(frame.maxY, content.maxY + 0.5, "\(state): the \(name) is cut at the bottom")
        }
        XCTAssertGreaterThanOrEqual(field.frame.height, 44 - 1e-9, "\(state): the field is too short")
        let keyboard = app.keyboards.firstMatch
        for name in ["main.dialog.cancel", "main.dialog.confirm"] {
            XCTAssertLessThanOrEqual(button(name).frame.maxY, keyboard.frame.minY, "\(state): \(name) is behind the keyboard")
        }
    }

    /// The folders and an empty folder have no pack list, so All packs opens at the recent pack
    /// instead of at its top.
    @MainActor
    func testRecentPackIsInViewFromWhereNoPacksAreListed() throws {
        let list = app.scrollViews["main.packList"]
        XCTAssertTrue(list.waitForExistence(timeout: 30), "no pack list")
        for _ in 0..<3 { list.swipeUp() }
        let last = try XCTUnwrap(Self.packs.filter { row($0).exists }.max { row($0).frame.maxY < row($1).frame.maxY })
        UITestSupport.playAndReturn(row(last), in: app)
        openFolders()
        tap(button("main.folders.all"), "All packs")
        XCTAssertTrue(list.waitForExistence(timeout: 10), "no pack list")
        // An iPad shows all eight at once.
        if !UITestSupport.isPad { XCTAssertFalse(row(last).isHittable, "\(last) is in view without scrolling") }

        openFolders()
        expectRecentPackInView(last, "recent-from-folders")
        openFolders()
        createFolder("Practice")
        expectRecentPackInView(last, "recent-from-empty-folder")
    }

    @MainActor
    private func expectRecentPackInView(_ title: String, _ step: String) {
        XCTAssertFalse(app.scrollViews["main.packList"].exists, "\(step): packs are listed already")
        tap(button("main.recentPack"), "recent pack")
        expectTitle("All packs")
        XCTAssertEqual(app.staticTexts["main.pack.title"].label, title)
        let isInView = UITestSupport.waitUntilHittable(row(title), timeout: 5)
        UITestSupport.attachScreenshot(step, to: self)
        XCTAssertTrue(isInView, "\(step): \(title) is chosen but out of sight")
    }

    /// An import made while a folder is open lands in Unfiled, which then shows it and offers the move.
    @MainActor
    func testImportLandsInUnfiled() throws {
        openFolders()
        createFolder("Practice")
        tap(button("main.rail.import"), "import")
        try UITestSupport.selectPreparedArchive(token: token, in: app)
        let ok = button("main.importResult.ok")
        XCTAssertTrue(ok.waitForExistence(timeout: 60), "the import never finished")
        ok.tap()

        expectTitle("Unfiled")
        expectNotice("Imported Downloaded Fixture")
        XCTAssertEqual(app.staticTexts["main.pack.title"].label, "Downloaded Fixture")
        UITestSupport.attachScreenshot("imported", to: self)
        tap(button("main.folder.notice.action"), "Move to folder")
        tap(destination("Practice"), "Practice")
        tap(button("main.dialog.confirm"), "Move")
        expectNotice("Moved 1 pack to Practice")
        openFolders()
        XCTAssertEqual(folderRow("Practice").label, "Practice, 1 pack")
    }

    // MARK: - Help

    private func replaceText(of field: XCUIElement, with text: String) {
        let current = field.value as? String ?? ""
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count) + text)
    }

    /// The simulator's file system is the host's, so the test reaches the app's container directly.
    private func recordURL() throws -> URL {
        if let record { return record }
        // <device>/data/Containers/Data/Application/<runner>
        let containers = URL(fileURLWithPath: NSHomeDirectory()).deletingLastPathComponent()
        let candidates = try FileManager.default.contentsOfDirectory(at: containers, includingPropertiesForKeys: nil)
            .map { $0.appendingPathComponent("Documents/ReleaseTests/\(token)/PackFolders/organization.json") }
        record = try XCTUnwrap(candidates.first { FileManager.default.fileExists(atPath: $0.path) },
                               "the app has saved no folder record")
        return record
    }

    private func setPermissions(folder: Int, file: Int) throws {
        let url = try recordURL()
        try FileManager.default.setAttributes([.posixPermissions: file], ofItemAtPath: url.path)
        try FileManager.default.setAttributes([.posixPermissions: folder], ofItemAtPath: url.deletingLastPathComponent().path)
    }
}
