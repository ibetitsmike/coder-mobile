import CoderModels
import CoderTestSupport
import Foundation
import Testing
@testable import ConversationFeature

@MainActor
@Suite("History paging")
struct MessagePagingTests {
    private func olderPage() throws -> ChatMessagesResponse {
        // The capture is wrapped as {status, body}.
        let object = try JSONSerialization.jsonObject(with: Fixture.data("chat-messages", "older-page")) as? [String: Any]
        let body = try JSONSerialization.data(withJSONObject: object?["body"] ?? [:])
        return try WireJSON.decoder.decode(ChatMessagesResponse.self, from: body)
    }

    private final class Calls: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [(Int64?, Int64?, Int)] = []
        func record(_ call: (Int64?, Int64?, Int)) { lock.withLock { values.append(call) } }
        var all: [(Int64?, Int64?, Int)] { lock.withLock { values } }
    }

    @Test("A page that starts mid turn fills back to the turn's prompt")
    func turnFill() async throws {
        let page = try olderPage()
        #expect(page.messages.count == 50)
        #expect(page.turnStartID == 655134)
        let oldest = try #require(page.messages.last?.id)

        // The fill returns the rest of the turn, newest first, down to the prompt.
        var promptMessage = page.messages[0]
        promptMessage.id = 655134
        promptMessage.role = .user
        var middle = page.messages[1]
        middle.id = 655200
        let fill = ChatMessagesResponse(messages: [middle, promptMessage], queuedMessages: [], hasMore: false)

        let calls = Calls()
        let result = try await fetchMessagesPage(beforeID: 655328) { before, after, limit in
            calls.record((before, after, limit))
            return before == 655328 ? page : fill
        }
        let recorded = calls.all
        #expect(recorded.count == 2)
        #expect(recorded[0] == (655328, nil, 50))
        #expect(recorded[1] == (oldest, 655133, 200))
        #expect(result.messages.count == 52)
        #expect(result.messages.last?.id == 655134)
        #expect(result.hasMore, "the first response's has_more is kept")
    }

    @Test("A failed fill keeps the loaded page")
    func failedFill() async throws {
        struct Failure: Error {}
        let page = try olderPage()
        let result = try await fetchMessagesPage(beforeID: nil) { before, _, _ in
            if before == nil { return page }
            throw Failure()
        }
        #expect(result.messages.map(\.id) == page.messages.map(\.id))
    }

    @Test("An older page prepends below the stored messages without duplicates")
    func applyOlder() throws {
        let page = try olderPage()
        let newest = ChatMessagesResponse(
            messages: Array(page.messages.prefix(10)), queuedMessages: [], hasMore: true, snapshotVersion: 4
        )
        let store = ChatStore(chatID: "1000004b-0000-4000-8000-000000000075")
        store.batch { $0.seed(newest) }
        #expect(store.state.hasMoreMessages)
        let before = try #require(store.state.oldestStoredMessageID)
        #expect(before == page.messages[9].id)

        // The older page overlaps the stored one by one message.
        let older = ChatMessagesResponse(messages: Array(page.messages.dropFirst(9)), queuedMessages: [], hasMore: false)
        let position = store.state.historyPosition
        let applied = store.batchResult { $0.applyOlderPage(older, requestedAt: position) }
        #expect(applied)
        #expect(store.state.orderedMessageIDs == page.messages.map(\.id).reversed())
        #expect(!store.state.hasMoreMessages)
    }
}
