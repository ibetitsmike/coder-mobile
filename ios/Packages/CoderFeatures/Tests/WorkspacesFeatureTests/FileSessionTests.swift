import CoderTestSupport
import Foundation
import Synchronization
import Testing
@testable import WorkspacesFeature

@Suite("File sessions")
struct FileSessionTests {
    private let nonce = "0123456789abcdef"
    private let load = "0123456789abcdef load"
    private let ready = "0123456789abcdef ready L3Jvb3Q= L3dvcmsvYXBw ZmFsc2U="

    private struct FixtureCase: Sendable {
        let name: String
        let request: String
        let answer: [String]
        let end: String
        let detail: String
    }

    private func makeServer() -> FakeFileServer {
        FakeFileServer(nonce: nonce, responder: { _, _ in [] })
    }

    private func makeSession(
        _ server: FakeFileServer,
        script: String = "script",
        startLimit: Duration = .seconds(30)
    ) -> FileSession {
        FileSession(
            connector: server.connector, agentID: "agent", script: Data(script.utf8),
            nonce: nonce, startLimit: startLimit
        )
    }

    private func requestFields(_ text: String) -> [String] {
        let line = text.hasSuffix("\n") ? String(text.dropLast()) : text
        return line.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
    }

    private func fixture() throws -> (String, [FixtureCase]) {
        let data = try Data(contentsOf: Fixture.root.appending(path: "contracts/workspace-files.json"))
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let command = try #require(object["command"] as? String)
        var cases: [FixtureCase] = []
        for item in try #require(object["cases"] as? [[String: Any]]) where item["data"] == nil {
            let result = try #require(item["result"] as? [String: Any])
            cases.append(FixtureCase(
                name: item["case"] as? String ?? "",
                request: try #require(item["request"] as? String),
                answer: try #require(item["answer"] as? [String]),
                end: try #require(result["end"] as? String),
                detail: result["detail"] as? String ?? ""
            ))
        }
        return (command, cases)
    }

    private func startReady(_ session: FileSession, _ server: FakeFileServer) async throws -> FileHost {
        let starting = Task { try await session.start() }
        #expect(await server.waitForConnection())
        server.open()
        server.send("startup noise\r\n" + load + "\r\n")
        server.send(ready + "\r\n")
        let host = try await starting.value
        server.clearSent()
        return host
    }

    private func expectStartError(
        _ session: FileSession,
        _ server: FakeFileServer,
        _ event: (FakeFileServer) -> Void,
        _ expected: FileSessionError
    ) async {
        let starting = Task { try await session.start() }
        #expect(await server.waitForConnection())
        server.open()
        event(server)
        do {
            _ = try await starting.value
            #expect(Bool(false))
        } catch {
            #expect((error as? FileSessionError) == expected)
        }
        #expect(await session.isClosed)
    }

    @Test func commandAndNonceMatchTheFixture() throws {
        let (command, _) = try fixture()
        let script = Data("abc".utf8)
        let expected = command
            .replacingOccurrences(of: "{nonce}", with: nonce)
            .replacingOccurrences(of: "{length}", with: String(script.count))
        #expect(fileCommand(nonce: nonce, length: script.count) == expected)
        #expect(newFileNonce().range(of: "^[0-9a-f]{16}$", options: .regularExpression) != nil)
    }

    @Test func fixtureRequestsAndAnswers() async throws {
        let (_, cases) = try fixture()
        #expect(!cases.isEmpty)
        let index = Mutex(0)
        let server = FakeFileServer(nonce: nonce) { _, fields in
            let number = index.withLock { value -> Int in
                defer { value += 1 }
                return value
            }
            guard number < cases.count else { return [] }
            let item = cases[number]
            return item.answer.map { line in
                var rewritten = line.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
                rewritten[0] = fields[0]
                return rewritten.joined(separator: " ")
            }
        }
        let session = makeSession(server)
        _ = try await startReady(session, server)

        for item in cases {
            let fields = requestFields(item.request)
            let path = try #require(Data(base64Encoded: fields[2]))
            let answer = try await session.ask(fields[1], path, Array(fields.dropFirst(3)))
            let actual = requestFields(server.sent.last ?? "")
            #expect(actual.first?.hasPrefix("\(nonce)-") == true, Comment(rawValue: item.name))
            #expect(Array(actual.dropFirst()) == Array(fields.dropFirst()), Comment(rawValue: item.name))
            #expect(answer.end.rawValue == item.end, Comment(rawValue: item.name))
            #expect(answer.detail == item.detail, Comment(rawValue: item.name))
        }
        await session.close()
    }

    @Test func scriptWaitsForLoadAndUsesBoundedBinaryFrames() async throws {
        let script = String(repeating: "x", count: 5000)
        let server = makeServer()
        let session = makeSession(server, script: script)
        let starting = Task { try await session.start() }
        #expect(await server.waitForConnection())
        server.open()
        server.send("noise\r\n" + String(load.prefix(4)))
        await server.settle()
        #expect(server.sent.isEmpty)
        server.send(String(load.dropFirst(4)) + "\r\n")
        #expect(await server.waitForSent(2))
        #expect(server.sent.count == 2)
        #expect(server.sent.allSatisfy { $0.count <= 4096 })
        #expect(server.sent.joined() == script)
        #expect(server.binaryOnly)
        server.send(ready + "\r\n")
        let host = try await starting.value
        #expect(host.home == Data("/root".utf8))
        #expect(host.folder == Data("/work/app".utf8))
        #expect(!host.isBlocked)
        await session.close()
    }

    @Test func startupFailuresAreDistinct() async {
        let missingServer = makeServer()
        await expectStartError(
            makeSession(missingServer), missingServer,
            { $0.send("0123456789abcdef missing stat\n") },
            .unavailable(tool: "stat")
        )

        let earlyServer = makeServer()
        await expectStartError(
            makeSession(earlyServer), earlyServer,
            { $0.close(code: 4000) },
            .unavailable(tool: nil)
        )

        let lostServer = makeServer()
        await expectStartError(
            makeSession(lostServer), lostServer,
            { $0.close(httpStatus: 502) },
            .connectionLost
        )
    }

    @Test func aPartOfAnUploadSendsDataOnceAfterGo() async throws {
        let data = try Data(contentsOf: Fixture.root.appending(path: "contracts/workspace-files.json"))
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let item = try #require((object["cases"] as? [[String: Any]])?.first {
            $0["case"] as? String == "a part of an upload"
        })
        let request = try #require(item["request"] as? String)
        let fields = requestFields(request)
        let path = try #require(Data(base64Encoded: fields[2]))
        let upload = try #require(item["data"] as? String)
        let server = makeServer()
        let session = makeSession(server)
        _ = try await startReady(session, server)
        let sent = Mutex(false)
        let asking = Task {
            try await session.ask(
                fields[1], path, Array(fields.dropFirst(3)), data: upload,
                onSent: { sent.withLock { $0 = true } }
            )
        }
        try #require(await server.wait { server.sent.count == 1 && sent.withLock { $0 } })
        #expect(server.sent.count == 1)
        let id = try #require(requestFields(server.sent[0]).first)

        server.send("\(id) go\n")
        try #require(await server.wait { server.sent.count == 2 })
        #expect(server.sent[1] == upload)

        server.send("\(id) go\n\(id) end ok \n")
        #expect(try await asking.value.end == .ok)
        #expect(server.sent.count == 2)
        await session.close()
    }

    @Test(arguments: [0, 1])
    func aStartLineLongerThanTheLimitEndsTheSession(over: Int) async throws {
        let server = makeServer()
        let session = makeSession(server)
        let starting = Task { try await session.start() }
        #expect(await server.waitForConnection())
        server.open()
        server.send(String(repeating: "x", count: FileSession.lineLimit + over))
        if over == 0 {
            server.send("\n" + load + "\n" + ready + "\n")
            _ = try await starting.value
            #expect(await !session.isClosed)
            await session.close()
        } else {
            await #expect(throws: FileSessionError.connectionLost) { try await starting.value }
        }
    }

    /// The sizes of the values, by how many bytes the answer is over its limit.
    @Test(arguments: [0, 1])
    func anAnswerLongerThanTheLimitEndsTheSession(over: Int) async throws {
        let sizes = [3, 3, 2].map { $0 * 1024 * 1024 - 1 }
        let server = FakeFileServer(nonce: nonce) { _, fields in
            zip(["a", "b", "c"], sizes).map { key, size in
                "\(fields[0]) \(key) " + String(repeating: "x", count: key == "c" ? size + over : size)
            } + ["\(fields[0]) end ok "]
        }
        let session = makeSession(server)
        _ = try await startReady(session, server)
        if over == 0 {
            #expect(try await session.ask("ls", Data()).values.values.map(\.count).sorted() == sizes.sorted())
            await session.close()
        } else {
            await #expect(throws: FileSessionError.connectionLost) { try await session.ask("ls", Data()) }
        }
    }

    @Test(arguments: [0, 1])
    func anAnswerWithTooManyKeysEndsTheSession(over: Int) async throws {
        let server = FakeFileServer(nonce: nonce) { _, fields in
            (0..<FileSession.answerKeyLimit + over).map { "\(fields[0]) k\($0) v" } + ["\(fields[0]) end ok "]
        }
        let session = makeSession(server)
        _ = try await startReady(session, server)
        if over == 0 {
            #expect(try await session.ask("ls", Data()).values.count == FileSession.answerKeyLimit)
            await session.close()
        } else {
            await #expect(throws: FileSessionError.connectionLost) { try await session.ask("ls", Data()) }
        }
    }

    @Test func aSecondRequestWaitsForTheFirstAnswer() async throws {
        let server = FakeFileServer(nonce: nonce) { _, fields in
            ["\(fields[0]) end ok "]
        }
        let session = makeSession(server)
        _ = try await startReady(session, server)
        server.holdAnswers()

        let first = Task { try await session.ask("ls", Data("/work".utf8), ["5001"]) }
        #expect(await server.waitForSent(1))
        let second = Task { try await session.ask("sum", Data("/work".utf8)) }
        await server.settle()
        #expect(server.sent.count == 1)
        #expect(server.sent[0] == "\(nonce)-1 ls L3dvcms= 5001\n")

        server.releaseAnswers()
        #expect(await server.waitForSent(2))
        #expect(server.sent[1] == "\(nonce)-2 sum L3dvcms=\n")
        #expect(try await first.value.end == .ok)
        #expect(try await second.value.end == .ok)
        await session.close()
    }

    @Test func cancellationClosesOnlyARunningRequest() async throws {
        let runningServer = makeServer()
        let runningSession = makeSession(runningServer)
        _ = try await startReady(runningSession, runningServer)
        let running = Task { try await runningSession.ask("read", Data("/tmp".utf8), ["1", "0"]) }
        #expect(await runningServer.waitForSent(1))
        running.cancel()
        do {
            _ = try await running.value
            #expect(Bool(false))
        } catch {
            #expect(error is CancellationError)
        }
        #expect(await runningSession.isClosed)
        do {
            _ = try await runningSession.ask("sum", Data("/tmp".utf8))
            #expect(Bool(false))
        } catch {
            #expect((error as? FileSessionError) == .connectionLost)
        }

        let waitingServer = FakeFileServer(nonce: nonce) { _, fields in
            ["\(fields[0]) end ok "]
        }
        let waitingSession = makeSession(waitingServer)
        _ = try await startReady(waitingSession, waitingServer)
        waitingServer.holdAnswers()
        let first = Task { try await waitingSession.ask("ls", Data("/work".utf8)) }
        #expect(await waitingServer.waitForSent(1))
        let waiting = Task { try await waitingSession.ask("sum", Data("/work".utf8)) }
        await waitingServer.settle()
        waiting.cancel()
        await waitingServer.settle()
        waitingServer.releaseAnswers()
        do {
            _ = try await waiting.value
            #expect(Bool(false))
        } catch {
            #expect(error is CancellationError)
        }
        _ = try await first.value
        #expect(!(await waitingSession.isClosed))
        #expect(waitingServer.sent.count == 1)
        await waitingSession.close()
    }

    @Test func closeQuitsOnlyAnIdleSession() async throws {
        let idleServer = makeServer()
        let idleSession = makeSession(idleServer)
        _ = try await startReady(idleSession, idleServer)
        await idleSession.close()
        #expect(idleServer.sent == ["q quit\n"])
        await idleSession.close()
        #expect(idleServer.sent == ["q quit\n"])

        let busyServer = makeServer()
        let busySession = makeSession(busyServer)
        _ = try await startReady(busySession, busyServer)
        let asking = Task { try await busySession.ask("read", Data("/tmp".utf8)) }
        #expect(await busyServer.waitForSent(1))
        let request = busyServer.sent[0]
        await busySession.close()
        #expect(busyServer.sent == [request])
        do {
            _ = try await asking.value
            #expect(Bool(false))
        } catch {
            #expect((error as? FileSessionError) == .connectionLost)
        }
        #expect(await busySession.isClosed)
    }

    @Test func startLimitClosesWithoutReady() async {
        let server = makeServer()
        await expectStartError(
            makeSession(server, startLimit: .milliseconds(20)), server,
            { _ in }, .connectionLost
        )
    }
}
