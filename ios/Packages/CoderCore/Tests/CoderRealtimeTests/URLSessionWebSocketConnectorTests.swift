import CoderRealtime
import Foundation
import Network
import Synchronization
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

    @Test("everyPingOfAConnectionIsAnswered")
    func everyPingOfAConnectionIsAnswered() async throws {
        let server = try await ClosingServer.start(closeCode: nil, reason: "")
        defer { server.stop() }
        let request = URLRequest(url: URL(string: "ws://127.0.0.1:\(server.port)/")!)
        let outbox = SocketOutbox()

        try await withThrowingTaskGroup(of: Void.self) { group in
            let stream = URLSessionWebSocketConnector().connect(request, outbox: outbox)
            let opened: SocketSignal = try await withCheckedThrowingContinuation { continuation in
                group.addTask {
                    var isOpen = false
                    do {
                        for try await signal in stream {
                            if signal == .open {
                                isOpen = true
                                continuation.resume(returning: signal)
                            }
                        }
                    } catch {
                        if !isOpen {
                            continuation.resume(throwing: error)
                        }
                    }
                }
            }
            #expect(opened == .open)
            for _ in 0..<3 {
                #expect(await answered(outbox))
            }
            group.cancelAll()
        }
        #expect(await answered(outbox) == false)
    }
    private func answered(_ outbox: SocketOutbox) async -> Bool {
        await withCheckedContinuation { continuation in
            let resumed = Mutex(false)
            let report: @Sendable (Bool) -> Void = { answer in
                let first = resumed.withLock { value in
                    if value { return false }
                    value = true
                    return true
                }
                if first { continuation.resume(returning: answer) }
            }
            Task { report(await outbox.ping()) }
            Task {
                try? await Task.sleep(for: .seconds(3))
                report(false)
            }
        }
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

    static func start(closeCode: UInt16?, reason: String) async throws -> ClosingServer {
        let parameters = NWParameters.tcp
        let webSocketOptions = NWProtocolWebSocket.Options()
        webSocketOptions.autoReplyPing = true
        parameters.defaultProtocolStack.applicationProtocols.insert(webSocketOptions, at: 0)
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        let listener = try NWListener(using: parameters)
        let queue = DispatchQueue(label: "ClosingServer")
        @Sendable func receive(_ connection: NWConnection) {
            connection.receiveMessage { _, _, _, error in
                if error == nil {
                    receive(connection)
                }
            }
        }
        listener.newConnectionHandler = { connection in
            connection.stateUpdateHandler = { state in
                guard case .ready = state else { return }
                if let closeCode {
                    let metadata = NWProtocolWebSocket.Metadata(opcode: .close)
                    metadata.closeCode = .privateCode(closeCode)
                    let context = NWConnection.ContentContext(identifier: "close", metadata: [metadata])
                    connection.send(content: Data(reason.utf8), contentContext: context, isComplete: true, completion: .idempotent)
                } else {
                    receive(connection)
                }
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
