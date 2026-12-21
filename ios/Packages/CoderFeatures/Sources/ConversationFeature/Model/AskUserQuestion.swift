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

/// Which question may still be answered and what answered the others.
public struct AskUserQuestionTimeline: Hashable, Sendable {
    public var latestToolID: String?
    public var hasUserResponseAfterLatest = false
    /// The text of the first user message after each question.
    public var responseTextByToolID: [String: String] = [:]

    public init(latestToolID: String? = nil, hasUserResponseAfterLatest: Bool = false, responseTextByToolID: [String: String] = [:]) {
        self.latestToolID = latestToolID
        self.hasUserResponseAfterLatest = hasUserResponseAfterLatest
        self.responseTextByToolID = responseTextByToolID
    }

    /// `isLatestAskUserQuestion` (`MessageBlocks.tsx:245-248`).
    public func isLatest(_ toolID: String) -> Bool {
        toolID == latestToolID && !hasUserResponseAfterLatest
    }
}

/// `ConversationTimeline.tsx:552-582`.
public func buildAskUserQuestionTimeline(_ entries: [ParsedMessageEntry]) -> AskUserQuestionTimeline {
    var timeline = AskUserQuestionTimeline()
    var pendingToolID: String?
    for entry in entries {
        var toolIDInMessage: String?
        for tool in entry.parsed.tools where tool.name == "ask_user_question" {
            toolIDInMessage = tool.id
            timeline.latestToolID = tool.id
            timeline.hasUserResponseAfterLatest = false
        }
        if let toolIDInMessage { pendingToolID = toolIDInMessage }
        if let pending = pendingToolID, entry.message.role == .user {
            timeline.hasUserResponseAfterLatest = pending == timeline.latestToolID
            if let text = messageTextContent(entry.message.content) {
                timeline.responseTextByToolID[pending] = text
            }
            pendingToolID = nil
        }
    }
    return timeline
}

/// `getChatMessageTextContent`: the text parts joined, or nil when empty.
func messageTextContent(_ content: [ChatMessagePart]?) -> String? {
    var text = ""
    for case .text(let part) in content ?? [] { text += part.text }
    return text.isEmpty ? nil : text
}
