import Foundation

/// The folder where Firebase writes every record before sending it. Its sender runs in each launch,
/// even one that never starts Firebase, and sends whatever is there.
nonisolated struct UploadQueue {
    let folder: URL

    /// Deletes what waits and keeps anything more from being queued. Emptying the folder is not
    /// enough: a session that began while Firebase was on is written only once the installation ID
    /// is known, which can be after it was turned off. An empty file in the folder's place makes
    /// that write fail.
    func block() {
        let files = FileManager.default
        let aside = folder.appendingPathExtension("blocked")
        try? files.removeItem(at: aside)
        defer { try? files.removeItem(at: aside) }
        guard files.createFile(atPath: aside.path, contents: nil) else { return }
        // In one step, because the sender puts a missing folder back at any moment. The plain
        // rename is for a folder that is not there; if it appears just then, it is swapped after all.
        for _ in 0..<3 where !isBlocked {
            if renamex_np(aside.path, folder.path, UInt32(RENAME_SWAP)) != 0 { rename(aside.path, folder.path) }
        }
    }

    var isBlocked: Bool {
        // Read anew each time: a URL remembers its resource values.
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory) && !isDirectory.boolValue
    }

    /// Lets records be queued again. What already waits stays.
    func unblock() {
        guard isBlocked else { return }
        try? FileManager.default.removeItem(at: folder)
    }
}
