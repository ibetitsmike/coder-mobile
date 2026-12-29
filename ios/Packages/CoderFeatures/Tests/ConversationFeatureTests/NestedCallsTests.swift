import CoderModels
import Foundation
import Testing
@testable import ConversationFeature

private func nestedTime(_ seconds: Double) -> Timestamp {
    Timestamp(date: Date(timeIntervalSince1970: seconds))
}

private let nestedQuestionInput = JSONValue.object([
    "questions": .array([.object([
        "header": .string("Store"),
        "question": .string("Which database?"),
        "options": .array([.object(["label": .string("Postgres"), "description": .string("")])]),
    ])]),
])

private func nestedMessages(
    command: String = "coder tool ask_user_question --json '{}'",
    afterText: String? = nil
) -> [ChatMessage] {
    let createdAt = nestedTime(100)
    let bashCall = ChatMessagePart.toolCall(ChatToolCallPart(
        toolCallID: "call-bash",
        toolName: "bash",
        args: .object(["command": .string(command), "description": .string("Interactive")])
    ))
    var assistantContent = [bashCall]
    if let afterText { assistantContent.append(.text(ChatTextPart(text: afterText))) }
    return [
        ChatMessage(id: 1, chatID: "c", createdAt: createdAt, role: .user,
                    content: [.text(ChatTextPart(text: "Add storage"))]),
        ChatMessage(id: 2, chatID: "c", createdAt: createdAt, role: .assistant, content: assistantContent),
        ChatMessage(id: 3, chatID: "c", createdAt: createdAt, role: .tool, content: [
            .toolResult(ChatToolResultPart(
                toolCallID: "call-bash", toolName: "bash",
                result: .object(["output": .string("bash result")]), isError: false
            )),
        ]),
    ]
}

private func nestedCall(
    _ requestID: String = "req-q",
    toolID: String = "builtin:ask_user_question",
    assistantMessageID: Int64 = 2,
    providerCallID: String = "call-bash",
    state: String = "completed",
    seq: Int64 = 1,
    input: JSONValue? = nil,
    result: ChatNestedCall.Result? = nil,
    rewrittenBy: String? = nil,
    createdAt: Timestamp = Timestamp(date: Date(timeIntervalSince1970: 200))
) -> ChatNestedCall {
    ChatNestedCall(
        key: .init(assistantMessageID: assistantMessageID, providerCallID: providerCallID, requestID: requestID),
        toolID: toolID, rewrittenBy: rewrittenBy, state: state, seq: seq, input: input, result: result,
        createdAt: createdAt
    )
}

private func nestedTextResult(_ text: String) -> ChatNestedCall.Result {
    .init(status: "completed", content: [.init(type: "text", json: nil, text: text)])
}

private func nestedEntries(
    _ calls: [ChatNestedCall],
    command: String = "coder tool ask_user_question --json '{}'",
    afterText: String? = nil
) -> [ParsedMessageEntry] {
    parseMessagesWithMergedTools(nestedMessages(command: command, afterText: afterText), nestedCalls: calls)
}

@Suite("Nested bash calls")
struct NestedCallsTests {
    @Test func completedQuestionIsInsertedAndOpen() {
        let call = nestedCall(input: nestedQuestionInput, result: nestedTextResult("answer"))
        let entries = nestedEntries([call])
        let parsed = entries[1].parsed
        #expect(parsed.tools.map(\.name) == ["bash", "ask_user_question"])
        #expect(parsed.blocks.map(\.toolID) == ["call-bash", "req-q"])
        let form = openQuestions(entries, timeline: buildAskUserQuestionTimeline(entries))?.form
        #expect(form?.toolID == "req-q")
        #expect(form?.isOpen == true)
    }

    @Test func completedPlanHasTheSameNameAndBlockOrder() {
        let call = nestedCall(
            "req-p", toolID: "builtin:propose_plan",
            input: .object(["path": .string("PLAN.md")]), result: nestedTextResult("plan")
        )
        let parsed = nestedEntries([call])[1].parsed
        #expect(parsed.tools.map(\.name) == ["bash", "propose_plan"])
        #expect(parsed.blocks.map(\.toolID) == ["call-bash", "req-p"])
    }

    @Test func callsOutsideTheBashKeyStateOrToolAreIgnored() {
        let calls = [
            nestedCall(assistantMessageID: 99, input: nestedQuestionInput, result: nestedTextResult("answer")),
            nestedCall(providerCallID: "other", input: nestedQuestionInput, result: nestedTextResult("answer")),
            nestedCall(state: "started", input: nestedQuestionInput, result: nestedTextResult("answer")),
            nestedCall(toolID: "mcp:x/ask_user_question", input: nestedQuestionInput, result: nestedTextResult("answer")),
        ]
        for call in calls {
            #expect(nestedEntries([call])[1].parsed.tools.map(\.id) == ["call-bash"])
        }
    }

    @Test func onlyTheHighestSequenceForARequestIsUsed() {
        let first = nestedCall(seq: 1, input: nestedQuestionInput, result: nestedTextResult("seq-1"))
        let second = nestedCall(seq: 2, input: nestedQuestionInput, result: nestedTextResult("seq-2"))
        let parsed = nestedEntries([first, second])[1].parsed
        #expect(parsed.tools.map(\.id) == ["call-bash", "req-q"])
        #expect(parsed.tools[1].result == .object(["output": .string("seq-2")]))
    }

    @Test func missingContentUsesTheBashResult() {
        let call = nestedCall(
            input: nestedQuestionInput, result: .init(status: "completed", content: nil)
        )
        let tool = nestedEntries([call])[1].parsed.tools[1]
        #expect(tool.result == .object(["output": .string("bash result")]))
    }

    @Test func rewrittenQuestionWithOmittedInputAndNoContentIsLeftOut() {
        let omitted = JSONValue.object(["omitted": .string("large"), "bytes": .number(1024)])
        let call = nestedCall(
            input: omitted, result: .init(status: "completed", content: nil), rewrittenBy: "hook"
        )
        #expect(nestedEntries([call])[1].parsed.tools.map(\.id) == ["call-bash"])
    }

    @Test func aBashCommandWithoutAnInteractiveNameIsIgnored() {
        let call = nestedCall(input: nestedQuestionInput, result: nestedTextResult("answer"))
        let parsed = nestedEntries([call], command: "echo hello")[1].parsed
        #expect(parsed.tools.map(\.id) == ["call-bash"])
    }

    @Test func textAfterTheBashCallKeepsItsBlockAndIndices() {
        let call = nestedCall(input: nestedQuestionInput, result: nestedTextResult("answer"))
        let parsed = nestedEntries([call], afterText: "After")[1].parsed
        #expect(parsed.blocks == [
            .tool(id: "call-bash"), .tool(id: "req-q"), .response(text: "After"),
        ])
        #expect(parsed.partBlockIndices == [0, 2])
    }
}
