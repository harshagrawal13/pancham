import Foundation

extension SyncEngine {
    // MARK: - Revision History & Restore

    func history(for url: URL) async throws -> [RevisionInfo] {
        await syncAndWait()
        guard let id = docID(for: url) else { return [] }
        return try await api.history(of: id)
    }

    func restore(_ url: URL, toRevision rev: Int) async throws {
        await syncAndWait()
        await beginExclusive()
        defer { endExclusive() }

        guard acquireLock() else {
            throw RemoteError.server(status: 0, message: "Another copy of Pancham is syncing this account.")
        }

        flushEdits?()
        guard let rel = storage.relative(url),
              let (key, e) = state.entries.first(where: { $0.value.path == rel }) else {
            throw RemoteError.notFound
        }
        guard canEdit(e.scope) else {
            throw RemoteError.forbidden("You don't have permission to restore this notation.")
        }

        let targetContent = try await api.content(of: e.docID, rev: rev)
        let meta = AccountStorage.split(relative: e.path)
        let name = meta?.name ?? e.syncedName ?? "Untitled"
        let folder = meta?.folder ?? e.syncedFolder ?? ""

        let res = try await api.save(
            id: e.docID,
            base: e.rev,
            name: name,
            folder: folder,
            content: targetContent,
            deleted: false,
            scope: e.scope,
            note: "restored from revision \(rev)"
        )

        // Verify the entry still points to the same path before writing.
        let currentURL = storage.url(forRelative: state.entries[key]?.path ?? e.path)
        try storage.write(targetContent, to: currentURL)
        let hash = await Task.detached(priority: .userInitiated) {
            AccountStorage.canonicalHash(targetContent)
        }.value

        var updated = state.entries[key] ?? e
        updated.rev = res.rev
        updated.syncedHash = hash
        updated.syncedName = name
        updated.syncedFolder = folder
        updated.syncedStamp = AccountStorage.stamp(currentURL)
        updated.inflightHashes = nil
        updated.failedKey = nil
        updated.failedMessage = nil
        state.entries[key] = updated
        persist()
        notifyFileChanges([currentURL])
    }

    // MARK: - Recently Deleted & Undelete

    func deletedNotations() async throws -> [RemoteDoc] {
        let scope: SyncScope? = isAdmin ? nil : .private
        return try await api.deletedDocs(scope: scope)
    }

    func undelete(_ doc: RemoteDoc) async throws {
        guard canEdit(doc.scope) else {
            throw RemoteError.forbidden("You don't have permission to restore this notation.")
        }

        // Perform the server undelete under exclusive lock, then release before running syncAndWait().
        do {
            await beginExclusive()
            defer { endExclusive() }
            _ = try await api.save(
                id: doc.id,
                base: doc.rev,
                name: doc.name,
                folder: doc.folder,
                content: nil,
                deleted: false,
                scope: doc.scope,
                note: "Restored from Recently deleted"
            )
        }

        await syncAndWait()
    }

    // MARK: - Fork / Publish Across Libraries

    /// Copies a global notation into the user's private library, recording `forkedFrom`.
    @discardableResult
    func addToLibrary(_ globalURL: URL) throws -> URL {
        flushEdits?()
        let data = try Data(contentsOf: globalURL)
        let sourceID = docID(for: globalURL)
        let baseName = globalURL.deletingPathExtension().lastPathComponent
        let claimed = Set(state.entries.values.map { $0.path.lowercased() })
        let destURL = storage.uniqueURL(in: storage.libraryRoot, base: sanitizeFileName(baseName), claimedLowercased: claimed)
        try storage.write(data, to: destURL)

        if let rel = storage.relative(destURL) {
            let newID = UUID()
            state.entries[newID.uuidString] = SyncEntry(
                docID: newID,
                scope: .private,
                path: rel,
                rev: 0,
                forkedFrom: sourceID
            )
            persist()
            kick(after: .milliseconds(300))
        }
        return destURL
    }

    /// Publishes a copy of a private notation to the global library (admins only).
    @discardableResult
    func publish(_ privateURL: URL) throws -> URL {
        guard isAdmin else {
            throw RemoteError.forbidden("Only admins publish to the global library.")
        }
        flushEdits?()
        let data = try Data(contentsOf: privateURL)
        let sourceID = docID(for: privateURL)
        let baseName = privateURL.deletingPathExtension().lastPathComponent
        let claimed = Set(state.entries.values.map { $0.path.lowercased() })
        let destURL = storage.uniqueURL(in: storage.globalRoot, base: sanitizeFileName(baseName), claimedLowercased: claimed)
        try storage.write(data, to: destURL)

        if let rel = storage.relative(destURL) {
            let newID = UUID()
            state.entries[newID.uuidString] = SyncEntry(
                docID: newID,
                scope: .global,
                path: rel,
                rev: 0,
                forkedFrom: sourceID
            )
            persist()
            kick(after: .milliseconds(300))
        }
        return destURL
    }
}
