import Foundation
import Testing
@testable import unipad

/// Folders and memberships in a record of their own: one write per change, nothing lost when a
/// read or write fails, and no older undo or retry over a newer place.
@MainActor
struct PackFolderStoreTests {
    /// The file, with a switch for each way it can fail.
    final class Disk: @unchecked Sendable {
        var data: Data?
        var readFails = false
        var writeFails = false
        private(set) var writes = 0

        var file: PackOrganizationFile {
            PackOrganizationFile(
                read: {
                    if self.readFails { throw CocoaError(.fileReadNoPermission) }
                    return self.data
                },
                write: {
                    if self.writeFails { throw CocoaError(.fileWriteOutOfSpace) }
                    self.writes += 1
                    self.data = $0
                }
            )
        }
    }

    private let disk = Disk()
    private let store: PackFolderStore

    init() {
        store = PackFolderStore(file: disk.file)
    }

    private func place(_ name: String, file: UInt64? = nil, in root: String = "UniPack") -> PackPlace {
        let number = file ?? UInt64(name.utf8.reduce(7) { ($0 &* 31 &+ Int($1)) & 0xFFFFFF })
        return PackPlace(path: "\(root)/\(name)", identity: PackFileIdentity(fileNumber: number, createdSeconds: 1, createdNanoseconds: 2))
    }

    private func find(_ names: String...) {
        store.packsFound(names.map { place($0) })
    }

    private func install(_ name: String, in store: PackFolderStore? = nil) throws -> PackInstall {
        try #require((store ?? self.store).install(atPath: "UniPack/\(name)"))
    }

    private func targets(_ names: String...) throws -> [PackFolderStore.Target] {
        try names.map { .init(try install($0)) }
    }

    private var present: Set<UUID> { Set((store.organization?.installs ?? []).map(\.id)) }

    // MARK: - Folders

    @Test func emptyFolderSurvivesARestart() throws {
        let folder = try store.createFolder(named: " 연습 ")

        let reopened = PackFolderStore(file: disk.file)

        #expect(reopened.folders == [folder])
        #expect(folder.name == "연습")
    }

    @Test func takenNameChangesNothing() throws {
        let folder = try store.createFolder(named: "Straße")
        let other = try store.createFolder(named: "Live")
        let before = disk.data

        #expect(throws: PackFolderStore.Failure.nameTaken) { try store.createFolder(named: "STRASSE") }
        #expect(throws: PackFolderStore.Failure.nameTaken) { try store.rename(other, to: "strasse") }
        #expect(throws: PackFolderStore.Failure.name(.reserved)) { try store.createFolder(named: "전체") }

        #expect(disk.data == before)
        try store.rename(folder, to: "STRASSE")
        #expect(store.organization?.folder(folder.id)?.name == "STRASSE")
    }

    @Test func foldersAreListedByName() throws {
        for name in ["연습", "공연", "새 곡"] { try store.createFolder(named: name) }
        #expect(store.folders.map(\.name) == ["공연", "새 곡", "연습"])
    }

    // MARK: - Moving

    @Test func severalPacksMoveInOneWrite() throws {
        find("A", "B", "C")
        let folder = try store.createFolder(named: "Live")
        let writes = disk.writes

        let undo = try store.move(targets("A", "B"), to: folder)

        #expect(disk.writes == writes + 1)
        #expect(undo.installIDs.count == 2)
        let reopened = PackFolderStore(file: disk.file)
        #expect(try install("A", in: reopened).folderID == folder.id)
        #expect(try install("B", in: reopened).folderID == folder.id)
        #expect(try install("C", in: reopened).folderID == nil)

        _ = try store.move(targets("A"), to: nil)
        #expect(try install("A").folderID == nil)
    }

    @Test func samePackNameInAnotherPlaceIsAnotherPack() throws {
        store.packsFound([place("A"), place("A", file: 99, in: "Other")])
        let folder = try store.createFolder(named: "Live")

        _ = try store.move(targets("A"), to: folder)

        #expect(try install("A").folderID == folder.id)
        #expect(store.install(atPath: "Other/A")?.folderID == nil)
    }

    @Test func undoReturnsOnlyPacksNotMovedSince() throws {
        find("A", "B", "C")
        let live = try store.createFolder(named: "Live")
        let practice = try store.createFolder(named: "Practice")
        let undo = try store.move(targets("A", "B", "C"), to: live)
        // B leaves and comes back: it is where the undo expects it, but by a newer choice.
        _ = try store.move(targets("B"), to: practice)
        _ = try store.move(targets("B"), to: live)
        store.packDeleted(atPath: "UniPack/C")

        let result = try store.undo(undo, present: present)

        #expect(result == .init(restored: 1, kept: 1))
        #expect(try install("A").folderID == nil)
        #expect(try install("B").folderID == live.id)
        #expect(store.install(atPath: "UniPack/C") == nil)
    }

    @Test func staleRetryIsRefused() throws {
        find("A")
        let live = try store.createFolder(named: "Live")
        let practice = try store.createFolder(named: "Practice")
        let chosen = try targets("A")
        _ = try store.move(chosen, to: practice)
        let before = disk.data

        #expect(throws: PackFolderStore.Failure.outdated) { try store.move(chosen, to: live) }

        try store.rename(live, to: "Show")
        #expect(throws: PackFolderStore.Failure.outdated) { try store.move(targets("A"), to: live) }
        #expect(try install("A").folderID == practice.id)
        #expect(disk.data != before)
    }

    // MARK: - Deleting a folder

    @Test func deletingAFolderKeepsItsPacksAndUndoBringsItBack() throws {
        find("A", "B")
        let folder = try store.createFolder(named: "연습")
        _ = try store.move(targets("A", "B"), to: folder)
        let members = try Set([install("A").id, install("B").id])

        let undo = try store.deleteFolder(folder, members: members, present: present)
        #expect(store.folders.isEmpty)
        #expect(try install("A").folderID == nil)

        let result = try store.undo(undo, present: present)
        #expect(result == .init(restored: 2, kept: 0, folder: folder))
        #expect(try install("B").folderID == folder.id)
        // The same undo once more brings back nothing twice.
        #expect(throws: PackFolderStore.Failure.outdated) { try store.undo(undo, present: present) }
    }

    @Test func undoLeavesANewFolderOfTheSameNameAlone() throws {
        find("A", "B", "C")
        let live = try store.createFolder(named: "공연")
        let old = try store.createFolder(named: "연습")
        _ = try store.move(targets("A", "B", "C"), to: old)
        let undo = try store.deleteFolder(old, members: undoMembers("A", "B", "C"), present: present)
        let new = try store.createFolder(named: "연습")
        _ = try store.move(targets("C"), to: live)

        let result = try store.undo(undo, present: present)

        #expect(result == .init(restored: 2, kept: 1, folder: PackFolder(id: old.id, name: "연습 (2)")))
        #expect(store.organization?.folder(new.id)?.name == "연습")
        #expect(try install("A").folderID == old.id)
        #expect(try install("C").folderID == live.id)
    }

    private func undoMembers(_ names: String...) throws -> Set<UUID> {
        Set(try names.map { try install($0).id })
    }

    @Test func folderThatChangedAfterItsPacksWereCountedIsNotDeleted() throws {
        find("A", "B")
        let folder = try store.createFolder(named: "Live")
        _ = try store.move(targets("A"), to: folder)
        let told = try undoMembers("A")
        _ = try store.move(targets("B"), to: folder)

        #expect(throws: PackFolderStore.Failure.outdated) {
            try store.deleteFolder(folder, members: told, present: present)
        }
        #expect(store.folders == [folder])
    }

    // MARK: - Installs

    @Test func onlyTheSameDirectoryKeepsItsFolder() throws {
        find("A", "B", "C")
        let folder = try store.createFolder(named: "Live")
        _ = try store.move(targets("A", "B", "C"), to: folder)
        let before = try install("A").id

        // Not seen this time: kept. Same path, other directory: another pack. Renamed: not provable.
        #expect(store.packsFound([place("A", file: 1), place("B2", file: place("B").identity.fileNumber)]) == 2)

        #expect(try install("A").folderID == nil)
        #expect(try install("A").id != before)
        #expect(try install("B2").folderID == nil)
        #expect(store.install(atPath: "UniPack/B") == nil)
        #expect(try install("C").folderID == folder.id)
        #expect(store.folders == [folder])
        #expect(store.packsFound([place("A", file: 1)]) == 0)
    }

    @Test func packInstalledHereIsNewWithoutANotice() throws {
        find("A")
        let folder = try store.createFolder(named: "Live")
        _ = try store.move(targets("A"), to: folder)

        #expect(store.packsFound([place("A", file: 1)], installedHere: ["UniPack/A"]) == 0)

        #expect(try install("A").folderID == nil)
    }

    @Test func seeingTheSamePacksAgainWritesNothing() {
        find("A", "B")
        let writes = disk.writes
        find("A", "B")
        #expect(disk.writes == writes)
    }

    @Test func pathsBelowDocumentsSurviveTheContainerMoving() {
        let first = PackPlace.key(for: "/private/var/App/1/Documents/UniPack/A", documents: "/var/App/1/Documents")
        let second = PackPlace.key(for: "/var/App/2/Documents/UniPack/A", documents: "/var/App/2/Documents")
        #expect(first == "UniPack/A")
        #expect(first == second)
        #expect(PackPlace.key(for: "/other/A", documents: "/var/App/1/Documents") == "/other/A")
    }

    // MARK: - Failures

    @Test func failedWriteChangesNothingAndCanBeTriedAgain() throws {
        find("A")
        let folder = try store.createFolder(named: "Live")
        let before = store.organization
        let chosen = try targets("A")
        disk.writeFails = true

        #expect(throws: PackFolderStore.Failure.notSaved) { try store.move(chosen, to: folder) }
        #expect(throws: PackFolderStore.Failure.notSaved) { try store.createFolder(named: "New") }
        #expect(throws: PackFolderStore.Failure.notSaved) { try store.rename(folder, to: "New") }
        #expect(throws: PackFolderStore.Failure.notSaved) { try store.deleteFolder(folder, members: [], present: []) }
        #expect(store.organization == before)

        disk.writeFails = false
        _ = try store.move(chosen, to: folder)
        #expect(try install("A").folderID == folder.id)
    }

    @Test func newPackIsKnownEvenWhenItCannotBeSavedYet() throws {
        let folder = try store.createFolder(named: "Live")
        disk.writeFails = true
        find("A")
        #expect(try install("A").folderID == nil)

        disk.writeFails = false
        _ = try store.move(targets("A"), to: folder)

        #expect(try install("A", in: PackFolderStore(file: disk.file)).folderID == folder.id)
    }

    @Test(arguments: ["no permission", "not a record", "newer version"])
    func unreadableRecordIsNeitherEmptyNorOverwritten(trouble: String) throws {
        find("A")
        let folder = try store.createFolder(named: "Live")
        let good = disk.data
        switch trouble {
        case "no permission": disk.readFails = true
        case "not a record": disk.data = Data("{".utf8)
        default: disk.data = Data(#"{"version":2,"revision":9,"folders":[],"installs":[]}"#.utf8)
        }
        let kept = disk.data
        let writes = disk.writes

        let reopened = PackFolderStore(file: disk.file)
        #expect(!reopened.isReadable)
        #expect(throws: PackFolderStore.Failure.unreadable) { try reopened.createFolder(named: "New") }
        reopened.packsFound([place("B")])
        // The store that was open when the record broke does not write over it either.
        #expect(throws: PackFolderStore.Failure.unreadable) { try store.rename(folder, to: "New") }
        #expect(!store.isReadable)
        #expect(disk.data == kept)
        #expect(disk.writes == writes)

        disk.readFails = false
        disk.data = good
        reopened.reload()
        #expect(reopened.folders == [folder])
    }

    @Test func newerRecordIsTakenOverInsteadOfWrittenOver() throws {
        find("A")
        let other = PackFolderStore(file: disk.file)
        let folder = try other.createFolder(named: "Live")

        #expect(throws: PackFolderStore.Failure.outdated) { try store.createFolder(named: "Practice") }

        #expect(store.folders == [folder])
        try store.createFolder(named: "Practice")
        #expect(store.folders.count == 2)
    }

    /// The real file: a failed replacement leaves the last record whole.
    @Test func fileOnDiskIsReplacedWhole() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "PackFolderStoreTests-\(UUID().uuidString)")
        let url = folder.appending(path: "organization.json")
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
            try? FileManager.default.removeItem(at: folder)
        }
        let store = PackFolderStore(file: PackOrganizationFile(url: url))
        #expect(store.isReadable)
        let live = try store.createFolder(named: "Live")
        let before = try Data(contentsOf: url)

        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        #expect(throws: PackFolderStore.Failure.notSaved) { try store.createFolder(named: "Practice") }

        #expect(try Data(contentsOf: url) == before)
        #expect(store.folders == [live])
    }
}
