import CoderModels
import Foundation

/// What a finished turn leaves for the user: a question card to answer or
/// a plan to approve (docs/07 section 5.7). Questions end a turn as
/// `waiting`, like any other turn (docs/10 screen 11), so the chat's status
/// cannot tell them apart.
public enum PendingInput: Hashable, Sendable {
    case question(AskedQuestion)
    case plan
}

public struct AskedQuestion: Hashable, Sendable {
    public var toolID: String
    /// The first question's text, empty when the call has none.
    public var text: String
    /// Set when one answer is the whole reply: one question is open.
    public var single: QuestionPrompt?
    public var isAsync = false
}

/// `messages` are oldest first. Only the turn after the last user message
/// counts. The last question or plan in it decides which one waits, and all
/// its open questions wait together.
public func pendingInput(_ messages: [ChatMessage], nestedCalls: [ChatNestedCall] = []) -> PendingInput? {
    let entries = parseMessagesWithMergedTools(messages, nestedCalls: nestedCalls)
    let start = (entries.lastIndex { $0.message.role == .user }).map { $0 + 1 } ?? entries.startIndex
    let tool = entries[start...]
        .filter { $0.message.role == .assistant }
        .flatMap(\.parsed.tools)
        .last { interactiveToolNames.contains($0.name) }
    guard let tool else { return nil }
    if tool.name == "propose_plan" { return tool.isError ? nil : .plan }
    guard let form = openQuestions(entries, timeline: buildAskUserQuestionTimeline(entries))?.form else { return nil }
    let text = form.questions.first?.question ?? ""
    return .question(AskedQuestion(toolID: form.toolID, text: text, single: !form.isSecret && form.questions.count == 1 && !text.isEmpty ? form.questions[0] : nil, isAsync: form.isAsync))
}

extension ConversationService {
    /// Reads the newest page of the chat's messages. It does not open the chat
    /// stream, which would mark the chat read (docs/05 point 11).
    public func fetchPendingInput() async throws -> PendingInput? {
        let page = try await fetchMessagesPage(beforeID: nil, fetch: fetchMessages)
        let messages = Array(page.messages.reversed())
        guard let fetch = fetchNestedCalls else { return pendingInput(messages) }
        let entries = parseMessagesWithMergedTools(messages)
        let start = (entries.lastIndex { $0.message.role == .user }).map { $0 + 1 } ?? entries.startIndex
        var nestedCalls: [ChatNestedCall] = []
        for messageID in nestedInputMessageIDs(entries[start...]) {
            guard let calls = try await ConversationFeature.fetchNestedCalls(messageID, fetch) else { break }
            nestedCalls.append(contentsOf: calls)
        }
        return pendingInput(messages, nestedCalls: nestedCalls)
    }
}
