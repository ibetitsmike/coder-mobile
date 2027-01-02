import Foundation
import Testing
@testable import CoderAPI
import CoderModels

@Suite("Bootstrap request builders")
struct BootstrapRequestTests {
    @Test("getBuildInfo is an unauthenticated GET (api.ts:1587-1590)")
    func buildInfo() {
        let request = API.getBuildInfo()
        expectGolden(
            request,
            method: "GET",
            url: "https://coder.example.com/api/v2/buildinfo"
        )
        #expect(!request.requiresAuth)
    }

    @Test("getAppearance is an authenticated GET (api.ts:2577)")
    func appearance() {
        let request = API.getAppearance()
        #expect(request.path == "/api/v2/appearance")
        #expect(request.requiresAuth)
    }

    @Test("the account panel has the first link of each name, the navbar's too, and falls back to the docs")
    func panelLinks() throws {
        let json = #"{"docs_url":"https://docs.example.com","support_links":[{"name":"Bar","target":"https://a.example.com","icon":"bug","location":"navbar"},{"name":"Chat","target":"https://b.example.com","icon":"chat"},{"name":" Chat ","target":"https://c.example.com","icon":"chat"},{"name":" ","target":"https://d.example.com","icon":"chat"}]}"#
        var appearance = try WireJSON.decoder.decode(AppearanceConfig.self, from: Data(json.utf8))
        #expect(appearance.panelLinks.map(\.target) == ["https://a.example.com", "https://b.example.com"])
        appearance.supportLinks = []
        #expect(appearance.panelLinks.map(\.target) == ["https://docs.example.com"])
        #expect(AppearanceConfig(docsURL: "").panelLinks.isEmpty)
    }

    @Test("only web addresses open", arguments: [
        "myapp://open", "javascript:alert(1)", "file:///etc/hosts", "tel:112", "/docs", "https:", "https:///docs", "https://coder.com@evil.example.com", "",
    ])
    func refusedLinks(target: String) {
        let link = LinkConfig(name: "Link", target: target)
        #expect(link.url == nil)
        #expect(AppearanceConfig(docsURL: target, supportLinks: [link]).panelLinks.isEmpty)
    }

    @Test(arguments: ["https://docs.example.com/a?b=c#d", "http://localhost:3000", "HTTPS://docs.example.com"])
    func webLinks(target: String) {
        #expect(LinkConfig(name: "Link", target: target).url?.absoluteString == target)
    }

    @Test("getUsers sends the search and the limit (api.ts:619-630)")
    func users() {
        let request = API.getUsers(q: "al", limit: 25)
        #expect(request.path == "/api/v2/users")
        #expect(request.query.map { "\($0.name)=\($0.value ?? "")" } == ["q=al", "limit=25"])
        #expect(AuthorizationRequest.viewAllUsers.checks["viewAllUsers"]?.object.resourceType == .user)
    }

    @Test("getAuthenticatedUser is an authenticated GET (api.ts:522-523)")
    func authenticatedUser() {
        expectGolden(
            API.getAuthenticatedUser(),
            method: "GET",
            url: "https://coder.example.com/api/v2/users/me"
        )
    }

    @Test("getOrganizations is an authenticated GET (api.ts:813-818)")
    func organizations() {
        expectGolden(
            API.getOrganizations(),
            method: "GET",
            url: "https://coder.example.com/api/v2/organizations"
        )
    }

    @Test("getExperiments is an authenticated GET (api.ts:1933-1937)")
    func experiments() {
        expectGolden(
            API.getExperiments(),
            method: "GET",
            url: "https://coder.example.com/api/v2/experiments"
        )
    }

    @Test("getEntitlements is an authenticated GET (api.ts:1910-1927)")
    func entitlements() {
        expectGolden(
            API.getEntitlements(),
            method: "GET",
            url: "https://coder.example.com/api/v2/entitlements"
        )
    }

    @Test("getEntitlements reads a 404 as no licence and passes other errors on (api.ts:1914-1926)")
    func entitlementsFallback() async throws {
        let missing = APIClient(baseURL: URL(string: "https://coder.example.com")!, credentials: FixedToken(), transport: FixedStatus(404))
        #expect(try await missing.getEntitlements() == .unlicensed)

        let failing = APIClient(baseURL: URL(string: "https://coder.example.com")!, credentials: FixedToken(), transport: FixedStatus(500))
        await #expect(throws: APIError.self) { try await failing.getEntitlements() }
    }

    @Test("checkAuthorization sends the docs/03 section 5.1 createChat probe (api.ts:566-575)")
    func checkAuthorization() {
        expectGolden(
            API.checkAuthorization(.createChat),
            method: "POST",
            url: "https://coder.example.com/api/v2/authcheck",
            body: #"{"checks":{"createChat":{"object":{"resource_type":"chat","any_org":true,"owner_id":"me"},"action":"create"}}}"#
        )
    }

    @Test("checkAuthorization sends permissions.viewAllLicenses (site/permissions.json:70-73)")
    func viewAllLicenses() {
        expectGolden(
            API.checkAuthorization(.viewAllLicenses),
            method: "POST",
            url: "https://coder.example.com/api/v2/authcheck",
            body: #"{"checks":{"viewAllLicenses":{"object":{"resource_type":"license"},"action":"read"}}}"#
        )
    }

    @Test("checkAuthorization sends the queue's chat update check (ChatPageContent.tsx:398-412)")
    func updateChat() {
        expectGolden(
            API.checkAuthorization(.updateChat(ownerID: "owner-1", organizationID: "org-1")),
            method: "POST",
            url: "https://coder.example.com/api/v2/authcheck",
            body: #"{"checks":{"canUpdateChat":{"object":{"resource_type":"chat","owner_id":"owner-1","organization_id":"org-1"},"action":"update"}}}"#
        )
    }
}

private struct FixedToken: CredentialProvider {
    func accessToken() async throws -> String { "token" }
    func refreshedToken(after failedToken: String) async throws -> String { "token" }
}

private struct FixedStatus: HTTPTransport {
    let status: Int
    init(_ status: Int) { self.status = status }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        (Data(#"{"message":"Route not found."}"#.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
}
