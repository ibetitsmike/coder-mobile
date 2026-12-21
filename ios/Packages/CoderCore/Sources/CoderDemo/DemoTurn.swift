import CoderModels
import Foundation

/// One scripted reply to a message the user sends: the messages its turn
/// writes, in order. A model answer with a tool call is an assistant
/// message, the tool's message, then the assistant's next message.
struct DemoReply: Decodable, Sendable {
    struct Step: Decodable, Sendable {
        var role: ChatMessageRole
        var content: [ChatMessagePart]
        var usage: ChatMessageUsage?
    }

    /// The turn's `last_turn_summary`.
    var summary: String
    var steps: [Step]

    var usesTools: Bool {
        steps.contains { $0.role == .tool }
    }
}

/// A scripted turn being played.
struct DemoTurn: Sendable {
    var reply: DemoReply
    /// The suffix of its tool call IDs, since a reply can play more than
    /// once in a chat.
    var toolSuffix: String
    /// The chat's `turnNumber` when the turn began.
    var number: Int
}

/// How fast a scripted turn plays.
public struct DemoPacing: Sendable {
    /// Before each message of the turn: a model's first token, a tool's run.
    public var step: Duration
    /// Between two streamed parts.
    public var part: Duration
    /// How long a workspace takes to start or stop.
    public var build: Duration

    public init(step: Duration, part: Duration, build: Duration) {
        self.step = step
        self.part = part
        self.build = build
    }

    public static let live = DemoPacing(step: .milliseconds(700), part: .milliseconds(60), build: .seconds(4))
    /// No waiting, for tests.
    public static let immediate = DemoPacing(step: .zero, part: .zero, build: .zero)
}

extension DemoReply.Step {
    /// The words streamed at once.
    private static let burst = 3

    /// The `message_part` payloads the server streams while it writes this
    /// message: text and reasoning in bursts, a tool call as its argument
    /// text and then the whole call, a tool result at once.
    func streamedParts(startedAt: Timestamp, toolSuffix: String) -> [ChatMessagePart] {
        content.flatMap { part -> [ChatMessagePart] in
            switch part {
            case .text(let text):
                return Self.bursts(text.text).map { .text(ChatTextPart(text: $0)) }
            case .reasoning(let reasoning):
                return Self.bursts(reasoning.text).map { .reasoning(ChatReasoningPart(text: $0, createdAt: startedAt)) }
            case .toolCall(var call):
                call.toolCallID = call.toolCallID.map { $0 + toolSuffix }
                call.createdAt = startedAt
                let arguments = call.args.flatMap(DemoState.frame)
                return [
                    .toolCall(ChatToolCallPart(toolCallID: call.toolCallID, toolName: call.toolName, argsDelta: arguments)),
                    .toolCall(call),
                ]
            default:
                return [stamped(part, at: startedAt, toolSuffix: toolSuffix)]
            }
        }
    }

    /// The parts of the stored message. Tool call IDs get the turn's suffix,
    /// since a reply can play more than once in a chat.
    func storedParts(startedAt: Timestamp, completedAt: Timestamp, toolSuffix: String) -> [ChatMessagePart] {
        content.map { part in
            if case .reasoning(var reasoning) = part {
                reasoning.createdAt = startedAt
                reasoning.completedAt = completedAt
                return .reasoning(reasoning)
            }
            return stamped(part, at: startedAt, toolSuffix: toolSuffix)
        }
    }

    private func stamped(_ part: ChatMessagePart, at time: Timestamp, toolSuffix: String) -> ChatMessagePart {
        switch part {
        case .toolCall(var call):
            call.toolCallID = call.toolCallID.map { $0 + toolSuffix }
            call.createdAt = time
            return .toolCall(call)
        case .toolResult(var result):
            result.toolCallID = result.toolCallID.map { $0 + toolSuffix }
            result.createdAt = time
            return .toolResult(result)
        default:
            return part
        }
    }

    private static func bursts(_ text: String) -> [String] {
        var words: [String] = []
        var word = ""
        for character in text {
            word.append(character)
            if character == " " || character == "\n" {
                words.append(word)
                word = ""
            }
        }
        if !word.isEmpty { words.append(word) }
        return stride(from: 0, to: words.count, by: burst).map { words[$0..<min($0 + burst, words.count)].joined() }
    }
}

extension DemoState {
    mutating func bump(_ index: Int) -> Int64 {
        chats[index].snapshotVersion += 1
        return chats[index].snapshotVersion
    }

    private mutating func store(_ message: ChatMessage, in index: Int) -> ChatStreamEvent {
        let version = bump(index)
        chats[index].messages.append(DemoStoredMessage(message: message, version: version))
        return ChatStreamEvent(type: .message, chatID: message.chatID, message: message, snapshotVersion: version)
    }

    private mutating func setStatus(_ status: ChatStatus, in index: Int, now: Date) -> ChatStreamEvent {
        _ = bump(index)
        chats[index].chat.status = status
        chats[index].chat.updatedAt = Timestamp(date: now)
        return ChatStreamEvent(type: .status, chatID: chats[index].chat.id, status: ChatStreamStatus(status: status))
    }

    /// The queue changed: the event that says so.
    mutating func queueUpdate(_ index: Int) -> ChatStreamEvent {
        chats[index].queueVersion = bump(index)
        return ChatStreamEvent(
            type: .queueUpdate, chatID: chats[index].chat.id, queuedMessages: chats[index].queue,
            snapshotVersion: chats[index].queueVersion
        )
    }

    /// `POST /api/v2/chats/{chat}/messages` while a turn runs: the message
    /// waits in the queue.
    mutating func enqueue(_ index: Int, content: [ChatMessagePart], modelConfigID: String?, now: Date) -> ChatQueuedMessage {
        let queued = ChatQueuedMessage(
            id: nextMessageID, chatID: chats[index].chat.id, modelConfigID: modelConfigID, content: content,
            busyBehavior: .queue, createdAt: Timestamp(date: now)
        )
        nextMessageID += 1
        chats[index].queue.append(queued)
        publish([queueUpdate(index)], chatID: queued.chatID)
        return queued
    }

    /// Stores the user's message and starts the turn that answers it.
    mutating func beginTurn(
        _ index: Int, content: [ChatMessagePart], modelConfigID: String?, queuedMessageID: Int64? = nil, now: Date
    ) -> (message: ChatMessage, turn: DemoTurn) {
        let chatID = chats[index].chat.id
        if let modelConfigID { chats[index].chat.lastModelConfigID = modelConfigID }
        let message = ChatMessage(
            id: nextMessageID, chatID: chatID, createdBy: user.id, modelConfigID: chats[index].chat.lastModelConfigID,
            createdAt: Timestamp(date: now), role: .user, content: content, queuedMessageID: queuedMessageID
        )
        nextMessageID += 1
        let stored = store(message, in: index)
        let running = setStatus(.running, in: index, now: now)
        publish([stored, running, ChatStreamEvent(type: .previewReset, chatID: chatID)], chatID: chatID)
        publishWatch(.statusChange, chats[index].chat)
        // A chat with no workspace has nothing to run a tool in.
        let spoken = chats[index].chat.workspaceID == nil ? replies.filter { !$0.usesTools } : []
        let pool = spoken.isEmpty ? replies : spoken
        let reply = pool[nextReply % pool.count]
        nextReply += 1
        chats[index].turnNumber += 1
        return (message, DemoTurn(reply: reply, toolSuffix: "_\(message.id)", number: chats[index].turnNumber))
    }

    /// The chat's index while `turn` is still the turn it runs.
    private func index(of turn: DemoTurn, chatID: String) -> Int? {
        chatIndex(chatID).flatMap { chats[$0].turnNumber == turn.number ? $0 : nil }
    }

    /// A message of the turn starts: the preview is reset, and its parts
    /// belong to the episode of the current history version (section 2.4).
    mutating func beginStep(chatID: String, turn: DemoTurn) -> Int64? {
        guard let index = index(of: turn, chatID: chatID) else { return nil }
        chats[index].preview = []
        publish([ChatStreamEvent(type: .previewReset, chatID: chatID)], chatID: chatID)
        return chats[index].snapshotVersion
    }

    mutating func streamPart(_ part: ChatMessagePart, role: ChatMessageRole, chatID: String, turn: DemoTurn, historyVersion: Int64) {
        guard let index = index(of: turn, chatID: chatID) else { return }
        let event = ChatStreamEvent(type: .messagePart, chatID: chatID, messagePart: ChatStreamMessagePart(
            role: role, part: part, historyVersion: historyVersion, generationAttempt: 1,
            seq: Int64(chats[index].preview.count + 1)
        ))
        chats[index].preview.append(event)
        publish([event], chatID: chatID)
    }

    /// The message is written: it replaces its preview.
    mutating func commitStep(_ step: DemoReply.Step, content: [ChatMessagePart], chatID: String, turn: DemoTurn, now: Date) {
        guard let index = index(of: turn, chatID: chatID) else { return }
        let message = ChatMessage(
            id: nextMessageID, chatID: chatID, modelConfigID: chats[index].chat.lastModelConfigID,
            createdAt: Timestamp(date: now), role: step.role, content: content, usage: step.usage
        )
        nextMessageID += 1
        chats[index].preview = []
        publish([store(message, in: index), ChatStreamEvent(type: .previewReset, chatID: chatID)], chatID: chatID)
    }

    /// The turn played to its end. A message that waited in the queue
    /// starts the next one, which is returned to play.
    mutating func endTurn(chatID: String, turn: DemoTurn, now: Date) -> DemoTurn? {
        guard let index = index(of: turn, chatID: chatID) else { return nil }
        chats[index].chat.lastTurnSummary = turn.reply.summary
        return finishTurn(index, summarized: true, now: now)
    }

    /// `POST /api/v2/chats/{chat}/interrupt`: the turn stops where it is.
    /// The text it wrote so far stays as a message; a tool call that had
    /// no result yet is dropped.
    mutating func interruptTurn(_ index: Int, now: Date) -> DemoTurn? {
        let chatID = chats[index].chat.id
        var content: [ChatMessagePart] = []
        for part in chats[index].preview.compactMap(\.messagePart?.part) {
            switch (content.last, part) {
            case (.text(var text), .text(let more)):
                text.text += more.text
                content[content.count - 1] = .text(text)
            case (.reasoning(var reasoning), .reasoning(let more)):
                reasoning.text += more.text
                content[content.count - 1] = .reasoning(reasoning)
            case (_, .text), (_, .reasoning):
                content.append(part)
            default:
                break
            }
        }
        chats[index].turnNumber += 1
        chats[index].preview = []
        var events: [ChatStreamEvent] = []
        if !content.isEmpty {
            let message = ChatMessage(
                id: nextMessageID, chatID: chatID, modelConfigID: chats[index].chat.lastModelConfigID,
                createdAt: Timestamp(date: now), role: .assistant, content: content
            )
            nextMessageID += 1
            events.append(store(message, in: index))
        }
        publish(events + [ChatStreamEvent(type: .previewReset, chatID: chatID)], chatID: chatID)
        return finishTurn(index, summarized: false, now: now)
    }

    private mutating func finishTurn(_ index: Int, summarized: Bool, now: Date) -> DemoTurn? {
        let chatID = chats[index].chat.id
        // Reading a chat's stream marks it read (section 2.6).
        chats[index].chat.hasUnread = !hasStream(chatID: chatID)
        publish([setStatus(.waiting, in: index, now: now)], chatID: chatID)
        publishWatch(.statusChange, chats[index].chat)
        if summarized { publishWatch(.summaryChange, chats[index].chat) }
        let next = startQueued(index, now: now)
        if next == nil { chats[index].turn = nil }
        return next
    }

    /// Starts the turn of the first queued message that is not being edited.
    mutating func startQueued(_ index: Int, now: Date) -> DemoTurn? {
        guard let position = chats[index].queue.firstIndex(where: { $0.editingSince == nil }) else { return nil }
        let next = chats[index].queue.remove(at: position)
        publish([queueUpdate(index)], chatID: next.chatID)
        return beginTurn(index, content: next.content, modelConfigID: next.modelConfigID, queuedMessageID: next.id, now: now).turn
    }
}

enum DemoContextAction {
    case compact, clear
}

extension DemoChat {
    func hasContext(for action: DemoContextAction) -> Bool {
        for row in messages.reversed() {
            let message = row.message
            if message.content?.contains(where: { part in
                guard case .toolResult(let result) = part else { return false }
                return result.toolName == "chat_summarized" || result.toolName == "chat_cleared"
            }) == true { return false }
            if action == .clear || message.role == .assistant { return true }
        }
        return false
    }
}

extension DemoState {
    mutating func clearContext(_ index: Int, now: Date) {
        appendBoundary(.clear, in: index, now: now)
        publish([setStatus(.waiting, in: index, now: now)], chatID: chats[index].chat.id)
        publishWatch(.statusChange, chats[index].chat)
    }

    mutating func beginCompaction(_ index: Int, now: Date) {
        publish([setStatus(.running, in: index, now: now)], chatID: chats[index].chat.id)
        publishWatch(.statusChange, chats[index].chat)
    }

    mutating func finishCompaction(_ index: Int, now: Date) -> DemoTurn? {
        appendBoundary(.compact, in: index, now: now)
        return finishTurn(index, summarized: false, now: now)
    }

    // The model-only row preceding the tool pair never reaches the client
    // (chatd/message_conversion.go:355-488).
    private mutating func appendBoundary(_ action: DemoContextAction, in index: Int, now: Date) {
        let chat = chats[index].chat
        let name = action == .compact ? "chat_summarized" : "chat_cleared"
        let callID = "\(name)_\(nextMessageID)"
        var args: [String: JSONValue] = ["source": .string("manual")]
        var result = args
        if action == .compact {
            let model = json["chat-models"]?["models"]?.arrayValue?.first { $0["id"]?.stringValue == chat.lastModelConfigID }
            let saved = compactionThresholds.first { $0.modelConfigID == chat.lastModelConfigID }
            let limit = model?["context_limit"]?.doubleValue ?? 0
            let threshold = saved.map { Double($0.thresholdPercent) } ?? model?["compression_threshold"]?.doubleValue ?? 0
            let usage = chats[index].messages.reversed().lazy.compactMap { $0.message.usage }.first
            let tokens = Double(usage?.totalTokens ?? 0)
            let summary = chat.lastTurnSummary ?? chat.title
            args["threshold_percent"] = .number(threshold)
            result = args
            result["summary"] = .string(summary)
            result["context_tokens"] = .number(tokens)
            result["context_limit_tokens"] = .number(limit)
            result["trigger_context_limit_tokens"] = .number(limit)
            result["usage_percent"] = .number(limit > 0 ? 100 * tokens / limit : 0)
            result["estimated_context_tokens"] = .number(Double(max(1, (summary.utf8.count + 3) / 4)))
        }
        let call = ChatToolCallPart(toolCallID: callID, toolName: name, args: .object(args))
        let output = ChatToolResultPart(toolCallID: callID, toolName: name, result: .object(result), isError: false)
        let assistant = ChatMessage(id: nextMessageID, chatID: chat.id, modelConfigID: chat.lastModelConfigID,
                                    createdAt: Timestamp(date: now), role: .assistant, content: [.toolCall(call)])
        let tool = ChatMessage(id: nextMessageID + 1, chatID: chat.id, modelConfigID: chat.lastModelConfigID,
                               createdAt: Timestamp(date: now), role: .tool, content: [.toolResult(output)])
        nextMessageID += 2
        chats[index].chat.lastError = nil
        publish([store(assistant, in: index), store(tool, in: index)], chatID: chat.id)
    }
}

extension DemoServer {
    /// Plays a scripted turn on the chat's stream: for each message, its
    /// parts and then the stored message, and `waiting` at the end.
    func play(_ turn: DemoTurn, chatID: String) async {
        var turn = turn
        while true {
            for step in turn.reply.steps {
                do {
                    try await sleep(pacing.step)
                    let startedAt = Timestamp(date: now())
                    guard let historyVersion = state.withLock({ $0.beginStep(chatID: chatID, turn: turn) }) else { return }
                    for part in step.streamedParts(startedAt: startedAt, toolSuffix: turn.toolSuffix) {
                        try await sleep(pacing.part)
                        state.withLock {
                            $0.streamPart(part, role: step.role, chatID: chatID, turn: turn, historyVersion: historyVersion)
                        }
                    }
                    let completedAt = now()
                    let content = step.storedParts(
                        startedAt: startedAt, completedAt: Timestamp(date: completedAt), toolSuffix: turn.toolSuffix
                    )
                    state.withLock { $0.commitStep(step, content: content, chatID: chatID, turn: turn, now: completedAt) }
                } catch {
                    // The turn was interrupted, or `shutdown()` cancelled it.
                    return
                }
            }
            let now = now()
            guard let next = state.withLock({ $0.endTurn(chatID: chatID, turn: turn, now: now) }) else { return }
            turn = next
        }
    }

    /// Plays a turn in the background. The task is the chat's `turn`.
    func start(_ turn: DemoTurn, chatID: String) -> Task<Void, Never> {
        Task { [weak self] in await self?.play(turn, chatID: chatID) }
    }
}
