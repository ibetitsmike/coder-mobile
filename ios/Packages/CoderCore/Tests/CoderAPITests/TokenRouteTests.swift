@testable import CoderAPI
import CoderTestSupport
import Foundation
import Testing

@Suite("Where the session token goes")
struct TokenRouteTests {
    private struct Token: CredentialProvider {
        func accessToken() -> String { "secret" }
        func refreshedToken(after failedToken: String) -> String { "secret" }
    }

    private let server = StubTransport()
    private var client: APIClient {
        APIClient(baseURL: URL(string: "https://coder.example.com")!, credentials: Token(), transport: server)
    }

    @Test("A path outside the API is not sent", arguments: [
        "/@jordan/dev.main/apps/web/x", "/api/v2/chats/../../../@jordan/dev.main/apps/web/x",
        "/api/v2/chats/%2E%2E/x", "/api/v2/chats/..%2F..%2F..%2F@jordan/x", "/icon/docker.svg",
    ])
    func refused(path: String) async {
        let request = APIRequest<Data>(method: .get, path: path, decoding: .data)
        await #expect(throws: APIError.self) { try await client.send(request) }
        await #expect(throws: APIError.self) { try await client.webSocketRequest(request) }
        #expect(server.requests.isEmpty)
    }

    @Test("An identifier stays one segment of the path", arguments: ["a/b", "a?b", "a#b", "a%2Fb", "../x"])
    func oneSegment(id: String) throws {
        let base = URL(string: "https://coder.example.com")!
        for url in [
            API.getChatMessages(chatID: id).urlRequest(baseURL: base).url,
            API.getWorkspaceBuilds(workspaceID: id).urlRequest(baseURL: base).url,
        ] {
            let url = try #require(url)
            #expect(url.query == nil)
            #expect(url.fragment == nil)
            #expect(url.path(percentEncoded: true).split(separator: "/").count == 5)
        }
    }

    @Test("An identifier that is a dot segment is refused")
    func dotSegment() async {
        await #expect(throws: APIError.self) { try await client.send(API.getChat(chatID: "..")) }
        #expect(server.requests.isEmpty)
    }
}
