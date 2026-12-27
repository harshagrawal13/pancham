import Foundation
import Observation

/// Coordinates one signed-in account's private library, global library, sync engine, and active editor state.
///
/// Design invariants:
/// - Mutations are reported synchronously via `composition.onMutation` (no observation tree walks or Task gaps).
/// - Every save goes through `flushEdits()`, which writes synchronously: 350 ms after typing stops, and before sync reads, file switches, renames, or app termination.
/// - `delete(_:)` flushes, then clears state *before* trashing: the last typing goes with the delete, and no
///   later save can bring the file back.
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
        engine.onFilesChanged = { [weak self] urls in self?.filesChangedBySync(urls) }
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

    /// Whether the selection is the notation already on the page, as after a rename or a move.
    var isSelectionLoaded: Bool { selectedURL != nil && selectedURL == loadedURL && loadTask == nil }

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
        // The window's undo manager outlives this notation and does not retain it.
        composition.undoManager?.removeAllActions(withTarget: composition)
    }

    // MARK: - Autosave & Flush

    /// Asked about the loaded file, not the selection (`isReadOnly`): when switching, the selection already
    /// points at the next notation while this one still has typing to save.
    private func canSave(_ url: URL) -> Bool { loadError == nil && canEdit(url: url) }

    private func handleMutation() {
        guard let url = loadedURL, canSave(url) else { return }
        unsavedURL = url
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            do {
                try await Task.sleep(for: Self.saveDelay)
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.flushEdits()
        }
    }

    /// Writes unsaved typing to its file now. Always synchronous: a write still under way in the background
    /// could land after a newer save, or bring back a file that was just renamed or deleted.
    func flushEdits() {
        saveTask?.cancel()
        saveTask = nil
        guard let url = unsavedURL, url == loadedURL, canSave(url) else {
            unsavedURL = nil
            return
        }
        do {
            try CompositionStore.save(composition, to: url)
            unsavedURL = nil                // kept on failure, so that the next flush tries again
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

    /// Moves a notation to a folder of its own library, or to the top of it.
    func move(_ url: URL, to folder: URL?) {
        let src = url.standardizedFileURL
        if loadedURL == src { flushEdits() }        // unsaved typing goes to the old path before the move
        guard let dest = (storage.isGlobal(src) ? global : library).move(src, to: folder)?.standardizedFileURL else {
            flash("Couldn't move the song.")
            return
        }
        if loadedURL == src { loadedURL = dest }
        if selectedURL == src { selectedURL = dest }
    }

    /// Songs outside any folder that name a raag.
    var unsortedByRaga: [LibraryFile] { library.looseFiles.filter { !$0.raga.isEmpty } }

    /// Moves each of those into a folder named after its raag, made if it isn't there.
    func sortByRaga() {
        for file in unsortedByRaga {
            let folder = library.folders.first { $0.name.localizedCaseInsensitiveCompare(file.raga) == .orderedSame }?.url
                ?? library.createFolder(named: file.raga)
            guard let folder else { flash("Couldn't create folder."); return }
            move(file.url, to: folder)
        }
        engine.kick()
    }

    func delete(_ url: URL) {
        let target = url.standardizedFileURL
        let affectsLoaded = loadedURL.map { $0 == target || $0.path.hasPrefix(target.path + "/") } ?? false
        let affectsSelected = selectedURL.map { $0 == target || $0.path.hasPrefix(target.path + "/") } ?? false

        if affectsLoaded {
            flushEdits()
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
            flash(Device.isPhone ? "Couldn't delete it." : "Couldn't move item to Trash.")
        }
    }

    @discardableResult
    func importExternal(_ url: URL) -> Bool {
        flushEdits()
        if let imported = library.importFile(from: url) {
            selectedURL = imported
            loadSelected(force: true)
            engine.kick()
            return true
        } else {
            flash("Couldn't import file.")
            return false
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
