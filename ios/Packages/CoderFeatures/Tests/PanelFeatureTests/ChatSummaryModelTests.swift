import CoderModels
import Foundation
import QueryCache
import MarkdownKit
@testable import PanelFeature
import Testing

private struct CostFailure: Error {}

@MainActor
private func makeSummaryModel(
    chat: Chat?,
    showsCost: Bool,
    fetchCost: @escaping @Sendable (String) async throws -> ChatCost
) -> (ChatSummaryModel, QueryCache) {
    let cache = QueryCache(sleep: { _ in })
    if let chat { cache.setData(.chatEntity(chatID: "chat-1"), as: Chat.self) { _ in chat } }
    let entitlements = showsCost ? aibridgeEntitlements : .unlicensed
    cache.setData(.entitlements, as: Entitlements.self) { _ in entitlements }
    let model = ChatSummaryModel(chatID: "chat-1", cache: cache, fetchEntitlements: { entitlements }, fetchCost: fetchCost)
    return (model, cache)
}

private let aibridgeEntitlements = Entitlements(
    features: ["aibridge": Feature(entitlement: .entitled, enabled: true)],
    hasLicense: true
)

@MainActor
struct ChatSummaryModelTests {
    @Test func emptySummaryTextsNormalAndSubagent() {
        let (normal, _) = makeSummaryModel(chat: makeChat(), showsCost: true) { _ in
            throw CostFailure()
        }
        #expect(normal.summaryText == nil)
        #expect(!normal.isSubagent)
        #expect(normal.emptySummaryText == "No summary yet.")

        let (subagent, _) = makeSummaryModel(chat: makeChat(extra: ["parent_chat_id": "chat-0"]), showsCost: true) { _ in
            throw CostFailure()
        }
        #expect(subagent.isSubagent)
        #expect(subagent.emptySummaryText == "Summary pending agent completion.")
    }

    @Test func summaryTextIsTrimmed() {
        let (model, _) = makeSummaryModel(chat: makeChat(extra: ["summary": "  Fixed the login race.\n"]), showsCost: false) { _ in
            throw CostFailure()
        }
        #expect(model.summaryText == "Fixed the login race.")
    }

    @Test func costTreeIDPrecedence() {
        let withRoot = makeSummaryModel(chat: makeChat(extra: ["root_chat_id": "root", "parent_chat_id": "parent"]), showsCost: true) { _ in
            throw CostFailure()
        }
        #expect(withRoot.0.costTreeID == "root")

        let parentOnly = makeSummaryModel(chat: makeChat(extra: ["root_chat_id": "", "parent_chat_id": "parent"]), showsCost: true) { _ in
            throw CostFailure()
        }
        #expect(parentOnly.0.costTreeID == "parent")

        let plain = makeSummaryModel(chat: makeChat(), showsCost: true) { _ in
            throw CostFailure()
        }
        #expect(plain.0.costTreeID == "chat-1")
    }

    @Test func costShowsOnceTheAibridgeEntitlementLoads() async {
        let cache = QueryCache(sleep: { _ in })
        cache.setData(.chatEntity(chatID: "chat-1"), as: Chat.self) { _ in makeChat() }
        let model = ChatSummaryModel(chatID: "chat-1", cache: cache, fetchEntitlements: { aibridgeEntitlements }) { _ in
            throw CostFailure()
        }
        #expect(model.cost == .hidden)
        #expect(model.observedCostTreeID == nil)
        let task = Task { await model.observeEntitlements() }
        for _ in 0..<200 { await Task.yield() }
        #expect(model.showsCost)
        #expect(model.observedCostTreeID == "chat-1")
        #expect(model.cost == .none)
        task.cancel()
    }

    @Test func costStaysHiddenWithoutALicence() async {
        let cache = QueryCache(sleep: { _ in })
        cache.setData(.chatEntity(chatID: "chat-1"), as: Chat.self) { _ in makeChat() }
        let model = ChatSummaryModel(chatID: "chat-1", cache: cache, fetchEntitlements: { .unlicensed }) { _ in
            throw CostFailure()
        }
        let task = Task { await model.observeEntitlements() }
        for _ in 0..<200 { await Task.yield() }
        #expect(cache.data(.entitlements, as: Entitlements.self) == .unlicensed)
        #expect(model.cost == .hidden)
        #expect(model.observedCostTreeID == nil)
        task.cancel()
    }

    @Test func costHiddenWhenShowsCostIsFalse() async {
        let (model, cache) = makeSummaryModel(chat: makeChat(), showsCost: false) { _ in
            throw CostFailure()
        }
        #expect(model.cost == .hidden)
        await model.observeCost()
        #expect(cache.state(.chatCostTree(rootChatID: "chat-1")).fetchStatus == .idle)
    }

    @Test func costValueAfterObserveCostRuns() async {
        let cost = decodeFixture(ChatCost.self, [
            "chat_id": "c",
            "total_cost_micros": 1234567,
            "request_count": 1,
            "unpriced_request_count": 0,
        ])
        let (model, _) = makeSummaryModel(chat: makeChat(), showsCost: true) { _ in cost }
        #expect(model.cost == .none)
        let task = Task { await model.observeCost() }
        for _ in 0..<200 { await Task.yield() }
        #expect(model.cost == .value("$1.23", note: .estimated))
        task.cancel()
    }

    @Test func unpricedRequestsMarkTheCostIncomplete() async {
        let cost = ChatCost(chatID: "chat-1", totalCostMicros: 0, requestCount: 3, unpricedRequestCount: 3)
        let (model, _) = makeSummaryModel(chat: makeChat(), showsCost: true) { _ in cost }
        let task = Task { await model.observeCost() }
        for _ in 0..<200 { await Task.yield() }
        #expect(model.cost == .value("$0.00", note: .incomplete(unpricedRequestCount: 3)))
        task.cancel()
    }

    @Test func costUnavailableWhenTheFetchFails() async {
        let (model, _) = makeSummaryModel(chat: makeChat(), showsCost: true) { _ in
            throw CostFailure()
        }
        let task = Task { await model.observeCost() }
        for _ in 0..<200 { await Task.yield() }
        #expect(model.cost == .unavailable)
        task.cancel()
    }

    @Test func observeCostDoesNothingWithoutAChat() async {
        let (model, cache) = makeSummaryModel(chat: nil, showsCost: true) { _ in
            throw CostFailure()
        }
        await model.observeCost()
        #expect(cache.state(.chatCostTree(rootChatID: "chat-1")).fetchStatus == .idle)
        #expect(model.cost == .none)
    }

    @Test func summaryLinksRenderAsText() {
        let blocks = ChatSummaryView.summaryBlocks("- See [the PR](https://example.com) **now**")
        #expect(blocks == [.list(ordered: false, start: 1, items: [
            MarkdownListItem(blocks: [.paragraph([.text("See "), .text("the PR"), .text(" "), .strong([.text("now")])])]),
        ])])
    }
}
