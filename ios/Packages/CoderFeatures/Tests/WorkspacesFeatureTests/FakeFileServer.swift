import CoderRealtime
import Foundation
import Synchronization
@testable import WorkspacesFeature

/// A script server driven by the test. `fields` includes the request ID.
final class FakeFileServer: Sendable {
    typealias Responder = @Sendable (String, [String]) -> [String]

    private struct Connection: Sendable {
        let id: UUID
        let outbox: SocketOutbox
        let continuation: AsyncStream<RealtimeEvent>.Continuation
    }

    private struct HeldAnswer: Sendable {
        let connectionID: UUID
        let lines: [String]
    }

    private struct State: Sendable {
        var connections: [Connection] = []
        var frames: [SocketFrame] = []
        var sent: [String] = []
        var commands: [String] = []
        var agentIDs: [String] = []
        var holdAnswers = false
        var held: [HeldAnswer] = []
    }

    private let state: Mutex<State>
    private let nonce: String
    private let responder: Mutex<Responder>

    init(nonce: String, responder: @escaping Responder) {
        self.nonce = nonce
        self.responder = Mutex(responder)
        state = Mutex(State())
    }

    var connector: FileConnector {
        FileConnector(connect: { agentID, command, outbox in
            AsyncStream { continuation in
                let id = UUID()
                self.state.withLock { state in
                    state.connections.append(Connection(id: id, outbox: outbox, continuation: continuation))
                    state.commands.append(command)
                    state.agentIDs.append(agentID)
                }
            }
        })
    }

    var connectionCount: Int { state.withLock { $0.connections.count } }
    var commands: [String] { state.withLock { $0.commands } }
    var agentIDs: [String] { state.withLock { $0.agentIDs } }
    var sent: [String] { state.withLock { $0.sent } }
    var binaryOnly: Bool {
        state.withLock { state in
            state.frames.allSatisfy { if case .binary = $0 { true } else { false } }
        }
    }

    func setResponder(_ responder: @escaping Responder) {
        self.responder.withLock { $0 = responder }
    }

    func clearSent() {
        state.withLock { state in
            state.frames.removeAll()
            state.sent.removeAll()
        }
    }

    func open() {
        guard let connection = state.withLock({ $0.connections.last }) else { return }
        let id = connection.id
        connection.outbox.install { [self] frame in record(frame, connectionID: id) }
        connection.continuation.yield(.open)
    }

    func send(_ text: String) {
        send(Data(text.utf8))
    }

    func send(_ data: Data) {
        guard let connection = state.withLock({ $0.connections.last }) else { return }
        connection.continuation.yield(.frame(.binary(data)))
    }

    func holdAnswers() {
        state.withLock { $0.holdAnswers = true }
    }

    func releaseAnswers() {
        let held = state.withLock { state -> [HeldAnswer] in
            state.holdAnswers = false
            defer { state.held.removeAll() }
            return state.held
        }
        for answer in held { yieldLines(answer.lines, connectionID: answer.connectionID) }
    }

    func cut() {
        finish(SocketClosed(httpStatus: 502))
    }

    func close(code: Int) {
        finish(SocketClosed(closeCode: code))
    }

    func close(httpStatus: Int) {
        finish(SocketClosed(httpStatus: httpStatus))
    }

    func wait(for condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(10)
        while ContinuousClock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(1))
        }
        return condition()
    }

    func waitForConnection() async -> Bool {
        await wait { connectionCount > 0 }
    }

    func waitForSent(_ count: Int) async -> Bool {
        await wait { sent.count >= count }
    }

    func settle() async {
        for _ in 0..<50 { await Task.yield() }
    }

    private func record(_ frame: SocketFrame, connectionID: UUID) {
        state.withLock { $0.frames.append(frame) }
        guard case .binary(let data) = frame else { return }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: String] else { return }
        guard let text = object["data"] else { return }
        state.withLock { $0.sent.append(text) }
        guard text.hasSuffix("\n") else { return }
        let fields = text.dropLast().split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        guard fields.count >= 3, fields[0].hasPrefix("\(nonce)-") else { return }
        let responder = self.responder.withLock { $0 }
        let lines = responder(fields[1], fields)
        let held = state.withLock { state -> Bool in
            if state.holdAnswers {
                state.held.append(HeldAnswer(connectionID: connectionID, lines: lines))
                return true
            }
            return false
        }
        if !held { yieldLines(lines, connectionID: connectionID) }
    }

    private func yieldLines(_ lines: [String], connectionID: UUID) {
        for line in lines {
            let text = line.hasSuffix("\n") ? line : line + "\n"
            yield(.frame(.binary(Data(text.utf8))), connectionID: connectionID)
        }
    }

    private func yield(_ event: RealtimeEvent, connectionID: UUID) {
        let continuation = state.withLock { state in
            state.connections.first { $0.id == connectionID }?.continuation
        }
        continuation?.yield(event)
    }

    private func finish(_ closed: SocketClosed) {
        guard let connection = state.withLock({ $0.connections.last }) else { return }
        connection.outbox.install(nil)
        connection.continuation.yield(.closed(closed))
        connection.continuation.finish()
    }
}
