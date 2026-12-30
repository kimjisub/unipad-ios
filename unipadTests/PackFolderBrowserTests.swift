import Foundation
import SwiftData
import Testing
@testable import unipad

/// The home list among folders, over real pack folders: what each list shows, what moves, and what
/// a failure or an older decision leaves alone.
@MainActor
struct PackFolderBrowserTests {
    private let workspace: URL
    private let disk = PackFolderStoreTests.Disk()
    private let store: PackFolderStore
    private let folders: PackFolderBrowser
    private let vm: MainViewModel

    init() throws {
        workspace = FileManager.default.temporaryDirectory
            .appending(path: "PackFolderBrowserTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        store = PackFolderStore(file: disk.file)
        folders = PackFolderBrowser(store: store, noticeTime: .milliseconds(400))
        vm = MainViewModel(folders: folders)
        vm.modelContainer = try ModelContainerFactory.openInMemory()
        vm.sortMethod = .title
        vm.sortAscending = true
        let workspace = workspace
        vm.packFolderSource = {
            (try? FileManager.default.contentsOfDirectory(at: workspace, includingPropertiesForKeys: nil)) ?? []
        }
    }

    private func cleanUp() { try? FileManager.default.removeItem(at: workspace) }

    @discardableResult
    private func install(_ name: String) throws -> URL {
        let folder = workspace.appending(path: name, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder.appending(path: "sounds"), withIntermediateDirectories: true)
        try "title=\(name)\nproducerName=Tester\nbuttonX=8\nbuttonY=8\nchain=1\n"
            .write(to: folder.appending(path: "info"), atomically: true, encoding: .utf8)
        try "1 1 1 a.wav\n".write(to: folder.appending(path: "keySound"), atomically: true, encoding: .utf8)
        try Data().write(to: folder.appending(path: "sounds/a.wav"))
        return folder
    }

    private func reload() async throws {
        vm.refreshList()
        while vm.isRefreshing { try await Task.sleep(for: .milliseconds(1)) }
    }

    private func library(_ names: String...) async throws {
        for name in names { try install(name) }
        try await reload()
    }

    private var titles: [String] { vm.unipackItems.map(\.unipack.title) }

    private func itemID(_ title: String) throws -> String {
        try #require(vm.loadedItems.first { $0.unipack.title == title }).id
    }

    private func createFolder(_ name: String) throws -> PackFolder {
        folders.askForNewFolder()
        folders.type(name)
        folders.confirm()
        return try #require(store.folders.first { $0.name == name })
    }

    private func move(_ titles: String..., to destination: PackFolderBrowser.Destination) throws {
        folders.askWhereToMove(Set(try titles.map(itemID)))
        folders.choose(destination)
        folders.confirm()
    }

    /// The path and bytes of everything in the packs.
    private func files() throws -> [String: Data] {
        var files: [String: Data] = [:]
        for path in try FileManager.default.subpathsOfDirectory(atPath: workspace.path) {
            files[path] = FileManager.default.contents(atPath: workspace.appending(path: path).path) ?? Data()
        }
        return files
    }

    // MARK: - Lists

    @Test func packsWithoutFoldersAreInAllAndUnfiled() async throws {
        defer { cleanUp() }
        try await library("A", "B")

        #expect(titles == ["A", "B"])
        #expect(!folders.showsMembership)
        folders.open(.unfiled)
        #expect(titles == ["A", "B"])
        #expect(folders.counts == [.all: 2, .unfiled: 2])
    }

    @Test func movingAndSearchingStayInTheFolderAndLeaveFilesAlone() async throws {
        defer { cleanUp() }
        try await library("Alpha", "Beta", "Bravo", "Gamma")
        let before = try files()
        let live = try createFolder("Live")
        #expect(folders.location == .folder(live.id))
        #expect(titles.isEmpty)

        folders.open(.all)
        try move("Alpha", "Beta", to: .folder(live))
        folders.open(.folder(live.id))
        #expect(titles == ["Alpha", "Beta"])
        vm.updateSearchQuery("b")
        #expect(titles == ["Beta"])

        folders.open(.unfiled)
        #expect(vm.searchQuery.isEmpty)
        #expect(titles == ["Bravo", "Gamma"])
        folders.open(.all)
        #expect(titles.count == 4)
        #expect(folders.showsMembership)
        #expect(folders.folder(of: try itemID("Beta")) == live)
        #expect(try files() == before)
    }

    @Test func emptyFolderChoosesFromEveryPack() async throws {
        defer { cleanUp() }
        try await library("A", "B")
        let live = try createFolder("Live")

        folders.choosePacks(for: live)
        #expect(titles == ["A", "B"])
        folders.toggle(try itemID("B"))
        folders.askWhereToMoveChosen()
        folders.confirm()

        #expect(folders.location == .folder(live.id))
        #expect(folders.selection == nil)
        #expect(titles == ["B"])
    }

    @Test func folderMadeFromTheMoveDialogBecomesTheDestination() async throws {
        defer { cleanUp() }
        try await library("A")
        folders.askWhereToMove([try itemID("A")])
        #expect(!folders.canConfirm)

        let live = try createFolder("Live")
        folders.confirm()

        #expect(folders.folder(of: try itemID("A")) == live)
        #expect(folders.dialogs.isEmpty)
    }

    /// Hears the pack for sure: whether choosing it starts that by itself depends on the volume.
    private func listen(to title: String) throws {
        let item = try #require(vm.loadedItems.first { $0.unipack.title == title })
        if vm.preview.listeningPackID == nil { vm.togglePreview(item) }
        #expect(vm.preview.listeningPackID == item.id)
    }

    @Test func anotherListStopsThePreviewAndTheController() async throws {
        defer { cleanUp() }
        try "on 1 1\ndelay 5000\n".write(to: install("B").appending(path: "autoPlay"), atomically: true, encoding: .utf8)
        try await library("A", "C")
        vm.selectByIndex(1)
        #expect(vm.currentClick()?.unipack.title == "B")
        try listen(to: "B")

        // The controller stays on its pack while another one leaves the list before it.
        folders.open(.unfiled)
        #expect(vm.selectedItem == nil)
        #expect(vm.preview.listeningPackID == nil)
        #expect(vm.currentClick() == nil)
        vm.selectByIndex(1)
        let live = try createFolder("Live")
        folders.open(.unfiled)
        vm.selectByIndex(1)
        try move("A", to: .folder(live))
        #expect(vm.currentClick()?.unipack.title == "B")

        folders.open(.overview)
        vm.navigateNext()
        #expect(vm.currentClick() == nil)
    }

    @Test func controllerLeavesTheListAloneBehindADialog() async throws {
        defer { cleanUp() }
        try await library("A", "B", "C")
        vm.selectByIndex(1)

        folders.askWhereToMove([try itemID("B")])
        vm.navigateNext()
        vm.navigatePrev()
        #expect(vm.selectedItem?.unipack.title == "B")
        #expect(vm.currentClick() == nil, "the play key opens a pack behind the dialog")
        folders.closeDialog()
        #expect(vm.currentClick()?.unipack.title == "B")

        disk.readFails = true
        store.reload()
        folders.askForNewFolder()
        #expect(folders.failure == .unreadable)
        vm.navigateNext()
        #expect(vm.selectedItem?.unipack.title == "B")
        #expect(vm.currentClick() == nil)
        folders.closeFailure()
        vm.navigateNext()
        #expect(vm.currentClick()?.unipack.title == "C")
    }

    @Test func choosingPacksKeepsTheSearch() async throws {
        defer { cleanUp() }
        try await library("Alpha", "Beta", "Bravo")
        vm.updateSearchQuery("b")
        vm.selectByIndex(0)

        folders.choosePacks()
        #expect(vm.searchQuery == "b")
        #expect(titles == ["Beta", "Bravo"])
        #expect(vm.selectedItem == nil)
        folders.toggle(try itemID("Beta"))
        folders.endChoosing()
        #expect(titles == ["Beta", "Bravo"])
    }

    @Test func recentPacksAreTheLibrarysInEveryList() async throws {
        defer { cleanUp() }
        try await library("Alpha", "Beta", "Gamma")
        for title in ["Alpha", "Beta"] { vm.recordOpen(try #require(vm.loadedItems.first { $0.unipack.title == title })) }
        try await reload()
        let live = try createFolder("Live")
        try move("Beta", to: .folder(live))
        let recent = { vm.recentPacks.map(\.unipack.title) }

        for place in [PackListLocation.overview, .all, .unfiled, .folder(live.id)] {
            folders.open(place)
            #expect(recent() == ["Beta", "Alpha"], "\(place)")
        }
        vm.updateSearchQuery("alp")
        #expect(recent() == ["Alpha"])

        // One that is in another list is shown where every pack is.
        vm.selectRecentPack(try #require(vm.recentPacks.first))
        #expect(folders.location == .all)
        #expect(vm.selectedItem?.unipack.title == "Alpha")
        #expect(vm.unipackItems.contains { $0.unipack.title == "Alpha" })
        folders.open(.folder(live.id))
        vm.selectRecentPack(try #require(vm.recentPacks.first))
        #expect(folders.location == .folder(live.id))
        #expect(vm.selectedItem?.unipack.title == "Beta")
    }

    // MARK: - Installs

    @Test func newInstallUnderAnOldNameStartsInUnfiled() async throws {
        defer { cleanUp() }
        try await library("A", "B")
        let live = try createFolder("Live")
        try move("A", "B", to: .folder(live))
        let item = try #require(vm.loadedItems.first { $0.unipack.title == "A" })

        vm.deleteItem(item)
        try await reload()
        vm.packInstalled(at: try install("A"))
        try await reload()

        #expect(folders.folder(of: try itemID("A")) == nil)
        #expect(folders.folder(of: try itemID("B")) == live)
        #expect(folders.notice?.content != .unverified(count: 1))
    }

    @Test func packReplacedOutsideTheAppAsksForItsFolderAgain() async throws {
        defer { cleanUp() }
        try await library("A", "B")
        let live = try createFolder("Live")
        try move("A", "B", to: .folder(live))

        try FileManager.default.removeItem(at: workspace.appending(path: "A"))
        try install("A")
        try await reload()

        #expect(folders.notice?.content == .unverified(count: 1))
        #expect(folders.folder(of: try itemID("A")) == nil)
        #expect(folders.folder(of: try itemID("B")) == live)
    }

    @Test func importIsShownInUnfiledToSomeoneWhoKeepsFolders() async throws {
        defer { cleanUp() }
        try await library("A")
        _ = try createFolder("Live")

        await vm.completeImport(importedFolder: try install("New"))
        vm.showImportedPack()

        #expect(folders.location == .unfiled)
        #expect(vm.selectedItem?.unipack.title == "New")
        #expect(folders.notice?.content == .imported(itemID: try itemID("New"), title: "New"))
    }

    @Test func importSucceedsWhileFoldersCannotBeSavedOrRead() async throws {
        defer { cleanUp() }
        try await library("A")
        disk.writeFails = true
        await vm.completeImport(importedFolder: try install("B"))
        #expect(vm.importResult?.playablePack?.title == "B")

        disk.readFails = true
        store.reload()
        await vm.completeImport(importedFolder: try install("C"))
        #expect(vm.importResult?.playablePack?.title == "C")
        #expect(titles == ["A", "B", "C"])
    }

    // MARK: - Undo

    @Test func undoIsOfferedForItsTimeOnly() async throws {
        defer { cleanUp() }
        try await library("A")
        let live = try createFolder("Live")
        try move("A", to: .folder(live))
        #expect(folders.notice?.content == .moved(count: 1, to: .folder(live)))
        folders.undo()
        #expect(folders.folder(of: try itemID("A")) == nil)
        #expect(folders.notice?.content == .restored(count: 1, kept: 0))

        try move("A", to: .folder(live))
        for _ in 0..<400 where folders.notice != nil { try await Task.sleep(for: .milliseconds(5)) }
        #expect(folders.notice == nil)
        folders.undo()
        #expect(folders.folder(of: try itemID("A")) == live)
    }

    @Test(arguments: [true, false])
    func undoDoesNotSurviveLeaving(byOpeningAnotherList: Bool) async throws {
        defer { cleanUp() }
        try await library("A")
        let live = try createFolder("Live")
        try move("A", to: .folder(live))

        if byOpeningAnotherList { folders.open(.all) } else { folders.leave() }
        folders.undo()

        #expect(folders.notice == nil)
        #expect(folders.folder(of: try itemID("A")) == live)
    }

    @Test func failedUndoIsTriedAgainInItsTime() async throws {
        defer { cleanUp() }
        try await library("A")
        let live = try createFolder("Live")
        try move("A", to: .folder(live))
        disk.writeFails = true
        folders.undo()
        folders.retry()
        #expect(folders.failure == .notSaved)
        #expect(folders.canRetry)

        disk.writeFails = false
        folders.retry()
        #expect(folders.failure == nil)
        #expect(folders.folder(of: try itemID("A")) == nil)
        #expect(folders.notice?.content == .restored(count: 1, kept: 0))
    }

    @Test(arguments: [true, false])
    func failedUndoIsNotTriedAgainOnceItsOfferEnded(byLeaving: Bool) async throws {
        defer { cleanUp() }
        try await library("A")
        let live = try createFolder("Live")
        try move("A", to: .folder(live))
        disk.writeFails = true
        folders.undo()
        #expect(folders.failure == .notSaved)
        disk.writeFails = false

        if byLeaving { folders.leave() }
        while folders.notice != nil { try await Task.sleep(for: .milliseconds(5)) }
        #expect(!folders.canRetry)
        folders.retry()

        #expect(folders.folder(of: try itemID("A")) == live)
        folders.closeFailure()
        #expect(folders.failure == nil)
        // Another change that fails can be tried again as ever.
        disk.writeFails = true
        try move("A", to: .unfiled)
        #expect(folders.canRetry)
    }

    @Test func deletedFolderComesBackWithItsPacks() async throws {
        defer { cleanUp() }
        try await library("A", "B", "C")
        let live = try createFolder("Live")
        folders.open(.all)
        try move("A", "B", to: .folder(live))
        folders.open(.folder(live.id))

        folders.askToDelete()
        folders.confirm()
        #expect(folders.location == .unfiled)
        #expect(folders.notice?.content == .deleted(kept: 2))
        #expect(titles == ["A", "B", "C"])

        folders.undo()
        #expect(folders.location == .folder(live.id))
        #expect(titles == ["A", "B"])
    }

    // MARK: - Failures

    @Test func failedSaveKeepsTheChoiceAndTriesAgain() async throws {
        defer { cleanUp() }
        try await library("A", "B")
        let live = try createFolder("Live")
        folders.open(.all)
        folders.choosePacks()
        folders.toggle(try itemID("A"))
        folders.askWhereToMoveChosen()
        folders.choose(.folder(live))
        let dialogs = folders.dialogs
        disk.writeFails = true

        folders.confirm()
        #expect(folders.failure == .notSaved)
        folders.closeFailure()
        #expect(folders.dialogs == dialogs)
        #expect(folders.selection?.itemIDs == [try itemID("A")])

        folders.confirm()
        folders.retry()
        #expect(folders.failure == .notSaved)
        #expect(folders.folder(of: try itemID("A")) == nil)
        disk.writeFails = false
        folders.retry()
        #expect(folders.failure == nil)
        #expect(folders.folder(of: try itemID("A")) == live)
    }

    @Test func failedRenameKeepsTheTypedName() async throws {
        defer { cleanUp() }
        try await library("A")
        let live = try createFolder("Live")
        folders.askToRename()
        folders.type("Weekend practice")
        disk.writeFails = true

        folders.confirm()
        folders.closeFailure()

        #expect(folders.dialogs == [.rename(live, name: "Weekend practice")])
        #expect(folders.folder == live)
    }

    @Test func packThatWentAwayMeansChoosingAgain() async throws {
        defer { cleanUp() }
        try await library("A", "B")
        let live = try createFolder("Live")
        folders.open(.all)
        folders.choosePacks()
        folders.toggle(try itemID("A"))
        folders.toggle(try itemID("B"))
        folders.askWhereToMoveChosen()
        folders.choose(.folder(live))
        // Gone since the list was read, as when it is deleted in the Files app.
        try FileManager.default.removeItem(at: workspace.appending(path: "A"))

        folders.confirm()
        #expect(folders.failure == .outdated)
        #expect(folders.folder(of: try itemID("B")) == nil)

        folders.chooseAgain()
        #expect(folders.selection == .init())
        #expect(folders.dialogs.isEmpty)
        while vm.isRefreshing { try await Task.sleep(for: .milliseconds(1)) }
        #expect(titles == ["B"])
    }

    @Test func choosingAgainListsEveryPackOfTheList() async throws {
        defer { cleanUp() }
        try await library("Alpha", "Beta", "Bravo")
        let live = try createFolder("Live")
        folders.open(.all)
        vm.updateSearchQuery("b")
        folders.choosePacks()
        folders.toggle(try itemID("Beta"))
        folders.askWhereToMoveChosen()
        folders.choose(.folder(live))
        try FileManager.default.removeItem(at: workspace.appending(path: "Beta"))
        folders.confirm()
        #expect(folders.failure == .outdated)

        folders.chooseAgain()
        #expect(vm.searchQuery.isEmpty)
        #expect(folders.selection == .init())
        while vm.isRefreshing { try await Task.sleep(for: .milliseconds(1)) }
        #expect(titles == ["Alpha", "Bravo"])
    }

    @Test func unreadableFoldersStillLeaveEveryPackToOpen() async throws {
        defer { cleanUp() }
        try await library("A", "B")
        let live = try createFolder("Live")
        try move("A", to: .folder(live))
        folders.open(.folder(live.id))
        let saved = disk.data
        disk.readFails = true
        store.reload()
        try await reload()

        #expect(folders.location == .all)
        #expect(titles == ["A", "B"])
        #expect(!folders.showsMembership)
        folders.open(.overview)
        #expect(folders.failure == .unreadable)
        folders.retry()
        #expect(folders.failure == .unreadable)
        folders.showAllPacks()
        #expect(titles == ["A", "B"])
        #expect(disk.data == saved)

        disk.readFails = false
        folders.open(.overview)
        #expect(folders.failure == nil)
        #expect(folders.counts == [.all: 2, .unfiled: 1, .folder(live.id): 1])
    }

    @Test func takenNameIsSaidWhileTyping() async throws {
        defer { cleanUp() }
        try await library("A")
        _ = try createFolder("Live")
        folders.askForNewFolder()
        #expect(!folders.canConfirm)
        #expect(!folders.isNameTaken)
        folders.type("LIVE")
        #expect(folders.isNameTaken)
        #expect(!folders.canConfirm)
        folders.type("All packs")
        #expect(folders.isNameTaken)
        folders.type("Live 2")
        #expect(folders.canConfirm)
    }

    @Test func koreanDirectionFollowsTheLastSound() {
        let cases = ["공연": "공연으로", "미분류": "미분류로", "겨울": "겨울로", "연습 (2)": "연습 (2)로",
                     "연습 (3)": "연습 (3)으로", "Live": "Live로", "새 곡 🎹": "새 곡 🎹으로"]
        for (name, expected) in cases {
            #expect(PackFolderText.withKoreanDirection(name) == expected)
        }
    }
}
