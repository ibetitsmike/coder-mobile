import CoderAPI
import CoderDemo
import CoderModels
import CoderRealtime
import Foundation
import Testing

/// Lets a scripted turn take a fixed number of steps, then holds it.
private actor Gate {
    private var passes: Int
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(passes: Int) {
        self.passes = passes
    }

    func pass() async {
        if passes > 0 {
            passes -= 1
            return
        }
        await withCheckedContinuation { waiting.append($0) }
    }

    func open() {
        passes = .max
        waiting.forEach { $0.resume() }
        waiting = []
    }
}

@Suite(.timeLimit(.minutes(1))) struct DemoSocketTests {
    private let server: DemoServer
    private let client: APIClient

    init() throws {
        server = try DemoServer(pacing: .immediate)
        client = server.makeClient()
    }

    private func firstChat() async throws -> Chat {
        try await client.send(API.getChats(limit: 1, offset: 0, q: "archived:false"))[0]
    }

    private func socket(_ request: APIRequest<EmptyResponse>, on server: DemoServer? = nil) async throws -> AsyncThrowingStream<SocketSignal, any Error> {
        let server = server ?? self.server
        return server.connect(try await server.makeClient().webSocketRequest(request).request)
    }

    private func send(_ text: String, to chat: Chat, with client: APIClient? = nil) async throws -> CreateChatMessageResponse {
        let request = CreateChatMessageRequest(content: [.text(text)])
        let body = try await (client ?? self.client).send(API.createChatMessage(chatID: chat.id, request: request))
        return try WireJSON.decoder.decode(CreateChatMessageResponse.self, from: body)
    }

    /// The stream's events up to the `waiting` that ends the last of `turns`.
    private func events(_ stream: AsyncThrowingStream<SocketSignal, any Error>, turns: Int = 1) async throws -> [ChatStreamEvent] {
        var events: [ChatStreamEvent] = []
        var running = false
        var finished = 0
        for try await signal in stream {
            guard case .frame(let frame) = signal else { continue }
            for event in try WireJSON.decoder.decode([ChatStreamEvent].self, from: frame.data) {
                events.append(event)
                if event.status?.status == .running { running = true }
                if running, event.status?.status == .waiting {
                    running = false
                    finished += 1
                }
            }
            if finished == turns { break }
        }
        return events
    }

    @Test func compactionStreamsTheSameSummaryThatHistoryKeeps() async throws {
        let chat = try await firstChat()
        let page = API.getChatMessages(chatID: chat.id, limit: 200)
        let before = try await client.send(page)
        let version = Int64(try #require(before.snapshotVersion))
        let stream = try await socket(API.streamChat(chatID: chat.id, snapshotVersion: version))
        let started = try await client.send(API.compactChat(chatID: chat.id))
        #expect(started.status == .running)
        let pair = try await events(stream).compactMap(\.message)
        #expect(pair.map(\.role) == [.assistant, .tool])
        guard case .toolCall(let call) = pair.first?.content?.first,
              case .toolResult(let result) = pair.last?.content?.first else {
            Issue.record("Missing summary boundary")
            return
        }
        #expect(call.toolCallID != nil && call.toolCallID == result.toolCallID)
        #expect(result.toolName == "chat_summarized")
        #expect(result.result?["summary"]?.stringValue?.isEmpty == false)
        #expect((result.result?["estimated_context_tokens"]?.doubleValue ?? 0) > 0)
        let after = try await client.send(page)
        #expect(after.messages == pair.reversed() + before.messages)
        await #expect(throws: APIError.http(status: 409, response: APIErrorResponse(message: "Nothing to compact."), body: nil)) {
            try await client.send(API.compactChat(chatID: chat.id))
        }
    }

    @Test func aSentMessageGetsAStreamedReply() async throws {
        let chat = try await firstChat()
        let page = try await client.send(API.getChatMessages(chatID: chat.id, limit: 50))
        let version = Int64(try #require(page.snapshotVersion))
        let stream = try await socket(API.streamChat(chatID: chat.id, snapshotVersion: version))
        let sent = try await send("How do I change the limit?", to: chat)
        let events = try await events(stream)

        // An idle chat's stream opens with its status and nothing to replay.
        #expect(events.prefix(2).map(\.type) == [.status, .previewReset])
        #expect(events[0].status?.status == .waiting)

        // The turn opens as the server's does (shared/fixtures/chat-stream/turn-tools.json).
        let turn = Array(events.dropFirst(2))
        #expect(turn.prefix(3).map(\.type) == [.message, .status, .previewReset])
        #expect(turn[0].message?.id == sent.messageID)
        #expect(turn[0].message?.role == .user)
        #expect(turn[0].snapshotVersion == version + 1)
        #expect(turn[1].status?.status == .running)
        #expect(turn.last?.status?.status == .waiting)

        // Each stored message follows the parts that previewed it, and the
        // parts of one message count up from 1.
        var seq: Int64 = 0
        var streamedText = ""
        var storedText = ""
        var stored: [ChatMessage] = []
        var versions: [Int64] = []
        for event in turn.dropFirst(3) {
            switch event.type {
            case .previewReset:
                seq = 0
            case .messagePart:
                let part = try #require(event.messagePart)
                seq += 1
                #expect(part.seq == seq)
                #expect(part.generationAttempt == 1)
                if case .text(let text) = part.part { streamedText += text.text }
            case .message:
                let message = try #require(event.message)
                #expect(seq > 0)
                stored.append(message)
                versions.append(try #require(event.snapshotVersion))
                for case .text(let text) in message.content ?? [] { storedText += text.text }
            case .status:
                break
            default:
                Issue.record("Unexpected event \(event.type)")
            }
        }
        #expect(stored.map(\.role) == [.assistant, .tool, .assistant])
        #expect(versions == versions.sorted() && Set(versions).count == versions.count)
        #expect(!storedText.isEmpty)
        #expect(streamedText == storedText)

        // The tool call and its result share an ID no earlier message uses.
        guard case .toolCall(let call)? = stored[0].content?.last, case .toolResult(let result)? = stored[1].content?.first else {
            Issue.record("The first reply runs a tool")
            return
        }
        #expect(call.toolCallID == result.toolCallID)
        let earlier = page.messages.flatMap { $0.content ?? [] }.compactMap { part -> String? in
            if case .toolCall(let call) = part { call.toolCallID } else { nil }
        }
        #expect(!earlier.contains(try #require(call.toolCallID)))

        // The history holds the turn, and the chat is waiting again.
        let after = try await client.send(API.getChatMessages(chatID: chat.id, limit: 50))
        #expect(after.messages.prefix(4).map(\.id) == ([sent.messageID] + stored.map(\.id)).reversed())
        #expect(after.snapshotVersion.map(Int64.init) == versions.last.map { $0 + 1 })
        let updated = try await client.send(API.getChat(chatID: chat.id))
        #expect(updated.status == .waiting)
        #expect(updated.lastTurnSummary != chat.lastTurnSummary)
    }

    @Test func theChatWatchFollowsTheTurn() async throws {
        let chat = try await firstChat()
        let watch = try await socket(API.watchChats())
        let stream = try await socket(API.streamChat(chatID: chat.id, snapshotVersion: 1))
        _ = try await send("Thanks", to: chat)
        _ = try await events(stream)
        var seen: [ChatWatchEvent] = []
        for try await signal in watch {
            guard case .frame(let frame) = signal else { continue }
            seen.append(try WireJSON.decoder.decode(ChatWatchEvent.self, from: frame.data))
            if seen.count == 3 { break }
        }
        #expect(seen.map(\.kind) == [.statusChange, .statusChange, .summaryChange])
        #expect(seen.map(\.chat.status) == [.running, .waiting, .waiting])
        #expect(seen.allSatisfy { $0.chat.id == chat.id })
        // The open stream read the reply.
        #expect(seen[2].chat.hasUnread == false)
        #expect(seen[2].chat.lastTurnSummary != chat.lastTurnSummary)
    }

    @Test func aReconnectMidTurnReplaysThePreviewOnce() async throws {
        // One step and four parts pass, then the turn waits.
        let gate = Gate(passes: 5)
        let pacing = DemoPacing(step: .milliseconds(1), part: .milliseconds(1), build: .milliseconds(1))
        let server = try DemoServer(pacing: pacing, sleep: { _ in await gate.pass() })
        let client = server.makeClient()
        let chat = try await client.send(API.getChats(limit: 1, offset: 0, q: "archived:false"))[0]
        let first = try await socket(API.streamChat(chatID: chat.id, snapshotVersion: 1), on: server)
        _ = try await send("Go on", to: chat, with: client)
        var parts = 0
        for try await signal in first {
            guard case .frame(let frame) = signal else { continue }
            parts += try WireJSON.decoder.decode([ChatStreamEvent].self, from: frame.data).filter { $0.type == .messagePart }.count
            if parts == 4 { break }
        }

        let page = try await client.send(API.getChatMessages(chatID: chat.id, limit: 50))
        let version = Int64(try #require(page.snapshotVersion))
        let second = try await socket(API.streamChat(chatID: chat.id, snapshotVersion: version), on: server)
        await gate.open()
        var events: [ChatStreamEvent] = []
        for try await signal in second {
            guard case .frame(let frame) = signal else { continue }
            events += try WireJSON.decoder.decode([ChatStreamEvent].self, from: frame.data)
            if events.last?.status?.status == .waiting { break }
        }
        // The page already holds the user's message, so only the status and
        // the message being written are sent again.
        #expect(events.prefix(2).map(\.type) == [.status, .previewReset])
        #expect(events[0].status?.status == .running)
        let firstMessage = events.dropFirst(2).prefix { $0.type == .messagePart }.compactMap(\.messagePart?.seq)
        #expect(firstMessage.count > 4)
        #expect(firstMessage == Array(1...Int64(firstMessage.count)))
        let stored = events.compactMap(\.message)
        #expect(stored.map(\.role) == [.assistant, .tool, .assistant])
        #expect(Set(stored.map(\.id)).count == 3)
    }

    @Test func aMessageSentDuringATurnWaitsInTheQueue() async throws {
        let gate = Gate(passes: 2)
        let pacing = DemoPacing(step: .milliseconds(1), part: .milliseconds(1), build: .milliseconds(1))
        let server = try DemoServer(pacing: pacing, sleep: { _ in await gate.pass() })
        let client = server.makeClient()
        let chat = try await client.send(API.getChats(limit: 1, offset: 0, q: "archived:false"))[0]
        let stream = try await socket(API.streamChat(chatID: chat.id, snapshotVersion: 1), on: server)
        let first = try await send("One", to: chat, with: client)
        let second = try await send("Two", to: chat, with: client)
        #expect(first.messageID != nil)
        #expect(second.messageID == nil)
        let queuedID = try #require(second.queuedMessageID)
        let page = try await client.send(API.getChatMessages(chatID: chat.id, limit: 50))
        #expect(page.queuedMessages.map(\.id) == [queuedID])

        await gate.open()
        let events = try await events(stream, turns: 2)
        let queues = events.filter { $0.type == .queueUpdate }.map { $0.queuedMessages?.map(\.id) }
        #expect(queues == [[queuedID], []])
        let users = events.compactMap(\.message).filter { $0.role == .user }
        #expect(users.map(\.id).first == first.messageID)
        #expect(users.last?.queuedMessageID == queuedID)
        #expect(users.last?.content == [.text(ChatTextPart(text: "Two"))])
        #expect(events.compactMap(\.message).filter { $0.role == .assistant }.count == 5)
        let after = try await client.send(API.getChatMessages(chatID: chat.id, limit: 50))
        #expect(after.queuedMessages.isEmpty)
    }

    @Test func shutdownStopsATurn() async throws {
        let gate = Gate(passes: 3)
        let pacing = DemoPacing(step: .milliseconds(1), part: .milliseconds(1), build: .milliseconds(1))
        let server = try DemoServer(pacing: pacing, sleep: { _ in await gate.pass() })
        let client = server.makeClient()
        let chat = try await client.send(API.getChats(limit: 1, offset: 0, q: "archived:false"))[0]
        _ = try await send("Stop", to: chat, with: client)
        server.shutdown()
        await gate.open()
        try await Task.sleep(for: .milliseconds(50))
        let page = try await client.send(API.getChatMessages(chatID: chat.id, limit: 50))
        #expect(page.messages.first?.role == .user)
    }

    @Test func refusedHandshakesCarryTheServersStatus() async throws {
        let chats = try await client.send(API.getChats(limit: 50, offset: 0, q: "archived:false"))
        let chat = chats[0]
        let noWorkspace = try #require(chats.first { $0.workspaceID == nil })
        let missing = "00000000-0000-4000-8000-000000000000"
        let cases: [(APIRequest<EmptyResponse>, Int)] = [
            (API.streamChat(chatID: missing, snapshotVersion: 1), 404),
            (API.streamChat(chatID: chat.id, snapshotVersion: 99), 400),
            (API.watchWorkspace(workspaceID: missing), 404),
            (API.watchChatGit(chatID: noWorkspace.id), 400),
            (API.watchAgentMetadata(agentID: missing), 404),
        ]
        for (request, status) in cases {
            let stream = try await socket(request)
            await #expect(throws: SocketClosed(httpStatus: status)) {
                for try await _ in stream {}
            }
        }
    }

    /// The first frame of a socket, which must follow its `open`.
    private func firstFrame(_ request: APIRequest<EmptyResponse>) async throws -> Data {
        var opened = false
        for try await signal in try await socket(request) {
            switch signal {
            case .open: opened = true
            case .frame(let frame):
                #expect(opened)
                return frame.data
            }
        }
        throw SocketClosed()
    }

    @Test func theWorkspaceAndGitWatchesOpenWithTheirState() async throws {
        let chat = try await firstChat()
        let workspaceID = try #require(chat.workspaceID)
        struct Watched: Decodable {
            var type: String
            var data: Workspace
        }
        let frame = try await firstFrame(API.watchWorkspace(workspaceID: workspaceID))
        let watched = try WireJSON.decoder.decode(Watched.self, from: frame)
        #expect(watched.type == "data")
        #expect(watched.data.id == workspaceID)
        let scan = try await firstFrame(API.watchChatGit(chatID: chat.id))
        let git = try WireJSON.decoder.decode(WorkspaceAgentGitServerMessage.self, from: scan)
        #expect(git.type == .changes)
        #expect(git.repositories?.map(\.branch) == ["checkout-rate-limit"])
        #expect(git.repositories?.first?.unifiedDiff?.contains("diff --git a/internal/checkout/handler.go") == true)
    }

    @Test func aSessionsSocketsAndImagesStayInTheProcess() async throws {
        // No connector is passed, as at every call site in the app.
        var opened = false
        for await event in ReconnectingSocket(client: client, request: API.watchChats()).events() {
            if event == .open { opened = true }
            break
        }
        #expect(opened)

        // A fetch that left the process would fail to resolve these hosts.
        let images = ImageFetcher.live(client: client)
        await #expect(throws: ImageFetcher.Failure.status(404)) {
            // Not one of the built-in icons the demo serves.
            try await images.fetchSameOrigin(DemoServer.baseURL.appending(path: "icon/not-a-builtin.svg"))
        }
        await #expect(throws: ImageFetcher.Failure.status(404)) {
            try await images.fetchExternal(URL(string: "https://images.invalid/photo.png")!)
        }
    }
}
