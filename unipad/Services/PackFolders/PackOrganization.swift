import Foundation

nonisolated struct PackFolder: Codable, Equatable, Hashable, Identifiable, Sendable {
    let id: UUID
    var name: String
}

/// Which directory a path is, as far as the file system can tell: a pack deleted and installed
/// again under the same name is another one.
nonisolated struct PackFileIdentity: Codable, Equatable, Hashable, Sendable {
    let fileNumber: UInt64
    let createdSeconds: Int
    let createdNanoseconds: Int

    init?(path: String) {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        self.init(fileNumber: UInt64(info.st_ino), createdSeconds: info.st_birthtimespec.tv_sec,
                  createdNanoseconds: info.st_birthtimespec.tv_nsec)
    }

    init(fileNumber: UInt64, createdSeconds: Int, createdNanoseconds: Int) {
        self.fileNumber = fileNumber
        self.createdSeconds = createdSeconds
        self.createdNanoseconds = createdNanoseconds
    }
}

/// A pack found on disk.
nonisolated struct PackPlace: Equatable, Sendable {
    /// Its folder's path below Documents, which the system may move between launches; the full
    /// path for a pack kept anywhere else.
    let path: String
    let identity: PackFileIdentity

    init(path: String, identity: PackFileIdentity) {
        self.path = path
        self.identity = identity
    }

    init?(folderPath: String) {
        guard let identity = PackFileIdentity(path: folderPath) else { return nil }
        self.init(path: Self.key(for: folderPath), identity: identity)
    }

    static func key(for folderPath: String, documents: String = documentsPath) -> String {
        func plain(_ path: String) -> String {
            path.hasPrefix("/private/") ? String(path.dropFirst("/private".count)) : path
        }
        let path = plain(folderPath)
        let root = plain(documents) + "/"
        return path.hasPrefix(root) ? String(path.dropFirst(root.count)) : path
    }

    static let documentsPath = WorkspaceManager.documentsDirectory.path
}

/// One installed pack and the folder it is in.
nonisolated struct PackInstall: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let path: String
    let identity: PackFileIdentity
    /// Nil is Unfiled.
    var folderID: UUID?
    /// The revision that last changed `folderID`. An undo or a retry decided on an earlier one
    /// no longer applies to this pack.
    var movedAt: Int
}

/// Every folder and which pack is in which. Kept outside the packs, whose files never change for it.
nonisolated struct PackOrganization: Codable, Equatable, Sendable {
    static let currentVersion = 1

    var version = currentVersion
    /// Goes up by one with every change.
    var revision = 0
    var folders: [PackFolder] = []
    var installs: [PackInstall] = []

    func folder(_ id: UUID) -> PackFolder? {
        folders.first { $0.id == id }
    }
}

/// Where the organization is kept: one small file, replaced whole, so a change is either all there
/// or not there at all.
nonisolated struct PackOrganizationFile: Sendable {
    /// Nil when there is no file yet. Any other trouble reading it throws.
    var read: @Sendable () throws -> Data?
    var write: @Sendable (Data) throws -> Void

    init(read: @escaping @Sendable () throws -> Data?, write: @escaping @Sendable (Data) throws -> Void) {
        self.read = read
        self.write = write
    }

    init(url: URL) {
        read = {
            do {
                return try Data(contentsOf: url)
            } catch CocoaError.fileReadNoSuchFile {
                return nil
            }
        }
        write = { data in
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        }
    }

    static var defaultURL: URL {
#if DEBUG || UNIPAD_RELEASE_TESTS
        if let root = ReleaseTestSupport.root { return root.appendingPathComponent(name) }
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            // Unit tests build home screens over throwaway packs; those never reach the app's own file.
            return FileManager.default.temporaryDirectory
                .appendingPathComponent("PackFolderTests-\(UUID().uuidString)")
                .appendingPathComponent(name)
        }
#endif
        return URL.applicationSupportDirectory.appendingPathComponent(name)
    }

    private static let name = "PackFolders/organization.json"
}
