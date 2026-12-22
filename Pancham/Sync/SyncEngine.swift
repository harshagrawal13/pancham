import Darwin
import Foundation
import Observation

/// A change made through the library UI that cannot be inferred from disk scans alone.
enum LibraryEvent: Sendable {
    case renamed(from: URL, to: URL)
    case willDelete(URL)
    case deleted(URL)
}

/// Keeps the local cache and the kamaji server in step without losing edits or blocking the UI.
@MainActor @Observable
final class SyncEngine {
    enum Status: Equatable, Sendable {
        case idle
        case syncing
        case offline
        case signedOut
        case failed(String)
    }

    struct FileChanges: Equatable, Sendable {
        var token: Int = 0
        var urls: [URL] = []
    }

    var statusText: String {
        switch status {
        case .idle: return lastSynced == nil ? "Not synced yet" : "Synced"
        case .syncing: return "Syncing…"
        case .offline: return "Offline · will sync"
        case .signedOut: return "Signed out"
        case .failed(let message): return message
        }
    }

    var hasProblem: Bool {
        if case .failed = status { return true }
        return status == .signedOut
    }

    var toolbarText: String? {
        status == .idle && lastSynced != nil ? nil : statusText
    }

    private(set) var status: Status = .idle
    private(set) var lastSynced: Date?
    private(set) var fileChanges = FileChanges()

    /// Editor hook: synchronously write any debounced typing before sync reads or replaces a file.
    @ObservationIgnored var flushEdits: (() -> Void)?
    /// Editor hook, called in the same turn that files are replaced. If it ran later, the editor could
    /// write its old text over the version that was just pulled.
    @ObservationIgnored var onFilesChanged: (([URL]) -> Void)?

    #if DEBUG
    /// Test hook: let the next push reach the server, then behave as if the response was lost.
    @ObservationIgnored var debugDropNextSaveResult = false
    #endif

    @ObservationIgnored let storage: AccountStorage
    @ObservationIgnored let session: AuthSession
    @ObservationIgnored let api: PanchamAPI
    @ObservationIgnored var state: SyncState

    @ObservationIgnored private var running = false
    @ObservationIgnored private var rerun = false
    @ObservationIgnored private var waiters: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var kickTask: Task<Void, Never>?
    @ObservationIgnored private var passTask: Task<Void, Never>?
    @ObservationIgnored private var problems: [String: String] = [:]
    @ObservationIgnored private var stashedForDelete: [UUID: Data] = [:]
    @ObservationIgnored private var lockFD: Int32 = -1

    static let interval: Duration = .seconds(30)

    init(session: AuthSession, storage: AccountStorage) {
        self.session = session
        self.storage = storage
        self.api = PanchamAPI(session: session)
        var loaded = SyncState.load(from: storage.stateFile)
        let server = session.config.restURL.absoluteString
        if !loaded.server.isEmpty && loaded.server != server {
            loaded = SyncState()
        }
        loaded.server = server
        self.state = loaded
    }

    deinit {
        if lockFD >= 0 {
            close(lockFD)
        }
    }

    var isAdmin: Bool { session.account?.isAdmin ?? false }
    func canEdit(_ scope: SyncScope) -> Bool { session.account?.canEdit(scope) ?? false }

    // MARK: - Lifecycle

    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                await self.syncNow()
                do {
                    try await Task.sleep(for: Self.interval)
                } catch {
                    break
                }
            }
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
        kickTask?.cancel()
        kickTask = nil
        passTask?.cancel()
        passTask = nil
        releaseLock()
    }

    func kick(after delay: Duration = .milliseconds(1500)) {
        kickTask?.cancel()
        kickTask = Task { [weak self] in
            do {
                try await Task.sleep(for: delay)
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            // Its own task, so that the next kick only cancels a waiting timer and never a request in flight.
            self.passTask = Task { [weak self] in await self?.syncNow() }
        }
    }

    // MARK: - Lock & Mutual Exclusion

    @discardableResult
    func acquireLock() -> Bool {
        if lockFD >= 0 { return true }
        if let fd = storage.tryLock() {
            lockFD = fd
            return true
        }
        return false
    }

    private func releaseLock() {
        if lockFD >= 0 {
            close(lockFD)
            lockFD = -1
        }
    }

    /// Suspends cleanly until exclusive access is granted (zero polling, no spin-loop on cancellation).
    func beginExclusive() async {
        while running {
            await withCheckedContinuation { cont in
                waiters.append(cont)
            }
        }
        running = true
    }

    func endExclusive() {
        running = false
        if !waiters.isEmpty {
            let next = waiters.removeFirst()
            next.resume()
        }
    }

    /// Runs a full sync pass if idle, or queues a follow-up pass if one is already running.
    func syncNow() async {
        if running {
            rerun = true
            return
        }
        running = true
        defer { endExclusive() }
        await runPassLoop()
    }

    /// Waits for any in-flight pass and guarantees a fresh sync pass completes before returning.
    func syncAndWait() async {
        await beginExclusive()
        defer { endExclusive() }
        await runPassLoop()
    }

    private func runPassLoop() async {
        guard acquireLock() else {
            status = .failed("Pancham is already open for this account")
            return
        }
        repeat {
            rerun = false
            await runSinglePass()
        } while rerun && !Task.isCancelled
    }

    private func runSinglePass() async {
        status = .syncing
        problems.removeAll()
        flushEdits?()

        do {
            // Without an account nothing is editable, and queued deletes would be dropped as "not ours".
            guard session.account != nil else { throw RemoteError.signedOut }

            let scannedNew = await scanLocalFiles()
            if scannedNew { persist() }

            if dropMissingEntries() { persist() }

            if !state.hasPulled {
                state.hasPulled = try await pull()
                persist()
            }

            try await pushDeletes()
            try await pushAll()
            _ = try await pull()

            persist()
            lastSynced = Date()
            if !problems.isEmpty {
                let n = problems.count
                status = .failed(n == 1 ? "1 notation couldn't be synced" : "\(n) notations couldn't be synced")
            } else {
                status = .idle
            }
        } catch is CancellationError {
            if status == .syncing { status = .idle }
        } catch RemoteError.offline {
            status = .offline
        } catch RemoteError.signedOut {
            status = .signedOut
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    // MARK: - Library Events

    func libraryEvent(_ event: LibraryEvent) {
        switch event {
        case .renamed(let oldURL, let newURL):
            guard let oldRel = storage.relative(oldURL),
                  let newRel = storage.relative(newURL) else { return }
            let oldPrefix = oldRel + "/"
            var changed = false
            for (k, var e) in state.entries {
                if e.path == oldRel {
                    e.path = newRel
                    e.scope = storage.scope(of: newURL)
                    e.failedKey = nil
                    e.failedMessage = nil
                    state.entries[k] = e
                    changed = true
                } else if e.path.hasPrefix(oldPrefix) {
                    e.path = newRel + "/" + String(e.path.dropFirst(oldPrefix.count))
                    e.scope = storage.scope(of: newURL)
                    e.failedKey = nil
                    e.failedMessage = nil
                    state.entries[k] = e
                    changed = true
                }
            }
            if changed {
                persist()
                kick(after: .milliseconds(400))
            }

        case .willDelete(let url):
            guard let rel = storage.relative(url) else { return }
            let prefix = rel + "/"
            for e in state.entries.values where e.path == rel || e.path.hasPrefix(prefix) {
                stashedForDelete[e.docID] = nil
                // Only unsynced edits travel with the delete: sending an unchanged old copy would bury a
                // newer version saved on another Mac.
                if let data = try? Data(contentsOf: storage.url(forRelative: e.path)),
                   !e.isSynced(data, hash: AccountStorage.canonicalHash(data)) {
                    stashedForDelete[e.docID] = data
                }
            }

        case .deleted(let url):
            guard let rel = storage.relative(url) else { return }
            let prefix = rel + "/"
            var changed = false
            for (k, e) in state.entries where e.path == rel || e.path.hasPrefix(prefix) {
                let stashed = stashedForDelete.removeValue(forKey: e.docID)
                state.entries.removeValue(forKey: k)
                if e.rev > 0, canEdit(e.scope) {
                    let meta = AccountStorage.split(relative: e.path)
                    state.pendingDeletes.append(PendingDelete(
                        docID: e.docID,
                        scope: e.scope,
                        rev: e.rev,
                        name: meta?.name ?? e.syncedName ?? "Untitled",
                        folder: meta?.folder ?? e.syncedFolder ?? "",
                        content: stashed
                    ))
                }
                changed = true
            }
            if changed {
                persist()
                kick(after: .milliseconds(400))
            }
        }
    }

    func docID(for url: URL) -> UUID? {
        guard let rel = storage.relative(url) else { return nil }
        return state.entries.values.first(where: { $0.path == rel })?.docID
    }

    // MARK: - Local Scanning (Off Main Thread)

    @discardableResult
    func scanLocalFiles() async -> Bool {
        let storage = self.storage
        let knownPaths = Set(state.entries.values.map { $0.path.lowercased() })
        let files: [(url: URL, rel: String, scope: SyncScope)] = await Task.detached(priority: .userInitiated) {
            var found: [(URL, String, SyncScope)] = []
            for root in [storage.libraryRoot, storage.globalRoot] {
                for url in storage.noteFiles(in: root) {
                    guard let rel = storage.relative(url), !knownPaths.contains(rel.lowercased()) else { continue }
                    found.append((url, rel, storage.scope(of: url)))
                }
            }
            return found
        }.value

        guard !files.isEmpty else { return false }
        var added = false
        let currentKnown = Set(state.entries.values.map { $0.path.lowercased() })
        for item in files where !currentKnown.contains(item.rel.lowercased()) {
            let id = UUID()
            state.entries[id.uuidString] = SyncEntry(
                docID: id,
                scope: item.scope,
                path: item.rel,
                rev: 0
            )
            added = true
        }
        return added
    }

    private func dropMissingEntries() -> Bool {
        let fm = FileManager.default
        var changed = false
        var needsRePull = false
        for (k, e) in state.entries {
            let url = storage.url(forRelative: e.path)
            if !fm.fileExists(atPath: url.path) {
                state.entries.removeValue(forKey: k)
                changed = true
                // Only rewind cursor if a previously synced server document disappeared from cache.
                if e.rev > 0 {
                    needsRePull = true
                }
            }
        }
        if needsRePull {
            state.cursor = 0
        }
        return changed
    }

    // MARK: - Push

    /// Each delete leaves the queue only once it is settled, so whatever stops a pass, the rest stay queued.
    private func pushDeletes() async throws {
        for p in state.pendingDeletes {
            if canEdit(p.scope) {
                do {
                    try await sendDelete(p)
                } catch RemoteError.notFound, RemoteError.forbidden {
                    // Already gone on the server, or no longer ours to delete.
                } catch is CancellationError {
                    throw CancellationError()
                } catch let error as RemoteError where error.disposition == .stopPass {
                    throw error
                } catch {
                    problems[p.docID.uuidString] = "“\(p.name)” couldn't be deleted: \(error.localizedDescription)"
                    continue
                }
            }
            state.pendingDeletes.removeAll { $0 == p }
            persist()
        }
    }

    private func sendDelete(_ p: PendingDelete) async throws {
        func send(_ content: Data?) async throws {
            func save(base: Int) async throws {
                _ = try await api.save(
                    id: p.docID, base: base, name: p.name, folder: p.folder, content: content, deleted: true, scope: p.scope
                )
            }
            do {
                try await save(base: p.rev)
            } catch RemoteError.conflict(let head) {
                try await save(base: head)          // changed elsewhere: the delete stands, the edit is in the history
            }
        }
        // Unsynced text the server can't take (not valid JSON, too large) must not block the delete.
        guard let content = p.content, (try? JSONSerialization.jsonObject(with: content)) != nil else {
            return try await send(nil)
        }
        do {
            try await send(content)
        } catch RemoteError.rejected {
            try await send(nil)
        }
    }

    private func pushAll() async throws {
        let keys = Array(state.entries.keys).sorted()
        for key in keys {
            try await pushEntry(key: key)
        }
    }

    private func pushEntry(key: String) async throws {
        guard var e = state.entries[key] else { return }
        guard canEdit(e.scope) else { return }

        let url = storage.url(forRelative: e.path)
        guard let meta = AccountStorage.split(relative: e.path) else { return }
        guard let stamp = AccountStorage.stamp(url) else { return }

        let metaChanged = (meta.name != e.syncedName || meta.folder != e.syncedFolder)
        if e.rev > 0, !metaChanged, stamp == e.syncedStamp {
            return
        }

        // Read & hash off the main thread.
        let readResult: (data: Data, hash: String)? = await Task.detached(priority: .userInitiated) {
            guard let data = try? Data(contentsOf: url) else { return nil }
            return (data, AccountStorage.canonicalHash(data))
        }.value
        guard let (data, hash) = readResult else { return }
        // Renamed or deleted while it was being read: the next pass sees it as it is now.
        guard let current = state.entries[key], current.path == e.path else { return }
        e = current

        // If bytes and metadata match what's already synced, record the stamp so future 30s passes skip I/O.
        if !metaChanged, e.isSynced(data, hash: hash) {
            state.entries[key]?.syncedHash = hash
            state.entries[key]?.syncedStamp = stamp
            return
        }

        let attemptKey = "\(hash)|\(meta.folder)|\(meta.name)"
        if e.failedKey == attemptKey {
            if let msg = e.failedMessage { problems[key] = msg }
            return
        }

        // Written down before the request, so that if its answer is lost we can still recognise the
        // server's version as our own push. Several can go unanswered in a row, so keep the last few.
        e.inflightHashes = Array(((e.inflightHashes ?? []).filter { $0 != hash } + [hash]).suffix(5))
        state.entries[key] = e
        persist()

        do {
            let res = try await api.save(
                id: e.docID,
                base: e.rev,
                name: meta.name,
                folder: meta.folder,
                content: data,
                deleted: false,
                scope: e.scope,
                forkedFrom: e.forkedFrom
            )
            #if DEBUG
            if debugDropNextSaveResult {
                debugDropNextSaveResult = false
                throw RemoteError.offline
            }
            #endif

            // Re-read the entry: it may have been renamed or deleted while the save was in flight.
            guard var updated = state.entries[key] else {
                if !state.pendingDeletes.contains(where: { $0.docID == e.docID }) {
                    // Deleted during its first push: it exists on the server now, so delete it there too.
                    state.pendingDeletes.append(PendingDelete(
                        docID: e.docID, scope: e.scope, rev: res.rev, name: meta.name, folder: meta.folder, content: nil
                    ))
                    rerun = true
                }
                persist()
                return
            }
            updated.rev = res.rev
            updated.syncedHash = hash
            updated.syncedName = meta.name
            updated.syncedFolder = meta.folder
            // The stamp from before the file was read: an edit made since then must still look unsynced.
            updated.syncedStamp = stamp
            updated.failedKey = nil
            updated.failedMessage = nil
            updated.inflightHashes = nil
            state.entries[key] = updated
            persist()
        } catch RemoteError.conflict {
            try await resolveConflict(key: key, name: meta.name, localHash: hash, localStamp: stamp)
        } catch RemoteError.notFound {
            // The server has never heard of this docID (e.g. stale cache): detach and push as a new notation.
            guard let e = state.entries[key] else { return }
            let newID = UUID()
            state.entries.removeValue(forKey: key)
            state.entries[newID.uuidString] = SyncEntry(
                docID: newID,
                scope: e.scope,
                path: e.path,
                rev: 0
            )
            persist()
            try await pushEntry(key: newID.uuidString)
        } catch RemoteError.rejected(_, let msg) {
            guard var updated = state.entries[key] else { return }
            updated.failedKey = attemptKey
            updated.failedMessage = msg
            updated.inflightHashes = nil
            state.entries[key] = updated
            problems[key] = msg
            persist()
        } catch RemoteError.forbidden(let msg) {
            problems[key] = msg
        } catch RemoteError.offline {
            throw RemoteError.offline
        } catch RemoteError.signedOut {
            throw RemoteError.signedOut
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            problems[key] = error.localizedDescription
        }
    }

    private func resolveConflict(key: String, name: String, localHash: String, localStamp: String) async throws {
        guard let docID = state.entries[key]?.docID else { return }
        guard let head = try await api.head(of: docID) else {
            problems[key] = "“\(name)” couldn't be synced: the server won't show its current version"
            return
        }
        guard var e = state.entries[key] else { return }

        if !head.deleted, let headData = head.content {
            let headHash = AccountStorage.canonicalHash(headData)
            let isOurs = headHash == localHash
            if isOurs || e.inflightHashes?.contains(headHash) == true {
                // The server already holds this text, or an earlier push of ours whose answer was lost.
                // Continue from there. Keeping the server's name and folder means a local rename still goes out.
                e.rev = head.rev
                e.syncedHash = headHash
                e.syncedName = head.name
                e.syncedFolder = head.folder
                e.syncedStamp = isOurs ? localStamp : nil
                e.inflightHashes = nil
                e.failedKey = nil
                e.failedMessage = nil
                state.entries[key] = e
                persist()
                if !isOurs { try await pushEntry(key: key) }
                return
            }
        }

        flushEdits?()
        var claimed = Set(state.entries.values.map { $0.path.lowercased() })
        var touched: [URL] = []
        applyRemote(head, claimedLowercased: &claimed, touched: &touched, forceKeepingLocalCopy: true)
        if !touched.isEmpty {
            notifyFileChanges(touched)
        }
        persist()
    }

    // MARK: - Pull

    /// Applies the server's change feed. False if it stopped early because a notation couldn't be written.
    private func pull() async throws -> Bool {
        while true {
            let batch = try await api.feed(after: state.cursor, limit: 50)
            if batch.isEmpty { return true }

            // Write out what was typed while we waited. From here until the editor has been told about the
            // changes there is no suspension point, so no typing can slip in and be overwritten.
            flushEdits?()
            var touched: [URL] = []
            var claimed = Set(state.entries.values.map { $0.path.lowercased() })
            var complete = true
            for doc in batch {
                guard applyRemote(doc, claimedLowercased: &claimed, touched: &touched, forceKeepingLocalCopy: false) else {
                    // Leave the cursor before it, so that it is fetched again on the next pass.
                    state.cursor = max(state.cursor, doc.seq - 1)
                    complete = false
                    break
                }
                state.cursor = max(state.cursor, doc.seq)
            }
            persist()
            if !touched.isEmpty {
                notifyFileChanges(touched)
            }
            if !complete { return false }
            if batch.count < 50 { return true }
        }
    }

    /// Writes one server notation into the cache. False if it couldn't be written.
    /// Synchronous on purpose: see `pull()`.
    @discardableResult
    private func applyRemote(
        _ doc: RemoteDoc,
        claimedLowercased: inout Set<String>,
        touched: inout [URL],
        forceKeepingLocalCopy: Bool
    ) -> Bool {
        let key = doc.id.uuidString
        let targetDir = storage.directory(storage.root(for: doc.scope), folder: doc.folder)
        let safeName = sanitizeFileName(doc.name)

        guard let e = state.entries[key] else {
            return addRemote(doc, in: targetDir, name: safeName, claimedLowercased: &claimedLowercased, touched: &touched)
        }
        if doc.rev <= e.rev && !forceKeepingLocalCopy { return true }

        let oldURL = storage.url(forRelative: e.path)
        let unsyncedHash = unsyncedContentHash(entry: e, url: oldURL)

        if doc.deleted {
            state.entries.removeValue(forKey: key)
            touched.append(oldURL)
            if unsyncedHash != nil, !forceKeepingLocalCopy {
                // Edited here, deleted elsewhere: the edits become a notation of their own, at the same path.
                let newID = UUID()
                state.entries[newID.uuidString] = SyncEntry(docID: newID, scope: e.scope, path: e.path, rev: 0)
                rerun = true
                return true
            }
            if unsyncedHash != nil {
                keepAsConflictedCopy(from: oldURL, entry: e, claimedLowercased: &claimedLowercased, touched: &touched)
            }
            try? FileManager.default.removeItem(at: oldURL)
            claimedLowercased.remove(e.path.lowercased())
            return true
        }

        guard let remoteData = doc.content else { return true }
        let remoteHash = AccountStorage.canonicalHash(remoteData)
        if let unsyncedHash, unsyncedHash != remoteHash {
            keepAsConflictedCopy(from: oldURL, entry: e, claimedLowercased: &claimedLowercased, touched: &touched)
        }

        let wantedURL = storage.uniqueURL(
            in: targetDir, base: safeName, claimedLowercased: claimedLowercased, ignoring: oldURL
        )
        do {
            // The old file is untouched until the new one is in place: if this fails halfway, the next pass
            // must not mistake the server's text for a local edit.
            let sameFile = oldURL.path.lowercased() == wantedURL.path.lowercased()
            if sameFile, oldURL.path != wantedURL.path, FileManager.default.fileExists(atPath: oldURL.path) {
                try storage.moveItem(from: oldURL, to: wantedURL)       // only upper or lower case differs
            }
            try storage.write(remoteData, to: wantedURL)
            if !sameFile { try? FileManager.default.removeItem(at: oldURL) }
            if oldURL.path != wantedURL.path { touched.append(oldURL) }
        } catch {
            problems[key] = "“\(doc.name)” couldn't be saved to this Mac: \(error.localizedDescription)"
            return false
        }
        claimedLowercased.remove(e.path.lowercased())
        track(doc, at: wantedURL, hash: remoteHash, claimedLowercased: &claimedLowercased)
        touched.append(wantedURL)
        return true
    }

    /// A server notation this cache has no entry for.
    private func addRemote(
        _ doc: RemoteDoc,
        in targetDir: URL,
        name: String,
        claimedLowercased: inout Set<String>,
        touched: inout [URL]
    ) -> Bool {
        guard !doc.deleted, let remoteData = doc.content else { return true }
        let remoteHash = AccountStorage.canonicalHash(remoteData)

        // The same notation is already here but was never pushed (the sync state was lost): adopt the file.
        let idealURL = targetDir.appendingPathComponent(name).appendingPathExtension("pancham")
        if let idealRel = storage.relative(idealURL)?.lowercased(),
           let (unpushedKey, unpushed) = state.entries.first(where: {
               $0.value.rev == 0 && $0.value.path.lowercased() == idealRel
           }) {
            let localURL = storage.url(forRelative: unpushed.path)
            if let local = try? Data(contentsOf: localURL), AccountStorage.canonicalHash(local) == remoteHash {
                state.entries.removeValue(forKey: unpushedKey)
                track(doc, at: localURL, hash: remoteHash, claimedLowercased: &claimedLowercased)
                return true
            }
        }

        let destURL = storage.uniqueURL(in: targetDir, base: name, claimedLowercased: claimedLowercased)
        do {
            try storage.write(remoteData, to: destURL)
        } catch {
            problems[doc.id.uuidString] = "“\(doc.name)” couldn't be saved to this Mac: \(error.localizedDescription)"
            return false
        }
        track(doc, at: destURL, hash: remoteHash, claimedLowercased: &claimedLowercased)
        touched.append(destURL)
        return true
    }

    /// Records that the file at `url` now matches `doc`. The name and folder come from the file: where it had
    /// to differ from the server's ("Song 2"), that is not a rename to push back.
    private func track(_ doc: RemoteDoc, at url: URL, hash: String, claimedLowercased: inout Set<String>) {
        guard let rel = storage.relative(url) else { return }
        let meta = AccountStorage.split(relative: rel)
        state.entries[doc.id.uuidString] = SyncEntry(
            docID: doc.id,
            scope: doc.scope,
            path: rel,
            rev: doc.rev,
            syncedHash: hash,
            syncedName: meta?.name ?? doc.name,
            syncedFolder: meta?.folder ?? doc.folder,
            syncedStamp: AccountStorage.stamp(url)
        )
        claimedLowercased.insert(rel.lowercased())
    }

    /// The hash of the file's content if it holds edits the server hasn't seen, else nil.
    private func unsyncedContentHash(entry e: SyncEntry, url: URL) -> String? {
        guard canEdit(e.scope) else { return nil }          // read-only here: the server's version wins
        if let stamp = AccountStorage.stamp(url), e.rev > 0, stamp == e.syncedStamp { return nil }
        guard let data = try? Data(contentsOf: url) else { return nil }
        let hash = AccountStorage.canonicalHash(data)
        return e.isSynced(data, hash: hash) ? nil : hash
    }

    private func keepAsConflictedCopy(
        from oldURL: URL,
        entry e: SyncEntry,
        claimedLowercased: inout Set<String>,
        touched: inout [URL]
    ) {
        guard let localData = try? Data(contentsOf: oldURL) else { return }
        let baseName = oldURL.deletingPathExtension().lastPathComponent
        let stampStr = Self.conflictDateFormatter.string(from: Date())
        let conflictBase = sanitizeFileName("\(baseName) (conflicted copy \(stampStr))")
        let destDir = oldURL.deletingLastPathComponent()
        let copyURL = storage.uniqueURL(in: destDir, base: conflictBase, claimedLowercased: claimedLowercased)
        do {
            try storage.write(localData, to: copyURL)
            if let rel = storage.relative(copyURL) {
                let newID = UUID()
                state.entries[newID.uuidString] = SyncEntry(
                    docID: newID,
                    scope: e.scope,
                    path: rel,
                    rev: 0
                )
                claimedLowercased.insert(rel.lowercased())
                touched.append(copyURL)
                rerun = true
            }
        } catch {
            // Best effort; server keeps all revisions anyway.
        }
    }

    private static let conflictDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return f
    }()

    // MARK: - Helpers

    func notifyFileChanges(_ urls: [URL]) {
        fileChanges = FileChanges(token: fileChanges.token + 1, urls: urls)
        onFilesChanged?(urls)
    }

    func persist() {
        state.save(to: storage.stateFile)
    }
}
