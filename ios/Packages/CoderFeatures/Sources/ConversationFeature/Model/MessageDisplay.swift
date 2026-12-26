import CoderModels
import Foundation

// Ports of AP/components/ChatConversation/messageHelpers.ts (display rules),
// timelineRows.ts and ChatElements/tools/toolVisibility.ts.

/// `getExecuteRenderData` (`tools/toolVisibility.ts:22-73`). Execute payloads
/// can arrive partially populated, so visibility and the card share one
/// defensive reading.
public struct ExecuteRenderData: Hashable, Sendable {
    public enum TranscriptKind: Hashable, Sendable {
        case output
        case error
    }

    public var command: String
    public var blocks: [Block]
    public var errorText: String
    public var durationMilliseconds: Double?
    public var isBackgrounded: Bool
    /// A message from the server about a `bash` call.
    public var note = ""

    public struct Block: Hashable, Sendable {
        public var kind: TranscriptKind
        public var text: String
    }

    public init(args: JSONValue?, result: JSONValue?) {
        let parsedArgs = parseArgs(args)
        command = asString(parsedArgs?["command"])
        let record = result?.objectValue
        let output = trimmed(asString(record?["output"]))
        let error = trimmed(asString(record?["error"]))
        let fallbackMessage = record != nil && error.isEmpty ? trimmed(asString(record?["message"])) : ""
        errorText = error.isEmpty ? fallbackMessage : error
        blocks = []
        if !output.isEmpty { blocks.append(Block(kind: .output, text: output)) }
        if !errorText.isEmpty { blocks.append(Block(kind: .error, text: errorText)) }
        durationMilliseconds = record.flatMap {
            asNumber($0["wall_duration_ms"], parseString: true) ?? asNumber($0["duration_ms"], parseString: true)
        }
        // Foreground timeouts also set background_process_id, so older
        // transcripts without the flag fall back to the call args, including
        // trailing-& commands. The args record intent, so a process ID is
        // required as evidence the launch happened.
        let trimmedCommand = String(command.reversed().drop(while: \.isWhitespace).reversed())
        let hasTrailingAmp = trimmedCommand.hasSuffix("&")
            && !trimmedCommand.hasSuffix("&&")
            && !trimmedCommand.hasSuffix("|&")
        let hasProcessID = !trimmed(asString(record?["background_process_id"])).isEmpty
        if record?["backgrounded"] == .bool(true) {
            isBackgrounded = true
        } else {
            isBackgrounded = record?["backgrounded"] == nil
                && hasProcessID
                && (parsedArgs?["run_in_background"] == .bool(true) || hasTrailingAmp)
        }
    }
}

/// `shouldRenderTool` (`tools/toolVisibility.ts:105-125`).
func shouldRenderTool(name: String, status: ToolStatus, args: JSONValue?, result: JSONValue?) -> Bool {
    // Neither card fits a `bash` call before its first argument arrives.
    if name == "bash", status == .running, parseArgs(args)?.isEmpty != false { return false }
    if isShellCall(name: name, status: status, args: args) {
        return !trimmed(ExecuteRenderData(args: args, result: result).command).isEmpty
    }
    // Wait, message and interrupt rows can stream before their target
    // chat_id arrives; they stay hidden until it exists so no generic copy
    // flashes before the real title resolves.
    guard let descriptor = subagentDescriptor(name: name, args: args, result: result),
          status == .running,
          descriptor.action != .spawn
    else { return true }
    return !subagentChatID(args: args, result: result).isEmpty
}

/// `getVisibleContent` (`messageHelpers.ts:74-96`). Workspace file
/// references render as chips, not timeline blocks.
func visibleContent(blocks: [RenderBlock], tools: [MergedTool]) -> (blocks: [RenderBlock], tools: [MergedTool]) {
    let (indices, visibleTools) = visibleBlockIndices(blocks: blocks, tools: tools)
    return (indices.map { blocks[$0] }, visibleTools)
}

/// `visibleContent` by position, for callers that must tell equal blocks
/// apart, as the web does by object identity.
func visibleBlockIndices(blocks: [RenderBlock], tools: [MergedTool]) -> (indices: [Int], tools: [MergedTool]) {
    let visibleTools = tools.filter {
        shouldRenderTool(name: $0.name, status: $0.status, args: $0.args, result: $0.result)
    }
    let visibleIDs = Set(visibleTools.map(\.id))
    let indices = blocks.indices.filter { index in
        let block = blocks[index]
        if case .workspaceFileReference = block { return false }
        if let id = block.toolID { return visibleIDs.contains(id) }
        return true
    }
    return (indices, visibleTools)
}

private struct RenderableContentState {
    var hasRenderableContent: Bool
    var hasThinkingOnlyContent: Bool
    var endsWithResponseBlock: Bool
}

/// `messageHelpers.ts:98-123`.
private func renderableContentState(_ parsed: ParsedMessageContent) -> RenderableContentState {
    let visible = visibleContent(blocks: parsed.blocks, tools: parsed.tools)
    let thinkingOnly = !visible.blocks.isEmpty && visible.blocks.allSatisfy {
        if case .thinking = $0 { return true }
        return false
    }
    // The citation row renders after the text it cites, so it does not stop
    // the message from ending with text.
    var endsWithResponse = false
    if case .response? = visible.blocks.last(where: { !$0.isSources }) { endsWithResponse = true }
    return RenderableContentState(
        hasRenderableContent: !visible.blocks.isEmpty || !visible.tools.isEmpty
            || !parsed.sources.isEmpty || !parsed.hookNotices.isEmpty,
        hasThinkingOnlyContent: thinkingOnly,
        endsWithResponseBlock: endsWithResponse
    )
}

/// What Copy message under an answer copies, or nil when it has no button
/// (`hasCopyableContent`, `messageHelpers.ts:187-196`). An answer that ends in
/// a tool card has none, as the button would sit under the card.
func answerCopyText(_ parsed: ParsedMessageContent) -> String? {
    let hasFiles = parsed.blocks.contains {
        switch $0 {
        case .file, .workspaceFileReference: true
        default: false
        }
    }
    guard !isBlank(parsed.markdown), !hasFiles, renderableContentState(parsed).endsWithResponseBlock else { return nil }
    return parsed.markdown
}

/// `messageHelpers.ts:125-161`.
func shouldHideTimelineEntry(message: ChatMessage, parsed: ParsedMessageContent) -> Bool {
    let parts = message.content ?? []
    let isToolResultOnly = message.role == .tool
        && !parsed.toolResults.isEmpty
        && parsed.toolCalls.isEmpty
        && parsed.markdown.isEmpty
        && parsed.reasoning.isEmpty
    let isProviderToolResultOnly = !parts.isEmpty && parts.allSatisfy { part in
        if case .toolResult(let result) = part { return result.providerExecuted == true }
        return false
    }
    if isToolResultOnly || isProviderToolResultOnly { return true }
    let isMetadataOnly = !parts.isEmpty && parts.allSatisfy { part in
        switch part {
        case .contextFile, .skill: true
        default: false
        }
    }
    if isMetadataOnly { return true }
    return message.role != .user && !renderableContentState(parsed).hasRenderableContent
}

/// `isReadFileOnlyMessage` (`messageHelpers.ts:222-240`).
private func isReadFileOnlyMessage(_ entry: ParsedMessageEntry) -> Bool {
    guard entry.message.role == .assistant else { return false }
    let parsed = entry.parsed
    if parsed.blocks.isEmpty || !isBlank(parsed.markdown) || !isBlank(parsed.reasoning) || !parsed.sources.isEmpty {
        return false
    }
    let names = Dictionary(parsed.tools.map { ($0.id, $0.name) }, uniquingKeysWith: { _, last in last })
    return parsed.blocks.allSatisfy { block in
        guard let id = block.toolID else { return false }
        return names[id] == "read_file"
    }
}

/// `mergeReadFileMessageGroup` (`messageHelpers.ts:242-264`). Singletons
/// carry `mergedFrom` too: a prepend can extend the run, and the row key must
/// not change when it does.
private func mergeReadFileMessageGroup(_ group: [ParsedMessageEntry]) -> ParsedMessageEntry {
    let first = group[0]
    var parsed = ParsedMessageContent()
    parsed.toolCalls = group.flatMap(\.parsed.toolCalls)
    parsed.toolResults = group.flatMap(\.parsed.toolResults)
    parsed.tools = group.flatMap(\.parsed.tools)
    parsed.blocks = group.flatMap(\.parsed.blocks)
    parsed.partBlockIndices = first.parsed.partBlockIndices
    return ParsedMessageEntry(message: first.message, parsed: parsed, mergedFrom: group.map(\.message.id), latestCreatedAt: group.last?.message.createdAt)
}

/// A merged group keys off its newest member, which pagination never
/// changes (`messageHelpers.ts:266-278`).
public func displayMessageKey(_ entry: ParsedMessageEntry) -> String {
    if let last = entry.mergedFrom?.last { return "read-file-group:through:\(last)" }
    return "message:\(entry.message.id)"
}

/// Drops hidden entries and folds runs of read_file-only assistant messages
/// into one row; the hidden tool-result messages between them stay
/// transparent (`messageHelpers.ts:280-315`).
func buildDisplayMessages(_ entries: [ParsedMessageEntry]) -> [ParsedMessageEntry] {
    var grouped: [ParsedMessageEntry] = []
    var run: [ParsedMessageEntry] = []
    func flush() {
        guard !run.isEmpty else { return }
        grouped.append(mergeReadFileMessageGroup(run))
        run = []
    }
    for entry in entries {
        if shouldHideTimelineEntry(message: entry.message, parsed: entry.parsed) { continue }
        if isReadFileOnlyMessage(entry) {
            run.append(entry)
            continue
        }
        flush()
        grouped.append(entry)
    }
    flush()
    return grouped
}

/// One transcript row (`timelineRows.ts:4-11`).
public enum TimelineRow: Hashable, Sendable, Identifiable {
    case message(ParsedMessageEntry, key: String, isLastMessage: Bool)
    case live

    public var id: String {
        switch self {
        case .message(_, let key, _): key
        case .live: "live-assistant"
        }
    }
}

/// Durable rows keep their server IDs so prepending history never changes a
/// row's identity (`timelineRows.ts:13-35`).
func assignTimelineRows(_ displayMessages: [ParsedMessageEntry], hasLiveAssistant: Bool) -> [TimelineRow] {
    var rows = displayMessages.enumerated().map { index, entry in
        TimelineRow.message(entry, key: displayMessageKey(entry), isLastMessage: index == displayMessages.count - 1)
    }
    if hasLiveAssistant { rows.append(.live) }
    return rows
}

/// The user rows before and after a user row, for its bubble's jump actions.
struct UserMessageNeighbors: Hashable, Sendable {
    var previous: String?
    var next: String?

    var canJump: Bool { previous != nil || next != nil }
}

/// Each user row's neighbors among the loaded user rows, in order
/// (`ConversationTimeline.tsx:522-551`).
func userMessageNeighbors(_ rows: [TimelineRow]) -> [String: UserMessageNeighbors] {
    let keys = rows.compactMap { row -> String? in
        if case .message(let entry, let key, _) = row, entry.message.role == .user { return key }
        return nil
    }
    var neighbors: [String: UserMessageNeighbors] = [:]
    for (index, key) in keys.enumerated() {
        neighbors[key] = UserMessageNeighbors(
            previous: index > 0 ? keys[index - 1] : nil,
            next: index < keys.count - 1 ? keys[index + 1] : nil
        )
    }
    return neighbors
}
