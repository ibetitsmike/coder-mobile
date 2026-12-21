import CoderModels
import CoderTestSupport
@testable import ConversationFeature
import Foundation
import QueryCache
import Testing

private final class ChatFetches: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [String] = []
    var calls: [String] { lock.withLock { recorded } }
    func record(_ call: String) { lock.withLock { recorded.append(call) } }
}

private struct FetchFailed: Error {}

@Suite("Sub-agent parent chat (ChatTopBar.tsx:126-131)")
@MainActor
struct ParentChatTests {
    private func chat(id: String? = nil, parentID: String?, title: String? = nil) throws -> Chat {
        var chat = try WireJSON.decoder.decode(Chat.self, from: Fixture.data("chat", "no-children"))
        if let id { chat.id = id }
        if let title { chat.title = title }
        chat.parentChatID = parentID
        return chat
    }

    private func conversation(
        parentID: String?,
        fetches: ChatFetches,
        fail: Bool = false
    ) throws -> (ConversationModel, QueryCache) {
        let child = try chat(parentID: parentID)
        let parent = try chat(id: parentID ?? "unused", parentID: nil, title: "Plan the release")
        let page = ChatMessagesResponse(messages: [], queuedMessages: [], hasMore: false)
        let cache = QueryCache()
        let model = ConversationModel(
            chatID: child.id,
            service: ConversationService(
                getChat: { child },
                fetchMessages: { _, _, _ in page },
                streamEvents: { _, _ in AsyncStream { _ in } },
                getChatByID: { id in
                    fetches.record(id)
                    if fail { throw FetchFailed() }
                    return parent
                }
            ),
            cache: cache,
            registry: ChatStoreRegistry()
        )
        return (model, cache)
    }

    private func until(_ condition: @MainActor () -> Bool) async throws {
        for _ in 0..<400 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("condition not met")
    }

    @Test func loadsTheParentAndFollowsItsTitle() async throws {
        let fetches = ChatFetches()
        let (conversation, cache) = try conversation(parentID: "parent-1", fetches: fetches)
        let run = Task { await conversation.run() }
        defer { run.cancel() }
        try await until { conversation.parentChat != nil }
        #expect(conversation.parentChat?.id == "parent-1")
        #expect(conversation.parentChat?.title == "Plan the release")
        #expect(fetches.calls == ["parent-1"])

        cache.setData(.chatEntity(chatID: "parent-1"), as: Chat.self) { chat in
            var chat = chat
            chat?.title = "Ship the release"
            return chat
        }
        #expect(conversation.parentChat?.title == "Ship the release")
    }

    @Test(arguments: [nil, ""])
    func aChatWithoutAParentFetchesNothing(parentID: String?) async throws {
        let fetches = ChatFetches()
        let (conversation, _) = try conversation(parentID: parentID, fetches: fetches)
        let run = Task { await conversation.run() }
        defer { run.cancel() }
        try await until { conversation.chat != nil }
        try await Task.sleep(for: .milliseconds(50))
        #expect(conversation.parentChat == nil)
        #expect(fetches.calls.isEmpty)
    }

    @Test func aChatNamingItselfAsParentFetchesNothing() async throws {
        let fetches = ChatFetches()
        let selfID = try chat(parentID: nil).id
        let (conversation, _) = try conversation(parentID: selfID, fetches: fetches)
        let run = Task { await conversation.run() }
        defer { run.cancel() }
        try await until { conversation.chat != nil }
        try await Task.sleep(for: .milliseconds(50))
        #expect(conversation.parentChat == nil)
        #expect(fetches.calls.isEmpty)
    }

    @Test func aFailedParentFetchHidesTheLink() async throws {
        let fetches = ChatFetches()
        let (conversation, cache) = try conversation(parentID: "parent-1", fetches: fetches, fail: true)
        let run = Task { await conversation.run() }
        defer { run.cancel() }
        try await until { cache.state(.chatEntity(chatID: "parent-1")).status == .error }
        #expect(conversation.parentChat == nil)
    }
}
