import CoderModels
import Foundation

/// What a finished turn leaves for the user: a question card to answer or
/// a plan to approve (docs/07 section 5.7). Questions end a turn as
/// `waiting`, like any other turn (docs/10 screen 11), so the chat's status
/// cannot tell them apart.
public enum PendingInput: Hashable, Sendable {
    /// The first question's text, empty when the call has none.
    case question(String)
    case plan
}

/// `messages` are oldest first. Only the turn after the last user message
/// counts, and within it the last question or plan.
public func pendingInput(_ messages: [ChatMessage]) -> PendingInput? {
    let entries = parseMessagesWithMergedTools(messages)
    let start = (entries.lastIndex { $0.message.role == .user }).map { $0 + 1 } ?? entries.startIndex
    let tool = entries[start...]
        .filter { $0.message.role == .assistant }
        .flatMap(\.parsed.tools)
        .last { interactiveToolNames.contains($0.name) }
    guard let tool, !tool.isError else { return nil }
    if tool.name == "propose_plan" { return .plan }
    guard buildAskUserQuestionTimeline(entries).isLatest(tool.id) else { return nil }
    let first = parseAskUserQuestions(parseArgs(tool.args)?["questions"])?.first
    return .question(first?.question.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
}

/// Reads the newest page of the chat's messages. It does not open the chat
/// stream, which would mark the chat read (docs/05 point 11).
public func fetchPendingInput(_ fetch: ChatMessagesFetch) async throws -> PendingInput? {
    let page = try await fetchMessagesPage(beforeID: nil, fetch: fetch)
    return pendingInput(page.messages.reversed())
}
