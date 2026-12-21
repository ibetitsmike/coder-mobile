import CoderModels
import Foundation
import Testing
@testable import ConversationFeature

private func json(_ text: String) -> JSONValue {
    try! JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
}

private func tool(
    _ name: String,
    args: String? = nil,
    result: String? = nil,
    reasoning: String? = nil,
    status: ToolStatus = .completed,
    isError: Bool = false,
    providerExecuted: Bool? = nil,
    foundPages: [SourceLink]? = nil
) -> MergedTool {
    MergedTool(
        id: "call",
        name: name,
        args: args.map(json),
        result: result.map(json),
        reasoning: reasoning,
        isError: isError,
        status: status,
        providerExecuted: providerExecuted,
        foundPages: foundPages
    )
}

// Labels, bodies and states from `AskUserQuestionTool.tsx`, `ProposePlanTool.tsx`,
// `AdvisorTool.tsx`, `ComputerTool.tsx`, `WebSearchTool.tsx` and the
// renderers in `Tool.tsx`.
@Suite("Interactive tool presenters")
struct InteractiveToolPresenterTests {
    // MARK: ask_user_question

    private func form(_ card: ToolPresentation) -> QuestionForm? {
        if case .question(let form)? = card.interaction { return form }
        return nil
    }

    private func plan(_ card: ToolPresentation) -> PlanDocument? {
        if case .plan(let plan)? = card.interaction { return plan }
        return nil
    }

    @Test("A question becomes a form with the parsed questions and options")
    func askForm() throws {
        var context = ToolPresentationContext()
        context.askUserQuestions = AskUserQuestionTimeline(latestToolID: "call")
        let card = try #require(presentTool(tool(
            "ask_user_question",
            args: #"{"questions":[{"header":"Scope","question":"Which module first?","options":[{"label":"Models","description":"Start here"},{"label":"UI","description":"Later"}]}]}"#
        ), context: context))
        let form = try #require(form(card))
        #expect(form.questions == [QuestionPrompt(header: "Scope", question: "Which module first?", options: [
            QuestionOption(label: "Models", description: "Start here"),
            QuestionOption(label: "UI", description: "Later"),
        ])])
        #expect(form.isLatest)
        #expect(form.previousResponseText == nil)
        #expect(form.status == .completed)
    }

    @Test("A question answered by a later user message carries that text")
    func askAnswered() throws {
        var context = ToolPresentationContext()
        context.askUserQuestions = AskUserQuestionTimeline(
            latestToolID: "call",
            hasUserResponseAfterLatest: true,
            responseTextByToolID: ["call": "Models"]
        )
        let card = try #require(presentTool(tool(
            "ask_user_question",
            args: #"{"questions":[{"header":"Scope","question":"Which module first?","options":[{"label":"Models","description":"Start here"}]}]}"#
        ), context: context))
        let form = try #require(form(card))
        #expect(!form.isLatest)
        #expect(form.previousResponseText == "Models")
    }

    @Test("Questions fall back to the result when the args have none")
    func askFromResult() throws {
        let card = try #require(presentTool(tool(
            "ask_user_question",
            args: #"{}"#,
            result: #"{"output":"{\"questions\":[{\"header\":\"H\",\"question\":\"Q?\",\"options\":[]}]}"}"#
        )))
        #expect(form(card)?.questions.map(\.question) == ["Q?"])
    }

    @Test("A failed question shows the error text as the label")
    func askFailed() throws {
        let card = try #require(presentTool(tool(
            "ask_user_question",
            args: #"{"questions":[{"header":"Scope","question":"Which module first?","options":[{"label":"Models","description":"x"}]}]}"#,
            result: #"{"error":"questions rejected"}"#,
            status: .error,
            isError: true
        )))
        #expect(card.label == "questions rejected")
        #expect(card.errorMessage == "questions rejected")
        #expect(card.isFailed)
        #expect(card.interaction == nil)
    }

    @Test("A running question without questions is a bare header")
    func askRunningNoQuestions() throws {
        let card = try #require(presentTool(tool("ask_user_question", status: .running)))
        #expect(card.label == "Asking for clarification...")
        #expect(card.body == nil)
        #expect(card.interaction == nil)
    }

    @Test("A finished call without questions says none are available")
    func askNoQuestions() throws {
        let card = try #require(presentTool(tool("ask_user_question", args: #"{"questions":[]}"#)))
        #expect(card.body == .text("No questions available.", isError: false))
    }

    @Test("An option labelled Other is filtered out")
    func askOtherOptionFiltered() throws {
        let card = try #require(presentTool(tool(
            "ask_user_question",
            args: #"{"questions":[{"header":"","question":"","options":[{"label":"OTHER","description":"no"},{"label":"Yes","description":"go"}]}]}"#,
            status: .running
        )))
        #expect(form(card)?.questions.first?.options == [QuestionOption(label: "Yes", description: "go")])
    }

    @Test("The latest question is answerable until a user message follows it")
    func timeline() {
        func entry(_ id: Int64, _ role: ChatMessageRole, tools: [String] = [], text: String? = nil) -> ParsedMessageEntry {
            var parsed = ParsedMessageContent()
            parsed.tools = tools.map { MergedTool(id: $0, name: "ask_user_question", args: nil, result: nil, isError: false, status: .completed) }
            let content: [ChatMessagePart]? = text.map { [.text(ChatTextPart(text: $0))] }
            return ParsedMessageEntry(
                message: ChatMessage(id: id, chatID: "c", createdAt: Timestamp(date: .now), role: role, content: content),
                parsed: parsed
            )
        }
        let first = buildAskUserQuestionTimeline([
            entry(1, .assistant, tools: ["q1"]),
            entry(2, .user, text: "Yes"),
            entry(3, .assistant, tools: ["q2"]),
        ])
        #expect(first.latestToolID == "q2")
        #expect(first.isLatest("q2"))
        #expect(!first.isLatest("q1"))
        #expect(first.responseTextByToolID == ["q1": "Yes"])

        let answered = buildAskUserQuestionTimeline([
            entry(1, .assistant, tools: ["q1"]),
            entry(2, .user, text: "Other: later"),
            entry(3, .user, text: "ignored"),
        ])
        #expect(!answered.isLatest("q1"))
        #expect(answered.responseTextByToolID == ["q1": "Other: later"])
    }

    @Test("Answers are formatted as the web sends them")
    func answerFormat() {
        let one = [QuestionPrompt(header: "Route", question: "Keep it?", options: [QuestionOption(label: "Keep", description: "")])]
        #expect(defaultAnswer(one[0]) == .option(label: "Keep", index: 0))
        #expect(formatAnswerMessage(one, [.option(label: "Keep", index: 0)]) == "Keep")
        #expect(formatAnswerMessage(one, [.other(text: "  both  ")]) == "Other: both")

        let two = one + [QuestionPrompt(header: "", question: "When?", options: [])]
        #expect(defaultAnswer(two[1]) == nil)
        #expect(formatAnswerMessage(two, [.option(label: "", index: 1), .other(text: "Friday")])
            == "1. Route: Option 2\n2. Question 2: Other: Friday")
        #expect(!QuestionAnswer.other(text: "  ").isValid)
        #expect(QuestionAnswer.option(label: "Keep", index: 0).isValid)
    }

    // MARK: propose_plan

    @Test("A finished plan is a collapsed card carrying its markdown")
    func planCompleted() throws {
        let card = try #require(presentTool(tool(
            "propose_plan",
            args: #"{"path":"notes/step-one.md"}"#,
            result: ##"{"content":"# Step one"}"##
        )))
        #expect(card.label == "Proposed step-one.md")
        #expect(card.body == nil)
        #expect(plan(card) == PlanDocument(filename: "step-one.md", content: "# Step one", fileID: nil, status: .completed, isError: false))
    }

    @Test("A running plan says it is being proposed")
    func planRunning() throws {
        let card = try #require(presentTool(tool(
            "propose_plan",
            args: #"{"path":"PLAN.md"}"#,
            status: .running
        )))
        #expect(card.label == "Proposing PLAN.md…")
        #expect(card.body == nil)
    }

    @Test("A plan stored behind a file_id keeps the id to fetch")
    func planFileIDOnly() throws {
        let card = try #require(presentTool(tool(
            "propose_plan",
            args: #"{"path":"PLAN.md"}"#,
            result: #"{"file_id":"file_1"}"#
        )))
        #expect(card.label == "Proposed PLAN.md")
        #expect(plan(card)?.fileID == "file_1")
        #expect(plan(card)?.content == "")
    }

    @Test("A failed plan reports its error")
    func planFailed() throws {
        let card = try #require(presentTool(tool(
            "propose_plan",
            args: #"{"path":"PLAN.md"}"#,
            result: #"{"error":"wrote nothing"}"#,
            isError: true
        )))
        #expect(card.errorMessage == "wrote nothing")
        #expect(card.isFailed)
    }

    // MARK: advisor

    @Test("A running advisor streams its reasoning expanded")
    func advisorRunning() throws {
        let card = try #require(presentTool(tool(
            "advisor",
            args: #"{"question":"Which database?"}"#,
            reasoning: "weighing options",
            status: .running
        )))
        #expect(card.label == "Consulting the advisor")
        #expect(card.defaultState == .expanded)
        guard case .stack(let sections)? = card.body else {
            Issue.record("expected a stack")
            return
        }
        #expect(sections.first == .markdown("Which database?"))
        #expect(sections.contains(.text("Thinking", isError: false)))
        #expect(sections.contains(.markdown("weighing options")))
    }

    @Test("A running advisor without reasoning says it is preparing")
    func advisorPreparing() throws {
        let card = try #require(presentTool(tool(
            "advisor",
            args: #"{"question":"Which database?"}"#,
            status: .running
        )))
        guard case .stack(let sections)? = card.body else {
            Issue.record("expected a stack")
            return
        }
        #expect(card.label == "Consulting the advisor")
        #expect(sections.contains(.text("Reviewing context and preparing guidance.", isError: false)))
    }

    @Test("A finished advisor shows the advice collapsed")
    func advisorDone() throws {
        let card = try #require(presentTool(tool(
            "advisor",
            args: #"{"question":"Which database?"}"#,
            result: #"{"type":"advice","advice":"Use Postgres"}"#
        )))
        #expect(card.label == "Consulted the advisor")
        #expect(card.defaultState == .collapsed)
        #expect(card.body == .stack([.markdown("Which database?"), .markdown("Use Postgres")]))
    }

    @Test("The advisor limit replaces the label and the body")
    func advisorLimitReached() throws {
        let card = try #require(presentTool(tool(
            "advisor",
            args: #"{"question":"Which database?"}"#,
            result: #"{"type":"limit_reached"}"#
        )))
        #expect(card.label == "Advisor limit reached")
        #expect(!card.isFailed)
        guard case .stack(let sections)? = card.body else {
            Issue.record("expected a stack")
            return
        }
        #expect(sections.contains(.text("Advisor limit reached.", isError: false)))
        #expect(sections.contains(.text("You have reached the advisor limit for this turn.", isError: false)))
    }

    @Test("A failed advisor reports the error")
    func advisorFailed() throws {
        let card = try #require(presentTool(tool(
            "advisor",
            args: #"{"question":"Which database?"}"#,
            result: #"{"error":"quota"}"#,
            status: .error,
            isError: true
        )))
        #expect(card.label == "Failed to consult the advisor")
        #expect(card.errorMessage == "quota")
        #expect(card.isFailed)
        guard case .stack(let sections)? = card.body else {
            Issue.record("expected a stack")
            return
        }
        #expect(sections.contains(.text("Advisor request failed.", isError: false)))
        #expect(sections.contains(.text("quota", isError: true)))
    }

    // MARK: computer

    @Test("A running screenshot says it is being taken")
    func computerRunning() throws {
        let card = try #require(presentTool(tool(
            "computer",
            args: #"{"action":"screenshot"}"#,
            status: .running
        )))
        #expect(card.label == "Taking screenshot…")
        #expect(card.body == nil)
    }

    @Test("A screenshot result decodes into an image body, expanded")
    func computerImage() throws {
        // A one pixel PNG.
        let png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="
        let card = try #require(presentTool(tool(
            "computer",
            args: #"{"action":""}"#,
            result: #"{"data":"iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==","mime_type":"image/png"}"#
        )))
        #expect(card.label == "Screenshot")
        #expect(card.defaultState == .expanded)
        guard case .image(let image)? = card.body else {
            Issue.record("expected an image body")
            return
        }
        #expect(image.base64 == png)
        #expect(image.pixelSize == CGSize(width: 1, height: 1))
        #expect(image.mediaType == "image/png")
        #expect(image.label == "Screenshot from computer tool")
        #expect(image.fileName == "Screenshot.png")
    }

    @Test("A screenshot keeps the result's mime type, defaulting to PNG")
    func computerImageMimeType() throws {
        let pixel = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="
        let jpeg = try #require(presentTool(tool(
            "computer", result: #"[{"type":"image","data":"\#(pixel)","mime_type":"image/jpeg"}]"#
        )))
        guard case .image(let image)? = jpeg.body else {
            Issue.record("expected an image body")
            return
        }
        #expect(image.mediaType == "image/jpeg")
        #expect(image.fileName == "Screenshot.jpg")
        let bare = try #require(presentTool(tool("computer", result: #"{"data":"\#(pixel)"}"#)))
        guard case .image(let defaulted)? = bare.body else {
            Issue.record("expected an image body")
            return
        }
        #expect(defaulted.mediaType == "image/png")
    }

    @Test("A key press with text output shows Press key and the text")
    func computerKeyAndText() throws {
        let card = try #require(presentTool(tool(
            "computer",
            args: #"{"action":"key"}"#,
            result: #"{"output":"pressed return"}"#
        )))
        #expect(card.label == "Press key")
        #expect(card.body == .text("pressed return", isError: false))
        #expect(card.defaultState == .collapsed)
    }

    @Test("A humanized non screenshot action names the action")
    func computerHumanizedAction() throws {
        let card = try #require(presentTool(tool(
            "computer",
            args: #"{"action":"scroll_down"}"#,
            result: #"{"text":"scrolled"}"#
        )))
        #expect(card.label == "Scroll down")
    }

    @Test("An attached file replaces the image with Attached text")
    func computerAttached() throws {
        let card = try #require(presentTool(tool(
            "computer",
            args: #"{"action":"screenshot"}"#,
            result: #"{"data":"aGk=","attachment_file_id":"file_9","attachment_name":"shot.png"}"#
        )))
        #expect(card.body == .text("Attached shot.png", isError: false))
        #expect(card.defaultState == .collapsed)
    }

    @Test("A failed screenshot uses the screenshot error fallback")
    func computerFailed() throws {
        let card = try #require(presentTool(tool(
            "computer",
            args: #"{"action":"screenshot"}"#,
            status: .error,
            isError: true
        )))
        #expect(card.label == "Screenshot")
        #expect(card.errorMessage == "Failed to take screenshot")
        #expect(card.isFailed)
    }

    // MARK: web_search

    @Test("A provider executed search says what it is searching for")
    func webSearchRunning() throws {
        let card = try #require(presentTool(tool(
            "web_search",
            args: #"{"queries":["swift concurrency","actors"]}"#,
            status: .running,
            providerExecuted: true
        )))
        #expect(card.label == "Searching for swift concurrency, actors")
        #expect(card.status == .running)
        guard case .rows(let rows)? = card.body else {
            Issue.record("expected rows")
            return
        }
        #expect(rows.map(\.title) == ["swift concurrency", "actors"])
    }

    @Test("A finished search with found pages shows the page count and rows")
    func webSearchFinished() throws {
        let card = try #require(presentTool(tool(
            "web_search",
            args: #"{"query":"swift concurrency"}"#,
            result: #"{"ok":true}"#,
            providerExecuted: true,
            foundPages: [
                SourceLink(url: "https://swift.org/concurrency", title: "Swift Concurrency"),
                SourceLink(url: "https://example.com/docs", title: "Docs"),
            ]
        )))
        #expect(card.label == "Searched for swift concurrency")
        #expect(card.trailing == .meta("2 pages"))
        #expect(card.status == .completed)
        guard case .rows(let rows)? = card.body else {
            Issue.record("expected rows")
            return
        }
        #expect(rows.map(\.title) == ["swift concurrency", "Swift Concurrency", "Docs"])
        #expect(rows[1].detail == "swift.org")
    }

    @Test("A single found page counts as 1 page")
    func webSearchOnePage() throws {
        let card = try #require(presentTool(tool(
            "web_search",
            args: #"{}"#,
            result: #"{}"#,
            providerExecuted: true,
            foundPages: [SourceLink(url: "https://example.com", title: "Example")]
        )))
        #expect(card.label == "Searched the web")
        #expect(card.trailing == .meta("1 page"))
    }

    @Test("A search with no result did not finish")
    func webSearchUnfinished() throws {
        let card = try #require(presentTool(tool(
            "web_search",
            args: #"{"queries":["rust"]}"#,
            providerExecuted: true
        )))
        #expect(card.label == "Did not finish searching for rust")
        #expect(card.status == .completed)
        #expect(!card.isFailed)
    }

    @Test("Opening and searching a page compose their labels")
    func webSearchOpenAndFind() throws {
        let opened = try #require(presentTool(tool(
            "web_search",
            args: #"{"type":"open_page","url":"https://swift.org"}"#,
            result: #"{}"#,
            providerExecuted: true
        )))
        #expect(opened.label == "Opened https://swift.org")
        let found = try #require(presentTool(tool(
            "web_search",
            args: #"{"type":"find_in_page","url":"https://swift.org","pattern":"actor"}"#,
            result: #"{}"#,
            providerExecuted: true
        )))
        #expect(found.label == "Searched https://swift.org for actor")
    }

    @Test("A failed search reports the failure")
    func webSearchFailed() throws {
        let card = try #require(presentTool(tool(
            "web_search",
            args: #"{"queries":["rust"]}"#,
            result: #"{"error":"rate limited"}"#,
            isError: true,
            providerExecuted: true
        )))
        #expect(card.label == "Failed to search for rust")
        #expect(card.errorMessage == "rate limited")
        #expect(card.isFailed)
    }

    @Test("A client tool named web_search falls back to the generic card")
    func webSearchNonProvider() throws {
        let card = try #require(presentTool(tool(
            "web_search",
            args: #"{"query":"local"}"#,
            result: #"{"output":"nothing"}"#,
            providerExecuted: false
        )))
        #expect(card.label == "web_search")
        #expect(card.icon == "globe")
        guard case .inputOutput(let input, let output)? = card.body else {
            Issue.record("expected the generic input and output boxes")
            return
        }
        #expect(input != nil)
        #expect(output != nil)
    }
}