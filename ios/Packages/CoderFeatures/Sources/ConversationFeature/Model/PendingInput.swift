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

/// `messages` are oldest first. A plan counts only after the last user message.
/// An async question stays open until its answer (DECISIONS.md O17).
public func pendingInput(_ messages: [ChatMessage], nestedCalls: [ChatNestedCall] = []) -> PendingInput? {
    let entries = parseMessagesWithMergedTools(messages, nestedCalls: nestedCalls)
    let start = (entries.lastIndex { $0.message.role == .user }).map { $0 + 1 } ?? entries.startIndex
    let tool = entries[start...]
        .filter { $0.message.role == .assistant }
        .flatMap(\.parsed.tools)
        .last { interactiveToolNames.contains($0.name) }
    if let tool, tool.name == "propose_plan" { return tool.isError ? nil : .plan }
    guard let form = openQuestions(entries, timeline: buildAskUserQuestionTimeline(entries))?.form else { return nil }
    let text = form.questions.first?.question ?? ""
    return .question(AskedQuestion(toolID: form.toolID, text: text, single: !form.isSecret && form.questions.count == 1 && !text.isEmpty ? form.questions[0] : nil, isAsync: form.isAsync))
}

extension ConversationService {
    /// Reads the newest page of the chat's messages. It does not open the chat
    /// stream, which would mark the chat read (docs/05 point 11).
    public func fetchPendingInput() async throws -> PendingInput? {
        let page = try await fetchMessagesPage(beforeID: nil, fetch: fetchMessages)
        return try await pendingInput(in: page)
    }

    /// `page.messages` are newest first, as the server sends them.
    public func pendingInput(in page: ChatMessagesResponse) async throws -> PendingInput? {
        let messages = Array(page.messages.reversed())
        let withoutQueuedAnswer = { (pending: PendingInput?) -> PendingInput? in
            guard case .question(let question)? = pending, question.isAsync,
                  queuedAnswer(to: question.toolID, in: page.queuedMessages) != nil else { return pending }
            return nil
        }
        guard let fetch = fetchNestedCalls else {
            return withoutQueuedAnswer(ConversationFeature.pendingInput(messages))
        }
        let entries = parseMessagesWithMergedTools(messages)
        let lastUser = entries.lastIndex { $0.message.role == .user }
        let start = lastUser.map { $0 + 1 } ?? entries.startIndex
        var nestedCalls: [ChatNestedCall] = []
        var readMessageIDs = Set<Int64>()
        var answeredNil = false
        for call in nestedInputCalls(entries[start...]) {
            guard readMessageIDs.insert(call.messageID).inserted else { continue }
            guard let calls = try await ConversationFeature.fetchNestedCalls(call.messageID, fetch) else {
                answeredNil = true
                break
            }
            nestedCalls.append(contentsOf: calls)
        }
        let pending = ConversationFeature.pendingInput(messages, nestedCalls: nestedCalls)
        guard pending == nil, !answeredNil, let lastUser else { return withoutQueuedAnswer(pending) }
        var requests = 0
        // A command can name the tool without calling it; this bounds the requests.
        for call in nestedInputCalls(entries[..<lastUser]) {
            guard requests < 5, readMessageIDs.insert(call.messageID).inserted else { continue }
            requests += 1
            guard let calls = try await ConversationFeature.fetchNestedCalls(call.messageID, fetch) else { break }
            nestedCalls.append(contentsOf: calls)
            if calls.contains(where: { $0.toolID == "builtin:ask_user_question" && $0.state == "completed" }) { break }
        }
        return withoutQueuedAnswer(ConversationFeature.pendingInput(messages, nestedCalls: nestedCalls))
    }
}
