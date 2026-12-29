import Foundation
import os

nonisolated private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "UniPad", category: "PackEdit")

/// Changes several files of one pack as a whole: after a stop at any moment the pack reads either all
/// old or all new. Copies of the originals and the new files are flushed into a folder first; renaming
/// that folder to `transaction` opens the change, and renaming it again to `committed` closes it. While
/// `transaction` exists, opening the pack puts the originals back (`recover`). The folder and its
/// manifest are the Android app's, so either app can undo the other's interrupted save. Call off the
/// main thread.
///
/// `copy` and `move` are replaced only by tests that make them fail.
nonisolated struct PackFilesTransaction {
    /// `path` inside the pack gets what `write` puts into the file it is given.
    struct Change {
        let path: String
        let write: (URL) throws -> Void

        static func data(_ data: Data, at path: String) -> Change {
            Change(path: path) { try PackFilesTransaction.write(data, to: $0) }
        }

        static func copy(of source: URL, at path: String) -> Change {
            Change(path: path) { try PackFilesTransaction.copyToDisk(source, $0) }
        }
    }

    var copy: (URL, URL) throws -> Void = copyToDisk
    var move: (URL, URL) throws -> Void = rename

    /// Inside the pack folder; one name to look for when a pack is opened.
    static let workFolder = ".unipad-edit"
    static let journalName = "transaction"
    private static let preparingName = "preparing"
    private static let committedName = "committed"
    private static let manifestName = "manifest"

    /// Held while a pack's files change, so no reader sees a change half made.
    private static let lock = NSLock()

    private struct Manifest: Codable {
        struct File: Codable {
            let path: String
            let existed: Bool
        }
        var format = 1
        let files: [File]
        let folders: [String]
    }

    enum Failure: Error {
        case invalidJournal
    }

    /// Replaces the files, then calls `validate`; when anything throws, the originals are back before it
    /// is rethrown.
    func run(_ root: URL, _ changes: [Change], validate: () throws -> Void) throws {
        try Self.lock.withLock {
            try Self.undo(root)
            let fm = FileManager.default
            let work = root.appendingPathComponent(Self.workFolder)
            let preparing = work.appendingPathComponent(Self.preparingName)
            let journal = work.appendingPathComponent(Self.journalName)
            do {
                try fm.createDirectory(at: preparing, withIntermediateDirectories: true)
                var newFolders: [String] = []
                for folder in changes.compactMap({ $0.path.lastIndex(of: "/").map($0.path.prefix(upTo:)) }).map(String.init)
                where !newFolders.contains(folder) && !fm.fileExists(atPath: root.appendingPathComponent(folder).path) {
                    newFolders.append(folder)
                }
                let files = try changes.enumerated().map { index, change in
                    let target = root.appendingPathComponent(change.path)
                    let existed = fm.fileExists(atPath: target.path)
                    if existed { try copy(target, preparing.appendingPathComponent("old-\(index)")) }
                    try change.write(preparing.appendingPathComponent("new-\(index)"))
                    return Manifest.File(path: change.path, existed: existed)
                }
                let manifest = try JSONEncoder().encode(Manifest(files: files, folders: newFolders))
                try Self.write(manifest, to: preparing.appendingPathComponent(Self.manifestName))
                try move(preparing, journal)
                for folder in newFolders {
                    try fm.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: false)
                }
                for (index, file) in files.enumerated() {
                    try move(journal.appendingPathComponent("new-\(index)"), root.appendingPathComponent(file.path))
                }
                try validate()
                try move(journal, work.appendingPathComponent(Self.committedName))
            } catch {
                do {
                    try Self.undo(root)
                } catch let undoing {
                    // The journal stays, for the next time the pack is opened.
                    logger.error("a failed save could not be undone yet: \(undoing.localizedDescription)")
                }
                throw error
            }
            // The change is closed: failing to clear up must not turn it into a failure.
            try? fm.removeItem(at: work)
        }
    }

    /// Before a pack is read: puts back the originals of a change that was not closed. Safe to repeat.
    static func recover(_ root: URL) throws {
        guard FileManager.default.fileExists(atPath: root.appendingPathComponent(workFolder).path) else { return }
        try lock.withLock { try undo(root) }
    }

    /// For reading a pack: one whose originals cannot be put back is still shown as it is.
    static func recoverQuietly(_ root: URL) {
        do {
            try recover(root)
        } catch {
            logger.error("an interrupted save could not be undone: \(error.localizedDescription)")
        }
    }

    private static func undo(_ root: URL) throws {
        let fm = FileManager.default
        let work = root.appendingPathComponent(workFolder)
        guard fm.fileExists(atPath: work.path) else { return }
        let journal = work.appendingPathComponent(journalName)
        if fm.fileExists(atPath: journal.path) {
            let manifest = try readManifest(journal.appendingPathComponent(manifestName))
            // Renaming uses up each copy, so a stop in the middle continues here with those that are left.
            for (index, file) in manifest.files.enumerated() {
                let target = root.appendingPathComponent(file.path)
                let old = journal.appendingPathComponent("old-\(index)")
                if file.existed {
                    if fm.fileExists(atPath: old.path) { try rename(old, target) }
                } else if !fm.fileExists(atPath: journal.appendingPathComponent("new-\(index)").path),
                          fm.fileExists(atPath: target.path) {
                    try fm.removeItem(at: target)
                }
            }
            for folder in manifest.folders { rmdir(root.appendingPathComponent(folder).path) } // Only while empty.
            try rename(journal, work.appendingPathComponent(committedName))
        }
        try fm.removeItem(at: work)
    }

    private static func readManifest(_ url: URL) throws -> Manifest {
        guard let manifest = try? JSONDecoder().decode(Manifest.self, from: Data(contentsOf: url)), manifest.format == 1,
              // A downloaded pack can carry a forged journal; it must not reach outside the pack.
              (manifest.files.map(\.path) + manifest.folders).allSatisfy({ path in
                  !path.contains("\\") && path.split(separator: "/", omittingEmptySubsequences: false)
                      .allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
              }) else { throw Failure.invalidJournal }
        return manifest
    }

    // MARK: - Disk

    /// One step on the disk, replacing a file that is there.
    static func rename(_ from: URL, _ to: URL) throws {
        guard Darwin.rename(from.path, to.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }

    static func copyToDisk(_ from: URL, _ to: URL) throws {
        try FileManager.default.copyItem(at: from, to: to)
        try flush(to)
    }

    private static func write(_ data: Data, to url: URL) throws {
        try data.write(to: url)
        try flush(url)
    }

    private static func flush(_ url: URL) throws {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        // Not every file system takes the full flush; those that refuse it still take a plain one.
        if fcntl(file.fileDescriptor, F_FULLFSYNC) != 0 { try file.synchronize() }
    }
}
