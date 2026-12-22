import Foundation
import Observation

/// Coordinates one signed-in account's private library, global library, sync engine, and active editor state.
///
/// Design invariants:
/// - Mutations are reported synchronously via `composition.onMutation` (no observation tree walks or Task gaps).
/// - Debounced autosaves encode on MainActor and write atomically off MainActor.
/// - `flushEdits()` writes synchronously before sync reads, file switches, renames, or app termination.
/// - `delete(_:)` cancels pending saves and clears state *before* trashing, so deleted files can never resurrect.
/// - `rename(_:to:)` flushes *before* moving and updates `loadedURL`/`selectedURL` in-place.
@MainActor @Observable
final class LibraryWorkspace {
    let account: Account
    let storage: AccountStorage
    let library: Library
    let global: Library
    let engine: SyncEngine

    var selectedURL: URL? {
        didSet {
            let normalized = selectedURL?.standardizedFileURL
            if normalized != selectedURL {
                selectedURL = normalized
            }
        }
    }

    private(set) var composition: Composition = Composition()
    private(set) var isLoading: Bool = false
    private(set) var loadError: String?
    private(set) var notice: String?

    @ObservationIgnored private var loadedURL: URL?
    @ObservationIgnored private var unsavedURL: URL?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    @ObservationIgnored private var loadGeneration: UInt64 = 0

    static let saveDelay: Duration = .milliseconds(350)

    init(session: AuthSession, account: Account, base: URL = AuthSession.defaultDirectory()) {
        self.account = account
        let storage = AccountStorage(account: account, base: base)
        self.storage = storage
        self.library = Library(root: storage.libraryRoot)
        self.global = Library(root: storage.globalRoot)
        self.engine = SyncEngine(session: session, storage: storage)

        library.onEvent = { [weak self] event in self?.engine.libraryEvent(event) }
        global.onEvent = { [weak self] event in self?.engine.libraryEvent(event) }
        engine.flushEdits = { [weak self] in self?.flushEdits() }
    }

    var isSelectedGlobal: Bool {
        guard let url = selectedURL else { return false }
        return storage.isGlobal(url)
    }

    var isReadOnly: Bool {
        if loadError != nil { return true }
        guard let url = selectedURL else { return false }
        return !account.canEdit(storage.scope(of: url))
    }

    func canEdit(url: URL) -> Bool {
        account.canEdit(storage.scope(of: url))
    }

    // MARK: - Lifecycle

    func start() {
        engine.start()
        if selectedURL == nil {
            selectedURL = library.firstFileURL ?? global.firstFileURL
        }
        loadSelected()
    }

    func stop() {
        flushEdits()
        loadTask?.cancel()
        loadTask = nil
        noticeTask?.cancel()
        noticeTask = nil
        engine.stop()
    }

    // MARK: - Selection & Loading

    func loadSelected(force: Bool = false) {
        let target = selectedURL?.standardizedFileURL
        if !force, target == loadedURL, loadTask == nil {
            return
        }

        // Flush any pending edits on the previous file before switching.
        if loadedURL != target {
            flushEdits()
        }

        loadTask?.cancel()
        loadTask = nil
        loadGeneration &+= 1
        let gen = loadGeneration

        guard let target else {
            detachComposition()
            loadedURL = nil
            loadError = nil
            isLoading = false
            return
        }

        // Immediately detach the old composition so keystrokes during async load cannot mutate it.
        detachComposition()
        loadedURL = target
        loadError = nil
        isLoading = true

        loadTask = Task { [weak self] in
            let result: Result<Composition, Error> = await Task.detached(priority: .userInitiated) {
                Result { try CompositionStore.loadStrict(from: target) }
            }.value

            guard let self, !Task.isCancelled, self.loadGeneration == gen else { return }
            self.loadTask = nil
            self.isLoading = false

            switch result {
            case .success(let loaded):
                self.loadError = nil
                self.attachComposition(loaded, for: target)
            case .failure(let error):
                self.loadError = "Couldn't open this notation: \(error.localizedDescription)"
                self.composition = Composition()
            }
        }
    }

    private func attachComposition(_ comp: Composition, for url: URL) {
        composition = comp
        if account.canEdit(storage.scope(of: url)) {
            comp.onMutation = { [weak self, weak comp] in
                guard let self, self.composition === comp else { return }
                self.handleMutation()
            }
        } else {
            comp.onMutation = nil
        }
    }

    private func detachComposition() {
        composition.onMutation = nil
    }

    // MARK: - Autosave & Flush

    private func handleMutation() {
        guard let url = loadedURL, !isReadOnly else { return }
        unsavedURL = url
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            do {
                try await Task.sleep(for: Self.saveDelay)
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            await self.saveDebounced()
        }
    }

    /// Background atomic write for debounced autosave (encodes on MainActor, writes off MainActor).
    private func saveDebounced() async {
        saveTask = nil
        guard let url = unsavedURL, url == loadedURL, !isReadOnly else { return }
        guard let data = try? CompositionStore.encode(composition) else { return }
        let comp = self.composition
        unsavedURL = nil

        let targetLibrary = storage.isGlobal(url) ? global : library
        targetLibrary.updateSummary(for: url, composition: comp)

        let writeError: Error? = await Task.detached(priority: .utility) {
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: url, options: .atomic)
                return nil
            } catch {
                return error
            }
        }.value

        if let writeError {
            flash("Couldn't save: \(writeError.localizedDescription)")
        } else {
            engine.kick()
        }
    }

    /// Synchronous save called before sync reads/pulls, file switches, renames, and app termination.
    func flushEdits() {
        saveTask?.cancel()
        saveTask = nil
        guard let url = unsavedURL, url == loadedURL, !isReadOnly else {
            unsavedURL = nil
            return
        }
        unsavedURL = nil
        do {
            try CompositionStore.save(composition, to: url)
            let targetLibrary = storage.isGlobal(url) ? global : library
            targetLibrary.updateSummary(for: url, composition: composition)
            engine.kick()
        } catch {
            flash("Couldn't save: \(error.localizedDescription)")
        }
    }

    // MARK: - Library Actions

    @discardableResult
    func createNotation(named name: String, in folder: URL? = nil, global isGlobal: Bool = false) -> URL? {
        flushEdits()
        let lib = isGlobal ? global : library
        guard let url = lib.createFile(named: name, in: folder) else {
            flash("Couldn't create notation.")
            return nil
        }
        selectedURL = url
        loadSelected(force: true)
        engine.kick()
        return url
    }

    @discardableResult
    func createFolder(named name: String, global isGlobal: Bool = false) -> URL? {
        let lib = isGlobal ? global : library
        guard let url = lib.createFolder(named: name) else {
            flash("Couldn't create folder.")
            return nil
        }
        return url
    }

    func rename(_ url: URL, to newName: String) {
        let oldStd = url.standardizedFileURL
        // Flush edits BEFORE moving so unsaved typing is written to the old path before the move.
        if let loaded = loadedURL,
           loaded == oldStd || loaded.path.hasPrefix(oldStd.path + "/") {
            flushEdits()
        }

        let lib = storage.isGlobal(oldStd) ? global : library
        guard let newURL = lib.rename(oldStd, to: newName)?.standardizedFileURL else {
            flash("Couldn't rename item.")
            return
        }

        // Update selectedURL and loadedURL in-place without triggering a jarring reload.
        if let sel = selectedURL?.standardizedFileURL {
            if sel == oldStd {
                loadedURL = newURL
                selectedURL = newURL
                if !composition.title.isEmpty {
                    let prevHook = composition.onMutation
                    composition.onMutation = nil
                    composition.title = newURL.deletingPathExtension().lastPathComponent
                    composition.onMutation = prevHook
                }
            } else if sel.path.hasPrefix(oldStd.path + "/") {
                let suffix = String(sel.path.dropFirst(oldStd.path.count))
                let remapped = URL(fileURLWithPath: newURL.path + suffix).standardizedFileURL
                if loadedURL == sel { loadedURL = remapped }
                selectedURL = remapped
            }
        }
    }

    func delete(_ url: URL) {
        let target = url.standardizedFileURL
        let affectsLoaded = loadedURL.map { $0 == target || $0.path.hasPrefix(target.path + "/") } ?? false
        let affectsSelected = selectedURL.map { $0 == target || $0.path.hasPrefix(target.path + "/") } ?? false

        // Cancel pending saves and clear unsavedURL BEFORE trashing so the deleted file can never resurrect.
        if affectsLoaded {
            saveTask?.cancel()
            saveTask = nil
            unsavedURL = nil
            loadTask?.cancel()
            loadTask = nil
            detachComposition()
            loadedURL = nil
            loadError = nil
            isLoading = false
        }
        if affectsSelected {
            selectedURL = nil
        }

        let lib = storage.isGlobal(target) ? global : library
        if !lib.delete(target) {
            flash("Couldn't move item to Trash.")
        }
    }

    func importExternal(_ url: URL) {
        flushEdits()
        if let imported = library.importFile(from: url) {
            selectedURL = imported
            loadSelected(force: true)
            engine.kick()
        } else {
            flash("Couldn't import file.")
        }
    }

    func addToLibrary(_ globalURL: URL) async {
        do {
            let copy = try engine.addToLibrary(globalURL)
            library.reload()
            selectedURL = copy.standardizedFileURL
            loadSelected(force: true)
            flash("Added to library.")
        } catch {
            flash(error.localizedDescription)
        }
    }

    func publish(_ privateURL: URL) async {
        do {
            let published = try engine.publish(privateURL)
            global.reload()
            let name = published.deletingPathExtension().lastPathComponent
            flash("Published “\(name)” to the global library.")
        } catch {
            flash(error.localizedDescription)
        }
    }

    // MARK: - Sync Notifications

    func filesChangedBySync(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let normalized = Set(urls.map(\.standardizedFileURL))
        let touchedPrivate = normalized.contains { !storage.isGlobal($0) }
        let touchedGlobal = normalized.contains { storage.isGlobal($0) }

        if touchedPrivate { library.reloadAsync() }
        if touchedGlobal { global.reloadAsync() }

        guard let sel = selectedURL?.standardizedFileURL, normalized.contains(sel) else { return }

        if FileManager.default.fileExists(atPath: sel.path) {
            // Sync already flushed before pulling; reload the updated version from disk without re-writing stale state.
            saveTask?.cancel()
            saveTask = nil
            unsavedURL = nil
            loadSelected(force: true)
        } else {
            saveTask?.cancel()
            saveTask = nil
            unsavedURL = nil
            detachComposition()
            loadedURL = nil
            selectedURL = nil
        }
    }

    // MARK: - Notices

    func flash(_ message: String) {
        noticeTask?.cancel()
        notice = message
        noticeTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(4))
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.notice = nil
        }
    }
}
