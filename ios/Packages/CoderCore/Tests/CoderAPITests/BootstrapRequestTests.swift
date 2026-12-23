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

    @Test("An HTTPS deployment gets the session cookie under both names, plain HTTP only the plain one")
    func sessionCookies() async throws {
        let secure = APIClient(baseURL: URL(string: "https://coder.example.com")!, credentials: FixedToken())
        let cookies = try await secure.sessionCookies()
        #expect(cookies.map(\.name) == ["coder_session_token", "__Host-coder_session_token"])
        // Browsers refuse a `__Host-` cookie that is not secure, host-only and at "/".
        #expect(cookies.allSatisfy { $0.isSecure && $0.domain == "coder.example.com" && $0.path == "/" })
        #expect(Set(cookies.map(\.value)).count == 1)

        let plain = APIClient(baseURL: URL(string: "http://127.0.0.1:3000")!, credentials: FixedToken())
        #expect(try await plain.sessionCookies().map(\.name) == ["coder_session_token"])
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
