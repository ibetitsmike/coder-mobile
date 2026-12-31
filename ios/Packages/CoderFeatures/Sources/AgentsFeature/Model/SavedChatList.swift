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

    public func openedChats(besides rows: [Chat]) async -> [Chat] {
        await copies.opened()
        guard let opened = await readList("opened") else { return [] }
        return Self.added(opened.chats, to: rows, kept: await copied(Set(opened.chats.map(\.id))))
    }

    /// The `opened` chats with a copy that `rows` do not show.
    private static func added(_ opened: [Chat], to rows: [Chat], kept: Set<String>) -> [Chat] {
        let ids = Set(rows.flatMap { [$0.id] + $0.children.map(\.id) })
        let added = opened.filter { !$0.archived && !ids.contains($0.id) && kept.contains($0.id) }
        // Two levels are shown, so a parent that is only a child inside a row cannot nest a row.
        let rowIDs = Set(rows.map(\.id)).union(added.map(\.id))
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
        let openedChats = opened?.chats ?? []
        let kept = await copied(Set((pageChats + openedChats).flatMap { [$0.id] + $0.children.map(\.id) }))
        let chats = pageChats + Self.added(openedChats, to: pageChats, kept: kept)
        let shown = Set(chats.flatMap { [$0.id] + $0.children.map(\.id) })
        return Rows(chats: chats, kept: shown.intersection(kept), confirmedAt: confirmedAt)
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
