import Foundation
import CoderModels

/// Supplies the access token for one signed-in deployment.
///
/// `CoderAuth` implements this with a single-flight refresh: concurrent
/// callers that hit a 401 wait on one refresh (docs/02, Authentication).
public protocol CredentialProvider: Sendable {
    func accessToken() async throws -> String
    /// Called after a 401 for `failedToken`. Returns a fresh token, or throws
    /// when the session cannot be renewed.
    func refreshedToken(after failedToken: String) async throws -> String
}

/// Sends `APIRequest`s to one deployment.
public final class APIClient: Sendable {
    public let baseURL: URL
    public let transport: any HTTPTransport
    private let credentials: (any CredentialProvider)?
    private let userAgent: String

    public init(
        baseURL: URL,
        credentials: (any CredentialProvider)?,
        userAgent: String = APIClient.defaultUserAgent,
        transport: any HTTPTransport = URLSessionTransport()
    ) {
        self.baseURL = baseURL
        self.credentials = credentials
        self.userAgent = userAgent
        self.transport = transport
    }

    /// No cookies, so behaviour never depends on a browser-style session and a
    /// stray `coder_session_token` cookie can never shadow the header (docs/03 section 3.1).
    public static func sessionConfiguration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return configuration
    }

    /// `CoderIOS/<version> (<os>)` (docs/02, Networking).
    public static var defaultUserAgent: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        let os = ProcessInfo.processInfo.operatingSystemVersion
        #if os(iOS)
        let name = "iOS"
        #else
        let name = "macOS"
        #endif
        return "CoderIOS/\(version) (\(name) \(os.majorVersion).\(os.minorVersion).\(os.patchVersion))"
    }

    private func authorized<R>(_ request: APIRequest<R>, token: String?) throws(APIError) -> URLRequest {
        let urlRequest = prepare(request, token: token)
        if token != nil {
            guard let url = urlRequest.url, TokenRoute.isAPI(url) else {
                throw .transport(code: NSURLErrorBadURL, description: URLError(.badURL).localizedDescription)
            }
        }
        return urlRequest
    }

    /// Builds the final `URLRequest`, including auth and user agent headers.
    public func prepare<R>(_ request: APIRequest<R>, token: String?) -> URLRequest {
        var urlRequest = request.urlRequest(baseURL: baseURL)
        urlRequest.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        if request.decoding == .json, urlRequest.value(forHTTPHeaderField: "Accept") == nil {
            urlRequest.setValue("application/json", forHTTPHeaderField: "Accept")
        }
        if let token {
            urlRequest.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        return urlRequest
    }

    /// The handshake request for a WebSocket route, with the token in the
    /// `Authorization` header and a `ws` or `wss` scheme. Coder ignores OAuth2
    /// tokens in the query string (docs/05 section 8 note 3), so the web's
    /// `coder_session_token` parameter is never used.
    public func webSocketRequest<R>(_ request: APIRequest<R>) async throws(APIError) -> (request: URLRequest, token: String?) {
        var token: String?
        if request.requiresAuth {
            guard let credentials else { throw .unauthenticated }
            do { token = try await credentials.accessToken() } catch { throw .unauthenticated }
        }
        var urlRequest = try authorized(request, token: token)
        urlRequest.setValue(nil, forHTTPHeaderField: "Accept")
        if let url = urlRequest.url, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            components.scheme = components.scheme == "https" ? "wss" : "ws"
            urlRequest.url = components.url
        }
        return (urlRequest, token)
    }

    /// The handshake for a WebSocket route on another host, a workspace
    /// proxy, with no credential at all: no token header and no cookies.
    /// The route authenticates with its own query parameter.
    public func foreignWebSocketRequest<R>(_ request: APIRequest<R>, baseURL: URL) -> URLRequest {
        var urlRequest = request.urlRequest(baseURL: baseURL)
        urlRequest.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        urlRequest.httpShouldHandleCookies = false
        if let url = urlRequest.url, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            components.scheme = components.scheme == "https" ? "wss" : "ws"
            urlRequest.url = components.url
        }
        return urlRequest
    }

    /// The session cookies for a web view that must load a deployment page
    /// as a browser would. The MCP OAuth2 connect and
    /// callback routes read the session from the cookie, and an OAuth2 token
    /// is refused in the query string (docs/03 sections 3.1 and 3.2, docs/04
    /// section 13.1). Scoped to the deployment host only.
    ///
    /// A deployment with `--host-prefix-cookie` reads only the `__Host-` name
    /// and drops the plain one; any other reads only the plain one
    /// (`HTTPCookieConfig.Middleware`, `codersdk/deployment.go`). Nothing
    /// tells a client which it is, so HTTPS gets both.
    public func sessionCookies() async throws(APIError) -> [HTTPCookie] {
        guard let credentials else { throw .unauthenticated }
        let token: String
        do { token = try await credentials.accessToken() } catch { throw .unauthenticated }
        let isSecure = baseURL.scheme == "https"
        let names = ["coder_session_token"] + (isSecure ? ["__Host-coder_session_token"] : [])
        let cookies = names.compactMap { name in
            var properties: [HTTPCookiePropertyKey: Any] = [
                .name: name,
                .value: token,
                .domain: baseURL.host() ?? "",
                .path: "/",
            ]
            if isSecure { properties[.secure] = "TRUE" }
            return HTTPCookie(properties: properties)
        }
        guard cookies.count == names.count else { throw .unauthenticated }
        return cookies
    }

    /// The token for a request the client does not send itself, such as an
    /// image fetch that must refuse redirects off the deployment.
    public func accessToken() async throws(APIError) -> String {
        guard let credentials else { throw .unauthenticated }
        do { return try await credentials.accessToken() } catch { throw .unauthenticated }
    }

    /// Asks the credential provider for a fresh token after a 401 on `failedToken`.
    public func refreshedToken(after failedToken: String) async throws(APIError) -> String {
        guard let credentials else { throw .unauthenticated }
        do { return try await credentials.refreshedToken(after: failedToken) } catch { throw .unauthenticated }
    }

    /// `onBodySent` gets the count of body bytes sent so far. It starts over
    /// when the request is sent again after a 401.
    @discardableResult
    public func send<R: Decodable & Sendable>(
        _ request: APIRequest<R>,
        onBodySent: (@Sendable (_ bytes: Int64) -> Void)? = nil
    ) async throws(APIError) -> R {
        let (data, _) = try await perform(request, onBodySent: onBodySent)
        return try decode(request, data: data)
    }

    /// Sends the request and returns the raw body and response, applying the
    /// 401 refresh-and-retry once.
    public func perform<R>(
        _ request: APIRequest<R>,
        onBodySent: (@Sendable (_ bytes: Int64) -> Void)? = nil
    ) async throws(APIError) -> (Data, HTTPURLResponse) {
        var token: String?
        if request.requiresAuth {
            guard let credentials else { throw .unauthenticated }
            do { token = try await credentials.accessToken() } catch { throw .unauthenticated }
        }
        let first = try await transmit(authorized(request, token: token), request.responseLimit, onBodySent)
        if first.1.statusCode == 401, request.requiresAuth, let credentials, let token {
            let refreshed: String
            do { refreshed = try await credentials.refreshedToken(after: token) } catch {
                throw Self.httpError(first.0, first.1)
            }
            let second = try await transmit(authorized(request, token: refreshed), request.responseLimit, onBodySent)
            return try Self.checked(second)
        }
        return try Self.checked(first)
    }

    private func transmit(
        _ urlRequest: URLRequest,
        _ limit: Int,
        _ onBodySent: (@Sendable (_ bytes: Int64) -> Void)?
    ) async throws(APIError) -> (Data, HTTPURLResponse) {
        do {
            return try await transport.send(urlRequest, limit: limit, onBodySent: onBodySent)
        } catch let error as APIError {
            throw error
        } catch URLError.dataLengthExceedsMaximum {
            // Not a transport failure: the server is reachable, and another try gives the same.
            throw .decoding(description: "The answer is longer than \(limit) bytes.")
        } catch {
            let nsError = error as NSError
            throw .transport(code: nsError.code, description: nsError.localizedDescription)
        }
    }

    private static func checked(_ result: (Data, HTTPURLResponse)) throws(APIError) -> (Data, HTTPURLResponse) {
        // axios treats 2xx and 304 as success (`site/src/api/api.ts:4385-4387`).
        let status = result.1.statusCode
        guard (200..<300).contains(status) || status == 304 else { throw httpError(result.0, result.1) }
        return result
    }

    private static func httpError(_ data: Data, _ response: HTTPURLResponse) -> APIError {
        let envelope = try? WireJSON.decoder.decode(APIErrorResponse.self, from: data)
        let body = envelope == nil ? String(data: data.prefix(2048), encoding: .utf8) : nil
        return .http(status: response.statusCode, response: envelope, body: body)
    }

    private func decode<R: Decodable & Sendable>(_ request: APIRequest<R>, data: Data) throws(APIError) -> R {
        switch request.decoding {
        case .empty:
            if let empty = EmptyResponse() as? R { return empty }
        case .data:
            if let data = data as? R { return data }
        case .json:
            break
        }
        #if DEBUG
        let span = StreamPerfSpans.begin()
        defer {
            StreamPerfSpans.end("api.decode", span)
            StreamPerfSpans.count("api.decodeKB", data.count / 1024)
        }
        #endif
        do {
            return try WireJSON.decoder.decode(R.self, from: data)
        } catch {
            throw .decoding(description: String(describing: error))
        }
    }
}

/// A tiny lock-protected box for state shared across tasks.
public final class LockedValue<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: Value

    public init(_ value: Value) { storage = value }

    public var value: Value {
        get { lock.withLock { storage } }
        set { lock.withLock { storage = newValue } }
    }

    public func withLock<T>(_ body: (inout Value) throws -> T) rethrows -> T {
        try lock.withLock { try body(&storage) }
    }
}
