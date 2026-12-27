import Foundation
import Observation

struct LibraryFile: Identifiable, Hashable, Sendable {
    let id: URL
    let url: URL
    var displayName: String
    var raga: String
    var taal: String
    var laya: String
    var isCorrupt: Bool = false

    var subtitle: String {
        if isCorrupt { return "Unreadable file" }
        let parts = [taal, laya].filter { !$0.isEmpty }
        if !parts.isEmpty { return parts.joined(separator: ", ") }
        return raga.isEmpty ? "—" : raga
    }
}

struct LibraryFolder: Identifiable, Hashable, Sendable {
    let id: URL
    let url: URL
    var name: String
    var files: [LibraryFile]
}

/// Manages a flat + 1-level folder library of `.pancham` notation files.
@MainActor @Observable
final class Library {
    let root: URL
    private(set) var folders: [LibraryFolder] = []
    private(set) var looseFiles: [LibraryFile] = []
    private(set) var totalCount: Int = 0

    /// Optional callback invoked on structural changes so SyncEngine preserves notation identity/history.
    @ObservationIgnored var onEvent: ((LibraryEvent) -> Void)?
    @ObservationIgnored private var reloadTask: Task<Void, Never>?

    init(root: URL) {
        self.root = root
        reload()
    }

    // MARK: - Scanning

    /// Synchronous scan (used on initial mount and by unit tests). Reuses one decoder and publishes once.
    func reload() {
        reloadTask?.cancel()            // a scan started earlier would publish an older listing over this one
        reloadTask = nil
        let snapshot = Self.scanRoot(root)
        applySnapshot(snapshot)
    }

    /// Off-main-thread scan used during sync refreshes so the UI never hitches.
    func reloadAsync() {
        reloadTask?.cancel()
        let rootURL = self.root
        reloadTask = Task { [weak self] in
            let snapshot = await Task.detached(priority: .userInitiated) {
                Self.scanRoot(rootURL)
            }.value
            guard !Task.isCancelled, let self else { return }
            self.applySnapshot(snapshot)
        }
    }

    private struct ScanSnapshot: Sendable {
        let folders: [LibraryFolder]
        let looseFiles: [LibraryFile]
        let totalCount: Int
    }

    private func applySnapshot(_ s: ScanSnapshot) {
        folders = s.folders
        looseFiles = s.looseFiles
        totalCount = s.totalCount
    }

    nonisolated private static func scanRoot(_ root: URL) -> ScanSnapshot {
        let fm = FileManager.default
        let decoder = JSONDecoder()
        let items = (try? fm.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []

        var foundFolders: [LibraryFolder] = []
        var foundLoose: [LibraryFile] = []

        for item in items {
            let std = item.standardizedFileURL
            let isDir = (try? std.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            if isDir {
                let subFiles = scanFolder(std, decoder: decoder)
                foundFolders.append(LibraryFolder(
                    id: std,
                    url: std,
                    name: std.lastPathComponent,
                    files: subFiles
                ))
            } else if isNotationFile(std) {
                foundLoose.append(loadFileSummary(std, decoder: decoder))
            }
        }

        foundFolders.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        foundLoose.sort { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
        let count = foundLoose.count + foundFolders.reduce(0) { $0 + $1.files.count }
        return ScanSnapshot(folders: foundFolders, looseFiles: foundLoose, totalCount: count)
    }

    nonisolated private static func scanFolder(_ folderURL: URL, decoder: JSONDecoder) -> [LibraryFile] {
        let fm = FileManager.default
        let items = (try? fm.contentsOfDirectory(
            at: folderURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        var files: [LibraryFile] = []
        for item in items {
            let std = item.standardizedFileURL
            let isDir = (try? std.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            if !isDir && isNotationFile(std) {
                files.append(loadFileSummary(std, decoder: decoder))
            }
        }
        files.sort { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
        return files
    }

    nonisolated private static func isNotationFile(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return ext == "pancham" || ext == "json"
    }

    /// Lightweight metadata-only struct so scanning doesn't construct full `@Observable` cell trees.
    private struct FileSummaryJSON: Decodable {
        let title: String?
        let raga: String?
        let taal: TaalID?
        let laya: String?
    }

    nonisolated private static func loadFileSummary(_ url: URL, decoder: JSONDecoder) -> LibraryFile {
        let fallbackName = url.deletingPathExtension().lastPathComponent
        guard let data = try? Data(contentsOf: url),
              let meta = try? decoder.decode(FileSummaryJSON.self, from: data) else {
            return LibraryFile(
                id: url,
                url: url,
                displayName: fallbackName,
                raga: "",
                taal: "",
                laya: "",
                isCorrupt: true
            )
        }
        let title = (meta.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return LibraryFile(
            id: url,
            url: url,
            displayName: title.isEmpty ? fallbackName : title,
            raga: (meta.raga ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            taal: (meta.taal ?? .teentaal).name,
            laya: (meta.laya ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            isCorrupt: false
        )
    }

    /// Updates a single file's cached sidebar metadata in-place after autosave (zero disk I/O).
    func updateSummary(for url: URL, composition: Composition) {
        let target = url.standardizedFileURL
        let fallbackName = target.deletingPathExtension().lastPathComponent
        let trimmedTitle = composition.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let display = trimmedTitle.isEmpty ? fallbackName : trimmedTitle
        let raga = composition.raga.trimmingCharacters(in: .whitespacesAndNewlines)
        let taal = composition.taal.name
        let laya = composition.laya.trimmingCharacters(in: .whitespacesAndNewlines)

        if let idx = looseFiles.firstIndex(where: { $0.url == target }) {
            var updated = looseFiles[idx]
            if updated.displayName != display || updated.raga != raga || updated.taal != taal || updated.laya != laya || updated.isCorrupt {
                updated.displayName = display
                updated.raga = raga
                updated.taal = taal
                updated.laya = laya
                updated.isCorrupt = false
                looseFiles[idx] = updated
            }
            return
        }

        for fi in folders.indices {
            if let idx = folders[fi].files.firstIndex(where: { $0.url == target }) {
                var updated = folders[fi].files[idx]
                if updated.displayName != display || updated.raga != raga || updated.taal != taal || updated.laya != laya || updated.isCorrupt {
                    updated.displayName = display
                    updated.raga = raga
                    updated.taal = taal
                    updated.laya = laya
                    updated.isCorrupt = false
                    folders[fi].files[idx] = updated
                }
                return
            }
        }
    }

    var firstFileURL: URL? {
        looseFiles.first?.url ?? folders.first?.files.first?.url
    }

    func contains(_ url: URL) -> Bool {
        let target = url.standardizedFileURL
        if looseFiles.contains(where: { $0.url == target }) { return true }
        return folders.contains { $0.files.contains(where: { $0.url == target }) }
    }

    // MARK: - CRUD

    @discardableResult
    func createFile(named rawName: String, in folder: URL? = nil) -> URL? {
        let safe = sanitizeFileName(rawName)
        let dir = (folder ?? root).standardizedFileURL
        let url = uniqueFileURL(in: dir, base: safe, ext: "pancham")
        let comp = Composition(title: safe)
        do {
            try CompositionStore.save(comp, to: url)
            reload()
            return url
        } catch {
            return nil
        }
    }

    @discardableResult
    func createFolder(named rawName: String) -> URL? {
        let safe = sanitizeFileName(rawName)
        let url = uniqueFolderURL(in: root, base: safe)
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            reload()
            return url
        } catch {
            return nil
        }
    }

    @discardableResult
    func importFile(from externalURL: URL) -> URL? {
        let std = externalURL.standardizedFileURL
        let rootCanon = AccountStorage.canonicalPath(root)
        let fileCanon = AccountStorage.canonicalPath(std)
        if fileCanon.hasPrefix(rootCanon + "/") {
            reload()
            return std
        }
        let base = sanitizeFileName(std.deletingPathExtension().lastPathComponent)
        let dest = uniqueFileURL(in: root, base: base, ext: "pancham")
        do {
            let data = try Data(contentsOf: std)
            try data.write(to: dest, options: .atomic)
            reload()
            return dest
        } catch {
            return nil
        }
    }

    @discardableResult
    func rename(_ url: URL, to rawName: String) -> URL? {
        let src = url.standardizedFileURL
        let safe = sanitizeFileName(rawName)
        let fm = FileManager.default
        let isDir = (try? src.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
        let parent = src.deletingLastPathComponent()

        let dest: URL
        if isDir {
            dest = uniqueFolderURL(in: parent, base: safe, ignoring: src)
        } else {
            let ext = src.pathExtension.isEmpty ? "pancham" : src.pathExtension
            dest = uniqueFileURL(in: parent, base: safe, ext: ext, ignoring: src)
        }

        if src.path == dest.path { return src }

        do {
            // Handle case-only renames on case-insensitive APFS via a temp hop.
            if src.path.lowercased() == dest.path.lowercased() {
                let tmp = parent.appendingPathComponent(".\(UUID().uuidString).pancham-rename")
                try fm.moveItem(at: src, to: tmp)
                try fm.moveItem(at: tmp, to: dest)
            } else {
                try fm.moveItem(at: src, to: dest)
            }

            // If renaming a notation file whose JSON title was set, keep title in sync so the sidebar updates.
            if !isDir, let comp = try? CompositionStore.loadStrict(from: dest) {
                if !comp.title.isEmpty {
                    comp.title = dest.deletingPathExtension().lastPathComponent
                    try? CompositionStore.save(comp, to: dest)
                }
            }

            onEvent?(.renamed(from: src, to: dest))
            reload()
            return dest
        } catch {
            return nil
        }
    }

    /// Moves a notation into a folder, or out of its folder to the top of the library.
    @discardableResult
    func move(_ url: URL, to folder: URL?) -> URL? {
        let src = url.standardizedFileURL
        let dir = (folder ?? root).standardizedFileURL
        if src.deletingLastPathComponent().standardizedFileURL.path == dir.path { return src }
        let dest = uniqueFileURL(in: dir, base: src.deletingPathExtension().lastPathComponent, ext: src.pathExtension)
        do {
            try FileManager.default.moveItem(at: src, to: dest)
        } catch {
            return nil
        }
        onEvent?(.renamed(from: src, to: dest))
        reload()
        return dest
    }

    @discardableResult
    func delete(_ url: URL) -> Bool {
        let target = url.standardizedFileURL
        onEvent?(.willDelete(target))
        do {
            #if os(iOS)
            try FileManager.default.removeItem(at: target)      // there is no Trash; the server keeps every version
            #else
            try FileManager.default.trashItem(at: target, resultingItemURL: nil)
            #endif
            onEvent?(.deleted(target))
            reload()
            return true
        } catch {
            return false
        }
    }

    // MARK: - Disambiguation

    private func uniqueFileURL(in dir: URL, base: String, ext: String, ignoring: URL? = nil) -> URL {
        let fm = FileManager.default
        let ignoreLower = ignoring?.standardizedFileURL.path.lowercased()
        var n = 1
        while true {
            let name = n == 1 ? base : "\(base) \(n)"
            let candidate = dir.appendingPathComponent(name).appendingPathExtension(ext).standardizedFileURL
            if let ignoreLower, candidate.path.lowercased() == ignoreLower {
                return candidate
            }
            if !fm.fileExists(atPath: candidate.path) {
                return candidate
            }
            n += 1
        }
    }

    private func uniqueFolderURL(in dir: URL, base: String, ignoring: URL? = nil) -> URL {
        let fm = FileManager.default
        let ignoreLower = ignoring?.standardizedFileURL.path.lowercased()
        var n = 1
        while true {
            let name = n == 1 ? base : "\(base) \(n)"
            let candidate = dir.appendingPathComponent(name, isDirectory: true).standardizedFileURL
            if let ignoreLower, candidate.path.lowercased() == ignoreLower {
                return candidate
            }
            if !fm.fileExists(atPath: candidate.path) {
                return candidate
            }
            n += 1
        }
    }
}

// MARK: - Composition Store

enum CompositionStore {
    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return e
    }()

    /// Strict load that surfaces I/O or JSON decoding errors instead of returning a blank composition.
    static func loadStrict(from url: URL) throws -> Composition {
        let data = try Data(contentsOf: url)
        let comp = try JSONDecoder().decode(Composition.self, from: data)
        comp.normalize()
        return comp
    }

    /// Tolerant load preserved for test/legacy callers.
    static func load(from url: URL) -> Composition {
        (try? loadStrict(from: url)) ?? Composition()
    }

    static func encode(_ composition: Composition) throws -> Data {
        try encoder.encode(composition)
    }

    static func save(_ composition: Composition, to url: URL) throws {
        let data = try encode(composition)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
}
