import CoderAPI
@testable import CoderAuth
import CoderModels
import CoderTestSupport
import Foundation
import Testing

@Suite("Capability check (docs/10 screens 03 and 04)")
struct DeploymentProbeTests {
    let server = StubTransport()
    let store = InMemorySecureStore()
    var vault: CredentialVault { CredentialVault(store: store) }
    var probe: DeploymentProbe { DeploymentProbe(http: OAuth2HTTP(transport: server), vault: vault) }

    init() throws {
        server.on("GET", "/api/v2/buildinfo", status: 200, try Fixture.data("buildinfo"))
        server.on("GET", "/.well-known/oauth-authorization-server", status: 200, try Fixture.data("well-known-oauth-authorization-server"))
        server.on("POST", "/oauth2/register", status: 201, try Fixture.data("oauth2-register"))
    }

    func buildInfo(version: String = "v2.40.1", oauth2: Bool = true) -> Data {
        Data(#"{"external_url":"","version":"\#(version)","dashboard_url":"","telemetry":false,"oauth2_provider":\#(oauth2),"workspace_proxy":false,"agent_api_version":"1.0","provisioner_api_version":"1.20","upgrade_message":"","deployment_id":"d"}"#.utf8)
    }

    @Test func aFreshDeploymentRegistersOneClientAndStoresIt() async throws {
        let capabilities = try await probe.run(baseURL: localBase)
        #expect(capabilities.deployment == localDeployment)
        #expect(capabilities.registration.clientID == "10000084-0000-4000-8000-000000000132")
        #expect(capabilities.registration.endpoints == localEndpoints)
        #expect(capabilities.tlsVerified == false)
        #expect(try vault.registration(for: localDeployment) == capabilities.registration)
        #expect(server.count("POST", "/oauth2/register") == 1)
    }

    @Test func aStoredClientTheServerStillKnowsIsReused() async throws {
        try vault.setRegistration(sampleRegistration, for: localDeployment)
        server.on("GET", sampleRegistration.registrationClientURI.path(), status: 200, json: "{}")
        let capabilities = try await probe.run(baseURL: localBase)
        #expect(capabilities.registration.clientID == sampleRegistration.clientID)
        #expect(server.count("POST", "/oauth2/register") == 0)
        let check = server.requests.first { $0.url == sampleRegistration.registrationClientURI }
        #expect(check?.value(forHTTPHeaderField: "Authorization") == "Bearer reg-token")
    }

    @Test func twoChecksAtOnceRegisterOneClient() async throws {
        let body = try Fixture.data("oauth2-register")
        let client = try WireJSON.decoder.decode(OAuth2ClientRegistrationResponse.self, from: body)
        server.on("GET", try #require(URL(string: client.registrationClientURI)).path(), status: 200, json: "{}")
        server.on("POST", "/oauth2/register") { [server] _ in
            // The answer comes once the other check could register too.
            while server.count("GET", "/.well-known/oauth-authorization-server") < 2 { try await Task.sleep(for: .milliseconds(5)) }
            try await Task.sleep(for: .milliseconds(100))
            return (201, body)
        }
        let defaults = try #require(UserDefaults(suiteName: "test-\(UUID())"))
        let auth = AuthService(store: store, accounts: AccountDirectory(defaults: defaults), transport: server)
        async let first = auth.makeProbe().run(baseURL: localBase)
        async let second = auth.makeProbe().run(baseURL: localBase)
        let ids = try await [first.registration.clientID, second.registration.clientID]
        #expect(server.count("POST", "/oauth2/register") == 1)
        #expect(Set(ids) == [client.clientID])
        // A failed turn passes on too.
        try vault.setRegistration(nil, for: localDeployment)
        server.on("POST", "/oauth2/register", status: 403)
        for _ in 0..<2 {
            await #expect(throws: AuthFailure.registrationDisabled) { try await auth.makeProbe().run(baseURL: localBase) }
        }
    }

    @Test func aStoredClientDeletedOnTheServerIsReplaced() async throws {
        try vault.setRegistration(sampleRegistration, for: localDeployment)
        server.on("GET", sampleRegistration.registrationClientURI.path(), status: 401, json: #"{"error":"invalid_token","error_description":"Client not found"}"#)
        let capabilities = try await probe.run(baseURL: localBase)
        #expect(capabilities.registration.clientID == "10000084-0000-4000-8000-000000000132")
        #expect(try vault.registration(for: localDeployment)?.clientID == "10000084-0000-4000-8000-000000000132")
    }

    /// 404 is not an answer of Coder's for an unknown client, and a proxy can answer 401 too.
    @Test(arguments: [(401, "<html></html>"), (403, "denied"), (404, "{}"), (429, "{}"), (502, "<html></html>")])
    func anAnswerThatDoesNotNameTheClientKeepsIt(status: Int, body: String) async throws {
        try vault.setRegistration(sampleRegistration, for: localDeployment)
        server.on("GET", sampleRegistration.registrationClientURI.path(), status: status, Data(body.utf8))
        await #expect(throws: AuthFailure.self) { try await probe.run(baseURL: localBase) }
        #expect(try vault.registration(for: localDeployment) == sampleRegistration)
        #expect(server.count("POST", "/oauth2/register") == 0)
    }

    @Test func providerOffInBuildInfo() async throws {
        server.on("GET", "/api/v2/buildinfo", status: 200, buildInfo(oauth2: false))
        await #expect(throws: AuthFailure.providerDisabled) { try await probe.run(baseURL: localBase) }
    }

    @Test func metadataNotFoundMeansProviderOff() async throws {
        server.on("GET", "/.well-known/oauth-authorization-server", status: 404, json: #"{"message":"Route not found."}"#)
        await #expect(throws: AuthFailure.providerDisabled) { try await probe.run(baseURL: localBase) }
    }

    @Test func registrationRefused() async throws {
        server.on("POST", "/oauth2/register", status: 403, json: #"{"error":"invalid_request","error_description":"Dynamic client registration is disabled on this deployment"}"#)
        await #expect(throws: AuthFailure.registrationDisabled) { try await probe.run(baseURL: localBase) }
    }

    @Test func noRegistrationEndpointMeansRegistrationOff() async throws {
        var metadata = try WireJSON.decoder.decode(OAuth2AuthorizationServerMetadata.self, from: Fixture.data("well-known-oauth-authorization-server"))
        metadata.registrationEndpoint = nil
        server.on("GET", "/.well-known/oauth-authorization-server", status: 200, try WireJSON.encoder.encode(metadata))
        await #expect(throws: AuthFailure.registrationDisabled) { try await probe.run(baseURL: localBase) }
        #expect(server.count("POST", "/oauth2/register") == 0)
    }

    @Test(arguments: ["issuer", "authorization_endpoint", "token_endpoint", "revocation_endpoint", "registration_endpoint"])
    func anEndpointElsewhereIsRefusedBeforeAnythingIsSent(field: String) async throws {
        for foreign in ["https://other.example.com/x", "https://127.0.0.1:3000/x", "http://127.0.0.1:3001/x", "http://user@127.0.0.1:3000/x"] {
            var metadata = try #require(JSONSerialization.jsonObject(with: Fixture.data("well-known-oauth-authorization-server")) as? [String: Any])
            metadata[field] = foreign
            server.on("GET", "/.well-known/oauth-authorization-server", status: 200, try JSONSerialization.data(withJSONObject: metadata))
            await #expect {
                try await probe.run(baseURL: localBase)
            } throws: { if case AuthFailure.otherAddress = $0 { true } else { false } }
        }
        #expect(server.count("POST", "/oauth2/register") == 0)
        #expect(try vault.registration(for: localDeployment) == nil)
    }

    @Test func aClientAddressElsewhereIsRefused() async throws {
        var body = try #require(JSONSerialization.jsonObject(with: Fixture.data("oauth2-register")) as? [String: Any])
        body["registration_client_uri"] = "https://other.example.com/oauth2/clients/x"
        server.on("POST", "/oauth2/register", status: 201, try JSONSerialization.data(withJSONObject: body))
        // The answer holds the client's token, so the failure does not quote it.
        await #expect(throws: AuthFailure.unexpectedResponse(status: 201, body: nil)) { try await probe.run(baseURL: localBase) }
        #expect(try vault.registration(for: localDeployment) == nil)
    }

    @Test func aTokenAnswerThatDoesNotDecodeIsNotQuoted() async throws {
        server.on("POST", "/oauth2/tokens", status: 200, json: #"{"access_token":"secret"}"#)
        let request = OAuth2Requests.refresh(endpoint: localBase.appending(path: "oauth2/tokens"), clientID: "c", refreshToken: "r")
        await #expect(throws: AuthFailure.unexpectedResponse(status: 200, body: nil)) {
            try await OAuth2HTTP(transport: server).decode(OAuth2TokenResponse.self, request)
        }
    }

    @Test func oldServersAreRefused() async throws {
        server.on("GET", "/api/v2/buildinfo", status: 200, buildInfo(version: "v2.34.0"))
        await #expect(throws: AuthFailure.versionUnsupported(version: "v2.34.0", minimum: "v2.40.0")) { try await probe.run(baseURL: localBase) }
    }

    @Test func aNonCoderServer() async throws {
        server.on("GET", "/api/v2/buildinfo", status: 200, Data("<html></html>".utf8))
        await #expect(throws: AuthFailure.notCoder) { try await probe.run(baseURL: localBase) }
    }

    @Test func rateLimited() async throws {
        server.on("POST", "/oauth2/register", status: 429, json: #"{"error":"temporarily_unavailable","error_description":"You've been rate limited for sending more than 60 requests in 1m0s."}"#)
        await #expect(throws: AuthFailure.rateLimited) { try await probe.run(baseURL: localBase) }
    }

    @Test func unreachableRecordsTheRequestForDiagnostics() async throws {
        let offline = StubTransport()
        let probe = DeploymentProbe(http: OAuth2HTTP(transport: offline), vault: vault)
        await #expect { try await probe.run(baseURL: localBase) } throws: { error in
            if case AuthFailure.network = error { return true }
            return false
        }
        #expect(probe.lastRequest?.summary == "GET /api/v2/buildinfo · ECONNREFUSED")
    }
}

@Suite("Loopback endpoints behind another host (D81)")
struct LoopbackEndpointTests {
    let server = StubTransport()
    let store = InMemorySecureStore()
    var vault: CredentialVault { CredentialVault(store: store) }
    var probe: DeploymentProbe { DeploymentProbe(http: OAuth2HTTP(transport: server), vault: vault) }
    let tunnel = URL(string: "https://tunnel.example.com")!
    var tunnelDeployment: DeploymentID { DeploymentID(baseURL: tunnel)! }

    init() throws {
        server.on("GET", "/api/v2/buildinfo", status: 200, try Fixture.data("buildinfo"))
        server.on("GET", "/.well-known/oauth-authorization-server", status: 200, try Fixture.data("well-known-oauth-authorization-server"))
        server.on("POST", "/oauth2/register", status: 201, try Fixture.data("oauth2-register"))
    }

    func endpoints(_ issuer: String, _ authorization: String, _ token: String, _ revocation: String?, _ registration: String?) -> OAuth2Endpoints {
        OAuth2Endpoints(
            issuer: URL(string: issuer)!,
            authorization: URL(string: authorization)!,
            token: URL(string: token)!,
            revocation: revocation.flatMap(URL.init(string:)),
            registration: registration.flatMap(URL.init(string:))
        )
    }

    @Test func loopbackEndpointsMoveOntoTheTypedOrigin() async throws {
        let capabilities = try await probe.run(baseURL: tunnel)
        #expect(capabilities.registration.endpoints == endpoints(
            "https://tunnel.example.com",
            "https://tunnel.example.com/oauth2/authorize",
            "https://tunnel.example.com/oauth2/tokens",
            "https://tunnel.example.com/oauth2/revoke",
            "https://tunnel.example.com/oauth2/register"
        ))
        #expect(capabilities.registration.registrationClientURI.absoluteString
            == "https://tunnel.example.com/oauth2/clients/10000084-0000-4000-8000-000000000132")
        #expect(server.requests.compactMap { $0.url?.host() }.allSatisfy { $0 == "tunnel.example.com" })
        #expect(try vault.registration(for: tunnelDeployment) == capabilities.registration)
    }

    @Test func aStoredLoopbackClientIsCheckedAndSavedOnTheTypedOrigin() async throws {
        try vault.setRegistration(sampleRegistration, for: tunnelDeployment)
        server.on("GET", sampleRegistration.registrationClientURI.path(), status: 200, json: "{}")
        let capabilities = try await probe.run(baseURL: tunnel)
        let clientURI = "https://tunnel.example.com/oauth2/clients/0b8f8c49-0d8e-4c0e-9d3a-6a1f3f9b2c11"
        #expect(server.requests.contains { $0.url?.absoluteString == clientURI })
        #expect(capabilities.registration.registrationClientURI.absoluteString == clientURI)
        #expect(try vault.registration(for: tunnelDeployment)?.endpoints.token.absoluteString == "https://tunnel.example.com/oauth2/tokens")
        #expect(server.count("POST", "/oauth2/register") == 0)
    }

    @Test func aTypedLoopbackURLKeepsTheEndpoints() {
        #expect(localEndpoints.rebased(onto: localDeployment) == nil)
        #expect(localEndpoints.rebased(onto: DeploymentID(baseURL: URL(string: "http://localhost:3000")!)!) == nil)
    }

    @Test func aNonLoopbackIssuerIsLeftAlone() {
        let advertised = endpoints(
            "https://coder.example.com",
            "https://coder.example.com/oauth2/authorize",
            "https://coder.example.com/oauth2/tokens",
            "https://coder.example.com/oauth2/revoke",
            "https://coder.example.com/oauth2/register"
        )
        #expect(advertised.rebased(onto: tunnelDeployment) == nil)
    }

    @Test func mixedEndpointsAreLeftAlone() {
        let advertised = endpoints(
            "http://127.0.0.1:3000",
            "http://127.0.0.1:3000/oauth2/authorize",
            "https://coder.example.com/oauth2/tokens",
            nil,
            nil
        )
        #expect(advertised.rebased(onto: tunnelDeployment) == nil)
    }

    @Test func pathsAndQueriesSurviveARebaseOntoAPortAndIPv6() throws {
        let advertised = endpoints("http://localhost:3000/", "http://[::1]:3000/oauth2/authorize?x=1", "http://127.4.5.6/oauth2/tokens", nil, nil)
        let typed = try #require(DeploymentID(baseURL: URL(string: "http://[fd7a:115c::1]:8080")!))
        let rebased = try #require(advertised.rebased(onto: typed))
        #expect(rebased.issuer.absoluteString == "http://[fd7a:115c::1]:8080/")
        #expect(rebased.authorization.absoluteString == "http://[fd7a:115c::1]:8080/oauth2/authorize?x=1")
        #expect(rebased.token.absoluteString == "http://[fd7a:115c::1]:8080/oauth2/tokens")
    }

    @Test(arguments: [
        ("http://localhost:3000", true), ("http://127.0.0.1", true), ("http://127.255.0.9:1", true),
        ("http://[::1]:3000", true), ("http://128.0.0.1", false), ("http://127.example.com", false),
        ("http://127.0.0", false), ("https://coder.example.com", false), ("http://[fd7a::1]", false),
    ])
    func loopbackHosts(_ url: String, _ loopback: Bool) {
        #expect(LoopbackHost.contains(URL(string: url)!) == loopback)
    }
}
