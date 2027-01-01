import CoderModels
import CoderTestSupport
import Foundation
import Testing
@testable import ConversationFeature

private func asyncTestEntry(
    _ id: Int64,
    role: ChatMessageRole = .assistant,
    tools: [MergedTool] = [],
    text: String? = nil,
    origin: String? = nil
) -> ParsedMessageEntry {
    var parsed = ParsedMessageContent()
    parsed.tools = tools
    let content: [ChatMessagePart]? = text.map { [.text(ChatTextPart(text: $0, origin: origin))] }
    return ParsedMessageEntry(
        message: ChatMessage(
            id: id, chatID: "c", createdAt: Timestamp(date: Date(timeIntervalSince1970: Double(id))),
            role: role, content: content
        ),
        parsed: parsed
    )
}

private func asyncTestQuestion(_ id: String, isAsync: Bool) -> MergedTool {
    MergedTool(
        id: id, name: "ask_user_question",
        result: .object(["questions": .array([]), "async": .bool(isAsync)]),
        status: .completed
    )
}

private func asyncTestControl(_ id: String, name: String) -> MergedTool {
    MergedTool(id: id, name: name, status: .completed)
}

private func asyncTestQueued(_ id: Int64, content: [ChatMessagePart]) -> ChatQueuedMessage {
    ChatQueuedMessage(
        id: id, chatID: "c", content: content, busyBehavior: .queue,
        createdAt: Timestamp(date: Date(timeIntervalSince1970: Double(id)))
    )
}

private struct NestedCallFixture: Decodable {
    struct OpenQuestion: Decodable {
        let id: String
        let isAsync: Bool
        let secret: Bool
        let questions: [String]
        let reply: String?

        enum CodingKeys: String, CodingKey {
            case id, secret, questions, reply
            case isAsync = "async"
        }
    }

    struct Expected: Decodable {
        let openQuestion: OpenQuestion?
        let openPlan: String?
        let answered: [String]

        enum CodingKeys: String, CodingKey {
            case answered
            case openQuestion = "open_question"
            case openPlan = "open_plan"
        }
    }

    struct Case: Decodable {
        let name: String
        let messages: [ChatMessage]
        let nestedCalls: [ChatNestedCall]
        let expected: Expected

        enum CodingKeys: String, CodingKey {
            case name, messages, expected
            case nestedCalls = "nested_calls"
        }
    }

    let answer: String
    let cases: [Case]
}

@Suite struct AsyncAnswerTests {
    @Test func prefixAndAnswerMessage() {
        #expect(asyncAnswerPrefix("q-1") == "Answer to ask_user_question call q-1:\n")
        #expect(answerMessage("Use Postgres", toolID: "q-1", isAsync: false) == "Use Postgres")
        #expect(answerMessage("Use Postgres", toolID: "q-1", isAsync: true) == "Answer to ask_user_question call q-1:\nUse Postgres")
    }

    @Test func parseAsyncAnswerWithBody() throws {
        let answer = try #require(parseAsyncAnswer("Answer to ask_user_question call q-1:\nUse Postgres"))
        #expect(answer.toolID == "q-1")
        #expect(answer.body == "Use Postgres")
    }

    @Test func parseAsyncAnswerWithoutLineBreak() throws {
        let answer = try #require(parseAsyncAnswer("Answer to ask_user_question call q-1:"))
        #expect(answer.toolID == "q-1")
        #expect(answer.body.isEmpty)
    }

    @Test func parseAsyncAnswerRejectsOtherText() {
        for text in [
            "Single migration",
            "Note\nAnswer to ask_user_question call q-1:\nyes",
            "Answer to ask_user_question call q-1: yes",
        ] {
            #expect(parseAsyncAnswer(text) == nil)
        }
    }

    @Test func parseAsyncAnswerRejectsEmptyID() {
        #expect(parseAsyncAnswer("Answer to ask_user_question call :\nbody") == nil)
        #expect(parseAsyncAnswer("Answer to ask_user_question call :") == nil)
    }

    @Test func parseAsyncAnswerKeepsSeveralBodyLines() throws {
        let answer = try #require(parseAsyncAnswer("Answer to ask_user_question call q-1:\nfirst\nsecond\n"))
        #expect(answer.body == "first\nsecond\n")
    }

    @Test func queuedAnswerFindsOnlyUserAnswers() {
        let answer = asyncAnswerPrefix("q") + "Use Postgres"
        for origin in [nil, "user"] {
            let row = asyncTestQueued(1, content: [.text(ChatTextPart(text: answer, origin: origin))])
            #expect(queuedAnswer(to: "q", in: [row]) == "Use Postgres")
        }
        let other = asyncTestQueued(2, content: [.text(ChatTextPart(text: asyncAnswerPrefix("other") + "No"))])
        #expect(queuedAnswer(to: "q", in: [other]) == nil)
        let agent = asyncTestQueued(3, content: [.text(ChatTextPart(text: answer, origin: "agent"))])
        #expect(queuedAnswer(to: "q", in: [agent]) == nil)
        let pending = asyncTestQueued(maxSafeInteger, content: [.text(ChatTextPart(text: answer))])
        #expect(queuedAnswer(to: "q", in: [pending]) == "Use Postgres")
        let noTextFirst = asyncTestQueued(4, content: [
            .reasoning(ChatReasoningPart(text: "thinking")), .text(ChatTextPart(text: answer)),
        ])
        #expect(queuedAnswer(to: "q", in: [noTextFirst]) == nil)
    }
}

@Suite struct AsyncQuestionTimelineTests {
    @Test func anAsyncQuestionStaysOpenAfterAnOrdinaryUserMessage() {
        let timeline = buildAskUserQuestionTimeline([
            asyncTestEntry(1, tools: [asyncTestQuestion("q", isAsync: true)]),
            asyncTestEntry(2, role: .user, text: "Also add a health check."),
        ])
        #expect(timeline.openToolIDs == ["q"])
        #expect(timeline.responseTextByToolID.isEmpty)
    }

    @Test func aMessageNamingTheAsyncQuestionClosesItWithItsBody() {
        let timeline = buildAskUserQuestionTimeline([
            asyncTestEntry(1, tools: [asyncTestQuestion("q", isAsync: true)]),
            asyncTestEntry(2, role: .user, text: asyncAnswerPrefix("q") + "Use SQLite", origin: "user"),
        ])
        #expect(timeline.openToolIDs.isEmpty)
        #expect(timeline.responseTextByToolID == ["q": "Use SQLite"])
    }

    @Test func anAgentOriginDoesNotAnswerTheAsyncQuestion() {
        let timeline = buildAskUserQuestionTimeline([
            asyncTestEntry(1, tools: [asyncTestQuestion("q", isAsync: true)]),
            asyncTestEntry(2, role: .user, text: asyncAnswerPrefix("q") + "Use SQLite", origin: "agent"),
        ])
        #expect(timeline.openToolIDs == ["q"])
        #expect(timeline.responseTextByToolID.isEmpty)
    }

    @Test func aNewQuestionReplacesTheOtherKind() {
        let asyncAfterBlocking = buildAskUserQuestionTimeline([
            asyncTestEntry(1, tools: [asyncTestQuestion("blocking", isAsync: false)]),
            asyncTestEntry(2, tools: [asyncTestQuestion("async", isAsync: true)]),
        ])
        #expect(asyncAfterBlocking.openToolIDs == ["async"])

        let blockingAfterAsync = buildAskUserQuestionTimeline([
            asyncTestEntry(1, tools: [asyncTestQuestion("async", isAsync: true)]),
            asyncTestEntry(2, tools: [asyncTestQuestion("blocking", isAsync: false)]),
        ])
        #expect(blockingAfterAsync.openToolIDs == ["blocking"])
    }

    @Test func twoBlockingQuestionsAreStillGatheredAndAnsweredTogether() {
        let entries = [
            asyncTestEntry(1, tools: [asyncTestQuestion("first", isAsync: false)]),
            asyncTestEntry(2, tools: [asyncTestQuestion("second", isAsync: false)]),
        ]
        #expect(buildAskUserQuestionTimeline(entries).openToolIDs == ["first", "second"])

        let answered = buildAskUserQuestionTimeline(entries + [asyncTestEntry(3, role: .user, text: "Both")])
        #expect(answered.openToolIDs.isEmpty)
        #expect(answered.responseTextByToolID == ["first": "Both", "second": "Both"])
    }

    @Test func aToolResultDoesNotReplaceANewerAsyncQuestion() {
        let timeline = buildAskUserQuestionTimeline([
            asyncTestEntry(1, tools: [asyncTestQuestion("a", isAsync: true), asyncTestQuestion("b", isAsync: true)]),
            asyncTestEntry(2, role: .tool, tools: [asyncTestQuestion("b", isAsync: true)]),
            asyncTestEntry(3, role: .tool, tools: [asyncTestQuestion("a", isAsync: true)]),
        ])
        #expect(timeline.openToolIDs == ["b"])
    }

    @Test func aToolResultDoesNotCloseANewerAsyncQuestion() {
        let timeline = buildAskUserQuestionTimeline([
            asyncTestEntry(1, tools: [asyncTestQuestion("x", isAsync: false), asyncTestQuestion("a", isAsync: true)]),
            asyncTestEntry(2, role: .tool, tools: [asyncTestQuestion("x", isAsync: false)]),
        ])
        #expect(timeline.openToolIDs == ["a"])
    }

    @Test func contextToolsCloseOnlyBlockingQuestions() {
        for isAsync in [true, false] {
            let question = asyncTestEntry(1, tools: [asyncTestQuestion("q", isAsync: isAsync)])
            let cleared = buildAskUserQuestionTimeline([
                question,
                asyncTestEntry(2, tools: [asyncTestControl("clear", name: "chat_cleared")]),
            ])
            #expect(cleared.openToolIDs.isEmpty)
            #expect(cleared.responseTextByToolID.isEmpty)

            let summarized = buildAskUserQuestionTimeline([
                question,
                asyncTestEntry(2, tools: [asyncTestControl("compact", name: "chat_summarized")]),
            ])
            #expect(summarized.openToolIDs == (isAsync ? ["q"] : []))
        }
    }
}

@Suite struct NestedCallCaseTests {
    @Test func allSharedCasesMatch() throws {
        let url = Fixture.root.appending(path: "chat-nested-calls/cases.json")
        let fixture = try WireJSON.decoder.decode(NestedCallFixture.self, from: Data(contentsOf: url))
        #expect(!fixture.cases.isEmpty)

        for item in fixture.cases {
            let entries = parseMessagesWithMergedTools(item.messages, nestedCalls: item.nestedCalls)
            let timeline = buildAskUserQuestionTimeline(entries)
            let open = openQuestions(entries, timeline: timeline)

            if let expected = item.expected.openQuestion {
                guard let form = open?.form else {
                    Issue.record("no open question: \(item.name)")
                    continue
                }
                #expect(form.toolID == expected.id, "\(item.name)")
                #expect(form.isAsync == expected.isAsync, "\(item.name)")
                #expect(form.isSecret == expected.secret, "\(item.name)")
                #expect(form.questions.map(\.question) == expected.questions, "\(item.name)")
                let reply: String? = expected.secret
                    ? nil
                    : answerMessage(fixture.answer, toolID: form.toolID, isAsync: form.isAsync)
                #expect(reply == expected.reply, "\(item.name)")
            } else {
                #expect(open?.form == nil, "\(item.name)")
            }

            let pending = pendingInput(item.messages, nestedCalls: item.nestedCalls)
            #expect((pending == .plan) == (item.expected.openPlan != nil), "\(item.name)")
            if let planID = item.expected.openPlan {
                let start = (entries.lastIndex { $0.message.role == .user }).map { $0 + 1 } ?? entries.startIndex
                let plan = entries[start...].filter { $0.message.role == .assistant }
                    .flatMap(\.parsed.tools).last { $0.name == "propose_plan" }
                #expect(plan?.id == planID, "\(item.name)")
            }
            for id in item.expected.answered {
                #expect(!timeline.openToolIDs.contains(id), "\(item.name): \(id)")
            }
        }
    }

    @Test func aSavedCopyShowsEverySharedCaseTheSame() throws {
        let url = Fixture.root.appending(path: "chat-nested-calls/cases.json")
        let fixture = try WireJSON.decoder.decode(NestedCallFixture.self, from: Data(contentsOf: url))
        let chat = try WireJSON.decoder.decode(Chat.self, from: Fixture.data("chat", "no-children"))
        for item in fixture.cases {
            var state = ChatStoreState()
            state.seed(ChatMessagesResponse(messages: item.messages.reversed(), queuedMessages: [], hasMore: false, snapshotVersion: 1))
            let data = try #require(ChatCopy(state: state, chat: chat, nestedCalls: item.nestedCalls)?.encoded(), "\(item.name)")
            let copy = try #require(ChatCopy.decode(data), "\(item.name)")
            let messages = Array(copy.page.messages.reversed())
            #expect(
                parseMessagesWithMergedTools(messages, nestedCalls: copy.nestedCalls)
                    == parseMessagesWithMergedTools(item.messages, nestedCalls: item.nestedCalls), "\(item.name)"
            )
            let keys = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any]).keys
            #expect(keys.contains("nested_calls") == !copy.nestedCalls.isEmpty, "\(item.name)")
        }
    }
}

@Suite struct AsyncVoiceAnswerTests {
    @Test func theSentTextStartsWithTheAsyncPrefix() {
        var form = QuestionForm(
            toolID: "q",
            questions: [QuestionPrompt(
                header: "Store", question: "Which database?",
                options: [QuestionOption(label: "Postgres", description: "")]
            )],
            status: .completed,
            isOpen: true,
            previousResponseText: nil
        )
        form.isAsync = true
        var machine = VoiceModeMachine(pause: .seconds(1))
        _ = machine.handle(.turnEnded(answer: [], question: form))
        _ = machine.handle(.speechFinished)
        let effects = machine.handle(.optionTapped(0))
        guard case .submitAnswer(let text, let tag)? = effects.first else {
            Issue.record("no answer sent")
            return
        }
        #expect(text == asyncAnswerPrefix("q") + "Postgres")
        #expect(tag.message == 1 && tag.attempt == 1)
    }
}
