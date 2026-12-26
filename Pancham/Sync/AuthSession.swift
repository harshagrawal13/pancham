import Foundation
import Observation

struct Account: Codable, Equatable, Sendable {
    let id: UUID
    let email: String
    let isAdmin: Bool

    /// Private notations are editable by their owner; global notations only by admins.
    func canEdit(_ scope: SyncScope) -> Bool { scope == .private || isAdmin }
}

/// Persisted session enabling instant offline launch.
struct StoredSession: Codable, Equatable, Sendable {
    var account: Account
    var refreshToken: String
    var accessToken: String
    var expiresAt: Date
}

extension JSONDecoder {
    static let iso: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}

extension JSONEncoder {
    static let iso: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()
}

/// Email-code sign-in and generation-guarded token lifecycle.
@MainActor @Observable
final class AuthSession {
    private(set) var account: Account?
    private var stored: StoredSession?
    @ObservationIgnored let transport: HTTPTransport
    @ObservationIgnored private let file: URL
    @ObservationIgnored private var refreshing: (generation: Int, task: Task<StoredSession, Error>)?
    /// Incremented on sign-out and sign-in so stale in-flight refreshes can never affect a newer session.
    @ObservationIgnored private var generation = 0

    var config: ServerConfig { transport.config }

    init(config: ServerConfig = .load(), directory: URL = AuthSession.defaultDirectory()) {
        self.transport = HTTPTransport(config: config)
        self.file = directory.appendingPathComponent("session.json")
        if let data = try? Data(contentsOf: file),
           let s = try? JSONDecoder.iso.decode(StoredSession.self, from: data) {
            stored = s
            account = s.account
        }
    }

    nonisolated static func defaultDirectory(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL {
        if let dir = environment["PANCHAM_DATA_DIR"], !dir.isEmpty {
            return URL(fileURLWithPath: dir, isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent(Edition.name, isDirectory: true)
    }

    // MARK: - Sign In / Out

    func requestCode(email: String) async throws {
        let body = try JSONSerialization.data(withJSONObject: ["email": email])
        let (status, data) = try await transport.send("POST", transport.config.authURL, path: "auth/v1/otp", body: body)
        try Self.check(status, data, isRefresh: false)
    }

    func verify(email: String, code: String) async throws {
        let body = try JSONSerialization.data(withJSONObject: ["email": email, "token": code])
        let (status, data) = try await transport.send("POST", transport.config.authURL, path: "auth/v1/verify", body: body)
        try Self.check(status, data, isRefresh: false)
        let session = try Self.parseTokens(data, now: Date())
        generation += 1
        refreshing?.task.cancel()
        refreshing = nil
        adopt(session)
    }

    func signOut() async {
        let previous = stored
        generation += 1
        refreshing?.task.cancel()
        refreshing = nil
        stored = nil
        account = nil
        try? FileManager.default.removeItem(at: file)
        guard let previous else { return }
        _ = try? await transport.send(
            "POST",
            transport.config.authURL,
            path: "auth/v1/logout",
            body: try? JSONSerialization.data(withJSONObject: ["refresh_token": previous.refreshToken]),
            bearer: previous.accessToken
        )
    }

    // MARK: - Tokens

    /// Returns a bearer token valid for at least 60 seconds, coalescing concurrent refreshes.
    /// Pass `rejectedToken` when retrying after a 401 so parallel 401s reuse an already-refreshed token.
    func accessToken(forceRefresh: Bool = false, rejectedToken: String? = nil) async throws -> String {
        guard let s = stored else { throw RemoteError.signedOut }
        if forceRefresh, let rejected = rejectedToken, s.accessToken != rejected, s.expiresAt.timeIntervalSinceNow > 60 {
            return s.accessToken
        }
        if !forceRefresh, s.expiresAt.timeIntervalSinceNow > 60 {
            return s.accessToken
        }

        let startedGen = generation
        let task: Task<StoredSession, Error>
        if let active = refreshing, active.generation == startedGen {
            task = active.task
        } else {
            let refreshToken = s.refreshToken
            let newTask = Task { try await self.refresh(using: refreshToken, generation: startedGen) }
            refreshing = (startedGen, newTask)
            task = newTask
        }

        defer {
            if refreshing?.task == task {
                refreshing = nil
            }
        }

        do {
            let updated = try await task.value
            guard generation == startedGen else { throw RemoteError.signedOut }
            return updated.accessToken
        } catch RemoteError.rejected(let code, _) where code == "refresh_token_not_found" {
            // Only wipe the session if no newer sign-in/sign-out happened while refreshing.
            if generation == startedGen {
                stored = nil
                account = nil
                try? FileManager.default.removeItem(at: file)
            }
            throw RemoteError.signedOut
        } catch RemoteError.signedOut {
            throw RemoteError.signedOut
        }
    }

    private func refresh(using refreshToken: String, generation startedGen: Int) async throws -> StoredSession {
        let body = try JSONSerialization.data(withJSONObject: ["refresh_token": refreshToken])
        let (status, data) = try await transport.send(
            "POST",
            transport.config.authURL,
            path: "auth/v1/token",
            query: [URLQueryItem(name: "grant_type", value: "refresh_token")],
            body: body
        )
        // Check generation before interpreting errors so a revoked token from an old session is ignored.
        guard generation == startedGen else { throw RemoteError.signedOut }
        try Self.check(status, data, isRefresh: true)
        let fresh = try Self.parseTokens(data, now: Date())
        guard generation == startedGen else { throw RemoteError.signedOut }
        adopt(fresh)
        return fresh
    }

    private func adopt(_ s: StoredSession) {
        stored = s
        account = s.account
        let dir = file.deletingLastPathComponent()
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let data = try JSONEncoder.iso.encode(s)
            try data.write(to: file, options: .atomic)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        } catch {
            // Keep in-memory session active; persistence failure will retry on next refresh.
        }
    }

    // MARK: - Response Parsing

    private static func check(_ status: Int, _ data: Data, isRefresh: Bool) throws {
        if (200..<300).contains(status) { return }
        if status == 429 || status == 408 {
            let msg = parseMessage(data) ?? "Too many requests — try again shortly."
            if isRefresh {
                throw RemoteError.server(status: status, message: msg)
            }
            throw RemoteError.rejected(code: "rate_limited", message: msg)
        }
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let code = json["error_code"] as? String {
            let msg = (json["msg"] as? String) ?? (json["message"] as? String) ?? code
            if isRefresh && code != "refresh_token_not_found" {
                // During background token refresh, non-revocation auth errors shouldn't permanently
                // mark individual notations as refused.
                throw RemoteError.server(status: status, message: msg)
            }
            throw RemoteError.rejected(code: code, message: msg)
        }
        let body = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if status == 403 && (body.isEmpty || body.lowercased().contains("<html")) {
            throw RemoteError.server(
                status: status,
                message: "Blocked by Cloudflare Access. Rebuild Pancham with a valid service token in Config/Local.xcconfig."
            )
        }
        if status == 404 && body.isEmpty {
            throw RemoteError.server(
                status: status,
                message: "Pancham server route not found (404). Check kamaji's tunnel ingress config."
            )
        }
        let cleanBody = body.lowercased().contains("<html") ? "Unexpected HTML response from server." : body
        throw RemoteError.server(status: status, message: cleanBody.isEmpty ? "Unexpected auth response." : cleanBody)
    }

    private static func parseMessage(_ data: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return (json["msg"] as? String) ?? (json["message"] as? String)
    }

    private static func parseTokens(_ data: Data, now: Date) throws -> StoredSession {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let access = json["access_token"] as? String,
              let refresh = json["refresh_token"] as? String,
              let expiresIn = (json["expires_in"] as? NSNumber)?.doubleValue,
              let user = json["user"] as? [String: Any],
              let idStr = user["id"] as? String,
              let id = UUID(uuidString: idStr),
              let email = user["email"] as? String else {
            throw RemoteError.server(status: 200, message: "Malformed sign-in response.")
        }
        let isAdmin = (user["admin"] as? Bool) ?? false
        return StoredSession(
            account: Account(id: id, email: email, isAdmin: isAdmin),
            refreshToken: refresh,
            accessToken: access,
            expiresAt: now.addingTimeInterval(expiresIn)
        )
    }
}
