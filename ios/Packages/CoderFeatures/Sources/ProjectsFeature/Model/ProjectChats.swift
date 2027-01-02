import CoderModels
import Foundation
import QueryCache

/// The chats of one project, for its page and for the column of the wide layout.
@MainActor
struct ProjectChats {
    let projectID: String
    let cache: QueryCache
    let service: ProjectsService
    let currentUserID: String

    var key: QueryKey { .chatProjectList(projectID: projectID, params: ProjectPageModel.chatParams) }
    var state: QueryState { cache.state(key) }

    var query: InfiniteQueryDefinition<[Chat]> {
        let service = service
        let projectID = projectID
        let params = ProjectPageModel.chatParams
        return InfiniteQueryDefinition(
            key: key,
            options: QueryOptions(refetchOnForeground: true),
            initialPageParam: 0,
            nextPageParam: { last, pages in ChatListParams.nextPageParam(lastPage: last, pageCount: pages.count) },
            fetchPage: { pageParam in
                try await service.chats(projectID, params.queryString, ChatListParams.offset(forPageParam: pageParam))
            }
        )
    }

    /// Loaded rows minus those archived or moved away since
    /// (`ProjectChatsList.tsx:24-29`). Nil while the first page loads.
    var loaded: [Chat]? {
        cache.data(key, as: ChatPages.self).map { data in
            data.pages.flatMap { $0 }.filter { ProjectPageModel.shows($0, in: projectID) }
        }
    }

    /// The viewer's own pinned chats by `pin_order`; another member's pinned
    /// chat stays under "Chats" (`ProjectChatsListView.tsx:77-96`).
    var pinned: [Chat] {
        (loaded ?? []).filter { $0.pinOrder > 0 && $0.ownerID == currentUserID }.sorted { $0.pinOrder < $1.pinOrder }
    }

    var unpinned: [Chat] {
        let pinned = Set(pinned.map(\.id))
        return (loaded ?? []).filter { !pinned.contains($0.id) }
    }

    /// "Owned by you" or "Owned by {name}" (`ProjectChatRow.tsx:92-95`).
    func ownerLabel(for chat: Chat) -> String {
        if chat.ownerID == currentUserID { return L10n.string("chat.ownedByYou") }
        let name = [chat.ownerName, chat.ownerUsername].compactMap { $0 }.first { !$0.isEmpty } ?? ""
        return L10n.format("chat.ownedBy", name)
    }

    // MARK: Column (DECISIONS P146)

    static let columnLimit = 10

    /// The first chats, pinned ones first. Nil while the first page loads.
    var inColumn: [Chat]? {
        loaded == nil ? nil : Array((pinned + unpinned).prefix(Self.columnLimit))
    }

    /// The IDs of the rows below the project, with the subagents of the chats `expanded`.
    func columnIDs(expanded: Set<String>) -> [String] {
        (inColumn ?? []).flatMap { chat in
            [chat.id] + (expanded.contains(chat.id) ? chat.children.map(\.id) : [])
        }
    }

    /// The project's page has more chats than the column.
    var hasMoreThanColumn: Bool {
        (loaded?.count ?? 0) > Self.columnLimit || state.hasNextPage
    }
}
