import CoderModels
import CoderTestSupport
import Foundation

extension Fixture {
    /// The 21 chats of the captured sidebar (`chats-sidebar-default`).
    static func chats() throws -> [Chat] {
        try decodeBody([Chat].self, "chats-sidebar-default", "captured-local")
    }

    /// The first captured chat with test overrides applied.
    static func chat(_ overrides: (inout Chat) -> Void = { _ in }) throws -> Chat {
        var chat = try chats()[0]
        overrides(&chat)
        return chat
    }

    /// One captured watch frame (`chat-watch/<name>.json`).
    static func watchEvent(_ name: String) throws -> ChatWatchEvent {
        try decode(ChatWatchEvent.self, "chat-watch", name)
    }

    /// A diff status row from wire JSON; the memberwise init would need
    /// every field of `ChatDiffStatus`.
    static func diffStatus(_ json: String) throws -> ChatDiffStatus {
        try WireJSON.decoder.decode(ChatDiffStatus.self, from: Data(json.utf8))
    }
}