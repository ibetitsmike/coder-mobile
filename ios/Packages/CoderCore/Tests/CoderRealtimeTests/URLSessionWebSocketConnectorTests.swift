import CoderRealtime
import Foundation
import Network
import Testing

@Suite("URLSessionWebSocketConnector on a loopback socket")
struct URLSessionWebSocketConnectorTests {
    /// A PTY whose process exited: coderd closes with 4000 and the exit
    /// code, or nothing, as the reason (`WorkspaceTerminal.tsx:79-81`).
    @Test("A server close carries its code and reason", arguments: ["130", ""])
    func serverCloseReason(reason: String) async throws {
        let server = try await ClosingServer.start(closeCode: 4000, reason: reason)
        defer { server.stop() }
        let request = URLRequest(url: URL(string: "ws://127.0.0.1:\(server.port)/")!)

        var signals: [SocketSignal] = []
        var closed: SocketClosed?
        do {
            for try await signal in URLSessionWebSocketConnector().connect(request) {
                signals.append(signal)
            }
        } catch let error as SocketClosed {
            closed = error
        }

        #expect(signals == [.open])
        #expect(closed == SocketClosed(closeCode: 4000, reason: reason))
    }
}

/// Accepts WebSocket connections and closes each one with a fixed code and reason.
private final class ClosingServer: Sendable {
    let port: UInt16
    private let listener: NWListener

    private init(listener: NWListener, port: UInt16) {
        self.listener = listener
        self.port = port
    }

    static func start(closeCode: UInt16, reason: String) async throws -> ClosingServer {
        let parameters = NWParameters.tcp
        parameters.defaultProtocolStack.applicationProtocols.insert(NWProtocolWebSocket.Options(), at: 0)
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        let listener = try NWListener(using: parameters)
        let queue = DispatchQueue(label: "ClosingServer")
        listener.newConnectionHandler = { connection in
            connection.stateUpdateHandler = { state in
                guard case .ready = state else { return }
                let metadata = NWProtocolWebSocket.Metadata(opcode: .close)
                metadata.closeCode = .privateCode(closeCode)
                let context = NWConnection.ContentContext(identifier: "close", metadata: [metadata])
                connection.send(content: Data(reason.utf8), contentContext: context, isComplete: true, completion: .idempotent)
            }
            connection.start(queue: queue)
        }
        let port: UInt16 = try await withCheckedThrowingContinuation { continuation in
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    listener.stateUpdateHandler = nil
                    continuation.resume(returning: listener.port?.rawValue ?? 0)
                case .failed(let error):
                    listener.stateUpdateHandler = nil
                    continuation.resume(throwing: error)
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
        return ClosingServer(listener: listener, port: port)
    }

    func stop() {
        listener.cancel()
    }
}
