import CoderAPI
import CoderDemo
import CoderModels
import CoderRealtime
import Foundation
import Testing

/// Holds a scripted turn after a fixed number of steps.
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

@Suite(.timeLimit(.minutes(1))) struct DemoChatWriteTests {
    private let server: DemoServer
    private let client: APIClient

    init() throws {
        server = try DemoServer(pacing: .immediate)
        client = server.makeClient()
    }

    private func organizationID() async throws -> String {
        try #require(try await client.send(API.getAuthenticatedUser()).organizationIDs.first)
    }

    private func chats(_ q: String = "archived:false") async throws -> [Chat] {
        try await client.send(API.getChats(limit: 50, offset: 0, q: q))
    }

    private func send(_ text: String, to chatID: String, with client: APIClient? = nil) async throws -> CreateChatMessageResponse {
        let request = CreateChatMessageRequest(content: [.text(text)])
        let body = try await (client ?? self.client).send(API.createChatMessage(chatID: chatID, request: request))
        return try WireJSON.decoder.decode(CreateChatMessageResponse.self, from: body)
    }

    /// Waits for the chat's turn to end.
    private func settled(_ chatID: String, with client: APIClient? = nil) async throws -> Chat {
        for _ in 0..<2000 {
            let chat = try await (client ?? self.client).send(API.getChat(chatID: chatID))
            if chat.status == .waiting { return chat }
            try await Task.sleep(for: .milliseconds(2))
        }
        throw CancellationError()
    }

    private func messages(_ chatID: String, with client: APIClient? = nil) async throws -> [ChatMessage] {
        try await (client ?? self.client).send(API.getChatMessages(chatID: chatID, limit: 200)).messages.reversed()
    }

    @Test func aNewChatTakesItsFirstMessageAndAnswersIt() async throws {
        let workspace = try await client.send(API.getWorkspaces(q: "owner:me", limit: 0, offset: 0)).workspaces[0]
        let request = CreateChatRequest(
            organizationID: try await organizationID(), content: [.text("Tidy the\n checkout   README")],
            workspaceID: workspace.id, clientType: .ui
        )
        let created = try await client.send(API.createChat(request: request))
        #expect(created.status == .running)
        #expect(created.title == "Tidy the checkout README")
        #expect(created.titleSource == .fallback)
        #expect(created.workspaceID == workspace.id)
        #expect(created.buildID == workspace.latestBuild.id)
        #expect(try await chats().first?.id == created.id)
        #expect(try await client.send(API.getChatsByWorkspace(workspaceIDs: [workspace.id])) == [workspace.id: created.id])

        let chat = try await settled(created.id)
        #expect(chat.lastTurnSummary?.isEmpty == false)
        let written = try await messages(created.id)
        #expect(written.first?.role == .user)
        #expect(written.last?.role == .assistant)
        #expect(try await client.send(API.getChatCost(chatID: created.id)).totalCostMicros == 0)
        #expect(try await client.send(API.getChatPrompts(chatID: created.id)).prompts.map(\.text) == ["Tidy the\n checkout   README"])
        #expect(try await client.send(API.proposeChatTitle(chatID: created.id)).title == "Tidy the checkout README")
    }

    @Test func aChatWithNoContentWaits() async throws {
        let request = CreateChatRequest(organizationID: try await organizationID(), content: [], title: "  Notes  ")
        let created = try await client.send(API.createChat(request: request))
        #expect(created.status == .waiting)
        #expect(created.title == "Notes")
        #expect(created.titleSource == .user)
        #expect(try await messages(created.id).isEmpty)
        // Any demo server can name what was made in another one's session.
        let later = try DemoServer(pacing: .immediate)
        #expect(later.identifiers.contains { !$0.isEmpty && created.id.hasPrefix($0) })

        // With no workspace there is nothing to run a tool in: every reply is text.
        for text in ["One", "Two", "Three"] {
            _ = try await send(text, to: created.id)
            _ = try await settled(created.id)
        }
        #expect(try await messages(created.id).map(\.role) == [.user, .assistant, .user, .assistant, .user, .assistant])
    }

    @Test func aPatchChangesOnlyTheFieldsItNames() async throws {
        let all = try await chats()
        let chat = all[0], other = all[1]
        _ = try await client.send(API.updateChat(chatID: chat.id, request: UpdateChatRequest(title: " Limit checkout ")))
        var updated = try await client.send(API.getChat(chatID: chat.id))
        #expect(updated.title == "Limit checkout")
        #expect(updated.titleSource == .user)
        #expect(updated.archived == false)

        // The first pin goes to the end; a pinned chat moves to the position asked for.
        _ = try await client.send(API.updateChat(chatID: chat.id, request: UpdateChatRequest(pinOrder: 1)))
        _ = try await client.send(API.updateChat(chatID: other.id, request: UpdateChatRequest(pinOrder: 1)))
        #expect(try await client.send(API.getChat(chatID: other.id)).pinOrder == 2)
        _ = try await client.send(API.updateChat(chatID: other.id, request: UpdateChatRequest(pinOrder: 1)))
        #expect(try await client.send(API.getChat(chatID: other.id)).pinOrder == 1)
        #expect(try await client.send(API.getChat(chatID: chat.id)).pinOrder == 2)

        _ = try await client.send(API.updateChat(chatID: chat.id, request: UpdateChatRequest(read: false)))
        #expect(try await client.send(API.getChat(chatID: chat.id)).hasUnread)

        let project = try #require(try await client.send(API.getChatProjects()).last)
        _ = try await client.send(API.updateChat(chatID: chat.id, request: UpdateChatRequest(projectID: project.id)))
        #expect(try await client.send(API.getChats(limit: 50, offset: 0, q: "archived:false", projectID: project.id)).contains { $0.id == chat.id })

        // Archiving unpins, and the chat leaves the default list.
        _ = try await client.send(API.updateChat(chatID: chat.id, request: UpdateChatRequest(archived: true)))
        updated = try await client.send(API.getChat(chatID: chat.id))
        #expect(updated.archived)
        #expect(updated.pinOrder == 0)
        #expect(try await client.send(API.getChat(chatID: other.id)).pinOrder == 1)
        #expect(try await chats().contains { $0.id == chat.id } == false)
        #expect(try await chats("archived:true").contains { $0.id == chat.id })
    }

    @Test func searchFindsTitlesAndMessageText() async throws {
        #expect(try await chats("archived:false search:\"flaky cart\"").map(\.title) == ["Fix the flaky cart total test"])
        // "Retry-After" is in a message of the rate limiting chat, not in a title.
        #expect(try await chats("archived:false search:\"Retry-After header\"").map(\.title) == ["Add rate limiting to the checkout API"])
        #expect(try await chats("archived:false search:\"no such words\"").isEmpty)
    }

    @Test func anInterruptKeepsWhatWasWrittenAndEndsTheTurn() async throws {
        // Two sleeps start the first message; the third holds the turn
        // after its first streamed part.
        let gate = Gate(passes: 3)
        let pacing = DemoPacing(step: .milliseconds(1), part: .milliseconds(1), build: .zero)
        let server = try DemoServer(pacing: pacing, sleep: { _ in await gate.pass() })
        let client = server.makeClient()
        let chat = try await client.send(API.getChats(limit: 1, offset: 0, q: "archived:false"))[0]
        let before = try await messages(chat.id, with: client).count
        _ = try await send("Start", to: chat.id, with: client)
        try await Task.sleep(for: .milliseconds(50))
        let interrupted = try await client.send(API.interruptChat(chatID: chat.id))
        #expect(interrupted.status == .waiting)
        await gate.open()
        try await Task.sleep(for: .milliseconds(50))
        // The user's message and the reasoning written so far: nothing after.
        let after = try await messages(chat.id, with: client)
        #expect(after.count == before + 2)
        #expect(after.last?.role == .assistant)
        #expect(after.last?.content?.count == 1)
        // With nothing to interrupt the chat comes back unchanged.
        #expect(try await client.send(API.interruptChat(chatID: chat.id)).status == .waiting)
        // The next message starts a turn of its own.
        _ = try await send("Again", to: chat.id, with: client)
        #expect(try await settled(chat.id, with: client).status == .waiting)
    }

    @Test func anEditDeletesTheMessageAndWhatFollowedAndAnswersAgain() async throws {
        let chat = try await chats()[0]
        let history = try await messages(chat.id)
        let edited = try #require(history.last { $0.role == .user })
        let kept = history.filter { $0.id < edited.id }.map(\.id)
        let page = try await client.send(API.getChatMessages(chatID: chat.id, limit: 1))
        let version = Int64(try #require(page.snapshotVersion))

        _ = try await client.send(API.editChatMessage(
            chatID: chat.id, messageID: edited.id, request: EditChatMessageRequest(content: [.text("Fail closed instead.")])
        ))
        _ = try await settled(chat.id)
        let after = try await messages(chat.id)
        #expect(Array(after.map(\.id).prefix(kept.count)) == kept)
        #expect(after.contains { $0.id == edited.id } == false)
        #expect(after[kept.count].content == [.text(ChatTextPart(text: "Fail closed instead."))])

        // A stream that reconnects from before the edit hears of it first.
        let request = try await client.webSocketRequest(API.streamChat(chatID: chat.id, snapshotVersion: version)).request
        var first: [ChatStreamEvent] = []
        for try await signal in server.connect(request) {
            if case .frame(let frame) = signal {
                first = try WireJSON.decoder.decode([ChatStreamEvent].self, from: frame.data)
                break
            }
        }
        #expect(first.first?.type == .historyReset)
        #expect(first.first?.historyReset?.fromMessageID == edited.id)

        let missing = APIErrorResponse(message: "Chat message not found.")
        await #expect(throws: APIError.http(status: 404, response: missing, body: nil)) {
            try await client.send(API.editChatMessage(
                chatID: chat.id, messageID: edited.id, request: EditChatMessageRequest(content: [.text("Again")])
            ))
        }
    }

    @Test func queuedMessagesCanBeEditedReorderedAndDeleted() async throws {
        let gate = Gate(passes: 0)
        let pacing = DemoPacing(step: .milliseconds(1), part: .milliseconds(1), build: .zero)
        let server = try DemoServer(pacing: pacing, sleep: { _ in await gate.pass() })
        let client = server.makeClient()
        let chat = try await client.send(API.getChats(limit: 1, offset: 0, q: "archived:false"))[0]
        _ = try await send("First", to: chat.id, with: client)
        let second = try #require(try await send("Second", to: chat.id, with: client).queuedMessageID)
        let third = try #require(try await send("Third", to: chat.id, with: client).queuedMessageID)
        let fourth = try #require(try await send("Fourth", to: chat.id, with: client).queuedMessageID)

        _ = try await client.send(API.deleteChatQueuedMessage(chatID: chat.id, queuedMessageID: fourth))
        _ = try await client.send(API.promoteChatQueuedMessage(chatID: chat.id, queuedMessageID: third))
        _ = try await client.send(API.editChatQueuedMessage(
            chatID: chat.id, queuedMessageID: second, request: EditChatQueuedMessageRequest(editing: true)
        ))
        var queue = try await client.send(API.getChatMessages(chatID: chat.id, limit: 1)).queuedMessages
        #expect(queue.map(\.id) == [third, second])
        #expect(queue.last?.editingSince != nil)
        _ = try await client.send(API.editChatQueuedMessage(
            chatID: chat.id, queuedMessageID: second,
            request: EditChatQueuedMessageRequest(content: [.text("Second, reworded")], editing: false)
        ))
        queue = try await client.send(API.getChatMessages(chatID: chat.id, limit: 1)).queuedMessages
        #expect(queue.last?.editingSince == nil)

        await gate.open()
        _ = try await settled(chat.id, with: client)
        let prompts = try await client.send(API.getChatPrompts(chatID: chat.id, limit: 3)).prompts.map(\.text)
        #expect(prompts == ["Second, reworded", "Third", "First"])
        let gone = APIErrorResponse(message: "Queued message not found.")
        await #expect(throws: APIError.http(status: 404, response: gone, body: nil)) {
            try await client.send(API.deleteChatQueuedMessage(chatID: chat.id, queuedMessageID: fourth))
        }
    }

    @Test func anUploadedFileIsSentServedAndListed() async throws {
        let chat = try await chats()[0]
        let png = Data([0x89, 0x50, 0x4E, 0x47])
        let uploaded = try await client.send(API.uploadChatFile(
            organizationID: try await organizationID(), fileName: "écran 1.png", contentType: "image/png", data: png
        ))
        let request = CreateChatMessageRequest(content: [.text("See the screenshot"), .file(fileID: uploaded.id)])
        _ = try await client.send(API.createChatMessage(chatID: chat.id, request: request))
        _ = try await settled(chat.id)
        #expect(try await client.send(API.getChatFile(fileID: uploaded.id)) == png)
        // An image goes through the session's fetcher, which stays in the process.
        let fetched = try await ImageFetcher.live(client: client).fetchSameOrigin(
            DemoServer.baseURL.appending(path: "api/v2/chats/files/\(uploaded.id)")
        )
        #expect(fetched == png)

        let last = try #require(try await messages(chat.id).last)
        let attachments = try await client.send(API.getChatAttachments(chatID: chat.id, beforeID: last.id + 1)).attachments
        #expect(attachments.map(\.file.name) == ["écran 1.png"])
        #expect(attachments.first?.file.mediaType == "image/png")
        #expect(attachments.first?.partIndex == 1)

        let inWorkspace = try await client.send(API.uploadChatWorkspaceFile(
            chatID: chat.id, fileName: "notes.txt", contentType: "text/plain", data: Data("hi".utf8)
        ))
        #expect(inWorkspace.name == "notes.txt")
        #expect(inWorkspace.size == 2)
        #expect(inWorkspace.workspaceID == chat.workspaceID)
    }

    @Test func aChatsDiffIsItsPullRequests() async throws {
        let all = try await chats()
        let chat = try #require(all.first { $0.diffStatus?.url != nil })
        let status = try #require(chat.diffStatus)
        let contents = try await client.send(API.getChatDiffContents(chatID: chat.id, ref: nil))
        #expect(contents.pullRequestURL == status.url)
        let diff = try #require(contents.diff)
        let lines = diff.split(separator: "\n")
        #expect(lines.count { $0.hasPrefix("diff --git") } == status.changedFiles)
        #expect(lines.count { $0.hasPrefix("+") && !$0.hasPrefix("+++") } == status.additions)
        #expect(lines.count { $0.hasPrefix("-") && !$0.hasPrefix("---") } == status.deletions)
        #expect(try await client.send(API.getChatCost(chatID: chat.id)).totalCostMicros > 0)

        let untracked = DiffStatusRef(remoteOrigin: "https://demo.coder.invalid/demo/other.git", gitBranch: "main")
        await #expect(throws: APIError.self) {
            try await client.send(API.getChatDiffContents(chatID: chat.id, ref: untracked))
        }
        let plain = try #require(all.first { $0.workspaceID == nil })
        #expect(try await client.send(API.getChatDiffContents(chatID: plain.id, ref: nil)).diff == nil)
    }

    @Test func clearPreservesHistoryAndOnlyResetsTheCurrentSession() async throws {
        let chat = try await chats()[0]
        let before = try await messages(chat.id)
        let cleared = try await client.send(API.clearChat(chatID: chat.id))
        #expect(cleared.status == .waiting)
        let after = try await messages(chat.id)
        #expect(after.dropLast(2).elementsEqual(before))
        guard case .toolResult(let marker) = after.last?.content?.first else {
            Issue.record("Missing context boundary")
            return
        }
        #expect(marker.toolName == "chat_cleared")
        await #expect(throws: APIError.http(status: 409, response: APIErrorResponse(message: "Nothing to clear."), body: nil)) {
            try await client.send(API.clearChat(chatID: chat.id))
        }
        _ = try await send("Continue", to: chat.id)
        _ = try await settled(chat.id)
        _ = try await client.send(API.clearChat(chatID: chat.id))
        let fresh = try DemoServer().makeClient()
        let original = try await messages(chat.id, with: fresh)
        #expect(original.map(\.id) == before.map(\.id))
    }

    @Test func aChatCanRefreshContextAndReadItsEmptyACL() async throws {
        let chat = try await chats()[0]
        #expect(try await client.send(API.refreshChatContext(chatID: chat.id)).context?.dirty == false)
        #expect(try await client.send(API.getChatACL(chatID: chat.id)) == ChatACL(users: [], groups: []))
        #expect(server.unservedRoutes.isEmpty)
    }
}
