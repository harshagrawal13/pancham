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
            await self.syncNow()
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
            let scannedNew = await scanLocalFiles()
            if scannedNew { persist() }

            if dropMissingEntries() { persist() }

            if !state.hasPulled {
                try await pull()
                state.hasPulled = true
                persist()
            }

            try await pushDeletes()
            try await pushAll()
            try await pull()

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
                let fileURL = storage.url(forRelative: e.path)
                if let data = try? Data(contentsOf: fileURL) {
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

    private func pushDeletes() async throws {
        var remaining: [PendingDelete] = []
        var idx = 0
        while idx < state.pendingDeletes.count {
            let p = state.pendingDeletes[idx]
            idx += 1
            guard canEdit(p.scope) else { continue }

            // Only attach stashed content if it is valid JSON; corrupt/unparseable bytes must not block deletion.
            let validContent: Data? = p.content.flatMap { data in
                (try? JSONSerialization.jsonObject(with: data)) != nil ? data : nil
            }

            var currentBase = p.rev
            func attemptDelete(content: Data?) async throws {
                _ = try await api.save(
                    id: p.docID,
                    base: currentBase,
                    name: p.name,
                    folder: p.folder,
                    content: content,
                    deleted: true,
                    scope: p.scope
                )
            }

            do {
                do {
                    try await attemptDelete(content: validContent)
                } catch RemoteError.conflict(let head) {
                    currentBase = head
                    try await attemptDelete(content: validContent)
                }
            } catch RemoteError.rejected where validContent != nil {
                // Server rejected the stashed content (e.g. size/constraint) — still delete with content: nil.
                do {
                    do {
                        try await attemptDelete(content: nil)
                    } catch RemoteError.conflict(let head) {
                        currentBase = head
                        try await attemptDelete(content: nil)
                    }
                } catch RemoteError.notFound, RemoteError.forbidden {
                    // Already gone or no longer editable.
                } catch RemoteError.offline {
                    remaining.append(p)
                    remaining.append(contentsOf: state.pendingDeletes[idx...])
                    state.pendingDeletes = remaining
                    persist()
                    throw RemoteError.offline
                } catch RemoteError.signedOut {
                    remaining.append(p)
                    remaining.append(contentsOf: state.pendingDeletes[idx...])
                    state.pendingDeletes = remaining
                    persist()
                    throw RemoteError.signedOut
                } catch {
                    problems[p.docID.uuidString] = error.localizedDescription
                    remaining.append(p)
                }
            } catch RemoteError.notFound, RemoteError.forbidden {
                // Already gone on server or lost permission.
            } catch RemoteError.offline {
                remaining.append(p)
                remaining.append(contentsOf: state.pendingDeletes[idx...])
                state.pendingDeletes = remaining
                persist()
                throw RemoteError.offline
            } catch RemoteError.signedOut {
                remaining.append(p)
                remaining.append(contentsOf: state.pendingDeletes[idx...])
                state.pendingDeletes = remaining
                persist()
                throw RemoteError.signedOut
            } catch {
                problems[p.docID.uuidString] = error.localizedDescription
                remaining.append(p)
            }
        }
        if state.pendingDeletes != remaining {
            state.pendingDeletes = remaining
            persist()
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

        // If bytes and metadata match what's already synced, record the stamp so future 30s passes skip I/O.
        if e.rev > 0, !metaChanged, hash == e.syncedHash {
            if e.syncedStamp != stamp {
                e.syncedStamp = stamp
                state.entries[key] = e
            }
            return
        }

        let attemptKey = "\(hash)|\(meta.folder)|\(meta.name)"
        if e.failedKey == attemptKey {
            if let msg = e.failedMessage { problems[key] = msg }
            return
        }

        // Record inflightHash only if none is already pending (preserve the hash of a previously
        // dropped response so a subsequent local edit recognizes our own committed head on conflict).
        let previousInflight = e.inflightHash
        if e.inflightHash == nil {
            e.inflightHash = hash
            state.entries[key] = e
            persist()
        }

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

            // Re-read entry in case a rename happened while save was in flight.
            var updated = state.entries[key] ?? e
            updated.rev = res.rev
            updated.syncedHash = hash
            updated.syncedName = meta.name
            updated.syncedFolder = meta.folder
            updated.syncedStamp = AccountStorage.stamp(storage.url(forRelative: updated.path))
            updated.failedKey = nil
            updated.failedMessage = nil
            updated.inflightHash = nil
            state.entries[key] = updated
            persist()
        } catch RemoteError.conflict {
            try await resolveConflict(
                key: key,
                localData: data,
                localHash: hash,
                previousInflightHash: previousInflight,
                pushedName: meta.name,
                pushedFolder: meta.folder
            )
        } catch RemoteError.notFound {
            // The server has never heard of this docID (e.g. stale cache): detach and push as a new notation.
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
            var updated = state.entries[key] ?? e
            updated.failedKey = attemptKey
            updated.failedMessage = msg
            updated.inflightHash = nil
            state.entries[key] = updated
            problems[key] = msg
            persist()
        } catch RemoteError.forbidden(let msg) {
            problems[key] = msg
        } catch RemoteError.offline {
            throw RemoteError.offline
        } catch RemoteError.signedOut {
            throw RemoteError.signedOut
        } catch {
            problems[key] = error.localizedDescription
        }
    }

    private func resolveConflict(
        key: String,
        localData: Data,
        localHash: String,
        previousInflightHash: String?,
        pushedName: String,
        pushedFolder: String
    ) async throws {
        guard let e = state.entries[key] else { return }
        guard let head = try await api.head(of: e.docID) else { return }

        if !head.deleted, let headData = head.content {
            let headHash = await Task.detached(priority: .userInitiated) {
                AccountStorage.canonicalHash(headData)
            }.value
            if headHash == localHash {
                // Content is identical — adopt server rev while keeping server's actual name/folder
                // so any in-flight local rename is still pushed next pass.
                var updated = state.entries[key] ?? e
                updated.rev = head.rev
                updated.syncedHash = headHash
                updated.syncedName = head.name
                updated.syncedFolder = head.folder
                updated.syncedStamp = AccountStorage.stamp(storage.url(forRelative: updated.path))
                updated.inflightHash = nil
                updated.failedKey = nil
                updated.failedMessage = nil
                state.entries[key] = updated
                persist()
                return
            }

            if let prev = previousInflightHash, headHash == prev {
                // Server's head is our own prior push whose response was lost in transit.
                // Advance base rev to `head.rev` and re-push our newer local edit cleanly — no conflict!
                var updated = state.entries[key] ?? e
                updated.rev = head.rev
                updated.syncedHash = headHash
                updated.syncedName = head.name
                updated.syncedFolder = head.folder
                updated.inflightHash = nil
                state.entries[key] = updated
                persist()
                try await pushEntry(key: key)
                return
            }
        }

        var claimed = Set(state.entries.values.map { $0.path.lowercased() })
        var touched: [URL] = []
        await applyRemote(head, claimedLowercased: &claimed, touched: &touched, forceKeepingLocalCopy: true)
        if !touched.isEmpty {
            notifyFileChanges(touched)
        }
        persist()
    }

    // MARK: - Pull

    private func pull() async throws {
        var touched: [URL] = []
        var claimed = Set(state.entries.values.map { $0.path.lowercased() })

        while true {
            let batch = try await api.feed(after: state.cursor, limit: 50)
            if batch.isEmpty { break }

            // Flush any edits typed right before applying remote changes.
            flushEdits?()

            for doc in batch {
                await applyRemote(doc, claimedLowercased: &claimed, touched: &touched, forceKeepingLocalCopy: false)
                if doc.seq > state.cursor {
                    state.cursor = doc.seq
                }
            }
            persist()
            if batch.count < 50 { break }
        }

        if !touched.isEmpty {
            notifyFileChanges(touched)
        }
    }

    private func applyRemote(
        _ doc: RemoteDoc,
        claimedLowercased: inout Set<String>,
        touched: inout [URL],
        forceKeepingLocalCopy: Bool
    ) async {
        let key = doc.id.uuidString
        let rootDir = storage.root(for: doc.scope)

        // 1. Existing entry for this docID
        if var e = state.entries[key] {
            if doc.rev <= e.rev && !forceKeepingLocalCopy {
                return
            }
            let oldURL = storage.url(forRelative: e.path)
            let localDirty = await isLocallyDirty(entry: e, url: oldURL)

            if doc.deleted {
                if localDirty {
                    if forceKeepingLocalCopy {
                        keepAsConflictedCopy(from: oldURL, entry: e, claimedLowercased: &claimedLowercased, touched: &touched)
                        try? FileManager.default.removeItem(at: oldURL)
                        touched.append(oldURL)
                    } else {
                        // Detach as a brand-new local notation at its current path so user's edit is preserved.
                        let newID = UUID()
                        state.entries[newID.uuidString] = SyncEntry(
                            docID: newID,
                            scope: e.scope,
                            path: e.path,
                            rev: 0
                        )
                        touched.append(oldURL)
                    }
                    state.entries.removeValue(forKey: key)
                    claimedLowercased.remove(e.path.lowercased())
                } else {
                    try? FileManager.default.removeItem(at: oldURL)
                    state.entries.removeValue(forKey: key)
                    claimedLowercased.remove(e.path.lowercased())
                    touched.append(oldURL)
                }
                return
            }

            guard let remoteData = doc.content else { return }
            let remoteHash = await Task.detached(priority: .userInitiated) {
                AccountStorage.canonicalHash(remoteData)
            }.value

            // If local is dirty, check if the local bytes are actually identical to remote (e.g., our own lost push response).
            if localDirty {
                let localHash: String? = await Task.detached(priority: .userInitiated) {
                    guard let d = try? Data(contentsOf: oldURL) else { return nil }
                    return AccountStorage.canonicalHash(d)
                }.value

                if localHash == remoteHash {
                    // Same content — no conflict! Just adopt remote rev/location.
                    e.rev = doc.rev
                    e.scope = doc.scope
                    e.syncedHash = remoteHash
                    e.syncedName = doc.name
                    e.syncedFolder = doc.folder
                    e.inflightHash = nil
                    e.failedKey = nil
                    e.failedMessage = nil
                    if let targetURL = moveIfNeeded(oldURL: oldURL, doc: doc, rootDir: rootDir, claimedLowercased: &claimedLowercased) {
                        if let rel = storage.relative(targetURL) {
                            claimedLowercased.remove(e.path.lowercased())
                            e.path = rel
                            claimedLowercased.insert(rel.lowercased())
                        }
                        e.syncedStamp = AccountStorage.stamp(targetURL)
                        touched.append(oldURL)
                        if targetURL != oldURL { touched.append(targetURL) }
                    } else {
                        e.syncedStamp = AccountStorage.stamp(oldURL)
                    }
                    state.entries[key] = e
                    return
                }

                // True conflict: preserve local edits as a conflicted copy, then write server version.
                keepAsConflictedCopy(from: oldURL, entry: e, claimedLowercased: &claimedLowercased, touched: &touched)
            }

            // Write server version to the wanted location.
            let targetDir = storage.directory(rootDir, folder: doc.folder)
            let safeName = sanitizeFileName(doc.name)
            let wantedURL = storage.uniqueURL(
                in: targetDir,
                base: safeName,
                claimedLowercased: claimedLowercased,
                ignoring: oldURL
            )

            do {
                if AccountStorage.canonicalPath(oldURL) != AccountStorage.canonicalPath(wantedURL) {
                    if FileManager.default.fileExists(atPath: oldURL.path) {
                        try storage.moveItem(from: oldURL, to: wantedURL)
                    }
                    claimedLowercased.remove(e.path.lowercased())
                    touched.append(oldURL)
                }
                try storage.write(remoteData, to: wantedURL)
                let newRel = storage.relative(wantedURL) ?? e.path
                e.path = newRel
                e.scope = doc.scope
                e.rev = doc.rev
                e.syncedHash = remoteHash
                e.syncedName = doc.name
                e.syncedFolder = doc.folder
                e.syncedStamp = AccountStorage.stamp(wantedURL)
                e.inflightHash = nil
                e.failedKey = nil
                e.failedMessage = nil
                state.entries[key] = e
                claimedLowercased.insert(newRel.lowercased())
                touched.append(wantedURL)
            } catch {
                problems[key] = error.localizedDescription
            }
            return
        }

        // 2. Unseen docID
        if doc.deleted { return }
        guard let remoteData = doc.content else { return }
        let remoteHash = await Task.detached(priority: .userInitiated) {
            AccountStorage.canonicalHash(remoteData)
        }.value

        // Check if an unpushed (rev == 0) local entry at the same name/folder has identical JSON (adopt it).
        let safeName = sanitizeFileName(doc.name)
        let targetDir = storage.directory(rootDir, folder: doc.folder)
        let idealURL = targetDir.appendingPathComponent(safeName).appendingPathExtension("pancham")
        if let idealRel = storage.relative(idealURL),
           let (unpushedKey, unpushed) = state.entries.first(where: {
               $0.value.rev == 0 && $0.value.path.lowercased() == idealRel.lowercased()
           }) {
            let localHash: String? = await Task.detached(priority: .userInitiated) {
                guard let d = try? Data(contentsOf: idealURL) else { return nil }
                return AccountStorage.canonicalHash(d)
            }.value
            if localHash == remoteHash {
                state.entries.removeValue(forKey: unpushedKey)
                state.entries[key] = SyncEntry(
                    docID: doc.id,
                    scope: doc.scope,
                    path: unpushed.path,
                    rev: doc.rev,
                    syncedHash: remoteHash,
                    syncedName: doc.name,
                    syncedFolder: doc.folder,
                    syncedStamp: AccountStorage.stamp(idealURL)
                )
                return
            }
        }

        let destURL = storage.uniqueURL(in: targetDir, base: safeName, claimedLowercased: claimedLowercased)
        do {
            try storage.write(remoteData, to: destURL)
            guard let rel = storage.relative(destURL) else { return }
            state.entries[key] = SyncEntry(
                docID: doc.id,
                scope: doc.scope,
                path: rel,
                rev: doc.rev,
                syncedHash: remoteHash,
                syncedName: doc.name,
                syncedFolder: doc.folder,
                syncedStamp: AccountStorage.stamp(destURL)
            )
            claimedLowercased.insert(rel.lowercased())
            touched.append(destURL)
        } catch {
            problems[key] = error.localizedDescription
        }
    }

    private func moveIfNeeded(
        oldURL: URL,
        doc: RemoteDoc,
        rootDir: URL,
        claimedLowercased: inout Set<String>
    ) -> URL? {
        let targetDir = storage.directory(rootDir, folder: doc.folder)
        let safeName = sanitizeFileName(doc.name)
        let wanted = storage.uniqueURL(
            in: targetDir,
            base: safeName,
            claimedLowercased: claimedLowercased,
            ignoring: oldURL
        )
        if AccountStorage.canonicalPath(oldURL) == AccountStorage.canonicalPath(wanted) {
            return nil
        }
        do {
            try storage.moveItem(from: oldURL, to: wanted)
            return wanted
        } catch {
            return nil
        }
    }

    private func isLocallyDirty(entry e: SyncEntry, url: URL) async -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        if e.rev == 0 { return true }
        if let stamp = AccountStorage.stamp(url), stamp == e.syncedStamp {
            return false
        }
        let localHash: String? = await Task.detached(priority: .userInitiated) {
            guard let data = try? Data(contentsOf: url) else { return nil }
            return AccountStorage.canonicalHash(data)
        }.value
        guard let localHash else { return false }
        return localHash != e.syncedHash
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
    }

    func persist() {
        state.save(to: storage.stateFile)
    }
}
