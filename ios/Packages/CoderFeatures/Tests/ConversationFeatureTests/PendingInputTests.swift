import CoderModels
import CoderTestSupport
import Foundation
import Testing
@testable import ConversationFeature

private func messages(_ rows: [String]) throws -> [ChatMessage] {
    try WireJSON.decoder.decode([ChatMessage].self, from: Data(("[" + rows.joined(separator: ",") + "]").utf8))
}

private func message(_ id: Int, _ role: String, _ parts: String...) -> String {
    #"{"id":\#(id),"chat_id":"c","created_at":"2026-11-20T10:00:0\#(id)Z","role":"\#(role)","content":[\#(parts.joined(separator: ","))]}"#
}

private func text(_ value: String) -> String { #"{"type":"text","text":"\#(value)"}"# }

private func call(_ id: String, _ name: String, _ args: String = "{}") -> String {
    #"{"type":"tool-call","tool_call_id":"\#(id)","tool_name":"\#(name)","args":\#(args)}"#
}

private func result(_ id: String, _ name: String, _ value: String = "{}", error: Bool = false) -> String {
    #"{"type":"tool-result","tool_call_id":"\#(id)","tool_name":"\#(name)","result":\#(value),"is_error":\#(error)}"#
}

private let question = #"{"questions":[{"header":"Store","question":"Which database?","options":[{"label":"Postgres","description":""}]}]}"#

private let asyncQuestion = #"{"questions":[{"header":"Store","question":"Which database?","options":[{"label":"Postgres","description":""}]}],"async":true}"#

private let asked = PendingInput.question(AskedQuestion(
    toolID: "q", text: "Which database?",
    single: QuestionPrompt(header: "Store", question: "Which database?", options: [QuestionOption(label: "Postgres", description: "")])
))

@Suite struct PendingInputTests {
    @Test func severalQuestionsHaveNoSingleAnswer() throws {
        let two = #"{"questions":[{"question":"Which database?","options":[]},{"question":"Which region?","options":[]}]}"#
        let rows = try messages([message(1, "assistant", call("q", "ask_user_question", two))])
        #expect(pendingInput(rows) == .question(AskedQuestion(toolID: "q", text: "Which database?", single: nil)))
    }

    @Test func aSingleQuestionDropsTheModelsOtherOption() throws {
        let args = #"{"questions":[{"question":"Which?","options":[{"label":"A"},{"label":"Other"}]}]}"#
        let rows = try messages([message(1, "assistant", call("q", "ask_user_question", args))])
        guard case .question(let question)? = pendingInput(rows) else { Issue.record("no question"); return }
        #expect(question.single?.options.map(\.label) == ["A"])
    }

    @Test func anUnansweredQuestionAtTheEndOfTheTurnWaitsOnTheUser() throws {
        let rows = try messages([
            message(1, "user", text("Add storage")),
            message(2, "assistant", text("One thing first."), call("q", "ask_user_question", question)),
            message(3, "tool", result("q", "ask_user_question")),
        ])
        #expect(pendingInput(rows) == asked)
    }

    @Test func aQuestionWithoutAResultStillWaits() throws {
        let rows = try messages([
            message(1, "user", text("Ask me")),
            message(2, "assistant", call("q", "ask_user_question", question)),
        ])
        #expect(pendingInput(rows) == asked)
    }

    @Test func anAnsweredQuestionDoesNot() throws {
        let rows = try messages([
            message(1, "user", text("Add storage")),
            message(2, "assistant", call("q", "ask_user_question", question)),
            message(3, "tool", result("q", "ask_user_question")),
            message(4, "user", text("Postgres")),
            message(5, "assistant", text("Done.")),
        ])
        #expect(pendingInput(rows) == nil)
    }

    @Test func aProposedPlanWaitsOnTheUser() throws {
        let rows = try messages([
            message(1, "user", text("Plan it")),
            message(2, "assistant", call("p", "propose_plan", #"{"path":"PLAN.md"}"#)),
            message(3, "tool", result("p", "propose_plan", ##"{"content":"# Plan"}"##)),
        ])
        #expect(pendingInput(rows) == .plan)
    }

    @Test func aFailedToolAndAPlainAnswerDoNot() throws {
        let failed = try messages([
            message(1, "user", text("Plan it")),
            message(2, "assistant", call("p", "propose_plan")),
            message(3, "tool", result("p", "propose_plan", #""no plan""#, error: true)),
        ])
        let plain = try messages([message(1, "user", text("Hi")), message(2, "assistant", text("Hello."))])
        #expect(pendingInput(failed) == nil)
        #expect(pendingInput(plain) == nil)
    }

    @Test func pinnedQuestionGathersUnansweredToolsAcrossStreamingAndReplies() throws {
        var state = ChatStoreState()
        state.applyServerChatStatus(.running)
        func pinned() -> QuestionForm? {
            let transcript = ConversationTranscript(state: state, view: state.view, chat: nil, cachedErrorReason: nil)
            guard case .question(let form) = transcript.pendingQuestion?.interaction else { return nil }
            return form
        }
        state.upsertDurableMessages(try messages([message(1, "assistant", call("first", "ask_user_question", question))]))
        #expect(pinned() == nil)
        state.upsertDurableMessages(try messages([
            message(2, "tool", result("first", "ask_user_question")),
            message(3, "assistant", call("other", "execute")),
        ]))
        state.applyMessageParts([.text(ChatTextPart(text: "Continuing"))])
        #expect(pinned()?.toolID == "first")
        #expect(pinned()?.isOpen == true)
        state.upsertDurableMessages(try messages([
            message(4, "assistant", call("second", "ask_user_question")),
            message(5, "tool", result("second", "ask_user_question", question)),
        ]))
        state.applyServerChatStatus(.waiting)
        #expect(pinned()?.toolID == "second")
        #expect(pinned()?.cardID == "first")
        // The second call asks the same question again.
        #expect(pinned()?.questions.map(\.question) == ["Which database?"])
        state.upsertDurableMessages(try messages([message(6, "user", text("Postgres"))]))
        #expect(pinned() == nil)
        state.upsertDurableMessages(try messages([
            message(7, "assistant", call("failed", "ask_user_question", question)),
            message(8, "tool", result("failed", "ask_user_question", error: true)),
        ]))
        #expect(pinned() == nil)
    }

    @Test func questionsOfSeveralCallsWaitTogether() throws {
        let region = #"{"questions":[{"question":"Which region?","options":[{"label":"EU","description":""}]}]}"#
        let rows = try messages([
            message(1, "user", text("Add storage")),
            message(2, "assistant", call("q1", "ask_user_question", question)),
            message(3, "tool", result("q1", "ask_user_question")),
            message(4, "assistant", call("q2", "ask_user_question", region)),
            message(5, "tool", result("q2", "ask_user_question")),
            message(6, "assistant", call("q3", "ask_user_question", region)),
            message(7, "tool", result("q3", "ask_user_question", error: true)),
        ])
        #expect(pendingInput(rows) == .question(AskedQuestion(toolID: "q2", text: "Which database?", single: nil)))
        let entries = parseMessagesWithMergedTools(rows)
        let form = try #require(openQuestions(entries, timeline: buildAskUserQuestionTimeline(entries))?.form)
        #expect(form.cardID == "q1")
        #expect(form.questions.map(\.question) == ["Which database?", "Which region?"])
        #expect(voiceTurnReading(entries).question == form)
    }

    @Test func anAsyncQuestionOutlivesAnOrdinaryUserMessage() throws {
        let rows = try messages([
            message(1, "user", text("Ask me")),
            message(2, "assistant", call("q", "ask_user_question", asyncQuestion)),
            message(3, "tool", result("q", "ask_user_question", asyncQuestion)),
            message(4, "user", text("Also add a health check.")),
            message(5, "assistant", text("Done.")),
        ])
        guard case .question(let pending)? = pendingInput(rows) else {
            Issue.record("no question")
            return
        }
        #expect(pending.toolID == "q")
        #expect(pending.isAsync)
    }

    @Test func anAnswerNamingAnAsyncQuestionClosesIt() throws {
        let rows = try messages([
            message(1, "user", text("Ask me")),
            message(2, "assistant", call("q", "ask_user_question", asyncQuestion)),
            message(3, "tool", result("q", "ask_user_question", asyncQuestion)),
            message(4, "user", text("Answer to ask_user_question call q:")),
            message(5, "assistant", text("Done.")),
        ])
        #expect(pendingInput(rows) == nil)
    }

    @Test func aBlockingQuestionEndsWithAUserMessage() throws {
        let rows = try messages([
            message(1, "user", text("Ask me")),
            message(2, "assistant", call("q", "ask_user_question", question)),
            message(3, "tool", result("q", "ask_user_question")),
            message(4, "user", text("Continue")),
        ])
        #expect(pendingInput(rows) == nil)
    }

    @Test func aPlanAfterAnAsyncQuestionWins() throws {
        let rows = try messages([
            message(1, "user", text("Ask me")),
            message(2, "assistant", call("q", "ask_user_question", asyncQuestion)),
            message(3, "tool", result("q", "ask_user_question", asyncQuestion)),
            message(4, "user", text("Continue")),
            message(5, "assistant", call("p", "propose_plan", #"{"path":"PLAN.md"}"#)),
            message(6, "tool", result("p", "propose_plan", ##"{"content":"# Plan"}"##)),
        ])
        #expect(pendingInput(rows) == .plan)
    }

    @Test func fetchesTheNewestPageWithoutTheStream() async throws {
        let newestFirst = try messages([
            message(3, "tool", result("q", "ask_user_question")),
            message(2, "assistant", call("q", "ask_user_question", question)),
            message(1, "user", text("Add storage")),
        ])
        let chat = try WireJSON.decoder.decode(Chat.self, from: Fixture.data("chat", "no-children"))
        let service = ConversationService(
            getChat: { chat },
            fetchMessages: { beforeID, afterID, limit in
                #expect(beforeID == nil && afterID == nil && limit == 50)
                return ChatMessagesResponse(messages: newestFirst, queuedMessages: [], hasMore: false)
            },
            streamEvents: { _, _ in AsyncStream { _ in } }
        )
        let pending = try await service.fetchPendingInput()
        #expect(pending == asked)
    }
}
