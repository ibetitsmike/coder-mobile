import CoderAPI
import CoderModels
import Foundation
import Network
import Synchronization
import Testing
import WebKit
@testable import SettingsFeature

private struct Token: CredentialProvider {
    func accessToken() async throws -> String { "secret" }
    func refreshedToken(after _: String) async throws -> String { "secret" }
}

/// Answers the connect and the callback request and keeps what it was asked.
private final class Deployment: HTTPTransport {
    let connect: (status: Int, headers: [String: String], body: String)
    let requests = Mutex<[URLRequest]>([])

    init(status: Int = 307, _ headers: [String: String], body: String = "") { connect = (status, headers, body) }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.withLock { $0.append(request) }
        let isConnect = request.url!.path().hasSuffix("/connect")
        let response = HTTPURLResponse(
            url: request.url!, statusCode: isConnect ? connect.status : 200, httpVersion: nil, headerFields: isConnect ? connect.headers : [:]
        )!
        return (Data((isConnect ? connect.body : "").utf8), response)
    }
}

@MainActor
@Suite("An MCP sign-in without the session in the web view", .timeLimit(.minutes(1)))
struct MCPConnectSessionTests {
    nonisolated private static let callback = "/api/experimental/mcp/servers/10000063/oauth2/callback"

    private func location(_ redirect: String = "https://coder.example.com" + callback, state: String = "s") -> String {
        "https://provider.test/authorize?client_id=c&redirect_uri=\(redirect.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!)&state=\(state)"
    }

    private func server() throws -> MCPServerConfig { try MCPConnectionsTests().server("10000063") }

    private func start(_ deployment: Deployment) async throws -> MCPConnectSession {
        let client = APIClient(baseURL: URL(string: "https://10.0.0.1:3000")!, credentials: Token(), transport: deployment)
        return try await .start(server(), organizationID: "o", client: client)
    }

    @Test func theAppSendsConnectAndCallbackItself() async throws {
        let cookies = ["mcp_oauth2_state_10000063=s", "__Host-mcp_oauth2_verifier_10000063=v", "other=x"]
            .map { "\($0); Path=\(Self.callback); Max-Age=600; HttpOnly; Secure; SameSite=Lax" }.joined(separator: ", ")
        let deployment = Deployment(["Location": location(), "Set-Cookie": cookies])
        let session = try await start(deployment)
        #expect(session.url.host() == "provider.test")

        let answer = URL(string: "https://coder.example.com\(Self.callback)?code=a%2Bb&state=s")!
        #expect(session.isCallback(answer))
        try await session.finish(answer)
        let requests = deployment.requests.withLock { $0 }
        #expect(requests.map { $0.url?.absoluteString } == [
            "https://10.0.0.1:3000/api/v2/organizations/o/mcp-servers/10000063/oauth2/connect",
            // The address that the app uses, never the one in the answer.
            "https://10.0.0.1:3000\(Self.callback)?code=a%2Bb&state=s",
        ])
        #expect(requests.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == "Bearer secret" })
        let sent = Set((requests.last?.value(forHTTPHeaderField: "Cookie") ?? "").components(separatedBy: "; "))
        #expect(sent == ["mcp_oauth2_state_10000063=s", "__Host-mcp_oauth2_verifier_10000063=v"])
    }

    @Test(arguments: [
        "http://coder.example.com\(callback)", "https://coder.example.com:8443\(callback)", "https://other.example.com\(callback)",
        "https://coder.example.com/api/v2/mcp/servers/10000063/oauth2/callback", "https://coder.example.com\(callback)/more",
    ])
    func anotherAddressIsNotTheCallback(address: String) async throws {
        let session = try await start(Deployment(["Location": location()]))
        #expect(!session.isCallback(URL(string: address + "?code=c&state=s")!))
        #expect(session.isCallback(URL(string: "https://CODER.example.com:443\(Self.callback)?code=c&state=s")!))
    }

    @Test func aConnectWithoutAWayToTheProviderFails() async throws {
        let body = #"{"message":"MCP server is not enabled."}"#
        await #expect(throws: APIError.http(status: 400, response: APIErrorResponse(message: "MCP server is not enabled."), body: nil)) {
            _ = try await start(Deployment(status: 400, [:], body: body))
        }
        let scheme = location().replacingOccurrences(of: "https://provider.test", with: "javascript://provider.test")
        for headers in [[:], ["Location": scheme], ["Location": location("https://coder.example.com/elsewhere")], ["Location": location(state: "")]] {
            await #expect(throws: APIError.self) { _ = try await start(Deployment(headers)) }
        }
    }

    @Test func theAddressShowsWhereThePageIsFrom() {
        func text(_ url: String) -> String? { MCPPageAddress(URL(string: url)).map { ($0.isSecure ? "lock " : "") + $0.text } }
        #expect(text("https://github.com/login") == "lock github.com")
        #expect(text("https://github.com:8443/login") == "lock github.com:8443")
        #expect(text("http://10.0.0.1:3000/") == "http://10.0.0.1:3000")
        #expect(text("https://gіthub.com/login")?.hasPrefix("lock xn--") == true)
        #expect(text("about:blank") == nil)
    }

    /// The provider's page signs in and sends the browser on to a deployment that must not be asked.
    @Test func theWebViewStopsBeforeTheCallback() async throws {
        let provider = try await PageServer()
        let deployment = try await PageServer()
        defer { provider.stop(); deployment.stop() }
        let callback = "http://127.0.0.1:\(deployment.port)\(Self.callback)"
        provider.answers.withLock {
            $0["/authorize"] = "HTTP/1.1 200 OK\r\nContent-Type: text/html\r\n\r\n<script>location = '/login'</script>"
            $0["/login"] = "HTTP/1.1 302 Found\r\nLocation: \(callback)?code=c&state=s\r\n\r\n"
        }
        let query = location(callback).components(separatedBy: "?")[1]
        let session = try #require(MCPConnectSession(server: server(), url: URL(string: "http://127.0.0.1:\(provider.port)/authorize?\(query)")!) { _ in })
        var pages: [String?] = []
        let (reached, continuation) = AsyncStream<URL>.makeStream()
        let coordinator = MCPConnectCoordinator(session: session, onPage: { pages.append($0?.path()) }, onCallback: { continuation.yield($0) })
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .init(x: 0, y: 0, width: 300, height: 300), configuration: configuration)
        coordinator.open(in: webView)
        var iterator = reached.makeAsyncIterator()
        #expect(await iterator.next()?.absoluteString == "\(callback)?code=c&state=s")
        try await Task.sleep(for: .milliseconds(200))
        #expect(pages == ["/authorize"])
        #expect(deployment.paths.withLock { $0 } == [])
        #expect(provider.paths.withLock { $0 } == ["/authorize", "/login"])
    }
}

/// One answer for each path, as it goes over the wire.
private final class PageServer: Sendable {
    let port: UInt16
    let answers = Mutex<[String: String]>([:])
    let paths = Mutex<[String]>([])
    private let listener: NWListener

    init() async throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        let listener = try NWListener(using: parameters)
        let handler = Mutex<(@Sendable (NWConnection) -> Void)?>(nil)
        listener.newConnectionHandler = { connection in handler.withLock { $0 }?(connection) }
        port = await withCheckedContinuation { continuation in
            listener.stateUpdateHandler = { state in
                guard case .ready = state else { return }
                listener.stateUpdateHandler = nil
                continuation.resume(returning: listener.port?.rawValue ?? 0)
            }
            listener.start(queue: .global())
        }
        self.listener = listener
        handler.withLock {
            $0 = { [weak self] connection in
                connection.start(queue: .global())
                connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, _ in
                    let target = String(decoding: data ?? Data(), as: UTF8.self).split(separator: " ").dropFirst().first ?? ""
                    let path = String(target.prefix { $0 != "?" })
                    guard let self, !path.isEmpty, path != "/favicon.ico" else { return connection.cancel() }
                    self.paths.withLock { $0.append(path) }
                    let answer = self.answers.withLock { $0[path] } ?? "HTTP/1.1 404 Not Found\r\n\r\n"
                    connection.send(content: Data(answer.utf8), contentContext: .finalMessage, completion: .contentProcessed { _ in })
                }
            }
        }
    }

    func stop() { listener.cancel() }
}
