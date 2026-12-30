import CoderModels
import Foundation

// The question form's logic (`AskUserQuestionTool.tsx`) and the transcript
// facts that make a question answerable (`ConversationTimeline.tsx:552-582`).
// docs/07 section 5.7.

public struct QuestionOption: Hashable, Sendable {
    public var label: String
    public var description: String

    public init(label: String, description: String) {
        self.label = label
        self.description = description
    }
}

/// One clarification question (`AskUserQuestion`).
public struct QuestionPrompt: Hashable, Sendable {
    public var header: String
    public var question: String
    public var options: [QuestionOption]

    public init(header: String, question: String, options: [QuestionOption]) {
        self.header = header
        self.question = question
        self.options = options
    }
}

/// `QuestionAnswer`: a chosen option or the "Other" text.
public enum QuestionAnswer: Hashable, Sendable {
    case option(label: String, index: Int)
    case other(text: String)

    /// `isAnswerValid`.
    public var isValid: Bool {
        switch self {
        case .option(let label, _): !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .other(let text): !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }
}

/// `getDefaultAnswer`: the first option, preselected.
public func defaultAnswer(_ question: QuestionPrompt) -> QuestionAnswer? {
    guard let first = question.options.first else { return nil }
    return .option(label: first.label.isEmpty ? "Option 1" : first.label, index: 0)
}

/// `formatOutgoingMessage`. The text is the message the model reads, so it
/// stays in the web's English rather than the device language.
public func formatAnswerMessage(_ questions: [QuestionPrompt], _ answers: [QuestionAnswer]) -> String {
    func format(_ answer: QuestionAnswer) -> String {
        switch answer {
        case .other(let text): "Other: \(text.trimmingCharacters(in: .whitespacesAndNewlines))"
        case .option(let label, let index): label.isEmpty ? "Option \(index + 1)" : label
        }
    }
    if questions.count == 1, let answer = answers.first { return format(answer) }
    return zip(questions.indices, zip(questions, answers)).map { index, pair in
        let header = pair.0.header.isEmpty ? "Question \(index + 1)" : pair.0.header
        return "\(index + 1). \(header): \(format(pair.1))"
    }.joined(separator: "\n")
}

/// Which questions may still be answered and what answered the others.
public struct AskUserQuestionTimeline: Hashable, Sendable {
    /// Every call since the last user message, oldest first. The web keeps
    /// only the newest open; here one message answers them all (P37).
    public var openToolIDs: [String] = []
    /// The text of the first user message after each question.
    public var responseTextByToolID: [String: String] = [:]

    public init(openToolIDs: [String] = [], responseTextByToolID: [String: String] = [:]) {
        self.openToolIDs = openToolIDs
        self.responseTextByToolID = responseTextByToolID
    }
}

/// `ConversationTimeline.tsx:552-582`, for every open call.
public func buildAskUserQuestionTimeline(_ entries: [ParsedMessageEntry]) -> AskUserQuestionTimeline {
    var timeline = AskUserQuestionTimeline()
    var asyncToolID: String?
    var seen: Set<String> = []
    for entry in entries {
        for tool in entry.parsed.tools {
            // The message of a result holds its call again.
            guard seen.insert(tool.id).inserted || entry.message.role != .tool else { continue }
            if tool.name == "ask_user_question" {
                let isAsync = tool.status == .completed && !tool.isError && tool.result != nil && isAsyncQuestion(tool.result)
                if isAsync {
                    timeline.openToolIDs = [tool.id]
                    asyncToolID = tool.id
                } else {
                    if tool.status == .completed && !tool.isError, let openAsyncID = asyncToolID {
                        timeline.openToolIDs.removeAll { $0 == openAsyncID }
                        asyncToolID = nil
                    }
                    if !timeline.openToolIDs.contains(tool.id) { timeline.openToolIDs.append(tool.id) }
                }
            } else if tool.name == "chat_cleared", tool.status == .completed {
                timeline.openToolIDs = []
                asyncToolID = nil
            } else if tool.name == "chat_summarized", tool.status == .completed, asyncToolID == nil {
                timeline.openToolIDs = []
            }
        }
        if entry.message.role == .user {
            let firstText = entry.message.content?.first.flatMap { part -> ChatTextPart? in
                if case .text(let text) = part { return text }
                return nil
            }
            if let openAsyncID = asyncToolID, timeline.openToolIDs.contains(openAsyncID),
               let firstText, (firstText.origin == nil || firstText.origin == "user"),
               let answer = parseAsyncAnswer(firstText.text), answer.toolID == openAsyncID {
                timeline.responseTextByToolID[openAsyncID] = answer.body
                timeline.openToolIDs = []
                asyncToolID = nil
            } else {
                let blockingIDs = timeline.openToolIDs.filter { $0 != asyncToolID }
                if let text = messageTextContent(entry.message.content) {
                    for id in blockingIDs { timeline.responseTextByToolID[id] = text }
                }
                timeline.openToolIDs = asyncToolID.map { [$0] } ?? []
            }
        }
    }
    return timeline
}

/// The card for every open question (P37): the newest call's, with the
/// questions of all of them in order. Identical questions show once.
func openQuestions(_ entries: [ParsedMessageEntry], timeline: AskUserQuestionTimeline) -> (presentation: ToolPresentation, form: QuestionForm)? {
    var context = ToolPresentationContext()
    context.askUserQuestions = timeline
    let open = Set(timeline.openToolIDs)
    var card: (presentation: ToolPresentation, form: QuestionForm)?
    for tool in entries.flatMap(\.parsed.tools) where open.contains(tool.id) {
        guard var presentation = presentTool(tool, context: context),
              case .question(var form)? = presentation.interaction, form.status == .completed
        else { continue }
        var seen: Set<QuestionPrompt> = []
        form.questions = ((card?.form.questions ?? []) + form.questions).filter { seen.insert($0).inserted }
        form.cardID = card?.form.cardID ?? form.cardID
        form.isSecret = form.isSecret || card?.form.isSecret == true
        if card?.presentation.hookRewritten == true { presentation.hookRewritten = true }
        presentation.interaction = .question(form)
        card = (presentation, form)
    }
    return card
}

/// `getChatMessageTextContent`: the text parts joined, or nil when empty.
func messageTextContent(_ content: [ChatMessagePart]?) -> String? {
    var text = ""
    for case .text(let part) in content ?? [] { text += part.text }
    return text.isEmpty ? nil : text
}
