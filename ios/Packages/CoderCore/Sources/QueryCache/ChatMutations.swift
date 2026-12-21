import CoderModels
import Foundation
import Observation

// The chat mutations of `site/src/api/queries/chats.ts`: each method runs the
// web's onMutate, mutationFn, onError or onSuccess, and onSettled in order,
// and rethrows the request error so the caller shows the web's toast.

/// `ArchiveAndDeleteError` (`queries/chats.ts:1736-1747`): which step failed.
public struct ArchiveAndDeleteError: Error {
    public enum Step: Sendable { case archive, delete }
    public let step: Step
    public let cause: any Error
}

@MainActor
@Observable
public final class ChatMutations {
    public struct Service: Sendable {
        public var updateChat: @Sendable (_ chatID: String, _ request: UpdateChatRequest) async throws -> Void
        /// `API.deleteWorkspace`; returns nil when the workspace is already
        /// gone (404 or 410, `isWorkspaceNotFound`).
        public var deleteWorkspace: @Sendable (_ workspaceID: String) async throws -> WorkspaceBuild?

        public init(
            updateChat: @escaping @Sendable (_ chatID: String, _ request: UpdateChatRequest) async throws -> Void,
            deleteWorkspace: @escaping @Sendable (_ workspaceID: String) async throws -> WorkspaceBuild?
        ) {
            self.updateChat = updateChat
            self.deleteWorkspace = deleteWorkspace
        }
    }

    public let cache: QueryCache
    @ObservationIgnored private let service: Service
    /// Pending mutations under `chatArchiveMutationKey(chatId)`: archive,
    /// unarchive and archive-and-delete.
    private var archiving: [String: Int] = [:]
    /// Pending mutations under `chatReadStateMutationKey(chatId)`.
    private var readUpdates: [String: Int] = [:]

    public init(cache: QueryCache, service: Service) {
        self.cache = cache
        self.service = service
    }

    public func isArchiving(_ chatID: String) -> Bool { archiving[chatID, default: 0] > 0 }
    public func isUpdatingReadState(_ chatID: String) -> Bool { readUpdates[chatID, default: 0] > 0 }

    // MARK: Pin (`queries/chats.ts:2181-2295`)

    /// `pinChat`: appears last in Pinned until the lists refetch.
    public func pin(_ chatID: String) async throws {
        let context = beginPinChange(chatID)
        let order = cache.nextOptimisticPinOrder()
        cache.setListedChatPinOrder(chatID, order)
        cache.copyFolderChatToSidebarList(chatID)
        if var chat = context.previousChat {
            chat.pinOrder = Int32(order)
            cache.setData(.chatEntity(chatID: chatID), as: Chat.self) { _ in chat }
        }
        try await settlePinChange(chatID, context: context, request: UpdateChatRequest(pinOrder: 1))
    }

    /// `unpinChat`.
    public func unpin(_ chatID: String) async throws {
        let context = beginPinChange(chatID)
        cache.setListedChatPinOrder(chatID, 0)
        if var chat = context.previousChat {
            chat.pinOrder = 0
            cache.setData(.chatEntity(chatID: chatID), as: Chat.self) { _ in chat }
        }
        try await settlePinChange(chatID, context: context, request: UpdateChatRequest(pinOrder: 0))
    }

    /// `reorderPinnedChat`: `pinOrder` is the 1-based position in Pinned.
    /// The web has no rollback; the settle refetch restores the order.
    public func reorderPinned(_ chatID: String, pinOrder: Int) async throws {
        cache.cancelChatListQueries()
        cache.cancelChatEntity(chatID)
        var pinned = (cache.readInfiniteChatsCache() ?? []).filter { $0.pinOrder > 0 }.sorted { $0.pinOrder < $1.pinOrder }
        if let oldIndex = pinned.firstIndex(where: { $0.id == chatID }) {
            let moved = pinned.remove(at: oldIndex)
            pinned.insert(moved, at: min(max(pinOrder - 1, 0), pinned.count))
            let orders = Dictionary(uniqueKeysWithValues: pinned.enumerated().map { ($1.id, Int32($0 + 1)) })
            cache.updateInfiniteChatsCache { chats in
                chats.map { chat in
                    guard let order = orders[chat.id] else { return chat }
                    var chat = chat
                    chat.pinOrder = order
                    return chat
                }
            }
        }
        defer {
            cache.invalidateChatListQueries()
            cache.invalidateChatEntity(chatID)
        }
        try await service.updateChat(chatID, UpdateChatRequest(pinOrder: pinOrder))
    }

    private struct PinChangeContext {
        let previousChat: Chat?
        let previousPinOrder: Int32?
    }

    private func beginPinChange(_ chatID: String) -> PinChangeContext {
        cache.cancelChatListQueries()
        cache.cancelChatEntity(chatID)
        return PinChangeContext(
            previousChat: cache.data(.chatEntity(chatID: chatID), as: Chat.self),
            previousPinOrder: cache.findChatInListCaches(chatID)?.pinOrder
        )
    }

    /// `rollBackPinChange` on error, then the shared onSettled.
    private func settlePinChange(_ chatID: String, context: PinChangeContext, request: UpdateChatRequest) async throws {
        defer {
            cache.invalidateChatListQueries()
            cache.invalidateChatEntity(chatID)
        }
        do {
            try await service.updateChat(chatID, request)
        } catch {
            if let previous = context.previousPinOrder { cache.setListedChatPinOrder(chatID, Int(previous)) }
            cache.invalidateChatListQueries()
            if let chat = context.previousChat {
                cache.setData(.chatEntity(chatID: chatID), as: Chat.self) { _ in chat }
            }
            throw error
        }
    }

    // MARK: Read state (`queries/chats.ts:1992-2170`)

    /// `markChatRead` and `markChatUnread`.
    public func setRead(_ chatID: String, read: Bool) async throws {
        readUpdates[chatID, default: 0] += 1
        cache.cancelChatListQueries()
        cache.cancelChatEntity(chatID)
        let previousChat = cache.data(.chatEntity(chatID: chatID), as: Chat.self)
        let previousLists = cache.applyChatReadStateToLists(chatID, read: read)
        if var chat = previousChat {
            chat.hasUnread = !read
            cache.setData(.chatEntity(chatID: chatID), as: Chat.self) { _ in chat }
        }
        defer {
            // Another pending read update would lose its optimistic state to
            // the refetch, so only the last one settling refetches the lists.
            if readUpdates.values.reduce(0, +) <= 1 { cache.invalidateChatListQueries() }
            cache.invalidateChatEntity(chatID)
            // The chat's project counts its unread chats (`ChatTreeNode.tsx:186-188`).
            cache.invalidate(.key(.chatProjectSummaries))
            readUpdates[chatID, default: 1] -= 1
            if readUpdates[chatID] == 0 { readUpdates[chatID] = nil }
        }
        do {
            try await service.updateChat(chatID, UpdateChatRequest(read: read))
        } catch {
            cache.restoreChatLists(chatID, snapshot: previousLists)
            if let previousChat {
                cache.setData(.chatEntity(chatID: chatID), as: Chat.self) { current in
                    current.map { current in
                        var current = current
                        current.hasUnread = previousChat.hasUnread
                        return current
                    }
                }
            }
            throw error
        }
    }

    // MARK: Project (`queries/chats.ts:1925-1985`)

    /// `moveChatToProject`; a nil project removes the chat from its project
    /// (the nil UUID, `queries/chats.ts:1953-1956`).
    public func moveToProject(_ chatID: String, projectID: String?) async throws {
        cache.cancelChatListQueries()
        cache.cancelChatEntity(chatID)
        let previousChat = cache.findChatInListCaches(chatID) ?? cache.data(.chatEntity(chatID: chatID), as: Chat.self)
        cache.setCachedChatProjectID(chatID, projectID)
        cache.copyFolderChatToSidebarList(chatID)
        defer {
            cache.invalidateChatListQueries()
            cache.invalidateChatEntity(chatID)
        }
        do {
            try await service.updateChat(chatID, UpdateChatRequest(projectID: projectID ?? nilUUID))
        } catch {
            cache.setCachedChatProjectID(chatID, previousChat?.projectID)
            throw error
        }
    }

    // MARK: Archive (`queries/chats.ts:1609-1809`)

    /// `archiveChat`.
    public func archive(_ chatID: String) async throws {
        archiving[chatID, default: 0] += 1
        defer { endArchiving(chatID) }
        cache.cancelChatListQueries()
        cache.cancelChatEntity(chatID)
        let previousChat = cache.data(.chatEntity(chatID: chatID), as: Chat.self)
        // Project pages hide archived rows, so a failed archive restores
        // these lists instead of waiting on a refetch that may also fail.
        let previousProjectLists = cache.keys(matching: .chatProjectLists).compactMap { key in
            cache.data(key, as: ChatPages.self).map { (key, $0) }
        }
        cache.updateInfiniteChatsCache { chats in
            chats.map { $0.id == chatID ? QueryCache.patchChatArchiveState($0, archived: true) : $0 }
        }
        cache.removeChildFromParentInCache(chatID)
        if let previousChat {
            cache.setData(.chatEntity(chatID: chatID), as: Chat.self) { _ in
                QueryCache.patchChatArchiveState(previousChat, archived: true)
            }
        }
        defer { invalidateAfterArchiveChange(chatID) }
        do {
            try await service.updateChat(chatID, UpdateChatRequest(archived: true))
        } catch {
            cache.invalidateChatListQueries()
            for (key, data) in previousProjectLists {
                cache.setData(key, as: ChatPages.self) { _ in data }
            }
            if let previousChat {
                cache.setData(.chatEntity(chatID: chatID), as: Chat.self) { _ in previousChat }
            }
            throw error
        }
        cache.applyChatArchiveStateToCaches(chatID, archived: true)
        cache.removeChatFromChatsByWorkspace(chatID)
    }

    /// `unarchiveChat`.
    public func unarchive(_ chatID: String) async throws {
        archiving[chatID, default: 0] += 1
        defer { endArchiving(chatID) }
        cache.cancelChatListQueries()
        cache.cancelChatEntity(chatID)
        let previousChat = cache.data(.chatEntity(chatID: chatID), as: Chat.self)
        cache.updateInfiniteChatsCache { chats in
            chats.map { $0.id == chatID ? QueryCache.patchChatArchiveState($0, archived: false) : $0 }
        }
        if let previousChat {
            cache.setData(.chatEntity(chatID: chatID), as: Chat.self) { _ in
                QueryCache.patchChatArchiveState(previousChat, archived: false)
            }
        }
        defer { invalidateAfterArchiveChange(chatID) }
        do {
            try await service.updateChat(chatID, UpdateChatRequest(archived: false))
        } catch {
            // Only this row is restored, so updates to other rows made while
            // the request ran survive.
            cache.updateInfiniteChatsCache { chats in
                chats.map { $0.id == chatID ? QueryCache.patchChatArchiveState($0, archived: true) : $0 }
            }
            cache.invalidateChatListQueries()
            if let previousChat {
                cache.setData(.chatEntity(chatID: chatID), as: Chat.self) { _ in previousChat }
            }
            throw error
        }
        cache.applyChatArchiveStateToCaches(chatID, archived: false)
    }

    /// `archiveAndDeleteChat`: archives, then deletes the workspace. The chat
    /// stays archived when the delete fails, since the build may have
    /// committed despite the failed response. Returns the delete build.
    public func archiveAndDelete(_ chatID: String, workspaceID: String?) async throws(ArchiveAndDeleteError) -> WorkspaceBuild? {
        archiving[chatID, default: 0] += 1
        defer {
            invalidateAfterArchiveChange(chatID)
            endArchiving(chatID)
        }
        do {
            try await service.updateChat(chatID, UpdateChatRequest(archived: true))
        } catch {
            throw ArchiveAndDeleteError(step: .archive, cause: error)
        }
        var build: WorkspaceBuild?
        if let workspaceID {
            do {
                build = try await service.deleteWorkspace(workspaceID)
            } catch {
                throw ArchiveAndDeleteError(step: .delete, cause: error)
            }
        }
        cache.applyChatArchiveStateToCaches(chatID, archived: true)
        cache.removeChatFromChatsByWorkspace(chatID)
        // `queries/chats.ts:1791-1794`, `workspaceQuotaKey` as a prefix.
        if workspaceID != nil {
            cache.invalidateWorkspaceListQueries()
            cache.invalidate(.workspaceQuotas)
        }
        return build
    }

    private func invalidateAfterArchiveChange(_ chatID: String) {
        cache.invalidateChatListQueries()
        cache.invalidateChatEntity(chatID)
        cache.invalidateChatsByWorkspace()
        cache.invalidateChatSearches()
    }

    private func endArchiving(_ chatID: String) {
        archiving[chatID, default: 1] -= 1
        if archiving[chatID] == 0 { archiving[chatID] = nil }
    }

    // MARK: Title (`queries/chats.ts:2298-2330`)

    /// `updateChatTitle`. The server assigns `title_updated_at`, so the
    /// cache is invalidated rather than patched.
    public func rename(_ chatID: String, title: String) async throws {
        defer {
            cache.invalidateChatListQueries()
            cache.invalidateChatEntity(chatID)
            cache.invalidateChatSearches()
        }
        try await service.updateChat(chatID, UpdateChatRequest(title: title))
    }
}

// MARK: Cache helpers

/// Rows of the list caches before a read-state change (`ChatListSnapshot`).
public typealias ChatListSnapshot = [(key: QueryKey, data: ChatPages)]

extension QueryCache {
    /// `cancelChatListQueries`.
    public func cancelChatListQueries() { cancel(.chatListsAndProjectLists) }

    /// `cancelChatEntity`.
    public func cancelChatEntity(_ chatID: String) { cancel(.key(.chatEntity(chatID: chatID))) }

    /// `readInfiniteChatsCache`: the flat rows of the first sidebar list
    /// with data. The app observes one sidebar list at a time.
    public func readInfiniteChatsCache() -> [Chat]? {
        for key in keys(matching: .chatLists) {
            if let data = data(key, as: ChatPages.self) { return data.pages.flatMap { $0 } }
        }
        return nil
    }

    /// `setListedChatPinOrder`.
    func setListedChatPinOrder(_ chatID: String, _ pinOrder: Int) {
        updateInfiniteChatsCache { chats in
            chats.map { chat in
                guard chat.id == chatID else { return chat }
                var chat = chat
                chat.pinOrder = Int32(pinOrder)
                return chat
            }
        }
    }

    /// `getNextOptimisticPinOrder`: one past the highest cached pin in the
    /// sidebar lists.
    func nextOptimisticPinOrder() -> Int {
        var highest: Int32 = 0
        for key in keys(matching: .chatLists) {
            for page in data(key, as: ChatPages.self)?.pages ?? [] {
                for chat in page { highest = max(highest, chat.pinOrder) }
            }
        }
        return Int(highest) + 1
    }

    /// `copyFolderChatToSidebarList`: a pin or move takes a folder-only chat
    /// out of its folder, so it gets a copy in the sidebar list with the
    /// same filters, or it would vanish until the lists refetch.
    func copyFolderChatToSidebarList(_ chatID: String) {
        for key in keys(matching: .chatProjectLists) {
            guard case .chatProjectList(_, let params) = key,
                  let chat = data(key, as: ChatPages.self)?.pages.joined().first(where: { $0.id == chatID }) else { continue }
            setData(.chatList(params), as: ChatPages.self) { prev in
                guard var prev, !prev.pages.isEmpty,
                      !prev.pages.contains(where: { $0.contains { $0.id == chatID } }) else { return nil }
                prev.pages[0].insert(chat, at: 0)
                return prev
            }
        }
    }

    /// `setCachedChatProjectId`.
    func setCachedChatProjectID(_ chatID: String, _ projectID: String?) {
        let patch = { (chat: Chat) -> Chat in
            var chat = chat
            chat.projectID = projectID
            return chat
        }
        updateInfiniteChatsCache { chats in chats.map { $0.id == chatID ? patch($0) : $0 } }
        setData(.chatEntity(chatID: chatID), as: Chat.self) { $0.map(patch) }
    }

    /// `applyChatReadStateToLists`: patches roots and nested children in
    /// place. The list `select` hides roots the read filter excludes.
    func applyChatReadStateToLists(_ chatID: String, read: Bool) -> ChatListSnapshot {
        var snapshot: ChatListSnapshot = []
        for key in keys(matching: .chatListsAndProjectLists) {
            guard let data = data(key, as: ChatPages.self) else { continue }
            var changed = false
            let pages = data.pages.map { page in
                page.map { chat -> Chat in
                    var chat = chat
                    if chat.id == chatID {
                        changed = true
                        chat.hasUnread = !read
                    } else if chat.children.contains(where: { $0.id == chatID }) {
                        changed = true
                        chat.children = chat.children.map { child in
                            var child = child
                            if child.id == chatID { child.hasUnread = !read }
                            return child
                        }
                    }
                    return chat
                }
            }
            guard changed else { continue }
            snapshot.append((key, data))
            setData(key, as: ChatPages.self) { _ in ChatPages(pages: pages, pageParams: data.pageParams) }
        }
        return snapshot
    }

    /// `restoreChatLists`: puts back only this chat's `has_unread`.
    func restoreChatLists(_ chatID: String, snapshot: ChatListSnapshot) {
        for (key, data) in snapshot {
            let previousRoots = data.pages.flatMap { $0 }
            let originalRoot = previousRoots.first { $0.id == chatID }
            setData(key, as: ChatPages.self) { current in
                guard let current else { return nil }
                let pages = current.pages.map { page in
                    page.map { chat -> Chat in
                        var chat = chat
                        if chat.id == chatID, let originalRoot {
                            chat.hasUnread = originalRoot.hasUnread
                        } else if let previousChild = previousRoots.first(where: { $0.id == chat.id })?
                            .children.first(where: { $0.id == chatID }) {
                            chat.children = chat.children.map { child in
                                var child = child
                                if child.id == chatID { child.hasUnread = previousChild.hasUnread }
                                return child
                            }
                        }
                        return chat
                    }
                }
                return ChatPages(pages: pages, pageParams: current.pageParams)
            }
        }
    }
}
