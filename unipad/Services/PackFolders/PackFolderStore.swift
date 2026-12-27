import Foundation
import Observation
import os

nonisolated private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "UniPad", category: "PackFolders")

/// The one record of folders and of which pack is in which. The home list, its search and an
/// import all read it here, and every change is saved before it shows.
@Observable
final class PackFolderStore {
    static let shared = PackFolderStore(file: PackOrganizationFile(url: PackOrganizationFile.defaultURL))

    enum Failure: Error, Equatable {
        /// The saved record cannot be read. It is left as it is, and nothing is saved over it.
        case unreadable
        /// Nothing changed.
        case notSaved
        /// A pack or folder is no longer what the change was decided on.
        case outdated
        case name(PackFolderName.Problem)
        case nameTaken
    }

    /// Nil while the saved record cannot be read, which is not the same as having no folders.
    private(set) var organization: PackOrganization? {
        didSet { installsByPath = Self.byPath(organization) }
    }
    @ObservationIgnored private var installsByPath: [String: PackInstall] = [:]
    /// The revision in the file. `organization` is ahead of it only by packs seen but not yet saved.
    @ObservationIgnored private var savedRevision = 0
    @ObservationIgnored private let file: PackOrganizationFile

    init(file: PackOrganizationFile) {
        self.file = file
        reload()
    }

    var isReadable: Bool { organization != nil }

    /// By name, as the person's language sorts.
    var folders: [PackFolder] {
        (organization?.folders ?? []).sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.id.uuidString < $1.id.uuidString : order == .orderedAscending
        }
    }

    func install(atPath path: String) -> PackInstall? {
        organization == nil ? nil : installsByPath[path]
    }

    // MARK: - Reading

    func reload() {
        do {
            let saved = try readSaved() ?? PackOrganization()
            savedRevision = saved.revision
            organization = saved
        } catch {
            logger.error("The folder record cannot be read: \(error.localizedDescription, privacy: .public)")
            organization = nil
        }
    }

    private func readSaved() throws -> PackOrganization? {
        guard let data = try file.read() else { return nil }
        let saved = try JSONDecoder().decode(PackOrganization.self, from: data)
        guard saved.version == PackOrganization.currentVersion else { throw CocoaError(.fileReadUnknown) }
        return saved
    }

    private static func byPath(_ organization: PackOrganization?) -> [String: PackInstall] {
        Dictionary((organization?.installs ?? []).map { ($0.path, $0) }, uniquingKeysWith: { _, last in last })
    }

    // MARK: - Saving

    /// Makes one change with one write. When anything fails the organization stays as it was.
    private func change<Result>(_ edit: (inout PackOrganization) throws -> Result) throws -> Result {
        guard var next = organization else { throw Failure.unreadable }
        next.revision += 1
        let result = try edit(&next)
        try save(next)
        return result
    }

    private func save(_ next: PackOrganization) throws {
        let saved: PackOrganization?
        do {
            saved = try readSaved()
        } catch {
            organization = nil
            throw Failure.unreadable
        }
        // Someone else's newer record is taken over, never written over.
        if let saved, saved.revision != savedRevision {
            savedRevision = saved.revision
            organization = saved
            throw Failure.outdated
        }
        do {
            try file.write(try JSONEncoder().encode(next))
        } catch {
            logger.error("The folder record cannot be saved: \(error.localizedDescription, privacy: .public)")
            throw Failure.notSaved
        }
        savedRevision = next.revision
        organization = next
    }

    // MARK: - Installed packs

    /// Takes in the packs found on disk. One that was not there before starts in Unfiled, and so
    /// does one that took a known pack's place: only the same directory at the same path keeps its
    /// folder. Packs not found keep their record, since a place that could not be listed looks the same.
    ///
    /// Returns how many packs lost a folder because they can no longer be told to be the same ones.
    /// `installedHere` are paths this app has just installed to, which are new by definition.
    @discardableResult
    func packsFound(_ places: [PackPlace], installedHere: Set<String> = []) -> Int {
        guard var next = organization else { return 0 }
        let isSaved = next.revision == savedRevision
        let paths = Set(places.map(\.path))
        let folderIDs = Set(next.folders.map(\.id))
        var gone: [PackFileIdentity: PackInstall] = [:]
        for install in next.installs where !paths.contains(install.path) { gone[install.identity] = install }

        next.revision += 1
        var replaced = Set<UUID>()
        var added: [PackInstall] = []
        var unverified = 0
        for place in places {
            let known = installsByPath[place.path]
            if known?.identity == place.identity { continue }
            let previous = [known, gone[place.identity]].compactMap { $0 }
            replaced.formUnion(previous.map(\.id))
            if !installedHere.contains(place.path),
               previous.contains(where: { $0.folderID.map(folderIDs.contains) ?? false }) {
                unverified += 1
            }
            added.append(PackInstall(id: UUID(), path: place.path, identity: place.identity, movedAt: next.revision))
        }
        guard !added.isEmpty || !isSaved else { return 0 }

        next.installs.removeAll { replaced.contains($0.id) }
        next.installs += added
        do {
            try save(next)
        } catch Failure.notSaved {
            // The packs are there all the same; the next change or reading saves them.
            organization = next
        } catch {
            return 0
        }
        return unverified
    }

    /// Drops a pack the person deleted.
    func packDeleted(atPath path: String) {
        guard installsByPath[path] != nil else { return }
        try? change { $0.installs.removeAll { $0.path == path } }
    }

    // MARK: - Folders

    /// What is wrong with a name typed for a new folder, or for `folder`.
    func nameProblem(_ input: String, for folder: PackFolder? = nil) -> Failure? {
        switch PackFolderName.validate(input) {
        case .failure(let problem):
            return .name(problem)
        case .success(let name):
            let key = PackFolderName.key(name)
            let taken = (organization?.folders ?? []).contains { $0.id != folder?.id && PackFolderName.key($0.name) == key }
            return taken ? .nameTaken : nil
        }
    }

    @discardableResult
    func createFolder(named input: String) throws -> PackFolder {
        try change { next in
            if let problem = nameProblem(input) { throw problem }
            let folder = PackFolder(id: UUID(), name: PackFolderName.stored(input))
            next.folders.append(folder)
            return folder
        }
    }

    func rename(_ folder: PackFolder, to input: String) throws {
        try change { next in
            guard let index = next.folders.firstIndex(of: folder) else { throw Failure.outdated }
            if let problem = nameProblem(input, for: folder) { throw problem }
            next.folders[index].name = PackFolderName.stored(input)
        }
    }

    /// A pack as it was when the person chose it.
    struct Target: Equatable {
        let installID: UUID
        let movedAt: Int

        init(_ install: PackInstall) {
            installID = install.id
            movedAt = install.movedAt
        }
    }

    /// What a move or a folder's deletion changed, for taking it back.
    struct Undo {
        /// The folder that was deleted; nil for a move.
        fileprivate(set) var deletedFolder: PackFolder?
        fileprivate let revision: Int
        fileprivate var previous: [(installID: UUID, folderID: UUID?)] = []

        /// The packs it changed.
        var installIDs: Set<UUID> { Set(previous.map(\.installID)) }
    }

    /// Moves the packs to `folder`, or to Unfiled when it is nil. The undo covers the packs that
    /// were not there already.
    func move(_ targets: [Target], to folder: PackFolder?) throws -> Undo {
        try change { next in
            if let folder, !next.folders.contains(folder) { throw Failure.outdated }
            var undo = Undo(revision: next.revision)
            for target in targets {
                guard let index = next.installs.firstIndex(where: { $0.id == target.installID }),
                      next.installs[index].movedAt == target.movedAt else { throw Failure.outdated }
                guard next.installs[index].folderID != folder?.id else { continue }
                undo.previous.append((target.installID, next.installs[index].folderID))
                next.installs[index].folderID = folder?.id
                next.installs[index].movedAt = next.revision
            }
            return undo
        }
    }

    /// Deletes the folder only; its packs go to Unfiled. `members` are the packs the person was
    /// told about, out of the ones that are there now, `present`.
    func deleteFolder(_ folder: PackFolder, members: Set<UUID>, present: Set<UUID>) throws -> Undo {
        try change { next in
            guard next.folders.contains(folder) else { throw Failure.outdated }
            var undo = Undo(deletedFolder: folder, revision: next.revision)
            for index in next.installs.indices where next.installs[index].folderID == folder.id {
                undo.previous.append((next.installs[index].id, folder.id))
                next.installs[index].folderID = nil
                next.installs[index].movedAt = next.revision
            }
            guard undo.installIDs.intersection(present) == members else { throw Failure.outdated }
            next.folders.removeAll { $0.id == folder.id }
            return undo
        }
    }

    struct UndoResult: Equatable {
        /// Packs back where they were, and packs moved again since, which stay where they are now.
        /// A pack deleted since is in neither.
        var restored = 0
        var kept = 0
        /// The deleted folder as it came back, perhaps under a numbered name.
        var folder: PackFolder?
    }

    func undo(_ undo: Undo, present: Set<UUID>) throws -> UndoResult {
        try change { next in
            var result = UndoResult()
            if var folder = undo.deletedFolder {
                guard next.folder(folder.id) == nil else { throw Failure.outdated }
                folder.name = PackFolderName.restored(folder.name, taken: next.folders.map(\.name))
                next.folders.append(folder)
                result.folder = folder
            }
            let folderIDs = Set(next.folders.map(\.id))
            for (installID, folderID) in undo.previous {
                guard let index = next.installs.firstIndex(where: { $0.id == installID }) else { continue }
                let isPresent = present.contains(installID)
                if next.installs[index].movedAt == undo.revision, folderID.map(folderIDs.contains) ?? true {
                    next.installs[index].folderID = folderID
                    next.installs[index].movedAt = next.revision
                    if isPresent { result.restored += 1 }
                } else if isPresent {
                    result.kept += 1
                }
            }
            return result
        }
    }
}
