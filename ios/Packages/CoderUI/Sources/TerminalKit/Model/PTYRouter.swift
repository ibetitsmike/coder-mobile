import CoderAPI
import CoderModels
import CoderRealtime
import Foundation
import Synchronization

/// Picks the host of each PTY connect attempt: the chosen workspace proxy,
/// with a signed token from the primary (`site/src/utils/terminal.ts:36-51`),
/// or the primary itself.
///
/// The primary is used when no proxy is chosen or the regions are still
/// loading, when the token request fails or takes over `tokenTimeout`, and
/// after two proxy handshakes in a row failed, until a socket opens again.
/// The reconnect token stays the same, so the agent's session reattaches
/// whichever way the socket goes.
public final class PTYRouter: Sendable {
    public typealias IssueToken = @Sendable (IssueReconnectingPTYSignedTokenRequest, _ clientSessionID: String) async throws -> String

    private struct State {
        var lastAttemptViaProxy = false
        var openedSinceAttempt = false
        var failedProxyHandshakes = 0
    }

    static let failuresBeforePrimary = 2

    private let client: APIClient
    private let proxyBase: @Sendable () -> URL?
    private let issueToken: IssueToken
    private let onProxyFailure: @Sendable () -> Void
    private let tokenTimeout: Duration
    private let state = Mutex(State())

    public init(
        client: APIClient,
        proxyBase: @escaping @Sendable () -> URL?,
        issueToken: IssueToken? = nil,
        onProxyFailure: @escaping @Sendable () -> Void = {},
        tokenTimeout: Duration = .seconds(10)
    ) {
        self.client = client
        self.proxyBase = proxyBase
        self.issueToken = issueToken ?? { request, sessionID in
            try await client.send(API.issueReconnectingPTYSignedToken(request, clientSessionID: sessionID)).signedToken
        }
        self.onProxyFailure = onProxyFailure
        self.tokenTimeout = tokenTimeout
    }

    /// The handshake for the next attempt of `request`'s socket.
    public func handshake(
        _ request: APIRequest<EmptyResponse>,
        agentID: String,
        clientSessionID: String,
        signed: @Sendable (String) -> APIRequest<EmptyResponse>
    ) async throws -> ReconnectingSocket.Handshake {
        let base = state.withLock { state -> URL? in
            state.openedSinceAttempt = false
            let base = state.failedProxyHandshakes >= Self.failuresBeforePrimary ? nil : proxyBase()
            state.lastAttemptViaProxy = base != nil
            return base
        }
        if let base, let token = await token(for: base, request: request, agentID: agentID, clientSessionID: clientSessionID) {
            return (client.foreignWebSocketRequest(signed(token), baseURL: base), nil)
        }
        state.withLock { $0.lastAttemptViaProxy = false }
        return try await client.webSocketRequest(request)
    }

    /// Follows the socket's events to count failed proxy handshakes.
    public func observe(_ event: RealtimeEvent) {
        let failed = state.withLock { state -> Bool in
            switch event {
            case .open:
                state.openedSinceAttempt = true
                state.failedProxyHandshakes = 0
                return false
            case .disconnected, .closed:
                guard state.lastAttemptViaProxy, !state.openedSinceAttempt else { return false }
                state.failedProxyHandshakes += 1
                return true
            default:
                return false
            }
        }
        if failed { onProxyFailure() }
    }

    private func token(
        for base: URL,
        request: APIRequest<EmptyResponse>,
        agentID: String,
        clientSessionID: String
    ) async -> String? {
        guard let url = client.foreignWebSocketRequest(request, baseURL: base).url?.absoluteString else { return nil }
        let body = IssueReconnectingPTYSignedTokenRequest(url: url, agentID: agentID)
        let issueToken = issueToken
        let timeout = tokenTimeout
        return await withTaskGroup(of: String?.self) { group in
            group.addTask { try? await issueToken(body, clientSessionID) }
            group.addTask {
                try? await Task.sleep(for: timeout)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }
}
