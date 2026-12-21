#if DEBUG
import CoderModels
import CoderRealtime
import CoderVoice
import ConversationFeature
import Foundation
import QueryCache

/// `-CoderScreen Debug-VoiceLoop`: voice mode end to end over a fake server,
/// with the real audio session, earcon and synthesizer. Every message gets
/// a running turn and, two seconds later, an answer that repeats it. Feed
/// speech with `-CoderVoiceInput`; `log stream` shows what is read aloud.
@MainActor
enum VoiceLoopHarness {
    /// The chat's event stream, which the composer's sends drive.
    @MainActor
    final class Server {
        let events: AsyncStream<RealtimeEvent>
        private let continuation: AsyncStream<RealtimeEvent>.Continuation
        private var nextID: Int64 = 100

        init() {
            (events, continuation) = AsyncStream.makeStream(of: RealtimeEvent.self)
            continuation.yield(.open)
        }

        func received(_ text: String) {
            nextID += 2
            let answerID = nextID
            emit([status("running"), message(answerID - 1, "user", text)])
            Task {
                try? await Task.sleep(for: .seconds(2))
                emit([message(answerID, "assistant", "You said: \(text) That was turn \(answerID / 2 - 50)."), status("waiting")])
            }
        }

        private func emit(_ events: [[String: Any]]) {
            let data = try! JSONSerialization.data(withJSONObject: events)
            continuation.yield(.frame(.text(String(decoding: data, as: UTF8.self))))
        }

        private func status(_ value: String) -> [String: Any] {
            ["type": "status", "chat_id": ConversationHarness.chatID, "status": ["status": value]]
        }

        private func message(_ id: Int64, _ role: String, _ text: String) -> [String: Any] {
            ["type": "message", "chat_id": ConversationHarness.chatID, "message": [
                "id": id, "chat_id": ConversationHarness.chatID, "created_at": AgentsHarness.stamp(.now), "role": role,
                "content": [["type": "text", "text": text]],
            ]]
        }
    }

    static func screen() -> HarnessConversation {
        let server = Server()
        let chat = AgentsHarness.chat(2, "Voice loop", status: "waiting", ago: 1, now: .now, extra: [:])
        let empty = AgentsHarness.decode(ChatMessagesResponse.self, ["messages": [], "queued_messages": [], "has_more": false])
        let conversation = ConversationModel(
            chatID: ConversationHarness.chatID,
            service: ConversationService(
                getChat: { chat },
                fetchMessages: { _, _, _ in empty },
                streamEvents: { [events = server.events] _, _ in events }
            ),
            cache: QueryCache(),
            registry: ChatStoreRegistry()
        )
        let composer = ConversationHarness.composer(
            for: conversation,
            chat: chat,
            voiceModeEngine: Voice.conversationEngine,
            sendMessage: { request in
                await server.received(request.content.compactMap(\.text).joined(separator: " "))
            }
        )
        composer.openVoiceMode()
        return HarnessConversation(model: conversation, composer: { _ in composer })
    }
}
#endif
