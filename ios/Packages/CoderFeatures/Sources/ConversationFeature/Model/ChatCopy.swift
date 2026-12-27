import CoderModels
import Foundation

/// The saved form of a chat (DECISIONS.md P82): the newest messages page and the chat itself.
struct ChatCopy: Codable, Equatable, Sendable {
    var page: ChatMessagesResponse
    var chat: Chat

    private enum ChatKey: String, CodingKey { case chat }

    init(from decoder: any Decoder) throws {
        page = try ChatMessagesResponse(from: decoder)
        let container = try decoder.container(keyedBy: ChatKey.self)
        chat = try container.decode(Chat.self, forKey: .chat)
    }

    func encode(to encoder: any Encoder) throws {
        try page.encode(to: encoder)
        var container = encoder.container(keyedBy: ChatKey.self)
        try container.encode(chat, forKey: .chat)
    }

    static let maxBytes = 2 * 1024 * 1024

    init?(state: ChatStoreState, chat: Chat, maxBytes: Int = ChatCopy.maxBytes) {
        let rows = state.orderedMessageIDs.compactMap { state.messagesByID[$0] }
        var first = rows.count
        var bytes = 0
        for index in rows.indices.reversed() {
            guard let size = try? WireJSON.encoder.encode(rows[index]).count else { return nil }
            if bytes + size > maxBytes { break }
            bytes += size
            first = index
        }
        guard first < rows.count else { return nil }
        var kept = Array(rows[first...])
        var hasMore = state.hasMoreMessages
        var turnStartID = state.turnStartID
        if first > 0 {
            hasMore = true
            if let turn = kept.firstIndex(where: { startsTurn($0) }) {
                kept = Array(kept[turn...])
                turnStartID = kept[0].id
            } else if let cut = rows[..<first].last(where: { startsTurn($0) }) {
                turnStartID = cut.id
            }
        }
        page = ChatMessagesResponse(
            messages: Array(kept.reversed()),
            queuedMessages: state.queuedMessages,
            hasMore: hasMore,
            turnStartID: turnStartID,
            snapshotVersion: state.syncedSnapshotVersion
        )
        self.chat = chat
    }

    static func decode(_ data: Data) -> ChatCopy? {
        guard let copy = try? WireJSON.decoder.decode(ChatCopy.self, from: data),
              let version = copy.page.snapshotVersion, version > 0 else { return nil }
        return copy
    }

    func encoded() -> Data? {
        try? WireJSON.encoder.encode(self)
    }
}

private func startsTurn(_ message: ChatMessage) -> Bool {
    message.role == .user && !shouldHideTimelineEntry(message: message, parsed: parseMessageContent(message.content))
}
