import CoderModels
import Foundation
import Synchronization

// Port of AP/components/ChatConversation/streamState.ts.

private let nextFallbackID = Atomic<Int>(0)

private func mintFallbackID(_ prefix: String, count: Int) -> String {
    let next = nextFallbackID.add(1, ordering: .relaxed).newValue
    return "\(prefix)-\(count + 1)-\(next)"
}

/// Folds one streamed part into the stream state. Returns `previous`
/// unchanged (which may be nil) when the part adds nothing, so a leading
/// whitespace-only delta does not create an empty state that would end the
/// "starting" phase early (`streamState.ts:24-293`).
func applyMessagePart(_ previous: StreamState?, _ part: ChatMessagePart) -> StreamState? {
    var state = previous ?? StreamState()

    switch part {
    case .text(let text):
        guard let blocks = appendResponseText(state.blocks, text.text, narration: text.narration ?? false)
        else { return previous }
        state.blocks = blocks
        return state

    case .reasoning(let reasoning):
        let blocks = appendTextBlock(state.blocks, .thinking, reasoning.text)
        if case .thinking = state.blocks.last {
            if let start = reasoning.createdAt, start.date < (state.thinkingStartedAt?.date ?? .distantFuture) {
                state.thinkingStartedAt = start
            }
            if let end = reasoning.completedAt, end.date > (state.thinkingEndedAt?.date ?? .distantPast) {
                state.thinkingEndedAt = end
            }
        } else {
            guard blocks != nil else { return previous }
            state.thinkingStartedAt = reasoning.createdAt
            state.thinkingEndedAt = reasoning.completedAt
        }
        state.startedAt = state.startedAt ?? reasoning.createdAt
        if let blocks { state.blocks = blocks }
        return state

    case .toolCall(let call):
        if isHiddenProviderExecuted(providerExecuted: call.providerExecuted, toolName: call.toolName) {
            let blocks = markTextBeforeProviderTool(state.blocks)
            let startedAt = state.startedAt ?? call.createdAt
            if blocks == nil && startedAt == state.startedAt { return previous }
            state.blocks = blocks ?? state.blocks
            state.startedAt = startedAt
            return state
        }
        let existingByName = state.toolCalls.values.first { $0.name == call.toolName }
        let toolCallID = nonEmpty(call.toolCallID)
            ?? existingByName.flatMap { isTruthy($0.args) ? nil : $0.id }
            ?? mintFallbackID("tool-call", count: state.toolCalls.count)
        let existing = state.toolCalls[toolCallID]
        let nextArgs = mergeStreamPayload(
            existingValue: existing?.args,
            existingRawText: existing?.argsRaw,
            value: call.args,
            delta: call.argsDelta.map(JSONValue.string)
        )
        let modelIntent = nextArgs.parsed?["model_intent"]?.stringValue ?? existing?.modelIntent

        state.startedAt = state.startedAt ?? call.createdAt
        state.blocks = ensureToolBlock(state.blocks, toolCallID)
        state.toolCalls[toolCallID] = StreamToolCall(
            id: toolCallID,
            name: nonEmpty(call.toolName) ?? nonEmpty(existing?.name) ?? "Tool",
            args: nextArgs.parsed,
            argsRaw: nextArgs.raw,
            parsedCommands: call.parsedCommands ?? existing?.parsedCommands,
            mcpServerConfigID: nonEmpty(call.mcpServerConfigID) ?? existing?.mcpServerConfigID,
            modelIntent: modelIntent,
            startedAt: call.createdAt ?? existing?.startedAt,
            providerExecuted: call.providerExecuted ?? existing?.providerExecuted,
            foundPages: existing?.foundPages
        )
        return state

    case .toolResult(let result):
        // Hidden provider-executed results render no card, but the call they
        // end is a step, so the state records it.
        if isHiddenProviderExecuted(providerExecuted: result.providerExecuted, toolName: result.toolName) {
            if state.providerToolRan == true { return state }
            state.providerToolRan = true
            return state
        }
        let existingByName = state.toolResults.values.first { $0.name == result.toolName }
        let existingCallByName = state.toolCalls.values.first { $0.name == result.toolName }
        let toolCallID = nonEmpty(result.toolCallID)
            ?? existingByName.flatMap { isTruthy($0.result) ? nil : $0.id }
            ?? existingCallByName.flatMap { state.toolResults[$0.id] == nil ? $0.id : nil }
            ?? mintFallbackID("tool-result", count: state.toolResults.count)
        let existing = state.toolResults[toolCallID]
        let isFinalResult = result.result != nil || result.isError == true
        let hasDelta = nonEmpty(result.resultDelta) != nil || nonEmpty(result.reasoningDelta) != nil

        state.startedAt = state.startedAt ?? result.createdAt
        state.blocks = ensureToolBlock(state.blocks, toolCallID)
        if result.resultReset == true {
            state.toolResults[toolCallID] = nil
            return state
        }
        if result.resultDelta == "" && !hasDelta && !isFinalResult {
            return state
        }

        let toolName = nonEmpty(result.toolName)
            ?? nonEmpty(existing?.name)
            ?? nonEmpty(state.toolCalls[toolCallID]?.name)
            ?? "Tool"
        let nextResult: (value: JSONValue?, rawText: String?)
        if toolName == ACPToolName.waitAgent, !isFinalResult, let delta = result.resultDelta {
            nextResult = mergeACPTranscriptDelta(existing?.result, pending: existing?.resultRaw, delta: delta)
        } else {
            let merged = mergeStreamPayload(
                existingValue: existing?.result,
                existingRawText: existing?.resultRaw,
                value: result.result,
                delta: result.resultDelta.map(JSONValue.string)
            )
            nextResult = (merged.parsed, merged.raw)
        }
        // Reasoning is transient, so the final result drops it.
        let nextReasoning: String? = isFinalResult
            ? nil
            : nonEmpty((existing?.reasoning ?? "") + (result.reasoningDelta ?? ""))
        let isStreaming = !isFinalResult && (existing?.isStreaming == true || hasDelta)
        let isError = existing?.isError == true
            || parseToolResultIsError(toolName: toolName, isError: result.isError, result: nextResult.value)

        state.toolResults[toolCallID] = StreamToolResult(
            id: toolCallID,
            name: toolName,
            result: nextResult.value,
            resultRaw: nextResult.rawText,
            reasoning: nextReasoning,
            isError: isError,
            isMedia: result.isMedia == true ? true : existing?.isMedia,
            isStreaming: isStreaming ? true : nil,
            mcpServerConfigID: nonEmpty(result.mcpServerConfigID) ?? existing?.mcpServerConfigID,
            endedAt: isFinalResult ? result.createdAt : nil
        )
        return state

    case .file(let file):
        guard nonEmpty(file.data) != nil || nonEmpty(file.fileID) != nil else { return previous }
        state.blocks.append(.file(file))
        return state

    case .source(let source):
        guard !source.url.isEmpty else { return previous }
        // A tagged page whose call has not streamed falls through to the
        // source row instead of being dropped.
        if let callID = nonEmpty(source.toolCallID), var call = state.toolCalls[callID] {
            var foundPages = call.foundPages ?? []
            if foundPages.contains(where: { $0.url == source.url }) { return previous }
            foundPages.append(SourceLink(url: source.url, title: source.title ?? ""))
            call.foundPages = foundPages
            state.toolCalls[callID] = call
            return state
        }
        let link = SourceLink(url: source.url, title: nonEmpty(source.title) ?? source.url)
        if state.sources.contains(where: { $0.url == source.url }) { return previous }
        state.sources.append(link)
        if case .sources(let existing)? = state.blocks.last {
            state.blocks[state.blocks.count - 1] = .sources(existing + [link])
        } else {
            state.blocks.append(.sources([link]))
        }
        return state

    // These parts only appear in durable messages, never in stream deltas.
    case .fileReference, .contextFile, .skill, .hookNotice, .workspaceFileReference, .skillInvocation:
        return previous

    case .unknown:
        return previous
    }
}

/// `streamState.ts:295-351`.
func buildStreamTools(_ state: StreamState?) -> [MergedTool] {
    guard let state else { return [] }
    var seen = Set<String>()
    var merged: [MergedTool] = []
    for call in state.toolCalls.values {
        seen.insert(call.id)
        let result = state.toolResults[call.id]
        var tool = MergedTool(
            id: call.id,
            name: call.name,
            args: call.args,
            result: result?.result,
            reasoning: result?.reasoning,
            isError: result?.isError ?? false,
            isMedia: result?.isMedia,
            status: result.map { toolResultStatus(isError: $0.isError, isStreaming: $0.isStreaming) } ?? .running,
            mcpServerConfigID: nonEmpty(call.mcpServerConfigID) ?? result?.mcpServerConfigID,
            modelIntent: call.modelIntent,
            parsedCommands: call.parsedCommands,
            startedAt: call.startedAt,
            endedAt: result?.endedAt,
            providerExecuted: call.providerExecuted,
            foundPages: call.foundPages
        )
        if call.name == "bash", result == nil, let raw = call.argsRaw {
            tool.hasPartialArgs = !raw.hasSuffix("}") || (try? JSONDecoder().decode(JSONValue.self, from: Data(raw.utf8))) == nil
        }
        merged.append(tool)
    }
    for result in state.toolResults.values where !seen.contains(result.id) {
        merged.append(MergedTool(
            id: result.id,
            name: result.name,
            result: result.result,
            reasoning: result.reasoning,
            isError: result.isError,
            isMedia: result.isMedia,
            status: toolResultStatus(isError: result.isError, isStreaming: result.isStreaming),
            mcpServerConfigID: result.mcpServerConfigID,
            endedAt: result.endedAt
        ))
    }
    return merged
}

/// Removes live tool output whose call is durable, because the durable
/// call's card renders that output instead. Returns nil when nothing remains
/// so no empty live row shows (`streamState.ts:353-399`).
func excludeDurableCallResults(_ state: StreamState, messages: some Sequence<ChatMessage>) -> StreamState? {
    guard state.blocks.contains(where: { $0.toolID != nil }) else { return state }
    return excludeDurableCallResults(state, durableCallIDs: durableToolCallIDs(messages))
}

/// The tool calls of `messages` that the server ran, not the provider.
func durableToolCallIDs(_ messages: some Sequence<ChatMessage>) -> Set<String> {
    var durableCallIDs = Set<String>()
    for message in messages {
        for case .toolCall(let call) in message.content ?? [] {
            if let id = nonEmpty(call.toolCallID), call.providerExecuted != true {
                durableCallIDs.insert(id)
            }
        }
    }
    return durableCallIDs
}

func excludeDurableCallResults(_ state: StreamState, durableCallIDs: Set<String>) -> StreamState? {
    guard state.blocks.contains(where: { $0.toolID != nil }) else { return state }
    let blocks = state.blocks.filter { block in
        guard let id = block.toolID else { return true }
        return !durableCallIDs.contains(id)
    }
    if blocks.count == state.blocks.count { return state }
    if blocks.isEmpty { return nil }
    var next = state
    next.blocks = blocks
    next.toolCalls = state.toolCalls.filter { !durableCallIDs.contains($0) }
    next.toolResults = state.toolResults.filter { !durableCallIDs.contains($0) }
    return next
}
