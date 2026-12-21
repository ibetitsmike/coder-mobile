import CoderModels
import CoderTestSupport
import Foundation
import QueryCache
import Testing
@testable import ConversationFeature

/// A chat of 120 messages served newest first in pages of 50, like
/// `GET /chats/{chat}/messages`.
final class History: @unchecked Sendable {
    private let lock = NSLock()
    private let messages: [ChatMessage]
    private var requested: [Int64?] = []
    private var failing = false
    private var gate: CheckedContinuation<Void, Never>?
    private var holds = false

    init(count: Int64) throws {
        let template = try #require(Fixture.page("chat-messages", "no-children").messages.first)
        messages = (1...count).map { id in
            var message = template
            message.id = id
            return message
        }
    }

    var requests: [Int64?] { lock.withLock { requested } }
    func fail() { lock.withLock { failing = true } }
    func hold() { lock.withLock { holds = true } }
    func release() {
        let gate = lock.withLock {
            holds = false
            defer { self.gate = nil }
            return self.gate
        }
        gate?.resume()
    }

    func page(before: Int64?, limit: Int) async throws -> ChatMessagesResponse {
        struct Failure: Error {}
        let (fails, waits) = lock.withLock {
            requested.append(before)
            return (failing, holds)
        }
        if waits {
            await withCheckedContinuation { continuation in
                lock.withLock {
                    if holds { gate = continuation } else { continuation.resume() }
                }
            }
        }
        if fails { throw Failure() }
        let older = messages.filter { $0.id < (before ?? .max) }
        let page = older.suffix(limit)
        return ChatMessagesResponse(messages: page.reversed(), queuedMessages: [], hasMore: older.count > page.count)
    }
}

/// A conversation over `history` with its newest page loaded.
@MainActor
func openConversation(
    _ history: History,
    chat: Chat? = nil,
    fetchAttachments: @escaping @Sendable (Int64) async throws -> ChatAttachmentsResponse = { _ in ChatAttachmentsResponse(attachments: []) }
) async throws -> (ConversationModel, Task<Void, Never>) {
    let chat = try chat ?? WireJSON.decoder.decode(Chat.self, from: Fixture.data("chat", "no-children"))
    let model = ConversationModel(
        chatID: chat.id,
        service: ConversationService(
            getChat: { chat },
            fetchMessages: { before, _, limit in try await history.page(before: before, limit: limit) },
            streamEvents: { _, _ in AsyncStream { _ in } },
            fetchAttachments: fetchAttachments
        ),
        cache: QueryCache(),
        registry: ChatStoreRegistry()
    )
    let run = Task { await model.run() }
    while model.store == nil { try await Task.sleep(for: .milliseconds(5)) }
    return (model, run)
}

@MainActor
@Suite("Show in Chat paging")
struct ShowInChatPagingTests {
    private func open(_ history: History) async throws -> (ConversationModel, Task<Void, Never>) {
        try await openConversation(history)
    }

    @Test("Pages older history in until the message is stored")
    func pagesToMessage() async throws {
        let history = try History(count: 120)
        let (model, run) = try await open(history)
        defer { run.cancel() }
        #expect(model.store?.state.oldestStoredMessageID == 71)

        let found = await model.loadHistory(through: 5)
        #expect(found)
        #expect(history.requests == [nil, 71, 21])
        #expect(model.store?.state.oldestStoredMessageID == 1)
        #expect(model.store?.state.hasMoreMessages == false)
    }

    @Test("A loaded message needs no request")
    func loadedMessage() async throws {
        let history = try History(count: 120)
        let (model, run) = try await open(history)
        defer { run.cancel() }

        let found = await model.loadHistory(through: 100)
        #expect(found)
        #expect(history.requests == [nil])
    }

    @Test("A message the history does not hold ends at its start")
    func missingMessage() async throws {
        let history = try History(count: 120)
        let (model, run) = try await open(history)
        defer { run.cancel() }

        let found = await model.loadHistory(through: 0)
        #expect(!found)
        #expect(history.requests == [nil, 71, 21])
    }

    @Test("A failed page stops paging and leaves the retry row")
    func failedPage() async throws {
        let history = try History(count: 120)
        let (model, run) = try await open(history)
        defer { run.cancel() }
        history.fail()

        let found = await model.loadHistory(through: 5)
        #expect(!found)
        #expect(history.requests == [nil, 71])
        #expect(model.hasFetchOlderError)
    }

    @Test("A page already on its way is awaited, not requested again")
    func sharesPageInFlight() async throws {
        let history = try History(count: 120)
        let (model, run) = try await open(history)
        defer { run.cancel() }
        history.hold()

        let scroll = Task { await model.fetchOlderMessages() }
        while history.requests.count < 2 { try await Task.sleep(for: .milliseconds(5)) }
        let jump = Task { await model.loadHistory(through: 30) }
        try await Task.sleep(for: .milliseconds(20))
        #expect(history.requests == [nil, 71])
        history.release()

        let found = await jump.value
        await scroll.value
        #expect(found)
        #expect(history.requests == [nil, 71])
        #expect(!model.isFetchingOlderMessages)
    }
}
