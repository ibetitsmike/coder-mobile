import CoderAPI
import CoderModels
import CoderRealtime
import Foundation
import Synchronization
import Testing
@testable import TerminalKit

@MainActor
@Suite("PTY through a workspace proxy")
struct PTYProxyTests {
    nonisolated static let primary = URL(string: "https://coder.example.com")!
    nonisolated static let sydney = URL(string: "https://sydney.proxy.example.com")!
    nonisolated static let paris = URL(string: "https://paris.proxy.example.com")!

    let deployment = ProxyDeployment()
    let proxy = LockedValue<URL?>(PTYProxyTests.sydney)
    let failures = LockedValue(0)

    private func router(tokenTimeout: Duration = .seconds(10)) -> PTYRouter {
        let client = APIClient(baseURL: Self.primary, credentials: FixedToken(), transport: deployment)
        return PTYRouter(
            client: client,
            proxyBase: { [proxy] in proxy.withLock { $0 } },
            onProxyFailure: { [failures] in failures.withLock { $0 += 1 } },
            tokenTimeout: tokenTimeout
        )
    }

    private nonisolated static func pty(_ signedToken: String?) -> APIRequest<EmptyResponse> {
        API.workspaceAgentPTY(
            agentID: "agent", reconnect: "reconnect-token", clientSessionID: "session", command: nil, height: 24, width: 80,
            signedToken: signedToken
        )
    }

    private func handshake(_ router: PTYRouter) async throws -> URLRequest {
        try await router.handshake(Self.pty(nil), agentID: "agent", clientSessionID: "session", signed: { Self.pty($0) }).request
    }

    private func query(_ request: URLRequest, _ name: String) -> String? {
        request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems?.first { $0.name == name }?.value
    }

    @Test func proxyAttemptUsesSignedToken() async throws {
        let request = try await handshake(router())

        #expect(request.url?.scheme == "wss")
        #expect(request.url?.host() == "sydney.proxy.example.com")
        #expect(request.url?.path() == "/api/v2/workspaceagents/agent/pty")
        #expect(query(request, "coder_signed_app_token_23db1dde") == "signed-1")
        #expect(query(request, "reconnect") == "reconnect-token")
        let token = try #require(deployment.httpRequests.first)
        #expect(token.httpMethod == "POST")
        #expect(token.value(forHTTPHeaderField: "baggage") == "client_session_id=session")
        let body = try JSONDecoder().decode([String: String].self, from: try #require(token.httpBody))
        #expect(body["agentID"] == "agent")
        #expect(body["url"]?.hasPrefix("wss://sydney.proxy.example.com/api/v2/workspaceagents/agent/pty?reconnect=reconnect-token") == true)
    }

    @Test func proxyHandshakeCarriesNoCredential() async throws {
        let request = try await handshake(router())

        #expect(request.url?.host() == "sydney.proxy.example.com")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(request.value(forHTTPHeaderField: "Coder-Session-Token") == nil)
        #expect(request.value(forHTTPHeaderField: "Cookie") == nil)
        #expect(!request.httpShouldHandleCookies)
        #expect(query(request, "coder_session_token") == nil)
    }

    @Test func signedTokenRequestGoesOnlyToPrimary() async throws {
        let router = router()
        _ = try await handshake(router)
        _ = try await handshake(router)

        #expect(deployment.httpRequests.count == 2)
        #expect(deployment.httpRequests.allSatisfy {
            $0.url?.host() == "coder.example.com" && $0.url?.path() == "/api/v2/applications/reconnecting-pty-signed-token"
        })
        #expect(deployment.httpRequests.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == "Bearer token" })
    }

    @Test func tokenRequestRunsOffMainActor() async throws {
        _ = try await handshake(router())
        #expect(deployment.httpOnMainThread == [false])
    }

    @Test func primaryAttemptHasNoToken() async throws {
        proxy.withLock { $0 = nil }
        let request = try await handshake(router())

        #expect(request.url?.host() == "coder.example.com")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer token")
        #expect(query(request, "coder_signed_app_token_23db1dde") == nil)
        #expect(deployment.httpRequests.isEmpty)
    }

    @Test func tokenFailureUsesPrimaryForThatAttempt() async throws {
        let router = router()
        deployment.tokenStatus.withLock { $0 = 403 }
        #expect(try await handshake(router).url?.host() == "coder.example.com")
        deployment.tokenStatus.withLock { $0 = 200 }
        #expect(try await handshake(router).url?.host() == "sydney.proxy.example.com")
    }

    @Test func slowTokenUsesPrimary() async throws {
        deployment.tokenDelay.withLock { $0 = .seconds(30) }
        let started = ContinuousClock.now
        let request = try await handshake(router(tokenTimeout: .milliseconds(200)))

        #expect(request.url?.host() == "coder.example.com")
        #expect(ContinuousClock.now - started < .seconds(10))
    }

    @Test func twoFailedProxyHandshakesFallBackToPrimary() async throws {
        let router = router()
        let dropped = RealtimeEvent.disconnected(ReconnectSchedule(attempt: 1, delayMilliseconds: 2000, retryingAt: .now))

        #expect(try await handshake(router).url?.host() == "sydney.proxy.example.com")
        router.observe(dropped)
        #expect(try await handshake(router).url?.host() == "sydney.proxy.example.com")
        router.observe(dropped)
        #expect(failures.withLock { $0 } == 2)

        let fallback = try await handshake(router)
        #expect(fallback.url?.host() == "coder.example.com")
        #expect(query(fallback, "reconnect") == "reconnect-token")
        router.observe(dropped)
        #expect(failures.withLock { $0 } == 2)

        // Once a socket opens, the next drop tries the proxy again.
        _ = try await handshake(router)
        router.observe(.open)
        router.observe(dropped)
        #expect(try await handshake(router).url?.host() == "sydney.proxy.example.com")
    }

    @Test func closedProxyHandshakesFallBackToPrimary() async throws {
        let router = router()
        let closed = RealtimeEvent.closed(SocketClosed(httpStatus: 502))

        #expect(try await handshake(router).url?.host() == "sydney.proxy.example.com")
        router.observe(closed)
        #expect(try await handshake(router).url?.host() == "sydney.proxy.example.com")
        router.observe(closed)
        #expect(failures.withLock { $0 } == 2)
        #expect(try await handshake(router).url?.host() == "coder.example.com")
    }

    @Test func openSocketResetsTheFailureCount() async throws {
        let router = router()
        let dropped = RealtimeEvent.disconnected(ReconnectSchedule(attempt: 1, delayMilliseconds: 2000, retryingAt: .now))
        _ = try await handshake(router)
        router.observe(dropped)
        _ = try await handshake(router)
        router.observe(.open)
        router.observe(dropped)
        #expect(failures.withLock { $0 } == 1)
        #expect(try await handshake(router).url?.host() == "sydney.proxy.example.com")
    }

    @Test func reconnectAfterRegionChangeUsesNewRegion() async throws {
        let router = router()
        let request = try await handshake(router)
        router.observe(.open)
        proxy.withLock { $0 = Self.paris }
        router.observe(.disconnected(ReconnectSchedule(attempt: 1, delayMilliseconds: 2000, retryingAt: .now)))

        let next = try await handshake(router)
        #expect(next.url?.host() == "paris.proxy.example.com")
        #expect(query(next, "reconnect") == query(request, "reconnect"))
    }

    @Test func liveTerminalConnectsThroughTheProxy() async throws {
        let client = APIClient(baseURL: Self.primary, credentials: FixedToken(), transport: deployment)
        let target = TerminalTarget(workspaceID: "ws", agentID: "agent", reconnectionToken: "reconnect-token")
        let service = TerminalService.live(client: client, proxyBase: { Self.sydney })
        let session = PTYSession(target: target, sessionID: "session", service: service, usageInterval: .seconds(3600))

        await session.run()

        #expect(session.status == .exited(code: 130))
        let socket = try #require(deployment.socketRequests.first)
        #expect(socket.url?.host() == "sydney.proxy.example.com")
        #expect(socket.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(query(socket, "coder_signed_app_token_23db1dde") == "signed-1")
    }
}

/// A primary that issues signed tokens and a socket that opens, then ends
/// as coderd does when the process exited with 130.
final class ProxyDeployment: HTTPTransport, WebSocketConnecting {
    private struct Recorded {
        var http: [URLRequest] = []
        var httpOnMainThread: [Bool] = []
        var sockets: [URLRequest] = []
    }

    private let recorded = Mutex(Recorded())
    let tokenStatus = LockedValue(200)
    let tokenDelay = LockedValue<Duration?>(nil)

    var httpRequests: [URLRequest] { recorded.withLock { $0.http.filter { $0.url?.path().hasSuffix("signed-token") == true } } }
    var httpOnMainThread: [Bool] { recorded.withLock { $0.httpOnMainThread } }
    var socketRequests: [URLRequest] { recorded.withLock { $0.sockets } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let isTokenRequest = request.url?.path().hasSuffix("signed-token") == true
        let count = recorded.withLock { state -> Int in
            state.http.append(request)
            if isTokenRequest { state.httpOnMainThread.append(Thread.isMainThread) }
            return state.http.filter { $0.url?.path().hasSuffix("signed-token") == true }.count
        }
        guard isTokenRequest else {
            return (Data(), HTTPURLResponse(url: request.url!, statusCode: 204, httpVersion: nil, headerFields: nil)!)
        }
        if let delay = tokenDelay.withLock({ $0 }) { try await Task.sleep(for: delay) }
        let status = tokenStatus.withLock { $0 }
        let body = status == 200 ? Data(#"{"signed_token":"signed-\#(count)"}"#.utf8) : Data(#"{"message":"Forbidden"}"#.utf8)
        return (body, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!)
    }

    func connect(_ request: URLRequest) -> AsyncThrowingStream<SocketSignal, any Error> {
        recorded.withLock { $0.sockets.append(request) }
        return AsyncThrowingStream { continuation in
            continuation.yield(.open)
            continuation.finish(throwing: SocketClosed(closeCode: PTYSession.exitedCloseCode, reason: "130"))
        }
    }
}
