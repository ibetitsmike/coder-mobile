import Foundation
import Testing
@testable import CoderModels

@Suite("Chat stream event decoding (docs/05 section 2.3)")
struct ChatStreamDecodingTests {
    @Test("One frame of stream events decodes with the right payloads")
    func frame() throws {
        let json = """
        [
          {"type": "status", "chat_id": "c1", "status": {"status": "running"}},
          {"type": "message_part", "chat_id": "c1", "message_part": {"role": "assistant", "part": {"type": "text", "text": "Hel"}, "seq": 1}},
          {"type": "message_part", "chat_id": "c1", "message_part": {"part": {"type": "tool-call", "tool_call_id": "t1", "tool_name": "execute", "args_delta": "{\\"cmd\\":"}}},
          {"type": "queue_update", "chat_id": "c1", "queued_messages": [], "snapshot_version": 12},
          {"type": "history_reset", "chat_id": "c1", "history_reset": {"from_message_id": 40}},
          {"type": "retry", "chat_id": "c1", "retry": {"attempt": 2, "delay_ms": 4000, "error": "rate limited", "kind": "rate_limit", "provider": "anthropic", "status_code": 429, "retrying_at": "2026-11-20T10:00:00Z"}},
          {"type": "error", "chat_id": "c1", "error": {"message": "boom", "retryable": false, "kind": "generic"}},
          {"type": "future_event", "chat_id": "c1"}
        ]
        """
        let events = try WireJSON.decoder.decode([ChatStreamEvent].self, from: Data(json.utf8))
        #expect(events.count == 8)

        #expect(events[0].type == .status)
        #expect(events[0].chatID == "c1")
        #expect(events[0].status?.status == .running)
        #expect(events[0].snapshotVersion == nil)

        #expect(events[1].type == .messagePart)
        guard case .text(let text) = events[1].messagePart?.part else {
            Issue.record("expected a text part, got \(String(describing: events[1].messagePart?.part))")
            return
        }
        #expect(text.text == "Hel")
        #expect(events[1].messagePart?.role == .assistant)
        #expect(events[1].messagePart?.seq == 1)
        #expect(events[1].messagePart?.historyVersion == nil)

        #expect(events[2].type == .messagePart)
        guard case .toolCall(let call) = events[2].messagePart?.part else {
            Issue.record("expected a tool-call part, got \(String(describing: events[2].messagePart?.part))")
            return
        }
        #expect(call.toolCallID == "t1")
        #expect(call.toolName == "execute")
        #expect(call.argsDelta == "{\"cmd\":")

        #expect(events[3].type == .queueUpdate)
        #expect(events[3].queuedMessages == [])
        #expect(events[3].snapshotVersion == 12)

        #expect(events[4].type == .historyReset)
        #expect(events[4].historyReset?.fromMessageID == 40)
        #expect(events[4].snapshotVersion == nil)

        #expect(events[5].type == .retry)
        let retry = try #require(events[5].retry)
        #expect(retry.attempt == 2)
        #expect(retry.delayMS == 4000)
        #expect(retry.error == "rate limited")
        #expect(retry.kind == .rateLimit)
        #expect(retry.provider == "anthropic")
        #expect(retry.statusCode == 429)
        #expect(retry.retryingAt.rawValue == "2026-11-20T10:00:00Z")
        #expect(retry.retryingAt.seconds == 1_795_168_800)

        #expect(events[6].type == .error)
        #expect(events[6].error?.message == "boom")
        #expect(events[6].error?.retryable == false)
        #expect(events[6].error?.kind == .generic)

        #expect(events[7].type == .unknown("future_event"))
        #expect(events[7].type.isKnown == false)
    }
}
