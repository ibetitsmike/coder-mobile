import AgentsFeature
import CoderModels
import CoderRealtime
import Foundation
import QueryCache
import Testing

@MainActor
@Suite("Chats that need the user (DECISIONS O19)")
struct NeedsYouCountTests {
    private func row(_ id: String, _ status: ChatStatus, unread: Bool = true, asks: Bool? = nil, children: [Chat] = []) -> Chat {
        let extra: [String: Any] = asks.map { ["fork_activity": ["waits_for_answer": $0]] } ?? [:]
        var chat = makeChat(id: id, status: status.rawValue, updatedAt: "2026-06-15T12:00:00Z", extra: extra)
        chat.hasUnread = unread
        chat.children = children
        return chat
    }

    private func model(_ chats: [Chat]) async -> AgentsListModel {
        let unfiltered = AgentsListModel.defaultParams
        let model = AgentsListModel(
            cache: QueryCache(),
            service: AgentsListService(
                chats: { params, _ in params == unfiltered ? chats : [] },
                projects: { [] }, organizations: { [] }, models: { _ in throw CancellationError() }, watch: { AsyncStream { _ in } }
            ),
            currentUserID: "me"
        )
        model.start()
        await waitFor { model.chats != nil }
        return model
    }

    private func waitFor(_ condition: () -> Bool) async {
        for _ in 0..<300 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
    }

    @Test("Unread chats that wait or failed count, others do not")
    func counts() async {
        let model = await model([
            row("asks", .requiresAction), row("failed", .error), row("question", .waiting, asks: true),
            row("read", .requiresAction, unread: false), row("done", .waiting), row("works", .running),
        ])
        #expect(model.needsYouCount == 3)
    }

    @Test("A sub-agent counts for its chat, once")
    func subAgents() async {
        let model = await model([
            row("both", .error, children: [row("a", .requiresAction), row("b", .error)]),
            row("child", .waiting, unread: false, children: [row("c", .requiresAction)]),
        ])
        #expect(model.needsYouCount == 2)
    }

    @Test("Filters change nothing, opening the chat does at once")
    func filtersAndOpening() async {
        let model = await model([row("a", .requiresAction), row("b", .error)])
        model.setParams(ChatListParams(statuses: [.running]))
        await waitFor { model.chats?.isEmpty == true }
        #expect(model.needsYouCount == 2)
        model.showChat("a")
        #expect(model.needsYouCount == 1)
    }
}
