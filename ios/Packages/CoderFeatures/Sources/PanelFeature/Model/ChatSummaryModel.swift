import CoderAPI
import CoderModels
import DesignKit
import Foundation
import Observation
import QueryCache

/// The "Summary" tab (`AP/components/ChatSummary.tsx` and
/// `ChatSummaryPanel.tsx`, docs/07 section 7.3).
@MainActor
@Observable
public final class ChatSummaryModel {
    public let chatID: String

    @ObservationIgnored let cache: QueryCache
    @ObservationIgnored let fetchEntitlements: @Sendable () async throws -> Entitlements
    @ObservationIgnored let fetchCost: @Sendable (_ chatID: String) async throws -> ChatCost

    public init(
        chatID: String,
        cache: QueryCache,
        fetchEntitlements: @escaping @Sendable () async throws -> Entitlements,
        fetchCost: @escaping @Sendable (String) async throws -> ChatCost
    ) {
        self.chatID = chatID
        self.cache = cache
        self.fetchEntitlements = fetchEntitlements
        self.fetchCost = fetchCost
    }

    public static func live(chatID: String, cache: QueryCache, client: APIClient) -> ChatSummaryModel {
        ChatSummaryModel(
            chatID: chatID,
            cache: cache,
            fetchEntitlements: { try await client.getEntitlements() },
            fetchCost: { try await client.send(API.getChatCost(chatID: $0)) }
        )
    }

    /// `useFeatureVisibility().aibridge` (`ChatSummaryPanel.tsx:27`).
    public var showsCost: Bool { cache.isFeatureVisible(.aibridge) }

    var chat: Chat? { cache.data(.chatEntity(chatID: chatID), as: Chat.self) }

    /// `summary?.trim()`, nil when empty (`ChatSummary.tsx:39`).
    public var summaryText: String? {
        guard let summary = chat?.summary?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty else {
            return nil
        }
        return summary
    }

    /// Subagent summaries are the agent's final report, so the empty state
    /// reads as pending rather than absent (`ChatSummary.tsx:5-6`).
    public var isSubagent: Bool { !(chat?.parentChatID ?? "").isEmpty }

    public var emptySummaryText: String {
        isSubagent ? L10n.string("summary.empty.pending") : L10n.string("summary.empty")
    }

    public var createdAt: Date? { chat?.createdAt.date }
    public var updatedAt: Date? { chat?.updatedAt.date }

    public var costTreeID: String { chat?.costTreeID ?? chatID }

    /// What the "Cost:" row shows (`ChatSummary.tsx:56-73`).
    public enum CostState: Equatable {
        case hidden
        case loading
        case unavailable
        /// The formatted total cost of the whole chat tree.
        case value(String, note: ChatCostNote)
        /// A settled query without a value, the web's "-".
        case none
    }

    public var cost: CostState {
        guard showsCost else { return .hidden }
        let key = QueryKey.chatCostTree(rootChatID: costTreeID)
        let state = cache.state(key)
        if state.error != nil { return .unavailable }
        if let data = cache.data(key, as: ChatCost.self) {
            return .value(formatCostMicros(data.totalCostMicros), note: ChatCostNote(unpricedRequestCount: data.unpricedRequestCount))
        }
        if state.isFetching { return .loading }
        return .none
    }

    /// Observes the entitlements while the calling task runs.
    public func observeEntitlements() async {
        let fetchEntitlements = fetchEntitlements
        cache.observe(QueryDefinition(key: .entitlements) { try await fetchEntitlements() })
        defer { cache.release(.entitlements) }
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(3600))
        }
    }

    /// The cost tree to observe: set only when the feature is visible and
    /// the chat is loaded (`ChatSummaryPanel.tsx:27-40`).
    public var observedCostTreeID: String? {
        showsCost && chat != nil ? costTreeID : nil
    }

    /// Observes the cost of `observedCostTreeID` while the calling task runs.
    public func observeCost() async {
        guard let id = observedCostTreeID else { return }
        let fetchCost = fetchCost
        cache.observe(QueryDefinition.chatCost(rootChatID: id) { try await fetchCost(id) })
        defer { cache.release(.chatCostTree(rootChatID: id)) }
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(3600))
        }
    }
}
