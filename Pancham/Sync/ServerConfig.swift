import Foundation

/// Which of the two apps this is. A debug build is Pancham Dev, which has its own name, icon, data folder and
/// server on this Mac (`scripts/dev`), and isn't built with kamaji's addresses or token. A release build is Pancham.
enum Edition {
    #if DEBUG
    static let name = "Pancham Dev"
    static let authURL = URL(string: "http://127.0.0.1:18005")!
    static let restURL = URL(string: "http://127.0.0.1:13004")!
    static let offlineMessage = "Pancham Dev's own server isn't running. Start it with: scripts/dev start"
    static let signInHint: String? = "Sign in as me@pancham.test with the code 123456."
    #else
    static let name = "Pancham"
    static let authURL = URL(string: "https://pancham.harsh-agrawal.com")!
    static let restURL = URL(string: "https://pancham-api.harsh-agrawal.com")!
    static let offlineMessage = "Can't reach the Pancham server. Your changes are kept and will sync when it's back."
    static let signInHint: String? = nil
    #endif
}

/// Where this edition's backend lives and optional Cloudflare Access service token headers.
struct ServerConfig: Sendable, Equatable {
    var authURL: URL
    var restURL: URL
    var accessClientID: String?
    var accessClientSecret: String?

    static func load(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        bundle: Bundle = .main
    ) -> ServerConfig {
        func value(env: String, key: String) -> String? {
            for candidate in [environment[env], bundle.object(forInfoDictionaryKey: key) as? String] {
                if let v = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty {
                    return v
                }
            }
            return nil
        }
        return ServerConfig(
            authURL: value(env: "PANCHAM_AUTH_URL", key: "PanchamAuthURL").flatMap(URL.init(string:)) ?? Edition.authURL,
            restURL: value(env: "PANCHAM_REST_URL", key: "PanchamRestURL").flatMap(URL.init(string:)) ?? Edition.restURL,
            accessClientID: value(env: "PANCHAM_ACCESS_CLIENT_ID", key: "PanchamAccessClientID"),
            accessClientSecret: value(env: "PANCHAM_ACCESS_CLIENT_SECRET", key: "PanchamAccessClientSecret")
        )
    }
}

/// Everything that can go wrong talking to the backend, in domain terms.
enum RemoteError: Error, Equatable, LocalizedError, Sendable {
    case offline
    case signedOut
    case conflict(headRev: Int)
    case forbidden(String)
    case notFound
    case rejected(code: String, message: String)
    case server(status: Int, message: String)

    enum Disposition: Sendable {
        case stopPass
        case retryLater
        case permanent
    }

    var disposition: Disposition {
        switch self {
        case .offline, .signedOut: return .stopPass
        case .server: return .retryLater
        case .conflict, .forbidden, .notFound, .rejected: return .permanent
        }
    }

    var errorDescription: String? {
        switch self {
        case .offline:
            return Edition.offlineMessage
        case .signedOut:
            return "You've been signed out. Please sign in again."
        case .conflict:
            return "This notation changed somewhere else."
        case .forbidden(let m):
            return m.isEmpty ? "Not allowed." : m
        case .notFound:
            return "Not found."
        case .rejected(_, let m):
            return m
        case .server(let s, let m):
            return "Server error (\(s)). \(m)"
        }
    }
}

/// Shared HTTP transport with Cloudflare Access headers and zero leaked URLSessions.
struct HTTPTransport: Sendable {
    let config: ServerConfig
    let session: URLSession

    /// Single shared ephemeral session across all transports — avoids leaking URLSession instances.
    static let sharedSession: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 20
        c.timeoutIntervalForResource = 60
        c.waitsForConnectivity = false
        c.httpMaximumConnectionsPerHost = 6
        return URLSession(configuration: c)
    }()

    init(config: ServerConfig, session: URLSession = HTTPTransport.sharedSession) {
        self.config = config
        self.session = session
    }

    func send(
        _ method: String,
        _ base: URL,
        path: String,
        query: [URLQueryItem] = [],
        body: Data? = nil,
        bearer: String? = nil,
        headers: [String: String] = [:]
    ) async throws -> (status: Int, data: Data) {
        guard var comps = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false) else {
            throw RemoteError.server(status: 0, message: "Invalid server URL.")
        }
        if !query.isEmpty { comps.queryItems = query }
        guard let url = comps.url else {
            throw RemoteError.server(status: 0, message: "Invalid request URL.")
        }

        var req = URLRequest(url: url)
        req.httpMethod = method
        req.httpBody = body
        if body != nil { req.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let id = config.accessClientID, let secret = config.accessClientSecret {
            req.setValue(id, forHTTPHeaderField: "CF-Access-Client-Id")
            req.setValue(secret, forHTTPHeaderField: "CF-Access-Client-Secret")
        }
        if let bearer { req.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization") }
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }

        do {
            let (data, resp) = try await session.data(for: req)
            return ((resp as? HTTPURLResponse)?.statusCode ?? 0, data)
        } catch is CancellationError {
            throw CancellationError()
        } catch let e as URLError where e.code == .cancelled {
            throw CancellationError()
        } catch let e as URLError where Self.offlineCodes.contains(e.code) {
            throw RemoteError.offline
        }
    }

    private static let offlineCodes: Set<URLError.Code> = [
        .notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotFindHost,
        .cannotConnectToHost, .dnsLookupFailed, .internationalRoamingOff, .dataNotAllowed,
        .secureConnectionFailed, .cannotLoadFromNetwork,
    ]
}
