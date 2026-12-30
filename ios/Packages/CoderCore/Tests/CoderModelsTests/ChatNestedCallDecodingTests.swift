import Foundation
import Testing
@testable import CoderModels

@Suite("Chat nested call decoding")
struct ChatNestedCallDecodingTests {
    @Test func snapshotDecodesEveryFieldAndIgnoresUnknownKeys() throws {
        let json = #"""
        {
          "calls": [
            {
              "key": {
                "assistant_message_id": 2,
                "provider_call_id": "call-bash",
                "request_id": "req-q",
                "future_key": true
              },
              "tool_id": "builtin:ask_user_question",
              "rewritten_by": "hook",
              "state": "completed",
              "seq": 7,
              "input": {"questions": [{"question": "Which database?"}]},
              "result": {
                "status": "completed",
                "content": [{"type": "text", "text": "{\"answer\":\"yes\"}", "future_content": 1}],
                "future_result": "ignored"
              },
              "created_at": "2026-11-20T10:00:02Z",
              "future_call": "ignored"
            },
            {
              "key": {
                "assistant_message_id": 2,
                "provider_call_id": "call-bash",
                "request_id": "req-p"
              },
              "tool_id": "builtin:propose_plan",
              "rewritten_by": null,
              "state": "started",
              "seq": 8,
              "input": {"path": "PLAN.md"},
              "created_at": "2026-11-20T10:00:03Z"
            }
          ],
          "next_page": "page-2",
          "future_snapshot": {"ignored": true}
        }
        """#
        let snapshot = try WireJSON.decoder.decode(ChatNestedCallSnapshot.self, from: Data(json.utf8))
        #expect(snapshot.calls.count == 2)

        let question = snapshot.calls[0]
        #expect(question.key.assistantMessageID == 2)
        #expect(question.key.providerCallID == "call-bash")
        #expect(question.key.requestID == "req-q")
        #expect(question.toolID == "builtin:ask_user_question")
        #expect(question.rewrittenBy == "hook")
        #expect(question.state == "completed")
        #expect(question.seq == 7)
        #expect(question.input?["questions"]?.arrayValue?.count == 1)
        #expect(question.result?.status == "completed")
        #expect(question.result?.content?.count == 1)
        let content = try #require(question.result?.content?.first)
        #expect(content.type == "text")
        #expect(content.json == nil)
        #expect(content.text == #"{"answer":"yes"}"#)
        #expect(question.createdAt == Timestamp(rfc3339: "2026-11-20T10:00:02Z"))

        let plan = snapshot.calls[1]
        #expect(plan.key.assistantMessageID == 2)
        #expect(plan.key.providerCallID == "call-bash")
        #expect(plan.key.requestID == "req-p")
        #expect(plan.toolID == "builtin:propose_plan")
        #expect(plan.rewrittenBy == nil)
        #expect(plan.state == "started")
        #expect(plan.seq == 8)
        #expect(plan.input?["path"]?.stringValue == "PLAN.md")
        #expect(plan.result == nil)
        #expect(plan.createdAt == Timestamp(rfc3339: "2026-11-20T10:00:03Z"))
    }

    @Test func userResultDecodesAndDefaultsToNil() throws {
        let json = #"""
        {"calls":[
          {"key":{"assistant_message_id":2,"provider_call_id":"call-bash","request_id":"req-q"},"tool_id":"builtin:ask_user_question","state":"completed","seq":7,"user_result":{"async":true},"created_at":"2026-11-20T10:00:02Z"},
          {"key":{"assistant_message_id":2,"provider_call_id":"call-bash","request_id":"req-null"},"tool_id":"builtin:ask_user_question","state":"completed","seq":8,"user_result":null,"created_at":"2026-11-20T10:00:03Z"},
          {"key":{"assistant_message_id":2,"provider_call_id":"call-bash","request_id":"req-missing"},"tool_id":"builtin:ask_user_question","state":"completed","seq":9,"created_at":"2026-11-20T10:00:04Z"}
        ]}
        """#
        let snapshot = try WireJSON.decoder.decode(ChatNestedCallSnapshot.self, from: Data(json.utf8))
        #expect(snapshot.calls.count == 3)
        #expect(snapshot.calls[0].userResult == .object(["async": .bool(true)]))
        #expect(snapshot.calls[1].userResult == nil)
        #expect(snapshot.calls[2].userResult == nil)
    }
}
