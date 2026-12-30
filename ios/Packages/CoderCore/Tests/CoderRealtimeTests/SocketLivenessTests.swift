import CoderAPI
import CoderRealtime
import Foundation
import Testing

@Suite("Socket liveness")
struct SocketLivenessTests {
    @Test("anAnsweredPingSaysAlive")
    func anAnsweredPingSaysAlive() async {
        let trigger = ReconnectTrigger()
        let connector = PingConnector(answer: true)
        let socket = makeSocket(connector: connector, trigger: trigger)
        let recorder = EventRecorder()
        let task = observe(socket, into: recorder)
        await waitForEvents(recorder, count: 1)

        let alive = await trigger.isAlive(within: .milliseconds(100))

        #expect(alive)
        await stop(task, connector: connector)
    }

    @Test("aPingWithoutAnAnswerEndsAtTheLimit")
    func aPingWithoutAnAnswerEndsAtTheLimit() async {
        let trigger = ReconnectTrigger()
        let connector = PingConnector(answer: nil)
        let socket = makeSocket(connector: connector, trigger: trigger)
        let recorder = EventRecorder()
        let task = observe(socket, into: recorder)
        await waitForEvents(recorder, count: 1)
        let started = Date()

        let alive = await trigger.isAlive(within: .milliseconds(50))

        #expect(!alive)
        #expect(Date().timeIntervalSince(started) < 2)
        await stop(task, connector: connector)
    }

    @Test("withoutAConnectionNothingIsAlive")
    func withoutAConnectionNothingIsAlive() async {
        let trigger = ReconnectTrigger()
        let connector = PingConnector(answer: true)
        let socket = makeSocket(connector: connector, trigger: trigger)

        #expect(await trigger.isAlive(within: .milliseconds(10)) == false)

        let recorder = EventRecorder()
        let task = observe(socket, into: recorder)
        await waitForEvents(recorder, count: 1)
        connector.close()
        await waitForEvents(recorder, count: 2)

        #expect(await trigger.isAlive(within: .milliseconds(10)) == false)
        await stop(task, connector: connector)
    }

    @Test("aPingThatFails")
    func aPingThatFails() async {
        let trigger = ReconnectTrigger()
        let connector = PingConnector(answer: false)
        let socket = makeSocket(connector: connector, trigger: trigger)
        let recorder = EventRecorder()
        let task = observe(socket, into: recorder)
        await waitForEvents(recorder, count: 1)

        let alive = await trigger.isAlive(within: .milliseconds(100))

        #expect(!alive)
        await stop(task, connector: connector)
    }

    private func makeSocket(connector: PingConnector, trigger: ReconnectTrigger) -> ReconnectingSocket {
        let client = APIClient(
            baseURL: URL(string: "https://coder.example.com")!,
            credentials: StubCredentials(token: "token-1")
        )
        return ReconnectingSocket(
            client: client,
            makeRequest: { API.watchChats() },
            trigger: trigger,
            connector: connector,
            sleep: { _ in try await Task.sleep(for: .seconds(60)) }
        )
    }

    private func observe(_ socket: ReconnectingSocket, into recorder: EventRecorder) -> Task<Void, Never> {
        Task<Void, Never> {
            for await event in socket.events() {
                recorder.append(event)
            }
        }
    }

    private func waitForEvents(_ recorder: EventRecorder, count: Int) async {
        let deadline = Date().addingTimeInterval(2)
        while recorder.events.count < count, Date() < deadline {
            try? await Task.sleep(for: .milliseconds(1))
        }
        #expect(recorder.events.count >= count)
    }

    private func stop(_ task: Task<Void, Never>, connector: PingConnector) async {
        connector.close()
        task.cancel()
        await task.value
    }
}

/// Opens a socket and installs a configurable ping on its outbox.
private final class PingConnector: WebSocketConnecting, @unchecked Sendable {
    private let answer: Bool?
    private let lock = NSLock()
    private var closeHandler: (() -> Void)?

    init(answer: Bool?) {
        self.answer = answer
    }

    func connect(_ request: URLRequest) -> AsyncThrowingStream<SocketSignal, any Error> {
        connect(request, outbox: SocketOutbox())
    }

    func connect(_ request: URLRequest, outbox: SocketOutbox) -> AsyncThrowingStream<SocketSignal, any Error> {
        let answer = self.answer
        outbox.installPing { report in
            if let answer { report(answer) }
        }
        return AsyncThrowingStream { continuation in
            lock.withLock {
                closeHandler = { continuation.finish(throwing: SocketClosed(closeCode: 1000)) }
            }
            continuation.onTermination = { _ in
                self.lock.withLock { self.closeHandler = nil }
            }
            continuation.yield(.open)
        }
    }

    func close() {
        let handler = lock.withLock { closeHandler }
        handler?()
    }
}

private final class EventRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [RealtimeEvent] = []

    func append(_ event: RealtimeEvent) {
        lock.withLock { storage.append(event) }
    }

    var events: [RealtimeEvent] {
        lock.withLock { storage }
    }
}
