import CoderModels
import Foundation

/// A deployment, identified by its normalized base URL (scheme, host and
/// port, no path), for example `https://coder.example.com`.
public struct DeploymentID: Hashable, Sendable, Codable, CustomStringConvertible {
    public let rawValue: String

    public init?(baseURL: URL) {
        guard let scheme = baseURL.scheme?.lowercased(), scheme == "https" || scheme == "http",
              var host = baseURL.host(percentEncoded: false)?.lowercased(), !host.isEmpty
        else { return nil }
        // A percent-encoded name in another script is the same host as its `xn--…` form.
        if !host.utf8.allSatisfy({ $0 < 0x80 }) {
            guard let ascii = URL(string: "https://\(host)")?.host(percentEncoded: false) else { return nil }
            host = ascii
        }
        var value = "\(scheme)://\(host.contains(":") ? "[\(host)]" : host)"
        if let port = baseURL.port, port != (scheme == "https" ? 443 : 80) {
            value += ":\(port)"
        }
        rawValue = value
    }

    private init(rawValue: String) {
        self.rawValue = rawValue
    }

    /// As an earlier version stored it, which the address rules of today can write in another way.
    init?(stored value: String) {
        guard URL(string: value)?.host() != nil else { return nil }
        rawValue = value
    }

    /// The built-in demo's deployment, which lives in the app's process
    /// (DECISIONS P18). RFC 2606 reserves `.invalid`, so no host has this
    /// name.
    public static let demo = DeploymentID(rawValue: "https://demo.coder.invalid")

    public var baseURL: URL { URL(string: rawValue)! }

    func owns(_ url: URL) -> Bool {
        DeploymentID(baseURL: url) == self && url.user() == nil && url.password() == nil
    }

    public var description: String { rawValue }

    /// Host and any non-default port, for identity rows: `coder.example.com`.
    /// The demo has no host a user could know, so it shows its name.
    public var displayHost: String {
        if self == .demo { return "Coder Demo" }
        return rawValue.split(separator: "://", maxSplits: 1).last.map(String.init) ?? rawValue
    }
}

/// The OAuth2 client this install registered with one deployment, plus the
/// endpoints from its authorization server metadata.
///
/// The server never deduplicates registrations (docs/03 section 2.2), so the
/// app registers once per deployment and reuses the client.
public struct ClientRegistration: Codable, Hashable, Sendable {
    public var clientID: String
    /// Returned only at registration; authenticates RFC 7592 management calls.
    public var registrationAccessToken: String
    public var registrationClientURI: URL
    public var redirectURI: String
    public var endpoints: OAuth2Endpoints

    public init(
        clientID: String,
        registrationAccessToken: String,
        registrationClientURI: URL,
        redirectURI: String,
        endpoints: OAuth2Endpoints
    ) {
        self.clientID = clientID
        self.registrationAccessToken = registrationAccessToken
        self.registrationClientURI = registrationClientURI
        self.redirectURI = redirectURI
        self.endpoints = endpoints
    }
}

/// Endpoints from `/.well-known/oauth-authorization-server`. They are built
/// from the deployment's access URL, which can differ from the host the user
/// typed, so the app never derives them by string concatenation (docs/03
/// section 2.1).
public struct OAuth2Endpoints: Codable, Hashable, Sendable {
    public var issuer: URL
    public var authorization: URL
    public var token: URL
    public var revocation: URL?
    public var registration: URL?

    public init(issuer: URL, authorization: URL, token: URL, revocation: URL?, registration: URL?) {
        self.issuer = issuer
        self.authorization = authorization
        self.token = token
        self.revocation = revocation
        self.registration = registration
    }

    public init?(_ metadata: OAuth2AuthorizationServerMetadata) {
        guard let issuer = URL(string: metadata.issuer),
              let authorization = URL(string: metadata.authorizationEndpoint),
              let token = URL(string: metadata.tokenEndpoint)
        else { return nil }
        self.init(
            issuer: issuer,
            authorization: authorization,
            token: token,
            revocation: metadata.revocationEndpoint.flatMap(URL.init(string:)),
            registration: metadata.registrationEndpoint.flatMap(URL.init(string:))
        )
    }

    /// Whether every endpoint is on the deployment's own origin. Otherwise a
    /// look-alike deployment could have the user approve at the real one and
    /// receive the code (DECISIONS P121).
    func areOn(_ deployment: DeploymentID) -> Bool {
        ([issuer, authorization, token] + [revocation, registration].compactMap { $0 }).allSatisfy(deployment.owns)
    }

    /// The endpoints moved onto the deployment's origin when the server
    /// advertises them all on a loopback host and the user typed another
    /// host: a deployment whose access URL is loopback (`127.0.0.1`) behind
    /// a proxy or tunnel. Loopback is never reachable from another device,
    /// so only that case changes; scheme, host and port come from the typed
    /// URL and each endpoint keeps its path. Nil when the endpoints stay as
    /// advertised.
    public func rebased(onto deployment: DeploymentID) -> OAuth2Endpoints? {
        guard !LoopbackHost.contains(deployment.baseURL) else { return nil }
        let advertised = [issuer, authorization, token] + [revocation, registration].compactMap { $0 }
        guard advertised.allSatisfy(LoopbackHost.contains) else { return nil }
        guard let issuer = LoopbackHost.rebase(issuer, onto: deployment),
              let authorization = LoopbackHost.rebase(authorization, onto: deployment),
              let token = LoopbackHost.rebase(token, onto: deployment)
        else { return nil }
        return OAuth2Endpoints(
            issuer: issuer,
            authorization: authorization,
            token: token,
            revocation: revocation.flatMap { LoopbackHost.rebase($0, onto: deployment) },
            registration: registration.flatMap { LoopbackHost.rebase($0, onto: deployment) }
        )
    }
}

enum LoopbackHost {
    /// `localhost`, `127.0.0.0/8` or `::1`.
    static func contains(_ url: URL) -> Bool {
        guard var host = url.host(percentEncoded: false)?.lowercased() else { return false }
        if host.hasPrefix("["), host.hasSuffix("]") { host = String(host.dropFirst().dropLast()) }
        if host == "localhost" || host == "::1" { return true }
        let octets = host.split(separator: ".", omittingEmptySubsequences: false)
        return octets.count == 4 && octets.first == "127" && octets.allSatisfy { UInt8($0) != nil }
    }

    /// The URL with the deployment's scheme, host and port, keeping its path
    /// and query.
    static func rebase(_ url: URL, onto deployment: DeploymentID) -> URL? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        var string = deployment.rawValue + components.percentEncodedPath
        if let query = components.percentEncodedQuery { string += "?" + query }
        return URL(string: string)
    }
}

/// The current access and refresh token pair.
public struct TokenSet: Codable, Hashable, Sendable {
    public var accessToken: String
    public var refreshToken: String?
    /// From `expires_in`. Not authoritative: the server slides expiry on use,
    /// so a 401 is the real signal (docs/03 section 2.6).
    public var expiresAt: Date?
    public var scope: String?
    /// Optional, so pairs stored before pasted tokens existed still decode.
    private var pasted: Bool?

    /// A session token the user pasted (DECISIONS O18). It belongs to no
    /// OAuth2 client, so it cannot be refreshed.
    public var isPasted: Bool { pasted == true }

    public init(pasted token: String) {
        self.init(accessToken: token, refreshToken: nil, expiresAt: nil, scope: nil)
        pasted = true
    }

    public init(accessToken: String, refreshToken: String?, expiresAt: Date?, scope: String?) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
        self.scope = scope
    }

    public init(_ response: OAuth2TokenResponse, receivedAt: Date) {
        self.init(
            accessToken: response.accessToken,
            refreshToken: response.refreshToken,
            expiresAt: response.expiresIn.map { receivedAt.addingTimeInterval(TimeInterval($0)) },
            scope: response.scope
        )
    }
}

/// Typed access to the secret items of each deployment.
public struct CredentialVault: Sendable {
    private let store: any SecureStore
    // The Keychain has no compare-and-set; this process is its only writer,
    // so one lock makes `replaceTokens` atomic.
    private static let tokensLock = NSLock()

    public init(store: any SecureStore) {
        self.store = store
    }

    public func registration(for deployment: DeploymentID) throws -> ClientRegistration? {
        try read(ClientRegistration.self, .init(deployment: deployment, item: .clientRegistration))
    }

    public func setRegistration(_ registration: ClientRegistration?, for deployment: DeploymentID) throws {
        try write(registration, .init(deployment: deployment, item: .clientRegistration))
    }

    public func tokens(for deployment: DeploymentID) throws -> TokenSet? {
        try read(TokenSet.self, .init(deployment: deployment, item: .tokens))
    }

    public func setTokens(_ tokens: TokenSet?, for deployment: DeploymentID) throws {
        try Self.tokensLock.withLock { try write(tokens, .init(deployment: deployment, item: .tokens)) }
    }

    /// Writes `next`, or deletes when nil, only while the stored pair is
    /// still `expected`. False when another session's pair is stored.
    @discardableResult
    public func replaceTokens(_ expected: TokenSet, with next: TokenSet?, for deployment: DeploymentID) throws -> Bool {
        try Self.tokensLock.withLock {
            let stored = try tokens(for: deployment)
            guard stored?.accessToken == expected.accessToken, stored?.refreshToken == expected.refreshToken else { return false }
            try write(next, .init(deployment: deployment, item: .tokens))
            return true
        }
    }

    func deployments() throws -> Set<DeploymentID> {
        Set(try store.keys().compactMap { DeploymentID(stored: $0.deployment) })
    }

    private func read<T: Decodable>(_ type: T.Type, _ key: SecureStoreKey) throws -> T? {
        guard let data = try store.read(key) else { return nil }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func write<T: Encodable>(_ value: T?, _ key: SecureStoreKey) throws {
        guard let value else { return try store.delete(key) }
        try store.write(JSONEncoder().encode(value), for: key)
    }
}
