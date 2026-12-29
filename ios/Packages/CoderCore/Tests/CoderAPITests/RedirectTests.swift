@testable import CoderAPI
import Foundation
import Testing

@Suite("Redirects of API requests")
struct RedirectTests {
    private func follow(_ method: String, from: String, to: String, token: Bool = true) async throws -> URLRequest? {
        var request = URLRequest(url: try #require(URL(string: from)))
        request.httpMethod = method
        if token { request.setValue("Bearer secret", forHTTPHeaderField: "Authorization") }
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let task = session.dataTask(with: request)
        let response = try #require(HTTPURLResponse(url: request.url!, statusCode: 307, httpVersion: nil, headerFields: nil))
        return await SameOriginRedirects().urlSession(
            session, task: task, willPerformHTTPRedirection: response, newRequest: URLRequest(url: try #require(URL(string: to)))
        )
    }

    @Test func aReadFollowsWithinTheAPI() async throws {
        let next = try await follow("GET", from: "https://a.test/api/v2/x", to: "https://a.test/api/v2/y")
        #expect(next?.value(forHTTPHeaderField: "Authorization") == "Bearer secret")
    }

    @Test(arguments: ["https://b.test/api/v2/x", "http://a.test/api/v2/x", "https://a.test:8443/api/v2/x", "https://a.test/@jordan/dev/apps/web/"])
    func aReadWithTheTokenDoesNotLeaveTheAPI(target: String) async throws {
        #expect(try await follow("GET", from: "https://a.test/api/v2/x", to: target) == nil)
    }

    @Test func aWriteFollowsNothing() async throws {
        #expect(try await follow("POST", from: "https://a.test/oauth2/tokens", to: "https://a.test/oauth2/tokens2", token: false) == nil)
    }
}
