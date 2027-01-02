import CoderAPI
import CoderModels
import Foundation

/// What the capability check learned about a deployment that passed it.
public struct DeploymentCapabilities: Equatable, Sendable {
    public var deployment: DeploymentID
    public var buildInfo: BuildInfoResponse
    /// Round trip of the build info request (docs/10 screen 03).
    public var roundTrip: Duration
    /// An `https` connection that passed system trust evaluation.
    public var tlsVerified: Bool
    public var registration: ClientRegistration
}

/// A supported Coder deployment, before anything about its OAuth2 provider is
/// known. Enough to sign in with a pasted token (DECISIONS O18).
public struct IdentifiedDeployment: Equatable, Sendable {
    public var deployment: DeploymentID
    public var buildInfo: BuildInfoResponse
    public var roundTrip: Duration
}

/// Runs the onboarding capability check: build info, version, OAuth2
/// provider, authorization server metadata and client registration (docs/03
/// sections 1, 2.1 and 2.2, docs/10 screens 03 and 04).
public struct DeploymentProbe: Sendable {
    private let http: OAuth2HTTP
    private let vault: CredentialVault
    private let turns: RegistrationTurns
    private let clock = ContinuousClock()

    /// Probes that can run at the same time share `turns`.
    public init(http: OAuth2HTTP, vault: CredentialVault, turns: RegistrationTurns = RegistrationTurns()) {
        self.http = http
        self.vault = vault
        self.turns = turns
    }

    public var lastRequest: AuthRequestRecord? { http.lastRequest }

    public func run(baseURL: URL) async throws(AuthFailure) -> DeploymentCapabilities {
        try await capabilities(of: identify(baseURL: baseURL))
    }

    /// The first half of the check: build info and version.
    public func identify(baseURL: URL) async throws(AuthFailure) -> IdentifiedDeployment {
        guard let deployment = DeploymentID(baseURL: baseURL) else { throw .notCoder }

        let start = clock.now
        let buildInfoRequest = API.getBuildInfo().urlRequest(baseURL: deployment.baseURL)
        let (data, response) = try await http.send(buildInfoRequest)
        let roundTrip = clock.now - start
        if let address = Self.movedTo(response, from: buildInfoRequest.url), address != deployment {
            throw .otherAddress(address.rawValue)
        }
        guard (200..<300).contains(response.statusCode),
              let buildInfo = try? WireJSON.decoder.decode(BuildInfoResponse.self, from: data)
        else {
            if response.statusCode == 429 { throw .rateLimited }
            throw .notCoder
        }
        guard ServerVersion.isSupported(buildInfo.version) else {
            throw .versionUnsupported(version: buildInfo.version, minimum: ServerVersion.minimumSupported.description)
        }
        return IdentifiedDeployment(deployment: deployment, buildInfo: buildInfo, roundTrip: roundTrip)
    }

    /// The second half: the OAuth2 provider, its metadata and the client.
    public func capabilities(of identified: IdentifiedDeployment) async throws(AuthFailure) -> DeploymentCapabilities {
        let deployment = identified.deployment
        guard identified.buildInfo.oauth2Provider == true else { throw .providerDisabled }

        let advertised = try await discover(deployment)
        let rebased = advertised.rebased(onto: deployment)
        func reachable(_ url: URL) -> URL {
            guard rebased != nil, LoopbackHost.contains(url) else { return url }
            return LoopbackHost.rebase(url, onto: deployment) ?? url
        }
        let endpoints = rebased ?? advertised
        guard endpoints.areOn(deployment) else {
            throw .otherAddress(DeploymentID(baseURL: endpoints.issuer)?.rawValue ?? endpoints.issuer.absoluteString)
        }
        let registration = try await registrationInTurn(deployment, endpoints: endpoints, clientURI: reachable)
        return DeploymentCapabilities(
            deployment: deployment,
            buildInfo: identified.buildInfo,
            roundTrip: identified.roundTrip,
            tlsVerified: deployment.baseURL.scheme == "https",
            registration: registration
        )
    }

    /// Where a refused redirect of the same path leads, such as from `http`
    /// to `https`. A login page of a proxy has another path.
    private static func movedTo(_ response: HTTPURLResponse, from url: URL?) -> DeploymentID? {
        guard (300..<400).contains(response.statusCode),
              let location = response.value(forHTTPHeaderField: "Location"),
              let target = URL(string: location, relativeTo: url)?.absoluteURL, target.path() == url?.path()
        else { return nil }
        return DeploymentID(baseURL: target)
    }

    private func discover(_ deployment: DeploymentID) async throws(AuthFailure) -> OAuth2Endpoints {
        let (data, response) = try await http.send(OAuth2Requests.discovery(baseURL: deployment.baseURL))
        if response.statusCode == 404 { throw .providerDisabled }
        guard (200..<300).contains(response.statusCode) else {
            throw OAuth2HTTP.failure(status: response.statusCode, data: data)
        }
        guard let metadata = try? WireJSON.decoder.decode(OAuth2AuthorizationServerMetadata.self, from: data),
              let endpoints = OAuth2Endpoints(metadata)
        else { throw .unexpectedResponse(status: response.statusCode, body: OAuth2HTTP.snippet(data)) }
        return endpoints
    }

    /// An edit drops a check but not its request. Without turns two checks of
    /// one deployment could register two clients, and the vault could keep
    /// another one than the sign-in used.
    private func registrationInTurn(
        _ deployment: DeploymentID,
        endpoints: OAuth2Endpoints,
        clientURI: (URL) -> URL
    ) async throws(AuthFailure) -> ClientRegistration {
        await turns.take(deployment)
        let result: Result<ClientRegistration, AuthFailure>
        do {
            result = .success(try await ensureRegistration(deployment, endpoints: endpoints, clientURI: clientURI))
        } catch {
            result = .failure(error)
        }
        await turns.pass(deployment)
        return try result.get()
    }

    /// Reuses the stored client when the server still knows it, otherwise
    /// registers a new one. One client per install and deployment, because
    /// the server keeps one token per client and user (docs/03 section 7).
    /// `clientURI` moves the server's client management URL with rebased
    /// endpoints.
    private func ensureRegistration(
        _ deployment: DeploymentID,
        endpoints: OAuth2Endpoints,
        clientURI: (URL) -> URL
    ) async throws(AuthFailure) -> ClientRegistration {
        if let saved = try storedRegistration(deployment), deployment.owns(clientURI(saved.registrationClientURI)) {
            var stored = saved
            stored.registrationClientURI = clientURI(saved.registrationClientURI)
            stored.endpoints = endpoints
            let (data, response) = try await http.send(OAuth2Requests.clientConfiguration(stored))
            if (200..<300).contains(response.statusCode) {
                if stored != saved { try save(stored, deployment) }
                return stored
            }
            // Only the server itself can say that it does not know the client any more
            // (`Client not found`, `registration.go:539-608`). The error page of a proxy
            // must not cost a session its client.
            guard [401, 403].contains(response.statusCode),
                  OAuth2HTTP.oauthError(data)?.error == .unknown("invalid_token")
            else { throw OAuth2HTTP.failure(status: response.statusCode, data: data) }
            try save(nil, deployment)
        }

        guard let registrationEndpoint = endpoints.registration else { throw .registrationDisabled }
        let (data, response) = try await http.send(OAuth2Requests.register(endpoint: registrationEndpoint))
        if response.statusCode == 403 { throw .registrationDisabled }
        guard (200..<300).contains(response.statusCode) else {
            throw OAuth2HTTP.failure(status: response.statusCode, data: data)
        }
        guard let body = try? WireJSON.decoder.decode(OAuth2ClientRegistrationResponse.self, from: data),
              let registrationClientURI = URL(string: body.registrationClientURI),
              deployment.owns(clientURI(registrationClientURI))
        else { throw .unexpectedResponse(status: response.statusCode, body: nil) }
        let registration = ClientRegistration(
            clientID: body.clientID,
            registrationAccessToken: body.registrationAccessToken,
            registrationClientURI: clientURI(registrationClientURI),
            redirectURI: OAuth2ClientIdentity.redirectURI,
            endpoints: endpoints
        )
        try save(registration, deployment)
        return registration
    }

    private func storedRegistration(_ deployment: DeploymentID) throws(AuthFailure) -> ClientRegistration? {
        do { return try vault.registration(for: deployment) } catch { throw .storage(String(describing: error)) }
    }

    private func save(_ registration: ClientRegistration?, _ deployment: DeploymentID) throws(AuthFailure) {
        do { try vault.setRegistration(registration, for: deployment) } catch { throw .storage(String(describing: error)) }
    }
}

/// One registration at a time for each deployment, in the order they came.
public actor RegistrationTurns {
    /// A deployment with a turn taken, and who waits for the next one.
    private var waiting: [DeploymentID: [CheckedContinuation<Void, Never>]] = [:]

    public init() {}

    func take(_ deployment: DeploymentID) async {
        guard waiting[deployment] != nil else {
            waiting[deployment] = []
            return
        }
        await withCheckedContinuation { waiting[deployment]?.append($0) }
    }

    func pass(_ deployment: DeploymentID) {
        guard waiting[deployment]?.isEmpty == false else {
            waiting[deployment] = nil
            return
        }
        waiting[deployment]?.removeFirst().resume()
    }
}
