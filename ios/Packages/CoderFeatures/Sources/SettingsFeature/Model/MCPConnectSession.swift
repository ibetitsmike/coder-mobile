import CoderAPI
import CoderModels
import Foundation

/// A sign-in at an MCP server's provider. The app sends the connect and the callback request with
/// its token, so the web view between them has no session of the deployment (DECISIONS P126).
public struct MCPConnectSession: Identifiable, Sendable {
    public let server: MCPServerConfig
    /// The provider's page.
    public let url: URL
    public var id: String { server.id }
    private let callback: URLComponents
    private let state: String
    private let send: @Sendable (_ query: String) async throws -> Void

    /// Nil when `url` does not say where the provider sends the browser back to.
    init?(server: MCPServerConfig, url: URL, send: @escaping @Sendable (_ query: String) async throws -> Void) {
        guard Self.isWebPage(url), let state = Self.value("state", in: url), !state.isEmpty,
              let callback = Self.value("redirect_uri", in: url).flatMap({ URLComponents(string: $0) })
        else { return nil }
        self.server = server
        self.url = url
        self.callback = callback
        self.state = state
        self.send = send
    }

    static func start(_ server: MCPServerConfig, organizationID: String, client: APIClient) async throws -> MCPConnectSession {
        let connect = API.mcpServerOAuth2ConnectPath(organizationID: organizationID, serverID: server.id)
        let (url, cookies) = try await client.redirect(of: APIRequest<EmptyResponse>(method: .get, path: connect, decoding: .empty))
        // The state and the PKCE verifier of this attempt. A deployment can put a prefix before the names.
        let attempt = HTTPCookie.requestHeaderFields(with: cookies.filter { $0.name.contains("mcp_oauth2_") })
        // The same path as in the address that the provider sends the browser back to. Its host is the
        // deployment's access URL, which can be another one than the app uses.
        let paths = API.mcpServerOAuth2CallbackPaths(serverID: server.id)
        guard let target = value("redirect_uri", in: url).flatMap(URL.init(string:))?.path(percentEncoded: true),
              let path = paths.first(where: target.hasSuffix),
              let session = MCPConnectSession(server: server, url: url, send: { query in
                  try await client.send(APIRequest<EmptyResponse>(
                      method: .get, path: "\(path)?\(query)", headers: attempt, decoding: .empty
                  ).withoutRedirects)
              })
        else { throw APIError.decoding(description: "The address of the provider has no callback") }
        return session
    }

    func isCallback(_ url: URL) -> Bool {
        guard let other = URLComponents(url: url, resolvingAgainstBaseURL: true) else { return false }
        return other.scheme?.lowercased() == callback.scheme?.lowercased() && other.host?.lowercased() == callback.host?.lowercased()
            && Self.port(other) == Self.port(callback) && other.percentEncodedPath == callback.percentEncodedPath
    }

    /// Hands the provider's answer to the deployment, which stores the grant.
    func finish(_ url: URL) async throws {
        guard isCallback(url), Self.value("state", in: url) == state, let query = url.query(percentEncoded: true) else {
            throw APIError.decoding(description: "An answer to another sign-in")
        }
        try await send(query)
    }

    static func isWebPage(_ url: URL?) -> Bool {
        ["http", "https"].contains(url?.scheme?.lowercased()) && url?.host()?.isEmpty == false
    }

    private static func port(_ url: URLComponents) -> Int? {
        url.port ?? ["http": 80, "https": 443][url.scheme?.lowercased() ?? ""]
    }

    private static func value(_ name: String, in url: URL) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: true)?.queryItems?.first { $0.name == name }?.value
    }
}
