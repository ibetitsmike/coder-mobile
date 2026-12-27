import CoderAPI
import CoderRealtime
import Foundation
import Testing

@Suite("ReconnectingSocket (reconnectingWebSocket.ts:208-294, docs/05 section 6.1 and note 10)")
struct ReconnectingSocketTests {
    private func makeHarness(
        credentials: StubCredentials,
        connector: ScriptedConnector
    ) -> (ReconnectingSocket, RecordedSleeps) {
        let client = APIClient(baseURL: URL(string: "https://coder.example.com")!, credentials: credentials)
        let sleeps = RecordedSleeps()
        let socket = ReconnectingSocket(
            client: client,
            request: API.watchChats(),
            connector: connector,
            sleep: sleeps.sleep,
            now: { fixedNow },
            unitRandom: { 0.5 }
        )
        return (socket, sleeps)
    }

    @Test("Handshake: wss URL, bearer auth in the header, no coder_session_token query item")
    func handshakeRequest() async throws {
        let credentials = StubCredentials(token: "token-1")
        let connector = ScriptedConnector([.reject(status: 500)])
        let (socket, _) = makeHarness(credentials: credentials, connector: connector)

        _ = await collect(socket.events(), limit: 1)

        let request = try #require(connector.requests.first)
        #expect(request.url?.absoluteString == "wss://coder.example.com/api/v2/chats/watch")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer token-1")
        let items = request.url.map { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems } ?? nil
        #expect(items?.contains { $0.name == "coder_session_token" } != true)
    }

    @Test("An http base URL gives a ws scheme")
    func httpScheme() async {
        let client = APIClient(baseURL: URL(string: "http://coder.example.com")!, credentials: StubCredentials(token: "token-1"))
        let connector = ScriptedConnector([.reject(status: 500)])
        let socket = ReconnectingSocket(
            client: client,
            request: API.watchChats(),
            connector: connector,
            sleep: { _ in },
            now: { fixedNow },
            unitRandom: { 0.5 }
        )

        _ = await collect(socket.events(), limit: 1)

        #expect(connector.requests.first?.url?.absoluteString == "ws://coder.example.com/api/v2/chats/watch")
    }

    @Test("Open, two frames, close: open, frames, then disconnected with attempt 1 and delay 1000")
    func openFramesClose() async {
        let credentials = StubCredentials(token: "token-1")
        let connector = ScriptedConnector([
            .openThenFrames(["one", "two"], thenClose: SocketClosed(closeCode: 1000)),
        ])
        let (socket, sleeps) = makeHarness(credentials: credentials, connector: connector)

        let events = await collect(socket.events(), limit: 4, requiredSleeps: 1, recorder: sleeps)

        #expect(events == [
            .open,
            .frame(.text("one")),
            .frame(.text("two")),
            .disconnected(ReconnectSchedule(attempt: 1, delayMilliseconds: 1000, retryingAt: fixedNow.addingTimeInterval(1))),
        ])
        #expect(sleeps.values == [.milliseconds(1000)])
    }

    @Test("Two rejects then open, then a close after the open resets the counter to attempt 1")
    func attemptCounterResetsOnOpen() async {
        let credentials = StubCredentials(token: "token-1")
        let connector = ScriptedConnector([
            .reject(status: 500),
            .reject(status: 500),
            .openThenFrames([], thenClose: SocketClosed(closeCode: 1000)),
            .openThenFrames(["after-open"], thenClose: SocketClosed(closeCode: 1000)),
        ])
        let (socket, sleeps) = makeHarness(credentials: credentials, connector: connector)

        let events = await collect(socket.events(), limit: 6, requiredSleeps: 4, recorder: sleeps)

        #expect(events == [
            .disconnected(ReconnectSchedule(attempt: 1, delayMilliseconds: 1000, retryingAt: fixedNow.addingTimeInterval(1))),
            .disconnected(ReconnectSchedule(attempt: 2, delayMilliseconds: 2000, retryingAt: fixedNow.addingTimeInterval(2))),
            .open,
            .disconnected(ReconnectSchedule(attempt: 1, delayMilliseconds: 1000, retryingAt: fixedNow.addingTimeInterval(1))),
            .open,
            .frame(.text("after-open")),
        ])
        #expect(sleeps.values == [.milliseconds(1000), .milliseconds(2000), .milliseconds(1000), .milliseconds(1000)])
    }

    @Test("A 401 reject triggers exactly one refresh and the next handshake uses the refreshed token")
    func refreshOn401() async throws {
        let credentials = StubCredentials(token: "token-1")
        let connector = ScriptedConnector([
            .reject(status: 401),
            .openThenFrames([], thenClose: SocketClosed(closeCode: 1000)),
        ])
        let (socket, sleeps) = makeHarness(credentials: credentials, connector: connector)

        let events = await collect(socket.events(), limit: 2)

        #expect(await credentials.refreshCount == 1)
        #expect(await credentials.currentToken == "token-refreshed-1")
        let first = try #require(connector.requests.first)
        let second = try #require(connector.requests.dropFirst().first)
        #expect(first.value(forHTTPHeaderField: "Authorization") == "Bearer token-1")
        #expect(second.value(forHTTPHeaderField: "Authorization") == "Bearer token-refreshed-1")
        #expect(events == [
            .disconnected(ReconnectSchedule(attempt: 1, delayMilliseconds: 1000, retryingAt: fixedNow.addingTimeInterval(1))),
            .open,
        ])
        #expect(sleeps.values.first == .milliseconds(1000))
    }

    @Test("A close stopsOn accepts yields closed and finishes; one it rejects still reconnects")
    func stopsOnFinalClose() async {
        let client = APIClient(baseURL: URL(string: "https://coder.example.com")!, credentials: StubCredentials(token: "token-1"))
        let exited = SocketClosed(closeCode: 4000, reason: "130")
        let connector = ScriptedConnector([
            .openThenFrames([], thenClose: SocketClosed(closeCode: 1000)),
            .openThenFrames(["bye"], thenClose: exited),
        ])
        let sleeps = RecordedSleeps()
        let socket = ReconnectingSocket(
            client: client,
            makeRequest: { API.watchChats() },
            stopsOn: { $0.closeCode == 4000 },
            connector: connector,
            sleep: sleeps.sleep,
            now: { fixedNow },
            unitRandom: { 0.5 }
        )

        // The loop finishes on its own here, so a full unbounded iteration is safe.
        var events: [RealtimeEvent] = []
        for await event in socket.events() {
            events.append(event)
        }

        #expect(events == [
            .open,
            .disconnected(ReconnectSchedule(attempt: 1, delayMilliseconds: 1000, retryingAt: fixedNow.addingTimeInterval(1))),
            .open,
            .frame(.text("bye")),
            .closed(exited),
        ])
        #expect(sleeps.values == [.milliseconds(1000)])
        #expect(connector.requests.count == 2)
    }

    @Test("Unreachable only when a connect gets no answer")
    func unreachableOnlyWithoutAnAnswer() async {
        let credentials = StubCredentials(token: "token-1")
        let connector = ScriptedConnector([
            .reject(status: nil),
            .reject(status: 502),
            .openThenFrames([], thenClose: SocketClosed(closeCode: 1000)),
        ])
        let (socket, sleeps) = makeHarness(credentials: credentials, connector: connector)

        let events = await collect(socket.events(), limit: 4, requiredSleeps: 3, recorder: sleeps)

        #expect(events == [
            .disconnected(ReconnectSchedule(attempt: 1, delayMilliseconds: 1000, retryingAt: fixedNow.addingTimeInterval(1), isUnreachable: true)),
            .disconnected(ReconnectSchedule(attempt: 2, delayMilliseconds: 2000, retryingAt: fixedNow.addingTimeInterval(2), isUnreachable: false)),
            .open,
            .disconnected(ReconnectSchedule(attempt: 1, delayMilliseconds: 1000, retryingAt: fixedNow.addingTimeInterval(1), isUnreachable: false)),
        ])
    }

    @Test("A 401 with a failing refresh yields unauthorized and the stream finishes")
    func unauthorizedWhenRefreshFails() async {
        let credentials = StubCredentials(token: "token-1", refreshShouldFail: true)
        let connector = ScriptedConnector([.reject(status: 401)])
        let (socket, sleeps) = makeHarness(credentials: credentials, connector: connector)

        // The loop finishes on its own here, so a full unbounded iteration is safe.
        var events: [RealtimeEvent] = []
        for await event in socket.events() {
            events.append(event)
        }

        #expect(events == [.unauthorized])
        #expect(await credentials.refreshCount == 1)
        #expect(sleeps.values.isEmpty)
    }
}