import CryptoKit
import Darwin
import Foundation

/// A file or folder name with filesystem-banned characters removed.
func sanitizeFileName(_ s: String) -> String {
    let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
    let banned = CharacterSet(charactersIn: "/\\:?%*|\"<>")
    let cleaned = String(String.UnicodeScalarView(trimmed.unicodeScalars.filter { !banned.contains($0) }))
    var short = cleaned
    while short.utf8.count > 200 { short.removeLast() }
    return short.isEmpty || short.allSatisfy({ $0 == "." }) ? "Untitled" : short
}

/// Manages one signed-in account's local notation cache on disk.
struct AccountStorage: Sendable {
    let root: URL
    var libraryRoot: URL { root.appendingPathComponent("library", isDirectory: true) }
    var globalRoot: URL { root.appendingPathComponent("global", isDirectory: true) }
    /// Riyaz sessions, a file for each. They stay on this device: the server doesn't know them yet.
    var practiceRoot: URL { root.appendingPathComponent("riyaz", isDirectory: true) }
    var stateFile: URL { root.appendingPathComponent("sync.json") }
    var lockFile: URL { root.appendingPathComponent("sync.lock") }

    init(account: Account, base: URL = AuthSession.defaultDirectory()) {
        let unresolved = base
            .appendingPathComponent("accounts", isDirectory: true)
            .appendingPathComponent(account.id.uuidString.lowercased(), isDirectory: true)
        let fm = FileManager.default
        for sub in ["library", "global"] {
            try? fm.createDirectory(
                at: unresolved.appendingPathComponent(sub, isDirectory: true),
                withIntermediateDirectories: true
            )
        }
        root = URL(fileURLWithPath: Self.canonicalPath(unresolved), isDirectory: true)
    }

    /// Resolves symlinks while preserving `/private` so `/tmp` and `/private/tmp` compare equal.
    static func canonicalPath(_ url: URL) -> String {
        func real(_ path: String) -> String? {
            var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
            return realpath(path, &buffer).map { String(cString: $0) }
        }
        var path = url.standardizedFileURL.path
        var tail: [String] = []
        while !path.isEmpty, path != "/" {
            if let r = real(path) {
                return ([r] + tail.reversed()).joined(separator: "/")
            }
            tail.append((path as NSString).lastPathComponent)
            path = (path as NSString).deletingLastPathComponent
        }
        return url.standardizedFileURL.path
    }

    func relative(_ url: URL) -> String? {
        let p = cheaplyInside(url) ? url.standardizedFileURL.path : Self.canonicalPath(url)
        return p.hasPrefix(root.path + "/") ? String(p.dropFirst(root.path.count + 1)) : nil
    }

    func isGlobal(_ url: URL) -> Bool {
        let quick = url.standardizedFileURL.path
        if quick.hasPrefix(globalRoot.path + "/") { return true }
        if quick.hasPrefix(libraryRoot.path + "/") { return false }
        return Self.canonicalPath(url).hasPrefix(globalRoot.path + "/")
    }

    private func cheaplyInside(_ url: URL) -> Bool {
        url.standardizedFileURL.path.hasPrefix(root.path + "/")
    }

    /// High-resolution file stamp (size + nanosecond mtime + inode) eliminating same-tick collisions.
    static func stamp(_ url: URL) -> String? {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return nil }
        return "\(st.st_size)-\(st.st_mtimespec.tv_sec).\(st.st_mtimespec.tv_nsec)-\(st.st_ino)"
    }

    func url(forRelative path: String) -> URL {
        root.appendingPathComponent(path)
    }

    func scope(of url: URL) -> SyncScope {
        isGlobal(url) ? .global : .private
    }

    func root(for scope: SyncScope) -> URL {
        scope == .global ? globalRoot : libraryRoot
    }

    func directory(_ root: URL, folder: String) -> URL {
        folder.isEmpty ? root : root.appendingPathComponent(sanitizeFileName(folder), isDirectory: true)
    }

    /// Returns `dir/base.pancham`, `dir/base 2.pancham`, ... avoiding both disk files and `claimed` paths
    /// (case-insensitively on macOS APFS). Pass `ignoring` to allow a case-only rename of the same file.
    func uniqueURL(
        in dir: URL,
        base: String,
        claimedLowercased: Set<String>,
        ignoring: URL? = nil
    ) -> URL {
        let ignorePath = ignoring.map { Self.canonicalPath($0).lowercased() }
        var n = 1
        while true {
            let candidate = dir
                .appendingPathComponent(n == 1 ? base : "\(base) \(n)")
                .appendingPathExtension("pancham")
            let candCanonLower = Self.canonicalPath(candidate).lowercased()
            if let ignorePath, candCanonLower == ignorePath {
                return candidate
            }
            let relLower = relative(candidate)?.lowercased()
            let isClaimed = relLower.map { claimedLowercased.contains($0) } ?? false
            if !FileManager.default.fileExists(atPath: candidate.path), !isClaimed {
                return candidate
            }
            n += 1
        }
    }

    func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    /// Moves a file safely, handling case-only renames on case-insensitive APFS via a temp hop.
    func moveItem(from src: URL, to dst: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Compared as spelled: on a case-insensitive disk the real path of "yaman" is that of "Yaman".
        let srcPath = src.standardizedFileURL.path
        let dstPath = dst.standardizedFileURL.path
        if srcPath == dstPath { return }
        if srcPath.lowercased() == dstPath.lowercased() {
            let tmp = dst.deletingLastPathComponent()
                .appendingPathComponent(".\(UUID().uuidString).pancham-rename")
            try fm.moveItem(at: src, to: tmp)
            try fm.moveItem(at: tmp, to: dst)
        } else {
            if fm.fileExists(atPath: dst.path) {
                try fm.removeItem(at: dst)
            }
            try fm.moveItem(at: src, to: dst)
        }
    }

    /// Notation files at the top of `root` and one folder down (skipping hidden files and `.pancham` directories).
    func noteFiles(in root: URL) -> [URL] {
        let fm = FileManager.default
        func notes(_ dir: URL) -> [URL] {
            let items = (try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )) ?? []
            return items.filter { item in
                let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
                return !isDir && ["pancham", "json"].contains(item.pathExtension.lowercased())
            }
        }
        var out: [URL] = []
        let topLevel = (try? fm.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        for item in topLevel {
            if (try? item.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                out.append(contentsOf: notes(item))
            } else if ["pancham", "json"].contains(item.pathExtension.lowercased()) {
                out.append(item)
            }
        }
        return out
    }

    /// Non-blocking exclusive lock preventing two processes/engines from syncing the same account cache.
    func tryLock() -> Int32? {
        let fd = open(lockFile.path, O_CREAT | O_RDWR, 0o600)
        guard fd >= 0 else { return nil }
        if flock(fd, LOCK_EX | LOCK_NB) == 0 {
            return fd
        }
        close(fd)
        return nil
    }

    /// Parses `name` (stem) and `folder` (0 or 1 level) from a relative path like `library/Yaman/Song.pancham`.
    static func split(relative path: String) -> (scope: SyncScope, folder: String, name: String)? {
        let parts = path.split(separator: "/").map(String.init)
        guard parts.count == 2 || parts.count == 3 else { return nil }
        let scope: SyncScope
        if parts[0] == "library" { scope = .private }
        else if parts[0] == "global" { scope = .global }
        else { return nil }
        let file = parts.last!
        let stem = (file as NSString).deletingPathExtension
        let folder = parts.count == 3 ? parts[1] : ""
        return (scope, folder, stem)
    }

    /// Computes canonical SHA-256 hex digest of JSON content so formatting differences don't cause false diffs.
    static func canonicalHash(_ data: Data) -> String {
        let normalized: Data
        if let obj = try? JSONSerialization.jsonObject(with: data),
           let sorted = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys, .withoutEscapingSlashes]) {
            normalized = sorted
        } else {
            normalized = data
        }
        return hexDigest(normalized)
    }

    static func hexDigest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Sync State

struct SyncEntry: Codable, Equatable, Sendable {
    var docID: UUID
    var scope: SyncScope
    var path: String
    var rev: Int
    var syncedHash: String?
    var syncedName: String?
    var syncedFolder: String?
    var syncedStamp: String?
    var forkedFrom: UUID?
    /// Set when the server permanently rejected these exact bytes/name/folder.
    var failedKey: String?
    var failedMessage: String?
    /// Hashes of the last few pushes whose answers never arrived, so that finding one of them on the
    /// server is recognised as our own work and not a conflict.
    var inflightHashes: [String]?

    /// Whether `data`, whose canonical hash is `hash`, is what was last synced. Earlier versions recorded the
    /// hash of the file's bytes instead, so a cache they left behind is recognised by that.
    func isSynced(_ data: Data, hash: String) -> Bool {
        rev > 0 && (hash == syncedHash || AccountStorage.hexDigest(data) == syncedHash)
    }
}

struct PendingDelete: Codable, Equatable, Sendable {
    var docID: UUID
    var scope: SyncScope
    var rev: Int
    var name: String
    var folder: String
    var content: Data?
}

struct SyncState: Codable, Equatable, Sendable {
    var server: String = ""
    var hasPulled: Bool = false
    var cursor: Int64 = 0
    /// Keyed by `docID.uuidString`.
    var entries: [String: SyncEntry] = [:]
    var pendingDeletes: [PendingDelete] = []

    static func load(from file: URL) -> SyncState {
        guard let data = try? Data(contentsOf: file) else { return SyncState() }
        if let state = try? JSONDecoder().decode(SyncState.self, from: data) {
            return state
        }
        let corrupt = file.deletingLastPathComponent().appendingPathComponent("sync.json.corrupt")
        try? FileManager.default.removeItem(at: corrupt)
        try? FileManager.default.moveItem(at: file, to: corrupt)
        return SyncState()
    }

    func save(to file: URL) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(self) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }
}
