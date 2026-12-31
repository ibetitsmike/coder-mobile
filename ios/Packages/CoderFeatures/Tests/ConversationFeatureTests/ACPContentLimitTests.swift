import CoderModels
import Foundation
import Testing
@testable import ConversationFeature

private func acpJSON(_ text: String) throws -> JSONValue {
    try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
}

private func acpCall(_ id: String, _ name: String, args: JSONValue = .object([:])) -> JSONValue {
    .object([
        "type": .string("tool-call"),
        "tool_call_id": .string(id),
        "tool_name": .string(name),
        "args": args,
    ])
}

private func acpResultPart(_ id: String, _ result: JSONValue) -> JSONValue {
    .object([
        "type": .string("tool-result"),
        "tool_call_id": .string(id),
        "result": result,
    ])
}

private func acpTranscriptMessages(_ parts: [JSONValue]) -> [JSONValue] {
    [.object([
        "role": .string("assistant"),
        "content": .array(parts),
    ])]
}

private func acpTranscriptResult(_ parts: [JSONValue]) -> JSONValue {
    .object(["messages": .array(acpTranscriptMessages(parts))])
}

private func acpWait(_ id: String, result: JSONValue, status: ToolStatus = .completed) -> MergedTool {
    MergedTool(
        id: id,
        name: ACPToolName.waitAgent,
        args: .object(["harness_id": .string("claude")]),
        result: result,
        status: status
    )
}

private func nestedCardCount(_ body: ToolBody?) -> Int {
    guard let body else { return 0 }
    switch body {
    case .cards(let cards):
        return cards.count
    case .stack(let sections):
        return sections.reduce(0) { $0 + nestedCardCount($1) }
    default:
        return 0
    }
}

@Suite("ACP content limits")
struct ACPContentLimitTests {
    @Test func deltaSkipsLargeIndicesAndTakesLaterRecords() throws {
        let existing = try acpJSON(#"{"messages":[]}"#)
        let refused = #"{"message_index":1000000000,"role":"assistant","part":{"type":"text","text":"refused"}}"#
        let start = Date()
        let unchanged = mergeACPTranscriptDelta(existing, pending: nil, delta: refused + "\n")
        #expect(Date().timeIntervalSince(start) < 1)
        #expect(unchanged.value == existing)

        let accepted = #"{"message_index":9999,"role":"assistant","part":{"type":"text","text":"accepted"}}"#
        let after = #"{"message_index":0,"role":"assistant","part":{"type":"text","text":"after"}}"#
        let merged = mergeACPTranscriptDelta(
            existing,
            pending: nil,
            delta: refused + "\n" + accepted + "\n" + after + "\n"
        )
        let messages = try #require(merged.value?.objectValue?["messages"]?.arrayValue)
        #expect(messages.count == 10_000)
        #expect(messages[9_999].objectValue?["content"]?.arrayValue?.last?["text"]?.stringValue == "accepted")
        #expect(messages[0].objectValue?["content"]?.arrayValue?.last?["text"]?.stringValue == "after")
    }

    @Test func transcriptKeepsAnotherToolsCard() throws {
        let call = acpCall("read", "read_file", args: .object(["path": .string("main.go")]))
        let result = acpResultPart("read", .object(["status": .string("completed")]))
        let outer = acpWait("outer", result: acpTranscriptResult([call, result]), status: .running)
        let card = try #require(presentTool(outer))
        guard case .cards(let cards)? = card.body, cards.count == 1 else {
            Issue.record("expected one nested tool card")
            return
        }
        #expect(cards[0].label == "Read main.go")
    }

    @Test func nestedWaitDoesNotOpenItsOwnTranscript() throws {
        let innerCall = acpCall("read", "read_file", args: .object(["path": .string("main.go")]))
        let innerResultPart = acpResultPart("read", .object(["status": .string("completed")]))
        let innerResult = JSONValue.object([
            "messages": .array(acpTranscriptMessages([innerCall, innerResultPart])),
            "response": .string("Inner flat output"),
            "status": .string("completed"),
        ])
        let outerCall = acpCall("inner", ACPToolName.waitAgent)
        let outer = acpWait(
            "outer",
            result: acpTranscriptResult([outerCall, acpResultPart("inner", innerResult)]),
            status: .running
        )
        let card = try #require(presentTool(outer))
        guard case .cards(let cards)? = card.body, cards.count == 1 else {
            Issue.record("expected one nested wait card")
            return
        }
        let inner = cards[0]
        #expect(nestedCardCount(inner.body) == 0)
        guard case .stack(let sections)? = inner.body else {
            Issue.record("expected flat output and the transcript note")
            return
        }
        #expect(sections.contains(.markdown("Inner flat output")))

        let emptyInnerResult = JSONValue.object([
            "messages": .array(acpTranscriptMessages([innerCall, innerResultPart])),
            "status": .string("completed"),
        ])
        let emptyOuterCall = acpCall("empty", ACPToolName.waitAgent)
        let emptyOuter = acpWait(
            "emptyOuter",
            result: acpTranscriptResult([emptyOuterCall, acpResultPart("empty", emptyInnerResult)]),
            status: .running
        )
        let emptyCard = try #require(presentTool(emptyOuter))
        guard case .cards(let emptyCards)? = emptyCard.body, emptyCards.count == 1 else {
            Issue.record("expected one empty nested wait card")
            return
        }
        #expect(nestedCardCount(emptyCards[0].body) == 0)
        guard case .stack(let emptySections)? = emptyCards[0].body else {
            Issue.record("expected the empty state and the transcript note")
            return
        }
        #expect(emptySections.contains(.text("No agent activity returned.", isError: false)))
    }

    @Test func deeplyNestedDuplicateCallsReturnQuickly() {
        func level(_ remaining: Int) -> JSONValue {
            if remaining == 0 {
                return .object([
                    "status": .string("completed"),
                    "response": .string("done"),
                ])
            }
            let call = acpCall("same", ACPToolName.waitAgent)
            return acpTranscriptResult([call, call, acpResultPart("same", level(remaining - 1))])
        }

        let outer = acpWait("outer", result: level(30), status: .running)
        let start = Date()
        let card = presentTool(outer)
        #expect(Date().timeIntervalSince(start) < 1)
        #expect(nestedCardCount(card?.body) == 2)
    }
}
