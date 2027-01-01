import CoderAPI
import CoderRealtime
import Foundation
import TerminalKit

public struct FileConnector: Sendable {
    var connect: @Sendable (_ agentID: String, _ command: String, _ outbox: SocketOutbox) -> AsyncStream<RealtimeEvent>
#if DEBUG
    public init(connect: @escaping @Sendable (_ agentID: String, _ command: String, _ outbox: SocketOutbox) -> AsyncStream<RealtimeEvent>) {
        self.connect = connect
    }
#endif

    public static func live(
        client: APIClient,
        proxyBase: @escaping @Sendable () -> URL?,
        onProxyFailure: @escaping @Sendable () -> Void
    ) -> FileConnector {
        let router = PTYRouter(client: client, proxyBase: proxyBase, onProxyFailure: onProxyFailure)
        let sessionID = TerminalSessionID.make()
        return FileConnector(connect: { agentID, command, outbox in
            let reconnect = UUID().uuidString.lowercased()
            let request: @Sendable (String?) -> APIRequest<EmptyResponse> = { signedToken in
                API.workspaceAgentPTY(
                    agentID: agentID,
                    reconnect: reconnect,
                    clientSessionID: sessionID,
                    command: command,
                    height: 24,
                    width: 80,
                    backendType: "buffered",
                    signedToken: signedToken
                )
            }
            return ReconnectingSocket(
                client: client,
                makeHandshake: {
                    try await router.handshake(
                        request(nil), agentID: agentID, clientSessionID: sessionID, signed: { request($0) }
                    )
                },
                outbox: outbox,
                // Reconnecting would replay output from the earlier shell.
                stopsOn: { $0.httpStatus != 401 },
                backoff: .terminal
            ).events().observed { router.observe($0) }
        })
    }
}
