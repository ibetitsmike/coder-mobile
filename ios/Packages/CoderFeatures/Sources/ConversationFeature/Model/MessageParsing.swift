import CoderModels
import Foundation

// Port of AP/components/ChatConversation/messageParsing.ts.

/// Concatenates text chunks. A whitespace-only chunk is dropped only while
/// the text is still empty, so paragraph breaks survive (`messageParsing.ts:23-32`).
private func appendText(_ current: String, _ next: String) -> String {
    if current.isEmpty && isBlank(next) { return current }
    return current + next
}

private func isCompletedSubagentResult(toolName: String, result: JSONValue?) -> Bool {
    guard isSubagentToolName(toolName), let record = result?.objectValue else { return false }
    let status = (record["status"] ?? record["subagent_status"])?.stringValue?.lowercased() ?? ""
    return status == "completed" || status == "reported"
}

/// `messageParsing.ts:56-70`. The wire part has no `error` field, so only
/// `is_error` decides; the sub-agent exception only matters for the `error`
/// branch and is kept for parity.
func parseToolResultIsError(toolName: String, isError: Bool?, error: JSONValue? = nil, result: JSONValue?) -> Bool {
    if let isError { return isError }
    if !isTruthy(error) { return false }
    return !isCompletedSubagentResult(toolName: toolName, result: result)
}

/// Provider-executed tools are hidden except `web_search`, whose row shows
/// what the provider searched for and which pages it found (`messageParsing.ts:84-91`).
func isHiddenProviderExecuted(providerExecuted: Bool?, toolName: String?) -> Bool {
    providerExecuted == true && toolName != "web_search"
}

/// `messageParsing.ts:175-183`.
func toolResultStatus(isError: Bool, isStreaming: Bool?) -> ToolStatus {
    if isStreaming == true { return .running }
    return isError ? .error : .completed
}

/// Durable tool calls of the latest assistant message (after the last user
/// message) that have no result anywhere, while the chat status means tools
/// are active (`messageParsing.ts:127-164`).
func pendingToolCallIDs(_ messages: [ChatMessage], chatStatus: ChatStatus?) -> Set<String>? {
    guard chatStatus == .running || chatStatus == .requiresAction else { return nil }
    var resultIDs = Set<String>()
    for message in messages {
        for case .toolResult(let result) in message.content ?? [] {
            if let id = nonEmpty(result.toolCallID) { resultIDs.insert(id) }
        }
    }
    for message in messages.reversed() {
        if message.role == .user { return nil }
        if message.role != .assistant { continue }
        var pending = Set<String>()
        for case .toolCall(let call) in message.content ?? [] {
            if let id = nonEmpty(call.toolCallID), !resultIDs.contains(id) { pending.insert(id) }
        }
        return pending.isEmpty ? nil : pending
    }
    return nil
}

struct MergeToolsOptions {
    var pendingToolCallIDs: Set<String>?
    /// Live results for calls whose assistant message is already durable.
    /// The server persists that message before its tools run, so a streamed
    /// result has no live call to attach to and renders on the durable call.
    var liveToolResults: OrderedRecord<StreamToolResult>?
}

/// `messageParsing.ts:185-247`.
func mergeTools(_ calls: [ParsedToolCall], _ results: [ParsedToolResult], options: MergeToolsOptions = .init()) -> [MergedTool] {
    let resultByID = Dictionary(results.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
    var seen = Set<String>()
    var merged: [MergedTool] = []

    for call in calls {
        seen.insert(call.id)
        let durable = resultByID[call.id]
        // A durable result is final; live data for the same call is stale.
        let live = durable == nil ? options.liveToolResults?[call.id] : nil
        let status: ToolStatus
        if let durable {
            status = toolResultStatus(isError: durable.isError, isStreaming: nil)
        } else if let live {
            status = toolResultStatus(isError: live.isError, isStreaming: live.isStreaming)
        } else {
            status = options.pendingToolCallIDs?.contains(call.id) == true ? .running : .completed
        }
        merged.append(MergedTool(
            id: call.id,
            name: call.name,
            args: call.args,
            result: durable?.result ?? live?.result,
            reasoning: live?.reasoning,
            isError: durable?.isError ?? live?.isError ?? false,
            isMedia: durable?.isMedia ?? live?.isMedia,
            status: status,
            mcpServerConfigID: nonEmpty(call.mcpServerConfigID) ?? durable?.mcpServerConfigID ?? live?.mcpServerConfigID,
            modelIntent: call.args?["model_intent"]?.stringValue,
            parsedCommands: call.parsedCommands,
            hookRewritten: call.hookRewritten,
            startedAt: call.startedAt,
            endedAt: durable?.endedAt ?? live?.endedAt,
            providerExecuted: call.providerExecuted,
            foundPages: call.foundPages
        ))
    }

    for result in results where !seen.contains(result.id) {
        merged.append(MergedTool(
            id: result.id,
            name: result.name,
            result: result.result,
            isError: result.isError,
            isMedia: result.isMedia,
            status: result.isError ? .error : .completed,
            mcpServerConfigID: result.mcpServerConfigID,
            endedAt: result.endedAt
        ))
    }
    return merged
}

/// `messageParsing.ts:249-387`.
public func parseMessageContent(_ content: [ChatMessagePart]?) -> ParsedMessageContent {
    var parsed = ParsedMessageContent()
    guard let content, !content.isEmpty else { return parsed }

    for (index, part) in content.enumerated() {
        switch part {
        case .text(let text):
            parsed.markdown = appendText(parsed.markdown, text.text)
            parsed.blocks = appendResponseText(parsed.blocks, text.text, narration: text.narration ?? false)
                ?? parsed.blocks
        case .reasoning(let reasoning):
            parsed.reasoning = appendText(parsed.reasoning, reasoning.text)
            parsed.blocks = appendTextBlock(parsed.blocks, .thinking, reasoning.text) ?? parsed.blocks
        case .toolCall(let call):
            if isHiddenProviderExecuted(providerExecuted: call.providerExecuted, toolName: call.toolName) {
                parsed.blocks = markTextBeforeProviderTool(parsed.blocks) ?? parsed.blocks
                break
            }
            let id = nonEmpty(call.toolCallID) ?? "tool-call-\(index)"
            parsed.toolCalls.append(ParsedToolCall(
                id: id,
                name: nonEmpty(call.toolName) ?? "Tool",
                args: call.args,
                parsedCommands: call.parsedCommands,
                mcpServerConfigID: call.mcpServerConfigID,
                hookRewritten: call.hookRewritten,
                startedAt: call.createdAt,
                providerExecuted: call.providerExecuted
            ))
            parsed.blocks = ensureToolBlock(parsed.blocks, id)
        case .fileReference(let reference):
            parsed.blocks.append(.fileReference(reference))
        case .toolResult(let result):
            if isHiddenProviderExecuted(providerExecuted: result.providerExecuted, toolName: result.toolName) {
                break
            }
            let id = nonEmpty(result.toolCallID) ?? "tool-result-\(index)"
            let name = nonEmpty(result.toolName) ?? "Tool"
            parsed.toolResults.append(ParsedToolResult(
                id: id,
                name: name,
                result: result.result,
                isError: parseToolResultIsError(toolName: name, isError: result.isError, result: result.result),
                isMedia: result.isMedia,
                mcpServerConfigID: result.mcpServerConfigID,
                endedAt: result.createdAt
            ))
            parsed.blocks = ensureToolBlock(parsed.blocks, id)
        case .file(let file):
            if nonEmpty(file.data) != nil || nonEmpty(file.fileID) != nil {
                parsed.blocks.append(.file(file))
            }
        case .source(let source):
            // A tagged page whose call is not in this message falls through
            // to the source row instead of being dropped.
            if let callID = nonEmpty(source.toolCallID),
               let callIndex = parsed.toolCalls.firstIndex(where: { $0.id == callID }),
               !source.url.isEmpty {
                var pages = parsed.toolCalls[callIndex].foundPages ?? []
                if !pages.contains(where: { $0.url == source.url }) {
                    pages.append(SourceLink(url: source.url, title: source.title ?? ""))
                }
                parsed.toolCalls[callIndex].foundPages = pages
            } else if !source.url.isEmpty {
                let link = SourceLink(url: source.url, title: nonEmpty(source.title) ?? source.url)
                if !parsed.sources.contains(where: { $0.url == source.url }) {
                    parsed.sources.append(link)
                }
                if case .sources(let existing)? = parsed.blocks.last {
                    if !existing.contains(where: { $0.url == source.url }) {
                        parsed.blocks[parsed.blocks.count - 1] = .sources(existing + [link])
                    }
                } else {
                    parsed.blocks.append(.sources([link]))
                }
            }
        case .contextFile, .skill:
            // Metadata for the context indicator; not rendered in the timeline.
            break
        case .hookNotice(let notice):
            if !isBlank(notice.text) { parsed.hookNotices.append(notice.text) }
        case .workspaceFileReference(let reference):
            parsed.blocks.append(.workspaceFileReference(reference))
        case .skillInvocation(let invocation):
            parsed.blocks.append(.skillInvocation(invocation))
        case .unknown:
            break
        }
        parsed.partBlockIndices.append(parsed.blocks.count - 1)
    }
    return parsed
}

/// Parses every message and merges each call with its result, wherever in
/// the transcript the result is stored (`messageParsing.ts:429-500`).
func parseMessagesWithMergedTools(_ messages: [ChatMessage], options: MergeToolsOptions = .init(), nestedCalls: [ChatNestedCall] = []) -> [ParsedMessageEntry] {
    var entries = messages.map { ParsedMessageEntry(message: $0, parsed: parseMessageContent($0.content)) }

    var globalResults: [String: ParsedToolResult] = [:]
    for entry in entries {
        for result in entry.parsed.toolResults { globalResults[result.id] = result }
    }

    for index in entries.indices {
        let parsed = entries[index].parsed
        var resultIDs: [String] = []
        var resultByID: [String: ParsedToolResult] = [:]
        for result in parsed.toolResults {
            if resultByID.updateValue(result, forKey: result.id) == nil { resultIDs.append(result.id) }
        }
        for call in parsed.toolCalls where resultByID[call.id] == nil {
            if let global = globalResults[call.id] {
                resultByID[global.id] = global
                resultIDs.append(global.id)
            }
        }
        entries[index].parsed.tools = mergeTools(
            parsed.toolCalls,
            resultIDs.compactMap { resultByID[$0] },
            options: options
        )
    }

    // Annotate execute and process_output tools whose process a later
    // process_signal killed or terminated, and execute tools an interrupt
    // canceled.
    let signaled = processSignals(entries.lazy.flatMap(\.parsed.tools))
    for entryIndex in entries.indices {
        for toolIndex in entries[entryIndex].parsed.tools.indices {
            entries[entryIndex].parsed.tools[toolIndex].markStopped(by: signaled)
            if entries[entryIndex].parsed.tools[toolIndex].name == "bash" {
                entries[entryIndex].parsed.tools[toolIndex].messageID = entries[entryIndex].message.id
            }
        }
    }
    addNestedInputs(nestedCalls, to: &entries)
    return entries
}

/// The signal that stopped each process, by its ID.
func processSignals(_ tools: some Sequence<MergedTool>) -> [String: MergedTool.Signal] {
    var signals: [String: MergedTool.Signal] = [:]
    for tool in tools where tool.name == "process_signal" {
        guard let args = tool.args?.objectValue,
              let result = tool.result?.objectValue,
              isTruthy(result["success"])
        else { continue }
        let pid = args["process_id"]?.stringValue ?? ""
        if !pid.isEmpty, let signal = args["signal"]?.stringValue.flatMap(MergedTool.Signal.init(rawValue:)) {
            signals[pid] = signal
        }
    }
    return signals
}

extension MergedTool {
    var hasProcess: Bool { isShellCall || name == "process_output" }

    mutating func markStopped(by signals: [String: Signal]) {
        guard hasProcess else { return }
        let record = shellResult?.objectValue
        if isShellCall, record?["canceled"] == .bool(true) {
            killedBySignal = .kill
            return
        }
        let pid = nonEmpty(record?["background_process_id"]?.stringValue)
            ?? nonEmpty(record?["process_id"]?.stringValue)
            ?? nonEmpty(args?.objectValue?["process_id"]?.stringValue)
        if let pid, let signal = signals[pid] { killedBySignal = signal }
    }
}
