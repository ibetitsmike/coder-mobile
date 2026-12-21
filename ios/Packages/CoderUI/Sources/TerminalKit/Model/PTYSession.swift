import CoderAPI
import CoderModels
import CoderRealtime
import Foundation
import Observation

/// `ConnectionStatus` (`site/src/modules/terminal/types.ts`).
public enum TerminalConnectionStatus: Sendable, Equatable {
    case initializing
    case connected
    case disconnected
    /// The session's process ended; the terminal does not reconnect. `code`
    /// is nil when the agent does not know it.
    case exited(code: Int?)
}

public struct TerminalSize: Sendable, Hashable {
    public var rows: Int
    public var columns: Int

    public init(rows: Int, columns: Int) {
        self.rows = rows
        self.columns = columns
    }

    /// The web's size before the terminal is measured (`WorkspaceTerminal.tsx:442-448`).
    public static let unmeasured = TerminalSize(rows: 24, columns: 80)
}

/// One reconnecting PTY session (docs/08 section 6.1).
public struct TerminalTarget: Sendable, Hashable {
    public var workspaceID: String
    public var agentID: String
    /// A UUID: the same token reattaches to the same session.
    public var reconnectionToken: String
    /// Run when the agent first creates the session, for command apps.
    public var command: String?

    public init(workspaceID: String, agentID: String, reconnectionToken: String, command: String? = nil) {
        self.workspaceID = workspaceID
        self.agentID = agentID
        self.reconnectionToken = reconnectionToken
        self.command = command
    }
}

/// The network side of a terminal.
public struct TerminalService: Sendable {
    /// Runs the reconnecting PTY socket; `outbox` sends on the open connection.
    public var connect: @Sendable (_ target: TerminalTarget, _ sessionID: String, _ size: TerminalSize, _ outbox: SocketOutbox) -> AsyncStream<RealtimeEvent>
    public var reportUsage: @Sendable (_ workspaceID: String, _ agentID: String) async -> Void

    public init(
        connect: @escaping @Sendable (TerminalTarget, String, TerminalSize, SocketOutbox) -> AsyncStream<RealtimeEvent>,
        reportUsage: @escaping @Sendable (String, String) async -> Void
    ) {
        self.connect = connect
        self.reportUsage = reportUsage
    }

    /// `proxyBase` is the chosen workspace proxy's URL, nil for the primary;
    /// it is read before every connect attempt (`PTYRouter`).
    public static func live(
        client: APIClient,
        proxyBase: @escaping @Sendable () -> URL? = { nil },
        onProxyFailure: @escaping @Sendable () -> Void = {}
    ) -> TerminalService {
        TerminalService(
            connect: { target, sessionID, size, outbox in
                let router = PTYRouter(client: client, proxyBase: proxyBase, onProxyFailure: onProxyFailure)
                let request: @Sendable (String?) -> APIRequest<EmptyResponse> = { signedToken in
                    API.workspaceAgentPTY(
                        agentID: target.agentID,
                        reconnect: target.reconnectionToken,
                        clientSessionID: sessionID,
                        command: target.command,
                        height: size.rows,
                        width: size.columns,
                        signedToken: signedToken
                    )
                }
                let events = ReconnectingSocket(
                    client: client,
                    makeHandshake: {
                        try await router.handshake(
                            request(nil), agentID: target.agentID, clientSessionID: sessionID, signed: { request($0) }
                        )
                    },
                    outbox: outbox,
                    stopsOn: { $0.closeCode == PTYSession.exitedCloseCode },
                    backoff: .terminal
                ).events()
                return AsyncStream { continuation in
                    let task = Task {
                        for await event in events {
                            router.observe(event)
                            continuation.yield(event)
                        }
                        continuation.finish()
                    }
                    continuation.onTermination = { _ in task.cancel() }
                }
            },
            reportUsage: { workspaceID, agentID in
                _ = try? await client.send(API.postWorkspaceUsage(
                    workspaceID: workspaceID,
                    request: PostWorkspaceUsageRequest(agentID: agentID, appName: "reconnecting-pty")
                ))
            }
        )
    }
}

extension ReconnectBackoff {
    /// websocket-ts `ExponentialBackoff(1000, 6)` (`WorkspaceTerminal.tsx:310`):
    /// `next()` doubles before it returns, so retries wait 2 s, 4 s and so on
    /// up to 64 s, without jitter.
    public static let terminal = ReconnectBackoff(baseMilliseconds: 2000, factor: 2, maxMilliseconds: 64000, jitter: 0)
}

/// The client session ID: 16 random bytes in hex, one per page visit
/// (`generateConnectionSessionId`, `site/src/utils/random.ts:49-51`).
public enum TerminalSessionID {
    public static func make() -> String {
        var generator = SystemRandomNumberGenerator()
        return (0..<16).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max, using: &generator)) }.joined()
    }
}

/// The PTY protocol of `WorkspaceTerminal.tsx` (docs/08 section 6.2): input
/// and resize go out as binary frames of UTF-8 JSON, output bytes come back
/// raw. Input is dropped while disconnected, where the web disables stdin.
@MainActor
@Observable
public final class PTYSession {
    /// `workspacesdk.ReconnectingPTYExitedCloseCode`: coderd closes with it
    /// when the process exited, the decimal exit code (or nothing) as the
    /// reason (`WorkspaceTerminal.tsx:79-81`).
    public nonisolated static let exitedCloseCode = 4000

    public private(set) var status: TerminalConnectionStatus = .initializing
    /// True once any output arrived, for the panel's pending tab.
    public private(set) var hasOutput = false

    public let target: TerminalTarget
    public let sessionID: String
    /// Receives the raw output bytes.
    @ObservationIgnored public var onOutput: ((Data) -> Void)?
    @ObservationIgnored private var size: TerminalSize?
    @ObservationIgnored private var outbox: SocketOutbox?
    @ObservationIgnored private let service: TerminalService
    @ObservationIgnored private let usageInterval: Duration

    public init(target: TerminalTarget, sessionID: String, service: TerminalService, usageInterval: Duration = .seconds(60)) {
        self.target = target
        self.sessionID = sessionID
        self.service = service
        self.usageInterval = usageInterval
    }

    /// Connects and stays connected, reconnecting with the terminal backoff,
    /// until the calling task is cancelled or the process exits.
    public func run() async {
        if case .exited = status { return }
        let outbox = SocketOutbox()
        self.outbox = outbox
        var usage: Task<Void, Never>?
        defer {
            usage?.cancel()
            self.outbox = nil
        }
        for await event in service.connect(target, sessionID, size ?? .unmeasured, outbox) {
            switch event {
            case .open:
                status = .connected
                // Sent after every open, the reconnects included
                // (`WorkspaceTerminal.tsx:491-509`, `554-571`).
                if let size { send(Resize(size)) }
                if usage == nil { usage = reportUsage() }
            case .frame(let frame):
                hasOutput = true
                onOutput?(frame.data)
            case .closed(let closed):
                status = .exited(code: closed.reason.flatMap { Int($0.trimmingCharacters(in: .whitespaces)) })
                return
            case .disconnected, .unauthorized:
                status = .disconnected
                usage?.cancel()
                usage = nil
            }
        }
    }

    public func send(input: String) {
        guard status == .connected, !input.isEmpty else { return }
        send(Input(data: input))
    }

    /// Records the size for the next connect and sends it when connected.
    /// Non-positive sizes are not sent (`WorkspaceTerminal.tsx:455-468`).
    public func resize(_ next: TerminalSize) {
        guard next.rows > 0, next.columns > 0, next != size else { return }
        size = next
        guard status == .connected else { return }
        send(Resize(next))
    }

    /// The `workspaceUsage` query: once on connect, then every minute while
    /// connected (`site/src/api/queries/workspaces.ts:549-577`).
    private func reportUsage() -> Task<Void, Never> {
        let service = service, target = target, interval = usageInterval
        return Task {
            while !Task.isCancelled {
                await service.reportUsage(target.workspaceID, target.agentID)
                try? await Task.sleep(for: interval)
            }
        }
    }

    private func send(_ payload: some Encodable) {
        guard let data = Self.encode(payload) else { return }
        outbox?.send(frame: .binary(data))
    }

    /// `new TextEncoder().encode(JSON.stringify(payload))`. Keys are sorted,
    /// which is the web's order for both payloads.
    static func encode(_ payload: some Encodable) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try? encoder.encode(payload)
    }

    /// `ReconnectingPTYRequest` (`codersdk/workspacesdk/agentconn.go:246-253`).
    struct Input: Encodable {
        var data: String
    }

    struct Resize: Encodable {
        var height: Int
        var width: Int

        init(_ size: TerminalSize) {
            height = size.rows
            width = size.columns
        }
    }
}
