import CoderModels
import Foundation

// The chat watch handlers of `AgentsPageLayout.tsx:308-479` (docs/06
// section 2.3, docs/05 section 3).

extension QueryCache {
    /// The `message` handler of the chat watch socket
    /// (`AgentsPageLayout.tsx:333-463`). Returns the status the lists held
    /// before the write, which the completion chime compares against.
    @discardableResult
    public func applyChatWatchEvent(_ event: ChatWatchEvent, activeChatID: String?, hasPRStatusFilter: Bool) -> ChatStatus? {
        if event.kind == .forkChange {
            let activity = event.forkChange?.activity ?? []
            mergeForkActivity(activity)
            if !activity.isEmpty { invalidateChatSearches() }
            return nil
        }
        let chat = event.chat
        let previousStatus = findChatInListCaches(chat.id)?.status

        if event.kind == .deleted {
            applyWatchedChatArchived(chat)
            return previousStatus
        }

        // Only the diff file contents refetch: the merge below writes the
        // chat's diff statuses.
        if event.kind == .diffStatusChange { invalidateChatDiffContents(chat.id) }
        // The web cancels the list refetches here so their answers cannot
        // undo this frame. Frames that keep coming would then cancel every
        // refetch, and the read state a refetch carries reaches no frame
        // (the server's read marks publish nothing). Instead a refetch in
        // flight lands, the frame's list writes run again over its answer
        // (`writeListsOverRefetches`), and an invalidation queues one more.
        cancelLoadedChatEntityRefetch(chat.id)

        if event.kind == .created {
            if let parentID = chat.parentChatID {
                writeListsOverRefetches { cache, _ in cache.addChildToParentInCache(chat, parentID: parentID) }
                let key = QueryKey.chatEntity(chatID: chat.id)
                let cached = data(key, as: Chat.self)
                if cached?.archived == true || (cached == nil && !keys(matching: .key(key)).isEmpty) {
                    applyWatchedChatCreatedOrUnarchived(chat)
                }
            } else {
                applyWatchedChatCreatedOrUnarchived(chat)
                prependToInfiniteChatsCache(chat)
            }
            return previousStatus
        }

        mergeWatchedChatIntoCaches(chat, options: ChatWatchMergeOptions(
            eventKind: event.kind,
            activeChatID: activeChatID,
            changedDiffStatus: event.changedDiffStatus
        ))
        // A sub-agent's turn sets its nested row's dot, which only a refetch
        // corrects once the server has read it.
        let childStatusChange = chat.parentChatID != nil && event.kind == .statusChange
        if childStatusChange || shouldInvalidateFilteredChatList(chat, eventKind: event.kind, hasPRStatusFilter: hasPRStatusFilter) {
            invalidateChatListsAfterRefetch()
        }
        if shouldInvalidateChatSearches(event.kind) { invalidateChatSearches() }
        if shouldInvalidateChatsByWorkspace(event.kind) { invalidateChatsByWorkspace() }
        if event.kind == .contextDirty { invalidateChatEntity(chat.id) }
        if event.kind == .projectChange {
            resetUnloadedChatEntity(chat.id)
            invalidateChatEntity(chat.id)
            if chat.parentChatID == nil { resetUnloadedChatLists() }
        }
        return previousStatus
    }

    /// Runs a frame's list writes now, and again (`isReplay`) after each list
    /// refetch already in flight lands, over its answer, which may predate
    /// the frame. The writes go to every list, so they must be idempotent.
    func writeListsOverRefetches(_ write: @escaping @MainActor (QueryCache, _ isReplay: Bool) -> Void) {
        let refetching = keysRefetching(.chatListsAndProjectLists)
        write(self, false)
        for key in refetching {
            replayAfterRefetch(key) { [weak self] in
                if let self { write(self, true) }
            }
        }
    }

    /// The `open` handler (`AgentsPageLayout.tsx:465-477`): events missed
    /// while disconnected only arrive through a refetch.
    public func applyChatWatchOpen(activeChatID: String?) {
        invalidateChatListQueries()
        invalidateChatsByWorkspace()
        invalidateChatSearches()
        invalidate(.key(.chatProjectSummaries))
        if let activeChatID {
            invalidateChatEntity(activeChatID)
            invalidateChatDiffContents(activeChatID)
        }
    }

    /// Opening a chat clears its unread dot at once; the server marks it read
    /// when the stream connects (`AgentsPageLayout.tsx:308-328`). Unlike the
    /// web, a sub-agent row nested under its parent is cleared too.
    public func clearUnreadForOpenedChat(_ chatID: String) {
        clearUnreadForLeftChat(chatID)
        invalidateChatListQueries()
        invalidateChatSearches()
    }

    /// Leaving a chat whose stream connected clears its dot again: a list
    /// read while it was open can predate the server marking it read, which
    /// it also does when the stream disconnects. No refetch, as that could
    /// race the disconnect.
    public func clearUnreadForLeftChat(_ chatID: String) {
        _ = applyChatReadStateToLists(chatID, read: true)
    }

    /// Leaving an unread chat whose stream never connected: the server did
    /// not mark it read, so the dot the open cleared comes back and the
    /// lists reread the server.
    public func restoreUnreadForLeftChat(_ chatID: String) {
        _ = applyChatReadStateToLists(chatID, read: false)
        invalidateChatListQueries()
        invalidateChatSearches()
    }
}

/// `shouldInvalidateFilteredChatList` (`AgentsPageLayout.tsx:102-125`):
/// whether an event can move a root chat into or out of a filtered list.
public func shouldInvalidateFilteredChatList(_ chat: Chat, eventKind: ChatWatchEventKind, hasPRStatusFilter: Bool) -> Bool {
    if chat.parentChatID != nil { return false }
    if eventKind == .diffStatusChange { return hasPRStatusFilter }
    return eventKind == .projectChange || eventKind == .statusChange
}

/// `shouldInvalidateChatSearches` (`queries/chats.ts:1066-1079`).
public func shouldInvalidateChatSearches(_ kind: ChatWatchEventKind) -> Bool {
    [.titleChange, .statusChange, .diffStatusChange, .actionRequired].contains(kind)
}

/// `shouldInvalidateChatsByWorkspace` (`queries/chats.ts:1053-1059`).
public func shouldInvalidateChatsByWorkspace(_ kind: ChatWatchEventKind) -> Bool {
    kind == .statusChange || kind == .actionRequired
}
