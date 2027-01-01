import CoderAPI
import CoderRealtime
import Foundation
import Synchronization
import Testing
@testable import TerminalKit

@MainActor
@Suite("PTY session")
struct PTYSessionTests {
    let target = TerminalTarget(workspaceID: "ws", agentID: "agent", reconnectionToken: "token", command: "htop")

    @Test("Connects with the measured size, sends it after every open and drops input while disconnected")
    func protocolFrames() async {
        let harness = FakePTY()
        let session = PTYSession(target: target, sessionID: "session", service: harness.service, usageInterval: .seconds(3600))
        var output = Data()
        session.onOutput = { output.append($0) }
        session.resize(TerminalSize(rows: 30, columns: 100))
        let task = Task { await session.run() }

        await harness.send(.open)
        #expect(harness.connects == [FakePTY.Connect(target: target, sessionID: "session", size: TerminalSize(rows: 30, columns: 100))])
        #expect(session.status == .connected)
        session.send(input: "ls\r")
        session.resize(TerminalSize(rows: 31, columns: 100))
        session.resize(TerminalSize(rows: 0, columns: 100))
        await harness.send(.frame(.binary(Data("hi\u{1b}[0m".utf8))))
        #expect(output == Data("hi\u{1b}[0m".utf8))
        #expect(session.hasOutput)

        await harness.send(.disconnected(ReconnectSchedule(attempt: 1, delayMilliseconds: 2000, retryingAt: .now)))
        #expect(session.status == .disconnected)
        session.send(input: "lost")
        await harness.send(.open)

        #expect(harness.sentStrings == [
            #"{"height":30,"width":100}"#,
            #"{"data":"ls\r"}"#,
            #"{"height":31,"width":100}"#,
            #"{"height":31,"width":100}"#,
        ])
        #expect(harness.binaryOnly)
        #expect(harness.usageReports == 2)
        task.cancel()
        await task.value
    }

    @Test("Without a measurement the URL uses 24 by 80 and no resize is sent")
    func unmeasured() async {
        let harness = FakePTY()
        let session = PTYSession(target: target, sessionID: "s", service: harness.service, usageInterval: .seconds(3600))
        let task = Task { await session.run() }
        await harness.send(.open)
        #expect(harness.connects.first?.size == TerminalSize(rows: 24, columns: 80))
        #expect(harness.sentStrings.isEmpty)
        session.send(input: "\u{1b}")
        #expect(harness.sentStrings == [#"{"data":"\u001b"}"#])
        task.cancel()
        await task.value
    }

    @Test(
        "A 4000 close ends the session as exited with the reason's exit code and drops input",
        arguments: [("0", 0), ("130", 130), ("", nil), ("signal: killed", nil)] as [(String, Int?)]
    )
    func exited(reason: String, code: Int?) async {
        let harness = FakePTY()
        let session = PTYSession(target: target, sessionID: "s", service: harness.service, usageInterval: .seconds(3600))
        let task = Task { await session.run() }
        await harness.send(.open)

        await harness.close(SocketClosed(closeCode: PTYSession.exitedCloseCode, reason: reason))
        // The stream ended, so the session stops without being cancelled.
        await task.value

        #expect(session.status == .exited(code: code))
        session.send(input: "ls\r")
        #expect(harness.sentStrings.isEmpty)
        #expect(harness.connects.count == 1)
    }

    @Test("The live service stops on the exited close instead of reconnecting", .timeLimit(.minutes(1)))
    func liveStopsOnExit() async {
        let transport = ClosingTransport(code: 4000)
        let client = APIClient(baseURL: URL(string: "https://coder.example.com")!, credentials: FixedToken(), transport: transport)
        let session = PTYSession(target: target, sessionID: "s", service: .live(client: client), usageInterval: .seconds(3600))

        await session.run()

        #expect(session.status == .exited(code: 130))
        #expect(transport.connects == 1)
    }

    @Test("A normal close from an older agent still schedules a reconnect")
    func liveRetriesNormalClose() async {
        let transport = ClosingTransport(code: 1000)
        let client = APIClient(baseURL: URL(string: "https://coder.example.com")!, credentials: FixedToken(), transport: transport)
        let events = TerminalService.live(client: client).connect(target, "s", .unmeasured, SocketOutbox())
        var iterator = events.makeAsyncIterator()
        let first = await iterator.next()
        #expect(first == .open)
        guard case .disconnected(let retry)? = await iterator.next() else {
            Issue.record("A normal close must not be treated as an exit")
            return
        }
        #expect(retry.attempt == 1)
    }

    #if canImport(UIKit)
    @Test("Restart connects a fresh session and emulator under the new token")
    func hostRestart() async {
        let harness = FakePTY()
        let host = TerminalHost(target: target, sessionID: "s", service: harness.service)
        host.attach()
        await harness.send(.open)
        await harness.close(SocketClosed(closeCode: PTYSession.exitedCloseCode, reason: "1"))
        #expect(host.status == .exited(code: 1))
        let generation = host.generation
        host.detach()
        host.refresh()
        host.attach()
        #expect(host.status == .exited(code: 1))
        #expect(host.generation == generation)

        host.restart(reconnectionToken: "token-2")
        await harness.send(.open)

        #expect(harness.connects.map(\.target.reconnectionToken) == ["token", "token-2"])
        #expect(host.target.reconnectionToken == "token-2")
        #expect(host.status == .connected)
        #expect(host.generation == generation + 1)
        host.stop()
    }

    @Test("Escape characters in pasted text show as a sign and cannot end the paste")
    func paste() async throws {
        let harness = FakePTY()
        let host = TerminalHost(target: target, sessionID: "s", service: harness.service)
        host.attach()
        await harness.send(.open)
        let view = host.terminalView
        let delegate = try #require(view.terminalDelegate as? TerminalHost.Delegate)
        let copied = "a\u{1B}[201~\r\nb\u{9B}201~ \u{E9}\u{1F600}"
        let sent = harness.sentStrings.count
        // What SwiftTerm sends for a paste. The clipboard is off limits to a test without an app.
        delegate.paste { view.send(txt: copied) }
        delegate.paste {
            view.send(txt: "\u{1B}[200~")
            view.send(txt: copied)
            view.send(txt: "\u{1B}[201~")
        }
        delegate.paste {}
        view.send(txt: "\u{1B}[A")

        let text = #"{"data":"a\#u{241B}[201~\r\nb\#u{241B}201~ \#u{E9}\#u{1F600}"}"#
        #expect(Array(harness.sentStrings.dropFirst(sent)) == [
            text, ##"{"data":"\u001b[200~"}"##, text, ##"{"data":"\u001b[201~"}"##, ##"{"data":"\u001b[A"}"##,
        ])
        host.stop()
    }

    @Test("A program copies only on screen and after the user allowed it, until a restart")
    func programCopy() {
        let host = TerminalHost(target: target, sessionID: "s", service: FakePTY().service)
        var copied: [String] = []
        var isOnScreen = false
        host.copy = { copied.append($0) }
        host.isOnScreen = { isOnScreen }
        func program(_ text: String) {
            host.terminalView.feed(text: "\u{1B}]52;c;\(Data(text.utf8).base64EncodedString())\u{7}")
        }

        program("hidden")
        #expect(host.copyRequest == nil)
        isOnScreen = true
        program(String(repeating: "a", count: TerminalHost.copyLimit + 1))
        #expect(host.copyRequest == nil)

        program("one")
        #expect(host.copyRequest == "one" && copied.isEmpty)
        host.answerCopy(true)
        program("two")
        #expect(host.copyRequest == nil && copied == ["one", "two"])
        host.refresh()
        program("three")
        #expect(copied == ["one", "two", "three"])

        host.restart(reconnectionToken: "token-2")
        program("four")
        #expect(host.copyRequest == "four")
        host.answerCopy(false)
        program("five")
        #expect(host.copyRequest == nil && copied.count == 3)
        host.stop()
    }

    @Test("A text size applies to the emulator and its session, and to the next one after a relaunch")
    func textSize() async throws {
        let name = "terminal-text-size-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let size = TerminalTextSize(defaults: defaults)
        let harness = FakePTY()
        let host = TerminalHost(target: target, sessionID: "s", service: harness.service, textSize: size)
        host.terminalView.frame = CGRect(x: 0, y: 0, width: 390, height: 600)
        host.terminalView.layoutIfNeeded()
        let columns = host.terminalView.getTerminal().cols
        host.attach()
        await harness.send(.open)

        // What a full-screen program sets.
        host.terminalView.feed(text: "\u{1B}[?1h\u{1B}[?25l\u{1B}[?66h")
        let modes = [1: true, 7: true, 25: false, 45: false, 66: true]
        #expect(host.programModes() == modes)

        size.set(20.4)
        host.applyTextSize()
        #expect(host.programModes() == modes)
        // SwiftTerm reports the new grid on the next turn of the main queue.
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
        #expect(host.terminalView.font.pointSize == 20)
        let terminal = host.terminalView.getTerminal()
        #expect(terminal.cols < columns)
        #expect(harness.sentStrings.last == #"{"height":\#(terminal.rows),"width":\#(terminal.cols)}"#)
        #expect(!harness.sentStrings.contains { $0.contains("$y") })

        // The size waits for the rest of a sequence.
        await harness.send(.frame(.binary(Data("\u{1B}[3".utf8))))
        size.set(24)
        host.applyTextSize()
        #expect(host.terminalView.font.pointSize == 20)
        await harness.send(.frame(.binary(Data("1mred".utf8))))
        #expect(host.terminalView.font.pointSize == 24)
        #expect(terminal.getLine(row: 0)?.translateToString(trimRight: true) == "red")
        size.set(20)
        host.applyTextSize()

        host.refresh()
        #expect(host.terminalView.font.pointSize == 20)
        host.stop()

        #expect(TerminalTextSize(defaults: defaults).points == 20)
        size.set(1)
        #expect(size.points == TerminalTextSize.range.lowerBound)
        size.set(500)
        #expect(size.points == TerminalTextSize.range.upperBound)
    }
    #endif

    @Test("The terminal backoff doubles from 2 s to a 64 s cap without jitter")
    func backoff() {
        let delays = (1...8).map { ReconnectBackoff.terminal.delayMilliseconds(attempt: $0, unitRandom: 0) }
        #expect(delays == [2000, 4000, 8000, 16000, 32000, 64000, 64000, 64000])
    }

    @Test("Session IDs are 32 hex characters")
    func sessionID() {
        let id = TerminalSessionID.make()
        #expect(id.count == 32)
        #expect(id.allSatisfy { $0.isHexDigit })
        #expect(id != TerminalSessionID.make())
    }
}

/// A PTY socket driven by the test. `.open` installs the outbox sender, as
/// the socket connector does.
@MainActor
final class FakePTY {
    struct Connect: Equatable {
        var target: TerminalTarget
        var sessionID: String
        var size: TerminalSize
    }

    private let state = Box()
    private final class Box: Sendable {
        let mutex = Mutex(State())
        func withLock<R>(_ body: (inout State) -> R) -> R { mutex.withLock { body(&$0) } }
    }
    private struct State: Sendable {
        var connects: [Connect] = []
        var outbox: SocketOutbox?
        var continuation: AsyncStream<RealtimeEvent>.Continuation?
        var frames: [SocketFrame] = []
        var usage = 0
    }

    var connects: [Connect] { state.withLock { $0.connects } }
    var usageReports: Int { state.withLock { $0.usage } }
    var binaryOnly: Bool { state.withLock { $0.frames.allSatisfy { if case .binary = $0 { true } else { false } } } }
    var sentStrings: [String] { state.withLock { $0.frames.map { String(decoding: $0.data, as: UTF8.self) } } }

    var service: TerminalService {
        let state = state
        return TerminalService(
            connect: { target, sessionID, size, outbox in
                AsyncStream { continuation in
                    state.withLock {
                        $0.connects.append(Connect(target: target, sessionID: sessionID, size: size))
                        $0.outbox = outbox
                        $0.continuation = continuation
                    }
                }
            },
            reportUsage: { _, _ in state.withLock { $0.usage += 1 } }
        )
    }

    func send(_ event: RealtimeEvent) async {
        for _ in 0..<50 { await Task.yield() }
        let (outbox, continuation) = state.withLock { ($0.outbox, $0.continuation) }
        if event == .open {
            let state = state
            outbox?.install { frame in state.withLock { $0.frames.append(frame) } }
        } else if case .disconnected = event {
            outbox?.install(nil)
        }
        continuation?.yield(event)
        for _ in 0..<200 { await Task.yield() }
    }

    /// The server closed for good: the socket loop yields `.closed` and ends.
    func close(_ closed: SocketClosed) async {
        for _ in 0..<50 { await Task.yield() }
        let (outbox, continuation) = state.withLock { ($0.outbox, $0.continuation) }
        outbox?.install(nil)
        continuation?.yield(.closed(closed))
        continuation?.finish()
        for _ in 0..<200 { await Task.yield() }
    }
}

final class ClosingTransport: HTTPTransport, WebSocketConnecting {
    private let code: Int
    private let count = Mutex(0)

    init(code: Int) { self.code = code }

    var connects: Int { count.withLock { $0 } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        (Data(), HTTPURLResponse(url: request.url!, statusCode: 204, httpVersion: nil, headerFields: nil)!)
    }

    func connect(_ request: URLRequest) -> AsyncThrowingStream<SocketSignal, any Error> {
        count.withLock { $0 += 1 }
        return AsyncThrowingStream { continuation in
            continuation.yield(.open)
            continuation.finish(throwing: SocketClosed(closeCode: self.code, reason: "130"))
        }
    }
}

struct FixedToken: CredentialProvider {
    func accessToken() async throws -> String { "token" }
    func refreshedToken(after failedToken: String) async throws -> String { "token" }
}
