import CoderAPI
import CoderModels
import CoderRealtime
import CoderTestSupport
import Foundation
import QueryCache
import Testing
@testable import ConversationFeature

/// The chat record and the newest page, each failing on demand, with the
/// requests and stream opens counted.
private final class PageServer: @unchecked Sendable {
    private let lock = NSLock()
    private let chat: Chat
    private let page: ChatMessagesResponse
    private var chatError: (any Error)?
    private var messagesError: (any Error)?
    private var counts = (chat: 0, messages: 0, streams: 0)

    init() throws {
        chat = try WireJSON.decoder.decode(Chat.self, from: Fixture.data("chat", "no-children"))
        page = try Fixture.page("chat-messages", "no-children")
    }

    var chatID: String { chat.id }
    var chatRequests: Int { lock.withLock { counts.chat } }
    var messageRequests: Int { lock.withLock { counts.messages } }
    var streamOpens: Int { lock.withLock { counts.streams } }

    func failChat(_ error: (any Error)?) { lock.withLock { chatError = error } }
    func failMessages(_ error: (any Error)?) { lock.withLock { messagesError = error } }

    func getChat() throws -> Chat {
        try lock.withLock {
            counts.chat += 1
            if let chatError { throw chatError }
            return chat
        }
    }

    func fetchMessages(beforeID: Int64?) throws -> ChatMessagesResponse {
        try lock.withLock {
            counts.messages += 1
            if let messagesError { throw messagesError }
            return page
        }
    }

    func openStream() { lock.withLock { counts.streams += 1 } }
}

private func httpError(_ status: Int, _ message: String, detail: String? = nil) -> APIError {
    .http(status: status, response: APIErrorResponse(message: message, detail: detail), body: nil)
}

@MainActor
@Suite("The open chat's not found and load failure states (AgentChatPage.tsx:813-851)")
struct ConversationPageStateTests {
    private let cache = QueryCache()

    private func open(_ server: PageServer) -> (ConversationModel, Task<Void, Never>) {
        let model = ConversationModel(
            chatID: server.chatID,
            service: ConversationService(
                getChat: { try server.getChat() },
                fetchMessages: { beforeID, _, _ in try server.fetchMessages(beforeID: beforeID) },
                streamEvents: { _, _ in
                    server.openStream()
                    return AsyncStream { _ in }
                }
            ),
            cache: cache,
            registry: ChatStoreRegistry()
        )
        return (model, Task { await model.run() })
    }

    private func until(_ condition: @MainActor () -> Bool) async throws {
        for _ in 0..<400 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("condition not met")
    }

    @Test("The page loads once the record and the newest page arrive")
    func loads() async throws {
        let server = try PageServer()
        let (model, run) = open(server)
        defer { run.cancel() }
        #expect(model.pageState == .loading)
        try await until { model.pageState == .loaded }
        try await until { server.streamOpens == 1 }
    }

    @Test("A chat record 404 is not found, whatever the newest page did")
    func recordNotFound() async throws {
        let server = try PageServer()
        server.failChat(httpError(404, "Resource not found or you do not have access to this resource"))
        server.failMessages(httpError(404, "Resource not found or you do not have access to this resource"))
        let (model, run) = open(server)
        defer { run.cancel() }
        try await until { model.pageState == .notFound }
    }

    @Test("A 404 on the newest page alone is a load failure, as on the web")
    func messagesNotFound() async throws {
        let server = try PageServer()
        server.failMessages(httpError(404, "Chat not found."))
        let (model, run) = open(server)
        defer { run.cancel() }
        try await until { model.pageState == .failed(message: "Chat not found.", detail: nil) }
    }

    @Test("A failed record shows its message and detail; Try again refetches only the record")
    func recordFails() async throws {
        let server = try PageServer()
        server.failChat(httpError(500, "Internal error fetching chat.", detail: "connection reset"))
        let (model, run) = open(server)
        defer { run.cancel() }
        try await until { model.pageState == .failed(message: "Internal error fetching chat.", detail: "connection reset") }
        try await until { server.streamOpens == 1 }
        let messages = server.messageRequests
        let chats = server.chatRequests

        server.failChat(nil)
        await model.retry()
        #expect(model.pageState == .loaded)
        #expect(server.chatRequests == chats + 1)
        #expect(server.messageRequests == messages)
        #expect(server.streamOpens == 1)
    }

    @Test("A failed newest page shows its error; Try again reloads only the page, then opens the stream")
    func messagesFail() async throws {
        let server = try PageServer()
        server.failMessages(httpError(500, "Internal error fetching chat messages.", detail: "statement timeout"))
        let (model, run) = open(server)
        defer { run.cancel() }
        try await until {
            model.pageState == .failed(message: "Internal error fetching chat messages.", detail: "statement timeout")
                && model.chat != nil
        }
        #expect(server.streamOpens == 0)
        let chats = server.chatRequests

        server.failMessages(nil)
        await model.retry()
        #expect(model.pageState == .loaded)
        #expect(server.chatRequests == chats)
        try await until { server.streamOpens == 1 }
    }

    @Test("An error without the API envelope falls back to the default message")
    func transportFailure() async throws {
        let server = try PageServer()
        server.failMessages(URLError(.notConnectedToInternet))
        let (model, run) = open(server)
        defer { run.cancel() }
        try await until { model.pageState == .failed(message: nil, detail: nil) }
    }

    @Test("A record that 404s while the chat is open shows not found, and a later success shows the chat again")
    func deletedWhileOpen() async throws {
        let server = try PageServer()
        let (model, run) = open(server)
        defer { run.cancel() }
        try await until { model.pageState == .loaded }

        server.failChat(httpError(500, "Internal error fetching chat."))
        await cache.refetch(.chatEntity(chatID: server.chatID))
        #expect(model.pageState == .loaded)

        server.failChat(httpError(404, "Resource not found or you do not have access to this resource"))
        await cache.refetch(.chatEntity(chatID: server.chatID))
        #expect(model.pageState == .notFound)

        server.failChat(nil)
        await cache.refetch(.chatEntity(chatID: server.chatID))
        #expect(model.pageState == .loaded)
    }
}

@MainActor
@Suite("The read-only composer's owner notice (ReadOnlyChatComposer.tsx:89-92)")
struct ReadOnlyNoticeTests {
    @Test("The owner label is the trimmed name, else @username, else another user")
    func ownerLabel() {
        #expect(ComposerModel.ownerLabel(name: " Jordan Lee ", username: "jordan") == "Jordan Lee")
        #expect(ComposerModel.ownerLabel(name: "  ", username: " jordan ") == "@jordan")
        #expect(ComposerModel.ownerLabel(name: nil, username: "") == "another user")
        #expect(ComposerModel.ownerLabel(name: nil, username: nil) == "another user")
    }

    @Test("Only another owner's chat that is not archived gets the notice")
    func notice() async throws {
        let other = "6f1c2a0e-0000-4000-8000-000000000002"
        let shared = try ComposerFixture(chat: ["owner_id": other, "owner_name": "Jordan Lee"])
        try await shared.start()
        defer { shared.stop() }
        #expect(shared.composer.readOnlyNotice == "This chat is owned by Jordan Lee. It is read-only.")

        let archived = try ComposerFixture(chat: ["owner_id": other, "owner_name": "Jordan Lee", "archived": true])
        try await archived.start()
        defer { archived.stop() }
        #expect(archived.composer.readOnlyNotice == nil)

        let own = try ComposerFixture()
        try await own.start()
        defer { own.stop() }
        #expect(own.composer.readOnlyNotice == nil)
    }
}
