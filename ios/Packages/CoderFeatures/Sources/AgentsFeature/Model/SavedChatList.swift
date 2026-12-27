import CoderAuth
import CoderModels
import Foundation

/// The chat list on the phone (DECISIONS.md P82): the first page of the active chats, and every chat with a copy, because an older one is not on that page.
public actor SavedChatList {
    public struct Rows: Equatable, Sendable {
        public let chats: [Chat]
        public let kept: Set<String>
        public let confirmedAt: Date
    }

    private let copies: SavedCopies
    private let now: @Sendable () -> Date
    private var lastPageWrite: Date?
    private var tail: Task<Void, Never>?

    public init(copies: SavedCopies, now: @escaping @Sendable () -> Date = { .now }) {
        self.copies = copies
        self.now = now
    }

    public func savePage(_ chats: [Chat]) async {
        if let lastPageWrite, now().timeIntervalSince(lastPageWrite) < 60 { return }
        guard let data = try? WireJSON.encoder.encode(chats) else { return }
        if await copies.write("chats", data) {
            lastPageWrite = now()
        }
    }

    public func opened(_ chat: Chat) async {
        let previous = tail
        let task = Task {
            await previous?.value
            await self.writeOpened(chat)
        }
        tail = task
        await task.value
    }

    private func writeOpened(_ chat: Chat) async {
        let oldCopy = await copies.read("opened")
        let old = oldCopy.flatMap {
            try? WireJSON.decoder.decode([Chat].self, from: $0.data)
        } ?? []
        let ids = Set(old.map(\.id))
        let keptIDs = await copied(ids)
        var chat = chat
        chat.children = []
        let retained = old.filter { $0.id != chat.id && keptIDs.contains($0.id) }
        guard let data = try? WireJSON.encoder.encode([chat] + retained) else { return }
        await copies.write("opened", data)
    }

    /// Waits for the store: closed, it would know none.
    public func kept(_ ids: Set<String>) async -> Set<String> {
        await copies.opened()
        return await copied(ids)
    }

    private func copied(_ ids: Set<String>) async -> Set<String> {
        let names = Set(ids.map { "chat:\($0)" })
        let files = await copies.kept(names)
        return Set(ids.filter { files.contains("chat:\($0)") })
    }

    public func openedChats(besides ids: Set<String>) async -> [Chat] {
        await copies.opened()
        guard let opened = await readList("opened") else { return [] }
        let chats = opened.chats
        let keptIDs = await copied(Set(chats.map(\.id)))
        let added = chats.filter {
            !$0.archived && !ids.contains($0.id) && keptIDs.contains($0.id)
        }
        let rowIDs = ids.union(added.map(\.id))
        return added.map { chat -> Chat in
            var chat = chat
            if let parentID = chat.parentChatID, !rowIDs.contains(parentID) {
                chat.parentChatID = nil
            }
            return chat
        }
    }

    public func load() async -> Rows? {
        await copies.opened()
        let page = await readList("chats")
        let opened = await readList("opened")
        guard let confirmedAt = page?.confirmedAt ?? opened?.confirmedAt else { return nil }
        let pageChats = page?.chats ?? []
        let storedOpened = opened?.chats ?? []
        let pageIDs = Set(pageChats.flatMap { [$0.id] + $0.children.map(\.id) })
        let all = pageChats + storedOpened
        let ids = Set(all.flatMap { [$0.id] + $0.children.map(\.id) })
        let keptIDs = await copied(ids)
        let added = await openedChats(besides: pageIDs)
        let rowIDs = Set((pageChats + added).map(\.id))
        let addedRows = added.map { chat -> Chat in
            var chat = chat
            if let parentID = chat.parentChatID, !rowIDs.contains(parentID) {
                chat.parentChatID = nil
            }
            return chat
        }
        let chats = pageChats + addedRows
        let kept = Set(chats.flatMap { [$0.id] + $0.children.map(\.id) }
            .filter { keptIDs.contains($0) })
        return Rows(chats: chats, kept: kept, confirmedAt: confirmedAt)
    }

    private func readList(_ name: String) async -> (chats: [Chat], confirmedAt: Date)? {
        guard let copy = await copies.read(name) else { return nil }
        guard let chats = try? WireJSON.decoder.decode([Chat].self, from: copy.data) else {
            await copies.delete(name)
            return nil
        }
        return (chats, copy.confirmedAt)
    }
}
