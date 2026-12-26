import CoderModels
import CoderTestSupport
import Foundation
@testable import ConversationFeature

extension Fixture {
    static func page(_ endpoint: String, _ name: String) throws -> ChatMessagesResponse {
        try WireJSON.decoder.decode(ChatMessagesResponse.self, from: data(endpoint, name))
    }

    /// A captured stream: one element per WebSocket message, each re-encoded
    /// so `handleFrame` decodes it exactly as it would from the socket.
    static func frames(_ name: String) throws -> [Data] {
        let raw = try JSONSerialization.jsonObject(with: data("chat-stream", name)) as? [Any] ?? []
        return try raw.map { try JSONSerialization.data(withJSONObject: $0) }
    }
}

let fixtureChatID = "100000d0-0000-4000-8000-000000000208"

/// A store and controller fed frame by frame, flushing buffered parts after
/// each frame as the web's zero-delay timer would.
@MainActor
final class Replay {
    let store: ChatStore
    let controller: ChatStreamController
    let effects = RecordingEffects()

    init(
        seed page: ChatMessagesResponse?,
        chatID: String = fixtureChatID,
        scheduleFlush: @escaping @MainActor (@escaping @MainActor () -> Void) -> Void = ChatStreamController.flushOnNextTurn
    ) {
        store = ChatStore(chatID: chatID)
        if let page { store.batch { $0.seed(page) } }
        controller = ChatStreamController(store: store, effects: effects, scheduleFlush: scheduleFlush)
    }

    func feed<S: Sequence>(_ frames: S) where S.Element == Data {
        for frame in frames {
            controller.handleFrame(frame)
            controller.flushNow()
        }
    }

    func feed(json: String) {
        feed([Data(json.utf8)])
    }

    var messageIDs: [Int64] { store.state.orderedMessageIDs }
    var transcript: ConversationTranscript {
        ConversationTranscript(state: store.state, view: store.view, chat: nil, cachedErrorReason: store.cachedErrorReason)
    }
}

@MainActor
final class RecordingEffects: ChatStreamEffects {
    var statuses: [ChatStatus] = []
    var delivered: [Int64] = []
    var resets = 0
    var live: [ChatMessage] = []

    func patchListStatus(chatID: String, status: ChatStatus) { statuses.append(status) }
    func durableMessagesArrived(chatID: String, messages: [ChatMessage]) { delivered += messages.map(\.id) }
    func historyWasReset(chatID: String) { resets += 1 }
    func liveMessagesArrived(_ messages: [ChatMessage]) { live += messages }
}

extension StreamState {
    /// The concatenated response text across the stream's blocks.
    var responseText: String {
        blocks.map { block in
            if case .response(let text, _, _) = block { return text }
            return ""
        }.joined()
    }
}
