import CoderTestSupport
import Foundation
import Testing
@testable import CoderModels

@Suite("Chat message decoding")
struct ChatMessageDecodingTests {
    @Test("Captured message pages decode with no unknown parts", arguments: ["no-children", "with-children", "with-diff-status"])
    func pages(name: String) throws {
        let response = try Fixture.decode(ChatMessagesResponse.self, "chat-messages", name)
        #expect(!response.messages.isEmpty)
        #expect(response.hasMore)
        let parts = response.messages.flatMap { $0.content ?? [] }
        #expect(!parts.isEmpty)
        #expect(parts.allSatisfy { $0.type.isKnown })
    }

    @Test("Unknown part type decodes as unknown and re-encodes with the same keys")
    func unknownPartRoundTrip() throws {
        let json = """
        {
          "type": "future-part",
          "text": "hello",
          "extra": {"nested": [1, 2]},
          "count": 3
        }
        """
        let data = Data(json.utf8)
        let part = try WireJSON.decoder.decode(ChatMessagePart.self, from: data)
        guard case .unknown(let type, let raw) = part else {
            Issue.record("expected .unknown, got \(part)")
            return
        }
        #expect(type == "future-part")
        #expect(raw["text"]?.stringValue == "hello")
        #expect(raw["count"]?.doubleValue == 3)

        let encoded = try JSONEncoder().encode(raw)
        let object = try JSONDecoder().decode([String: JSONValue].self, from: encoded)
        #expect(Set(object.keys) == ["type", "text", "extra", "count"])
    }

    @Test("Tool call part round trips through encode and decode")
    func toolCallRoundTrip() throws {
        let part = ChatMessagePart.toolCall(ChatToolCallPart(
            toolCallID: "call_sample_102",
            toolName: "execute",
            args: .object(["command": .string("go test ./...")]),
            parsedCommands: [["go", "test"]],
            providerExecuted: false,
            createdAt: Timestamp(rfc3339: "2026-02-01T14:03:00.000843Z")
        ))
        let data = try JSONEncoder().encode(part)
        let decoded = try WireJSON.decoder.decode(ChatMessagePart.self, from: data)
        #expect(decoded == part)
        guard case .toolCall(let call) = decoded else {
            Issue.record("expected .toolCall, got \(decoded)")
            return
        }
        #expect(call.type == "tool-call")
        #expect(call.toolCallID == "call_sample_102")
        #expect(call.args?["command"]?.stringValue == "go test ./...")
        #expect(call.parsedCommands == [["go", "test"]])
    }

    @Test("A send's reply names the stored message or the queued row, even when its parts or other fields are new")
    func sendReplyIDs() throws {
        let stored = """
        {"message": {"id": 41, "chat_id": "c", "role": "user", "content": [{"type": "future-part"}], "created_at": "later"},
         "messages": [{"id": 41}], "queued": false}
        """
        let queued = """
        {"queued_message": {"id": 7, "chat_id": "c", "busy_behavior": "a-new-lane"}, "queued": true, "warnings": ["w"]}
        """
        let storedReply = try WireJSON.decoder.decode(CreateChatMessageResponse.self, from: Data(stored.utf8))
        let queuedReply = try WireJSON.decoder.decode(CreateChatMessageResponse.self, from: Data(queued.utf8))
        #expect(storedReply == CreateChatMessageResponse(messageID: 41))
        #expect(queuedReply == CreateChatMessageResponse(queuedMessageID: 7))
    }
}
