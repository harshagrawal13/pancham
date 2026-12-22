import Foundation
import os

enum SyncScope: String, Codable, Equatable, Sendable {
    case `private`
    case global
}

struct RemoteDoc: Equatable, Sendable {
    let id: UUID
    let scope: SyncScope
    let rev: Int
    let seq: Int64
    let name: String
    let folder: String
    let deleted: Bool
    let content: Data?
    let updatedAt: Date?
    let forkedFrom: UUID?
}

struct RevisionInfo: Identifiable, Equatable, Sendable {
    var id: Int { rev }
    let rev: Int
    let seq: Int64
    let name: String
    let folder: String
    let deleted: Bool
    let note: String?
    let device: String?
    let createdAt: Date?
}

struct SaveResult: Equatable, Sendable {
    let rev: Int
    let seq: Int64
    let changed: Bool
}

/// PostgREST client for Pancham's notation store.
@MainActor
final class PanchamAPI {
    private let session: AuthSession
    private var transport: HTTPTransport { session.transport }

    init(session: AuthSession) {
        self.session = session
    }

    // MARK: - Reads

    func feed(after cursor: Int64, limit: Int = 50) async throws -> [RemoteDoc] {
        let data = try await authed(
            "GET",
            path: "docs",
            query: [
                URLQueryItem(name: "seq", value: "gt.\(cursor)"),
                URLQueryItem(name: "order", value: "seq.asc"),
                URLQueryItem(name: "limit", value: "\(limit)"),
            ]
        )
        return try await Task.detached(priority: .userInitiated) {
            try Self.parseDocs(data)
        }.value
    }

    func head(of id: UUID) async throws -> RemoteDoc? {
        let data = try await authed(
            "GET",
            path: "docs",
            query: [URLQueryItem(name: "id", value: "eq.\(id.uuidString.lowercased())")]
        )
        return try await Task.detached(priority: .userInitiated) {
            try Self.parseDocs(data).first
        }.value
    }

    func deletedDocs(scope: SyncScope? = nil) async throws -> [RemoteDoc] {
        var all: [RemoteDoc] = []
        var offset = 0
        let pageSize = 200
        while true {
            var query = [
                URLQueryItem(name: "deleted", value: "eq.true"),
                URLQueryItem(name: "select", value: "id,scope,rev,seq,name,folder,deleted,updated_at,forked_from"),
                URLQueryItem(name: "order", value: "updated_at.desc"),
                URLQueryItem(name: "limit", value: "\(pageSize)"),
                URLQueryItem(name: "offset", value: "\(offset)"),
            ]
            if let scope {
                query.append(URLQueryItem(name: "scope", value: "eq.\(scope.rawValue)"))
            }
            let data = try await authed("GET", path: "docs", query: query)
            let page = try await Task.detached(priority: .userInitiated) {
                try Self.parseDocs(data)
            }.value
            all.append(contentsOf: page)
            if page.count < pageSize { break }
            offset += page.count
        }
        return all
    }

    func history(of id: UUID) async throws -> [RevisionInfo] {
        var all: [RevisionInfo] = []
        var offset = 0
        let pageSize = 200
        while true {
            let data = try await authed(
                "GET",
                path: "revisions",
                query: [
                    URLQueryItem(name: "doc_id", value: "eq.\(id.uuidString.lowercased())"),
                    URLQueryItem(name: "select", value: "rev,seq,name,folder,deleted,note,device,created_at"),
                    URLQueryItem(name: "order", value: "rev.desc"),
                    URLQueryItem(name: "limit", value: "\(pageSize)"),
                    URLQueryItem(name: "offset", value: "\(offset)"),
                ]
            )
            let page = try await Task.detached(priority: .userInitiated) {
                try Self.parseRevisions(data)
            }.value
            all.append(contentsOf: page)
            if page.count < pageSize { break }
            offset += page.count
        }
        return all
    }

    func content(of id: UUID, rev: Int) async throws -> Data {
        let data = try await authed(
            "GET",
            path: "revisions",
            query: [
                URLQueryItem(name: "doc_id", value: "eq.\(id.uuidString.lowercased())"),
                URLQueryItem(name: "rev", value: "eq.\(rev)"),
                URLQueryItem(name: "select", value: "content"),
            ]
        )
        return try await Task.detached(priority: .userInitiated) {
            guard let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
                  let obj = rows.first?["content"],
                  !(obj is NSNull) else {
                throw RemoteError.notFound
            }
            return try Self.serialize(obj)
        }.value
    }

    // MARK: - Writes

    func save(
        id: UUID,
        base: Int,
        name: String,
        folder: String,
        content: Data?,
        deleted: Bool = false,
        scope: SyncScope = .private,
        forkedFrom: UUID? = nil,
        note: String? = nil,
        device: String = PanchamAPI.deviceName
    ) async throws -> SaveResult {
        let body: Data = try await Task.detached(priority: .userInitiated) {
            var payload: [String: Any] = [
                "p_doc": id.uuidString.lowercased(),
                "p_base": base,
                "p_name": name,
                "p_folder": folder,
                "p_deleted": deleted,
                "p_scope": scope.rawValue,
                "p_device": device,
            ]
            if let content {
                payload["p_content"] = try JSONSerialization.jsonObject(with: content)
            }
            if let forkedFrom {
                payload["p_forked_from"] = forkedFrom.uuidString.lowercased()
            }
            if let note {
                payload["p_note"] = note
            }
            return try JSONSerialization.data(withJSONObject: payload)
        }.value

        let data = try await authed("POST", path: "rpc/save_revision", body: body)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rev = (obj["rev"] as? NSNumber)?.intValue,
              let seq = (obj["seq"] as? NSNumber)?.int64Value,
              let changed = obj["changed"] as? Bool else {
            throw RemoteError.server(status: 200, message: "Malformed save response.")
        }
        return SaveResult(rev: rev, seq: seq, changed: changed)
    }

    // MARK: - Authenticated Request & Error Mapping

    private func authed(
        _ method: String,
        path: String,
        query: [URLQueryItem] = [],
        body: Data? = nil
    ) async throws -> Data {
        var token = try await session.accessToken()
        var (status, data) = try await transport.send(
            method, transport.config.restURL, path: path, query: query, body: body, bearer: token
        )
        if status == 401, Self.isExpiredJWT(data) {
            token = try await session.accessToken(forceRefresh: true, rejectedToken: token)
            (status, data) = try await transport.send(
                method, transport.config.restURL, path: path, query: query, body: body, bearer: token
            )
            if status == 401, Self.isExpiredJWT(data) {
                throw RemoteError.server(status: 401, message: "Server rejected refreshed token.")
            }
        }
        return try Self.interpret(status, data)
    }

    private static func isExpiredJWT(_ data: Data) -> Bool {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let code = obj["code"] as? String else { return false }
        return code.hasPrefix("PGRST30")
    }

    /// Maps an HTTP status and PostgREST body to `Data` on 2xx, or throws `RemoteError`.
    @discardableResult
    nonisolated static func interpret(_ status: Int, _ data: Data) throws -> Data {
        if (200..<300).contains(status) { return data }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let code = obj["code"] as? String,
              let message = obj["message"] as? String else {
            let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw RemoteError.server(status: status, message: text.isEmpty ? "Unexpected server response." : text)
        }
        let details = obj["details"] as? String
        switch (status, code) {
        case (409, "PT409"):
            throw RemoteError.conflict(headRev: details.flatMap(Int.init) ?? 0)
        case (404, "PT404"):
            throw RemoteError.notFound
        case (404, _):
            throw RemoteError.server(status: status, message: message)
        case (408, _), (429, _):
            throw RemoteError.server(status: status, message: message)
        case (401, _), (403, _):
            throw RemoteError.forbidden(message)
        case (400..<500, _):
            throw RemoteError.rejected(code: code, message: message)
        default:
            throw RemoteError.server(status: status, message: message)
        }
    }

    // MARK: - Nonisolated Parsing Helpers

    nonisolated private static func parseDocs(_ data: Data) throws -> [RemoteDoc] {
        guard let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw RemoteError.server(status: 200, message: "Malformed document list.")
        }
        var out: [RemoteDoc] = []
        out.reserveCapacity(rows.count)
        for r in rows {
            guard let idStr = r["id"] as? String,
                  let id = UUID(uuidString: idStr),
                  let scopeStr = r["scope"] as? String,
                  let scope = SyncScope(rawValue: scopeStr),
                  let rev = (r["rev"] as? NSNumber)?.intValue,
                  let seq = (r["seq"] as? NSNumber)?.int64Value,
                  let name = r["name"] as? String,
                  let folder = r["folder"] as? String,
                  let deleted = r["deleted"] as? Bool else {
                continue
            }
            let contentData: Data?
            if let rawContent = r["content"], !(rawContent is NSNull) {
                contentData = try serialize(rawContent)
            } else {
                contentData = nil
            }
            let updatedAt = (r["updated_at"] as? String).flatMap(parseDate)
            let forkedFrom = (r["forked_from"] as? String).flatMap(UUID.init(uuidString:))
            out.append(RemoteDoc(
                id: id,
                scope: scope,
                rev: rev,
                seq: seq,
                name: name,
                folder: folder,
                deleted: deleted,
                content: contentData,
                updatedAt: updatedAt,
                forkedFrom: forkedFrom
            ))
        }
        return out
    }

    nonisolated private static func parseRevisions(_ data: Data) throws -> [RevisionInfo] {
        guard let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw RemoteError.server(status: 200, message: "Malformed revision list.")
        }
        return rows.compactMap { r in
            guard let rev = (r["rev"] as? NSNumber)?.intValue,
                  let seq = (r["seq"] as? NSNumber)?.int64Value,
                  let name = r["name"] as? String,
                  let folder = r["folder"] as? String,
                  let deleted = r["deleted"] as? Bool else { return nil }
            return RevisionInfo(
                rev: rev,
                seq: seq,
                name: name,
                folder: folder,
                deleted: deleted,
                note: r["note"] as? String,
                device: r["device"] as? String,
                createdAt: (r["created_at"] as? String).flatMap(parseDate)
            )
        }
    }

    nonisolated static func serialize(_ obj: Any) throws -> Data {
        try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    private static let dateParserLock = OSAllocatedUnfairLock<(ISO8601DateFormatter, ISO8601DateFormatter)>(
        initialState: {
            let f1 = ISO8601DateFormatter()
            f1.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let f2 = ISO8601DateFormatter()
            f2.formatOptions = [.withInternetDateTime]
            return (f1, f2)
        }()
    )

    nonisolated private static func parseDate(_ raw: String) -> Date? {
        // Normalize Postgres "+00:00" / "+00" timezone suffix cleanly without regex allocations.
        let s: String
        if raw.hasSuffix("+00") {
            s = raw + ":00"
        } else {
            s = raw
        }
        return dateParserLock.withLock { pair in
            pair.0.date(from: s) ?? pair.1.date(from: s)
        }
    }

    nonisolated static let deviceName: String = Host.current().localizedName ?? "Mac"
}
