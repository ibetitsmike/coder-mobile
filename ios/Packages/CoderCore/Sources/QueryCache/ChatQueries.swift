import CoderModels
import Foundation

// The chat cache helpers of `site/src/api/queries/chats.ts`, one Swift
// function per web function and under the same name, so a change on the web
// maps to one place here (docs/02, Mirroring the web data layer).

/// Cached data of an infinite chat list (`InfiniteChatsCacheData`).
public typealias ChatPages = InfiniteData<[Chat]>

extension QueryFilter {
    /// `invalidateChatListQueries` targets both families (`queries/chats.ts:1046-1050`).
    public static let chatListsAndProjectLists = QueryFilter {
        switch $0 {
        case .chatList, .chatProjectList: true
        default: false
        }
    }

    /// `projectChatsKey(projectId)`: every project list of one project.
    public static func projectChats(_ projectID: String) -> QueryFilter {
        QueryFilter {
            if case .chatProjectList(let id, _) = $0 { id == projectID } else { false }
        }
    }
}

extension QueryKey {
    /// The archived filter of a sidebar or project list key
    /// (`archivedFilterForChatListKey`, `archivedFilterForProjectListKey`).
    var chatListArchivedFilter: Bool? {
        switch self {
        case .chatList(let params), .chatProjectList(_, let params): params.archived
        default: nil
        }
    }
}

extension QueryDefinition where Value == ChatCost {
    /// `chatCost` (`queries/chats.ts:3166-3171`): 30 seconds stale
    /// (`GATEWAY_REQUEST_STALE_MS`).
    public static func chatCost(rootChatID: String, fetch: @escaping @Sendable () async throws -> ChatCost) -> QueryDefinition {
        QueryDefinition(key: .chatCostTree(rootChatID: rootChatID), options: QueryOptions(staleTime: .seconds(30)), fetch: fetch)
    }
}

extension QueryCache {
    // MARK: Invalidation and cancellation (`queries/chats.ts:1037-1185`)

    public func invalidateChatListQueries() { invalidate(.chatListsAndProjectLists) }
    public func invalidateChatSearches() { invalidate(.chatSearches) }
    public func invalidateChatsByWorkspace() { invalidate(.chatsByWorkspace) }
    public func invalidateChatEntity(_ chatID: String) { invalidate(.key(.chatEntity(chatID: chatID))) }
    public func invalidateChatDiffContents(_ chatID: String) { invalidate(.chatDiffContents(chatID: chatID)) }

    /// `cancelChatListRefetches`: background refetches only, never
    /// pagination or first loads.
    public func cancelChatListRefetches() { cancelRefetches(.chatListsAndProjectLists) }

    /// A watch frame's invalidation: a list refetch in flight is kept and
    /// one more follows it (`QueryCache.invalidateAfterRefetch`).
    public func invalidateChatListsAfterRefetch() { invalidateAfterRefetch(.chatListsAndProjectLists) }

    /// `cancelLoadedChatEntityRefetch`.
    public func cancelLoadedChatEntityRefetch(_ chatID: String) {
        cancelRefetches(.key(.chatEntity(chatID: chatID)))
    }

    /// `resetUnloadedChatEntity`: restarts a first fetch that may predate an event.
    public func resetUnloadedChatEntity(_ chatID: String) {
        let key = QueryKey.chatEntity(chatID: chatID)
        guard !hasData(key) else { return }
        reset(.key(key))
    }

    /// `resetUnloadedChatLists`.
    public func resetUnloadedChatLists() {
        let unloaded = keys(matching: .chatListsAndProjectLists).filter { !hasData($0) }
        reset(QueryFilter { unloaded.contains($0) })
    }

    // MARK: List writes

    /// `updateInfiniteChatsCache`: runs `updater` on every page of every
    /// loaded sidebar and project list.
    public func updateInfiniteChatsCache(_ updater: ([Chat]) -> [Chat]) {
        updateAll(matching: .chatListsAndProjectLists, as: ChatPages.self) { _, data in
            ChatPages(pages: data.pages.map(updater), pageParams: data.pageParams)
        }
    }

    /// Changes one chat in every cached list.
    public func patchListedChat(_ chatID: String, _ change: (inout Chat) -> Void) {
        updateInfiniteChatsCache { chats in
            chats.map { chat in
                guard chat.id == chatID else { return chat }
                var chat = chat
                change(&chat)
                return chat
            }
        }
    }

    /// Changes one chat in every cached list and in its own entry.
    public func patchChat(_ chatID: String, _ change: (inout Chat) -> Void) {
        patchListedChat(chatID, change)
        setData(.chatEntity(chatID: chatID), as: Chat.self) { chat in
            guard var chat else { return nil }
            change(&chat)
            return chat
        }
    }

    /// `findChatInListCaches`.
    public func findChatInListCaches(_ chatID: String) -> Chat? {
        for key in keys(matching: .chatLists) + keys(matching: .chatProjectLists) {
            for page in data(key, as: ChatPages.self)?.pages ?? [] {
                if let chat = page.first(where: { $0.id == chatID }) { return chat }
            }
        }
        return nil
    }

    /// `findChatInListCaches`, then the sub-agent rows nested in their
    /// parents' `children`, which carry their own read state.
    public func findChatOrChildInListCaches(_ chatID: String) -> Chat? {
        if let chat = findChatInListCaches(chatID) { return chat }
        for key in keys(matching: .chatLists) + keys(matching: .chatProjectLists) {
            for page in data(key, as: ChatPages.self)?.pages ?? [] {
                for parent in page {
                    if let child = parent.children.first(where: { $0.id == chatID }) { return child }
                }
            }
        }
        return nil
    }

    /// `prependToInfiniteChatsCache`: adds a new root chat to the first page
    /// of each sidebar list whose archived and status filters admit it,
    /// unless a page already holds it.
    public func prependToInfiniteChatsCache(_ chat: Chat) {
        writeListsOverRefetches { cache, _ in cache.insertCreatedRootChat(chat) }
        if let projectID = chat.projectID, !chat.archived, chat.parentChatID == nil {
            invalidateAfterRefetch(.projectChats(projectID))
        }
    }

    private func insertCreatedRootChat(_ chat: Chat) {
        for key in keys(matching: .chatLists) {
            guard case .chatList(let params) = key else { continue }
            if params.archived != chat.archived { continue }
            let statuses = params.statuses
            let status = chat.status == .interrupting ? ChatStatus.running : chat.status
            if !statuses.isEmpty, statuses.count < ChatStatus.filterOrder.count, !statuses.contains(status) {
                continue
            }
            setData(key, as: ChatPages.self) { prev in
                guard var prev, !prev.pages.isEmpty else { return nil }
                if prev.pages.contains(where: { $0.contains { $0.id == chat.id } }) { return nil }
                prev.pages[0].insert(chat, at: 0)
                return prev
            }
        }
    }

    /// `addChildToParentInCache`. A child whose parent is not loaded is dropped.
    public func addChildToParentInCache(_ child: Chat, parentID: String) {
        updateInfiniteChatsCache { chats in
            chats.map { chat in
                guard chat.id == parentID, !chat.children.contains(where: { $0.id == child.id }) else { return chat }
                var chat = chat
                chat.children.insert(child, at: 0)
                return chat
            }
        }
    }

    /// `updateChildInParentCache`. Returns whether the child was found.
    @discardableResult
    public func updateChildInParentCache(_ childID: String, _ updater: (Chat) -> Chat) -> Bool {
        var found = false
        updateInfiniteChatsCache { chats in
            chats.map { chat in
                guard chat.children.contains(where: { $0.id == childID }) else { return chat }
                found = true
                var chat = chat
                chat.children = chat.children.map { $0.id == childID ? updater($0) : $0 }
                return chat
            }
        }
        return found
    }

    /// `removeChildFromParentInCache`. Returns whether the child was found.
    @discardableResult
    public func removeChildFromParentInCache(_ childID: String) -> Bool {
        var found = false
        updateInfiniteChatsCache { chats in
            chats.map { chat in
                guard chat.children.contains(where: { $0.id == childID }) else { return chat }
                found = true
                var chat = chat
                chat.children.removeAll { $0.id == childID }
                return chat
            }
        }
        return found
    }

    /// `removeChatFromChatsByWorkspace`.
    public func removeChatFromChatsByWorkspace(_ chatID: String) {
        updateAll(matching: .chatsByWorkspace, as: [String: String].self) { _, map in
            map.filter { $0.value != chatID }
        }
    }

    // MARK: Archive state

    /// `applyChatArchiveStateToCaches`: patches the entity and children,
    /// drops the chat from lists whose archived filter no longer matches,
    /// and removes it from search results.
    public func applyChatArchiveStateToCaches(_ chatID: String, archived: Bool) {
        setData(.chatEntity(chatID: chatID), as: Chat.self) { chat in
            chat.map { Self.patchChatArchiveState($0, archived: archived) }
        }
        if archived {
            removeChildFromParentInCache(chatID)
        } else {
            updateChildInParentCache(chatID) { Self.patchChatArchiveState($0, archived: archived) }
        }
        updateAll(matching: .chatListsAndProjectLists, as: ChatPages.self) { key, data in
            let filter = key.chatListArchivedFilter
            let pages = data.pages.map { page in
                page.compactMap { chat -> Chat? in
                    guard chat.id == chatID else { return chat }
                    if let filter, filter != archived { return nil }
                    return Self.patchChatArchiveState(chat, archived: archived)
                }
            }
            return ChatPages(pages: pages, pageParams: data.pageParams)
        }
        updateAll(matching: .chatSearches, as: [Chat].self) { _, rows in
            rows.filter { $0.id != chatID }
        }
    }

    /// `patchChatArchiveState`: archiving also clears the pin.
    static func patchChatArchiveState(_ chat: Chat, archived: Bool) -> Chat {
        var chat = chat
        chat.archived = archived
        if archived { chat.pinOrder = 0 }
        return chat
    }

    /// `applyWatchedChatArchived`, the `deleted` watch event.
    public func applyWatchedChatArchived(_ chat: Chat) {
        if hasData(.chatEntity(chatID: chat.id)) {
            cancelLoadedChatEntityRefetch(chat.id)
        } else {
            resetUnloadedChatEntity(chat.id)
        }
        writeListsOverRefetches { cache, _ in cache.applyChatArchiveStateToCaches(chat.id, archived: true) }
        removeChatFromChatsByWorkspace(chat.id)
        invalidateChatListsAfterRefetch()
        invalidateChatsByWorkspace()
        invalidateChatSearches()
    }

    /// `applyWatchedChatCreatedOrUnarchived`, a root `created` event.
    public func applyWatchedChatCreatedOrUnarchived(_ chat: Chat) {
        if let cached = data(.chatEntity(chatID: chat.id), as: Chat.self) {
            if cached.archived {
                writeListsOverRefetches { cache, _ in cache.applyChatArchiveStateToCaches(chat.id, archived: false) }
            }
        } else {
            resetUnloadedChatEntity(chat.id)
        }
        invalidateChatListsAfterRefetch()
        invalidateChatsByWorkspace()
        invalidateChatSearches()
    }

    // MARK: Watch merge

    /// `mergeWatchedChatIntoCaches`: the same merge on lists, children and
    /// the entity. The list merge runs again over a list refetch in flight,
    /// without setting `has_unread`: the refetch read the server's.
    public func mergeWatchedChatIntoCaches(_ watched: Chat, options: ChatWatchMergeOptions) {
        writeListsOverRefetches { cache, isReplay in
            var options = options
            options.keepsReadState = isReplay
            let merge = { (cached: Chat) in mergeWatchedChatSummary(cached: cached, watched: watched, options: options) }
            cache.updateInfiniteChatsCache { chats in chats.map { $0.id == watched.id ? merge($0) : $0 } }
            cache.updateChildInParentCache(watched.id, merge)
        }
        let merge = { (cached: Chat) in mergeWatchedChatSummary(cached: cached, watched: watched, options: options) }
        setData(.chatEntity(chatID: watched.id), as: Chat.self) { cached in cached.map(merge) }
    }

    public func mergeForkActivity(_ updates: [ChatWatchEvent.ForkChange.Update]) {
        let activity = Dictionary(updates.map { ($0.chatID, $0.activity) }, uniquingKeysWith: { $1 })
        func merge(_ chat: Chat) -> Chat {
            guard let value = activity[chat.id] else { return chat }
            var chat = chat
            chat.forkActivity = value
            return chat
        }
        func mergeFamily(_ chat: Chat) -> Chat {
            var chat = merge(chat)
            chat.children = chat.children.map(merge)
            return chat
        }
        let entityFilter = QueryFilter { if case .chatEntity = $0 { true } else { false } }
        let refetching = keysRefetching(entityFilter)
        writeListsOverRefetches { cache, _ in cache.updateInfiniteChatsCache { chats in chats.map(mergeFamily) } }
        let write = { (cache: QueryCache) in
            for key in cache.keys(matching: entityFilter) {
                guard let cached = cache.data(key, as: Chat.self),
                      activity[cached.id] != nil || cached.children.contains(where: { activity[$0.id] != nil }) else { continue }
                cache.setData(key, as: Chat.self) { cached in cached.map(mergeFamily) }
            }
        }
        write(self)
        for key in refetching { replayAfterRefetch(key) { [weak self] in if let self { write(self) } } }
    }
}

/// `MergeWatchedChatOptions` (`queries/chats.ts:670-674`).
public struct ChatWatchMergeOptions: Sendable {
    public var eventKind: ChatWatchEventKind
    public var activeChatID: String?
    public var changedDiffStatus: ChangedDiffStatus?
    /// Leave `has_unread` as it is (a replay over a list refetch's answer).
    public var keepsReadState = false

    public init(eventKind: ChatWatchEventKind, activeChatID: String? = nil, changedDiffStatus: ChangedDiffStatus? = nil) {
        self.eventKind = eventKind
        self.activeChatID = activeChatID
        self.changedDiffStatus = changedDiffStatus
    }
}

/// `mergeWatchedChatSummary` (`queries/chats.ts:774-938`): merges the
/// fields an event kind owns into the cached chat. Row fields follow
/// `updated_at`; titles follow `title_updated_at` and only change on
/// `title_change`; summaries, diff statuses, context and project each change
/// only on their own event kind.
public func mergeWatchedChatSummary(cached: Chat, watched: Chat, options: ChatWatchMergeOptions) -> Chat {
    let kind = options.eventKind
    let isTitleEvent = kind == .titleChange
    let isStatusEvent = kind == .statusChange
    let isFreshEnough = cached.updatedAt <= watched.updatedAt
    let adoptsRowFields = !isTitleEvent && isFreshEnough

    var next = cached
    if adoptsRowFields, isStatusEvent { next.status = watched.status }
    if isTitleEvent, cached.titleUpdatedAt < watched.titleUpdatedAt {
        next.title = watched.title
        next.titleSource = watched.titleSource
        next.titleUpdatedAt = watched.titleUpdatedAt
    }

    if kind == .diffStatusChange {
        var incoming: [ChatDiffStatus] = []
        var removedRef: DiffStatusRef?
        if let changed = options.changedDiffStatus?.status {
            if isDiffStatusTombstone(changed) {
                removedRef = options.changedDiffStatus?.ref
            } else {
                incoming = [changed]
            }
        }
        next.diffStatuses = mergeDiffStatuses(
            cached: cached.diffStatuses ?? [],
            incoming: incoming,
            primary: watched.diffStatus,
            removedRef: removedRef
        )
        let primaryKey = watched.diffStatus.map(diffStatusRefKey)
        next.diffStatus = next.diffStatuses?.first { diffStatusRefKey($0) == primaryKey }
    }

    if kind == .contextDirty, let context = watched.context {
        // A shallow object spread: fields the event omits keep their cached value.
        var merged = cached.context ?? context
        merged.dirty = context.dirty
        if let value = context.dirtySince { merged.dirtySince = value }
        if let value = context.error { merged.error = value }
        if let value = context.resources { merged.resources = value }
        next.context = merged
    }

    next.queuedForCapacity = isStatusEvent && next.status != .running ? false : (cached.queuedForCapacity ?? false)
    if adoptsRowFields {
        // Watch events leave it out, which does not mean that nothing waits.
        next.forkActivity = watched.forkActivity ?? cached.forkActivity
        next.workspaceID = watched.workspaceID ?? cached.workspaceID
        if watched.agentID == cached.agentID {
            next.buildID = watched.buildID ?? cached.buildID
        }
        next.lastModelConfigID = watched.lastModelConfigID
        next.updatedAt = watched.updatedAt
        if isStatusEvent, !options.keepsReadState, watched.id != options.activeChatID { next.hasUnread = true }
    }
    if kind == .summaryChange { next.lastTurnSummary = watched.lastTurnSummary }
    if kind == .chatSummaryChange { next.summary = watched.summary }
    if kind == .projectChange { next.projectID = watched.projectID }
    return next
}

/// `diffStatusRefKey`.
func diffStatusRefKey(_ status: ChatDiffStatus) -> String {
    "\(status.remoteOrigin ?? "")\u{0}\(status.gitBranch ?? "")"
}

func diffStatusRefKey(_ ref: DiffStatusRef) -> String {
    "\(ref.remoteOrigin)\u{0}\(ref.gitBranch)"
}

/// `isDiffStatusTombstone`: the server sends a status with only `chat_id`
/// when a ref has no row any more.
func isDiffStatusTombstone(_ status: ChatDiffStatus) -> Bool {
    (status.remoteOrigin ?? "").isEmpty
        && (status.gitBranch ?? "").isEmpty
        && (status.url ?? "").isEmpty
        && (status.prNumber ?? 0) == 0
        && (status.pullRequestState ?? "").isEmpty
        && status.pullRequestTitle.isEmpty
}

/// `mergeDiffStatuses`: rows keyed by ref in first-seen order; the embedded
/// primary only fills a missing row; the removed ref is deleted last.
func mergeDiffStatuses(
    cached: [ChatDiffStatus],
    incoming: [ChatDiffStatus],
    primary: ChatDiffStatus?,
    removedRef: DiffStatusRef?
) -> [ChatDiffStatus]? {
    var order: [String] = []
    var rows: [String: ChatDiffStatus] = [:]
    func set(_ status: ChatDiffStatus) {
        let key = diffStatusRefKey(status)
        if rows[key] == nil { order.append(key) }
        rows[key] = status
    }
    cached.forEach(set)
    incoming.forEach(set)
    if let primary, rows[diffStatusRefKey(primary)] == nil { set(primary) }
    if let removedRef {
        let key = diffStatusRefKey(removedRef)
        rows[key] = nil
        order.removeAll { $0 == key }
    }
    let statuses = order.compactMap { rows[$0] }
    return statuses.isEmpty ? nil : statuses
}
