import Foundation
import Observation

/// What the home list shows of the library.
enum PackListLocation: Hashable {
    /// The folders themselves.
    case overview
    case all
    case unfiled
    case folder(UUID)
}

/// Where the home list is among the folders, and what the person is doing to them: choosing packs,
/// answering a dialog, or taking the last change back. The folders themselves are in the store.
@Observable
final class PackFolderBrowser {
    typealias Store = PackFolderStore

    /// A pack of the library as last read from disk.
    struct Pack {
        /// `UniPackItem.id`, its folder's full path.
        let itemID: String
        let title: String
        let path: String

        init(itemID: String, title: String) {
            self.itemID = itemID
            self.title = title
            path = PackPlace.key(for: itemID)
        }
    }

    /// Packs being ticked to move together.
    struct Selection: Equatable {
        var itemIDs: Set<String> = []
        /// The empty folder the choosing began from. Its own list has nothing to tick, so every
        /// pack is listed, and the folder is proposed as the destination.
        var destination: UUID?
    }

    enum Destination: Hashable {
        case unfiled
        case folder(PackFolder)

        var folder: PackFolder? {
            if case .folder(let folder) = self { folder } else { nil }
        }
    }

    struct Move: Equatable {
        let targets: [Store.Target]
        /// The pack's name when only one moves.
        let title: String?
        /// Where the packs are now, when all are in one place.
        let current: PackListLocation?
        var destination: Destination?
    }

    enum Dialog: Equatable {
        case create(name: String)
        case rename(PackFolder, name: String)
        case move(Move)
        case delete(PackFolder, members: Set<UUID>)
    }

    enum Failure: Equatable {
        case unreadable
        case notSaved
        case outdated
    }

    struct Notice {
        enum Content: Equatable {
            case moved(count: Int, to: Destination)
            case deleted(kept: Int)
            case restored(count: Int, kept: Int)
            case imported(itemID: String, title: String)
            case unverified(count: Int)
        }

        let content: Content
        fileprivate var undo: Store.Undo?
        fileprivate let deadline: ContinuousClock.Instant?
        let id = UUID()

        var canUndo: Bool { undo != nil }
    }

    private struct UnsavedChange {
        let isUndo: Bool
        let make: () throws -> Void
    }

    let store: Store
    private(set) var location: PackListLocation = .all
    private(set) var selection: Selection?
    /// The one on top is shown; a folder can be made from the move dialog.
    private(set) var dialogs: [Dialog] = []
    /// Covers the dialog it happened in, which is there again, as it was, once this is closed.
    private(set) var failure: Failure?
    private(set) var notice: Notice?

    /// The packs listed have changed; true when the person went to another list.
    @ObservationIgnored var onListChange: ((_ wentElsewhere: Bool) -> Void)?
    /// Something outside the app changed the packs, so they should be read again.
    @ObservationIgnored var onOutdated: (() -> Void)?

    private var packs: [Pack] = []
    /// The change that could not be saved, to try again.
    private var unsavedChange: UnsavedChange?
    @ObservationIgnored private var noticeTimer: Task<Void, Never>?
    @ObservationIgnored private let noticeTime: Duration

    init(store: Store? = nil, noticeTime: Duration = .seconds(10)) {
        self.store = store ?? .shared
        self.noticeTime = noticeTime
    }

    // MARK: - The list

    var folder: PackFolder? {
        guard case .folder(let id) = location else { return nil }
        return store.organization?.folder(id)
    }

    var isCovering: Bool { !dialogs.isEmpty || failure != nil }

    /// Names the place of each pack where they are listed together. Without folders there is
    /// nothing to tell apart.
    var showsMembership: Bool {
        (location == .all || selection?.destination != nil) && store.organization?.folders.isEmpty == false
    }

    func shows(_ itemID: String) -> Bool {
        if selection?.destination != nil { return true }
        switch location {
        case .overview: return false
        case .all: return true
        case .unfiled: return folder(of: itemID) == nil
        case .folder(let id): return folder(of: itemID)?.id == id
        }
    }

    private func install(_ itemID: String) -> PackInstall? {
        store.install(atPath: PackPlace.key(for: itemID))
    }

    /// Nil is Unfiled.
    func folder(of itemID: String) -> PackFolder? {
        install(itemID)?.folderID.flatMap { store.organization?.folder($0) }
    }

    /// How many packs each list has, counted from the packs that are on disk.
    var counts: [PackListLocation: Int] {
        var counts = [PackListLocation.all: packs.count]
        for pack in packs {
            let place = folder(of: pack.itemID).map { PackListLocation.folder($0.id) } ?? .unfiled
            counts[place, default: 0] += 1
        }
        return counts
    }

    /// The installs of the packs that are on disk.
    private var present: [UUID: Pack] {
        Dictionary(packs.compactMap { pack in store.install(atPath: pack.path).map { ($0.id, pack) } },
                   uniquingKeysWith: { first, _ in first })
    }

    /// Takes in a finished reading of the library.
    func libraryRead(_ packs: [Pack], places: [PackPlace], installedHere: Set<String>) {
        if !store.isReadable { store.reload() }
        self.packs = packs
        let unverified = store.packsFound(places, installedHere: installedHere)
        if unverified > 0 { show(.unverified(count: unverified)) }
        leaveMissingPlace()
    }

    /// A folder that is gone, or folders that cannot be read, cannot stay open.
    private func leaveMissingPlace() {
        let isMissing = switch location {
        case .overview, .all: false
        case .unfiled: !store.isReadable
        case .folder(let id): store.organization?.folder(id) == nil
        }
        guard isMissing else { return }
        location = store.isReadable ? .overview : .all
        selection = nil
        onListChange?(true)
    }

    // MARK: - Going places

    func open(_ place: PackListLocation) {
        clearNotice()
        go(to: place)
    }

    private func go(to place: PackListLocation) {
        selection = nil
        location = place
        if place == .overview, !store.isReadable {
            store.reload()
            if !store.isReadable { failure = .unreadable }
        }
        onListChange?(true)
    }

    /// The list is no longer in view. The last change cannot be taken back from anywhere else.
    func leave() {
        if case .unverified = notice?.content { return }
        clearNotice()
    }

    // MARK: - Choosing packs

    /// Starts with nothing ticked, or with the pack whose menu it was started from.
    func choosePacks(startingWith itemID: String? = nil, for folder: PackFolder? = nil) {
        guard checkReadable() else { return }
        clearNotice()
        selection = Selection(itemIDs: itemID.map { [$0] } ?? [], destination: folder?.id)
        // The packs to tick are the ones listed, search included, except from an empty folder.
        onListChange?(folder != nil)
    }

    func toggle(_ itemID: String) {
        guard var chosen = selection else { return }
        if chosen.itemIDs.remove(itemID) == nil { chosen.itemIDs.insert(itemID) }
        selection = chosen
    }

    func endChoosing() {
        guard selection != nil else { return }
        selection = nil
        onListChange?(false)
    }

    // MARK: - Dialogs

    private func checkReadable() -> Bool {
        if !store.isReadable { store.reload() }
        if !store.isReadable { failure = .unreadable }
        return store.isReadable
    }

    func askForNewFolder() {
        guard checkReadable() else { return }
        dialogs.append(.create(name: ""))
    }

    func askToRename() {
        guard let folder else { return }
        dialogs = [.rename(folder, name: folder.name)]
    }

    func askToDelete() {
        guard let folder else { return }
        let members = present.filter { folderID(ofInstall: $0.key) == folder.id }
        dialogs = [.delete(folder, members: Set(members.keys))]
    }

    private func folderID(ofInstall id: UUID) -> UUID? {
        store.organization?.installs.first { $0.id == id }?.folderID
    }

    func askWhereToMoveChosen() {
        guard let selection, !selection.itemIDs.isEmpty else { return }
        askWhereToMove(selection.itemIDs, proposing: selection.destination)
    }

    func askWhereToMove(_ itemIDs: Set<String>, proposing proposed: UUID? = nil) {
        guard checkReadable() else { return }
        let chosen = packs.filter { itemIDs.contains($0.itemID) }
        let installs = chosen.compactMap { store.install(atPath: $0.path) }
        guard installs.count == itemIDs.count else {
            fail(.outdated)
            return
        }
        let places = Set(chosen.map { folder(of: $0.itemID)?.id })
        let current: PackListLocation? = places.count == 1 ? places.first.map { $0.map(PackListLocation.folder) ?? .unfiled } : nil
        dialogs = [.move(Move(
            targets: installs.map { Store.Target($0) },
            title: chosen.count == 1 ? chosen[0].title : nil,
            current: current,
            destination: proposed.flatMap { store.organization?.folder($0) }.map(Destination.folder)
        ))]
    }

    func type(_ text: String) {
        let name = PackFolderName.limited(text)
        switch dialogs.last {
        case .create: dialogs[dialogs.count - 1] = .create(name: name)
        case .rename(let folder, _): dialogs[dialogs.count - 1] = .rename(folder, name: name)
        default: break
        }
    }

    func choose(_ destination: Destination) {
        guard case .move(var move) = dialogs.last else { return }
        move.destination = destination
        dialogs[dialogs.count - 1] = .move(move)
    }

    func closeDialog() {
        if !dialogs.isEmpty { dialogs.removeLast() }
    }

    /// The typed name belongs to another folder, or to one of the two built-in lists.
    var isNameTaken: Bool {
        switch nameProblem {
        case .nameTaken, .name(.reserved): true
        default: false
        }
    }

    private var nameProblem: Store.Failure? {
        switch dialogs.last {
        case .create(let name): store.nameProblem(name)
        case .rename(let folder, let name): store.nameProblem(name, for: folder)
        default: nil
        }
    }

    var canConfirm: Bool {
        switch dialogs.last {
        case .create, .rename: nameProblem == nil
        case .move(let move): move.destination != nil
        case .delete: true
        case nil: false
        }
    }

    // MARK: - Changes

    func confirm() {
        guard failure == nil, canConfirm, let dialog = dialogs.last else { return }
        switch dialog {
        case .create(let name): attempt { try self.create(name) }
        case .rename(let folder, let name): attempt { try self.rename(folder, to: name) }
        case .move(let move): attempt { try self.move(move) }
        case .delete(let folder, let members): attempt { try self.delete(folder, members: members) }
        }
    }

    private func attempt(isUndo: Bool = false, _ change: @escaping () throws -> Void) {
        failure = nil
        unsavedChange = nil
        do {
            try change()
        } catch Store.Failure.notSaved {
            unsavedChange = UnsavedChange(isUndo: isUndo, make: change)
            fail(.notSaved)
        } catch Store.Failure.unreadable {
            fail(.unreadable)
        } catch Store.Failure.outdated {
            fail(.outdated)
        } catch {
            // A name that was taken meanwhile: the dialog says so itself.
        }
    }

    private func fail(_ reason: Failure) {
        failure = reason
        switch reason {
        case .notSaved: break
        case .unreadable: leaveMissingPlace()
        case .outdated: onOutdated?()
        }
    }

    private func create(_ name: String) throws {
        let folder = try store.createFolder(named: name)
        closeDialog()
        if case .move = dialogs.last {
            choose(.folder(folder))
        } else {
            open(.folder(folder.id))
        }
    }

    private func rename(_ folder: PackFolder, to name: String) throws {
        if PackFolderName.stored(name) != folder.name { try store.rename(folder, to: name) }
        dialogs = []
    }

    private func move(_ move: Move) throws {
        guard let destination = move.destination else { return }
        let present = present
        guard move.targets.allSatisfy({ target in
            // The reading may be older than what happened to the pack's files since.
            present[target.installID].map { isStillThere($0) } ?? false
        }) else { throw Store.Failure.outdated }
        let undo = try store.move(move.targets, to: destination.folder)
        dialogs = []
        selection = nil
        if undo.installIDs.isEmpty {
            clearNotice()
        } else {
            show(.moved(count: undo.installIDs.count, to: destination), undo: undo)
        }
        onListChange?(false)
    }

    private func isStillThere(_ pack: Pack) -> Bool {
        store.install(atPath: pack.path)?.identity == PackFileIdentity(path: pack.itemID)
    }

    private func delete(_ folder: PackFolder, members: Set<UUID>) throws {
        let undo = try store.deleteFolder(folder, members: members, present: Set(present.keys))
        dialogs = []
        go(to: .unfiled)
        show(.deleted(kept: members.count), undo: undo)
    }

    /// Takes the last move or deletion back, for the packs that were not moved or deleted since.
    func undo() {
        guard isUndoOffered, let undo = notice?.undo else { return }
        attempt(isUndo: true) { try self.takeBack(undo) }
    }

    /// For its time, and until the list is left.
    private var isUndoOffered: Bool {
        guard let notice, notice.canUndo, let deadline = notice.deadline else { return false }
        return ContinuousClock.now < deadline
    }

    private func takeBack(_ undo: Store.Undo) throws {
        let result = try store.undo(undo, present: Set(present.keys))
        if let folder = result.folder { go(to: .folder(folder.id)) }
        if result.restored + result.kept > 0 {
            show(.restored(count: result.restored, kept: result.kept))
        } else {
            clearNotice()
        }
        onListChange?(false)
    }

    // MARK: - After a failure

    /// An undo that could not be saved is tried again only while it is still offered.
    var canRetry: Bool { unsavedChange?.isUndo != true || isUndoOffered }

    func retry() {
        switch failure {
        case .notSaved:
            if canRetry, let unsavedChange { attempt(isUndo: unsavedChange.isUndo, unsavedChange.make) }
        case .unreadable:
            store.reload()
            if store.isReadable {
                failure = nil
                dialogs = []
                onListChange?(false)
                onOutdated?()
            }
        case .outdated, nil:
            break
        }
    }

    /// Back to what was being done, with the typed name and the ticked packs still there.
    func closeFailure() {
        unsavedChange = nil
        if failure == .outdated {
            dialogs = []
            endChoosing()
        }
        failure = nil
    }

    func showAllPacks() {
        failure = nil
        dialogs = []
        open(.all)
    }

    /// Starts over from the packs and folders as they are now, with nothing ticked and no search.
    func chooseAgain() {
        failure = nil
        dialogs = []
        leaveMissingPlace()
        if location != .overview { choosePacks() }
        onListChange?(true)
    }

    // MARK: - Notices

    /// Says that a pack arrived in Unfiled, for someone who keeps folders.
    func packImported(_ itemID: String) {
        guard !store.folders.isEmpty, let pack = packs.first(where: { $0.itemID == itemID }) else { return }
        if location != .all { go(to: .unfiled) }
        show(.imported(itemID: itemID, title: pack.title))
    }

    func clearNotice() {
        noticeTimer?.cancel()
        notice = nil
    }

    private func show(_ content: Notice.Content, undo: Store.Undo? = nil) {
        noticeTimer?.cancel()
        if case .unverified = content {
            notice = Notice(content: content, undo: nil, deadline: nil)
            return
        }
        let shown = Notice(content: content, undo: undo, deadline: ContinuousClock.now + noticeTime)
        notice = shown
        noticeTimer = Task { [weak self, noticeTime] in
            try? await Task.sleep(for: noticeTime)
            guard !Task.isCancelled, let self, self.notice?.id == shown.id else { return }
            self.notice = nil
        }
    }
}
