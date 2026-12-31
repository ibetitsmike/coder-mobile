import CoderModels
import Foundation

// Sub-agent and ACP agent cards (`SubagentTool.tsx`, `ACPTool.tsx`).

let agentToolPresenters: [String: ToolPresenter] = [
    ACPToolName.spawnAgent: presentACPTool,
    ACPToolName.waitAgent: presentACPTool,
    ACPToolName.messageAgent: presentACPTool,
    ACPToolName.interruptAgent: presentACPTool,
]

/// `SubagentRenderer` (`tools/Tool.tsx:454-538`).
@Sendable
func presentSubagentTool(_ tool: MergedTool, _ context: ToolPresentationContext) -> ToolPresentation? {
    let chatID = subagentChatID(args: tool.args, result: tool.result)
    guard let descriptor = subagentDescriptor(
        name: tool.name,
        args: tool.args,
        result: tool.result,
        inferredVariant: chatID.isEmpty ? nil : context.subagentVariants[chatID]
    ) else { return nil }

    let record = tool.result?.objectValue
    let args = parseArgs(tool.args)
    let prompt = trimmed(asString(args?["prompt"]))
    let message = trimmed(asString(args?["message"]))
    // The report belongs to the child chat, so it shows only when known.
    let report = asString(record?["report"])
    let hasPrompt = !prompt.isEmpty
    let hasMessage = !message.isEmpty
    let hasReport = !chatID.isEmpty && !trimmed(report).isEmpty

    let resultStatus = nonEmpty(asString(record?["status"])) ?? asString(record?["subagent_status"])
    let overrideStatus = chatID.isEmpty ? "" : context.subagentStatusOverrides[chatID]?.rawValue ?? ""
    let subagentStatus = overrideStatus.isEmpty ? resultStatus : overrideStatus

    // Title: the provided title, else the title recorded for the child chat,
    // else the variant fallback with a capital first letter.
    var title = descriptor.fallbackTitle
    if let first = title.first {
        title = String(first.uppercased()) + title.dropFirst()
    }
    if !chatID.isEmpty, let mapped = context.subagentTitles[chatID], !mapped.isEmpty {
        title = mapped
    }
    let provided = providedSubagentTitle(args: tool.args, result: tool.result)
    if !provided.isEmpty {
        title = provided
    }

    let fallbackStatus: ToolStatus = tool.isError ? .error : tool.status
    let subagentToolStatus = mapSubagentStatusToToolStatus(subagentStatus, fallbackStatus)
    let subagentStatusIsError = subagentToolStatus == .error

    // A timed-out wait returns timed_out: true (not an error) or an error
    // string containing "timed out".
    let isTimeout: Bool
    if record?["timed_out"] == .bool(true) {
        isTimeout = true
    } else if subagentStatusIsError {
        let resultText = tool.result?.stringValue?.lowercased() ?? ""
        let errorText = asString(record?["error"]).lowercased()
        isTimeout = resultText.contains("timed out") || errorText.contains("timed out")
    } else {
        isTimeout = false
    }

    var label: String
    if descriptor.variant == .computerUse, descriptor.action == .wait, !isTimeout, tool.status == .completed {
        label = L10n.format("tool.subagent.usedComputer", title)
    } else {
        let phase: String
        switch subagentToolStatus {
        case .completed: phase = isTimeout ? "timeout" : "completed"
        case .error: phase = isTimeout ? "timeout" : "error"
        case .running: phase = "running"
        }
        label = L10n.format("tool.subagent.\(descriptor.action.rawValue).\(phase)", title)
    }
    // `SubagentTool.tsx:86-104, 170-182`: nothing until the model resolves.
    if descriptor.action == .spawn, let modelID = descriptor.modelID {
        let display = resolveSpawnModelDisplay(
            models: context.spawnModels[modelID].map { [$0] },
            modelID: modelID,
            reasoningEffort: descriptor.reasoningEffort
        )
        if let modelLabel = display.modelLabel {
            let details = [modelLabel, display.effortLabel.map {
                L10n.format("tool.subagent.effortThinking", $0)
            }].compactMap { $0 }.joined(separator: ", ")
            label += L10n.format("tool.subagent.modelSuffix", details)
        }
    }

    // The status icon: a clock while timing out, an error cross when the
    // call fails, otherwise the variant's agent icon (`SubagentTool.tsx:109-125`).
    let subagentCompleted = isSubagentSuccessStatus(subagentStatus)
    let icon: String
    if isTimeout && !subagentCompleted {
        icon = "clock"
    } else if subagentStatusIsError {
        icon = "xmark.circle"
    } else {
        icon = descriptor.variant.usesMonitorIcon ? "display" : "person.crop.circle.badge"
    }

    var sections: [ToolBody] = []
    if hasPrompt { sections.append(.markdown(prompt)) }
    if hasMessage { sections.append(.markdown(message)) }
    if hasReport { sections.append(.markdown(trimmed(report))) }

    let recordingFileID = asString(record?["recording_file_id"])
    let thumbnailFileID = asString(record?["thumbnail_file_id"])
    let recording = recordingFileID.isEmpty || subagentToolStatus != .completed
        ? nil
        : ToolRecording(fileID: recordingFileID, thumbnailFileID: nonEmpty(thumbnailFileID))

    return ToolPresentation(
        icon: icon,
        label: label,
        trailing: nil,
        body: sections.isEmpty ? nil : .stack(sections),
        defaultState: .collapsed,
        // SubagentTool passes no errorMessage, so the shared tooltip
        // default applies (`ToolCall.tsx:296`).
        errorMessage: L10n.string("tool.callFailed"),
        status: subagentToolStatus,
        isError: subagentStatusIsError,
        link: safeAgentChatID(chatID).map { .chat(id: $0) },
        recording: recording
    )
}

/// The chat ID `safeBuildAgentChatPath` links to (`utils/navigation.ts:1-38`):
/// the whole trimmed ID when every character is URL-safe, else the safe
/// prefix before a `?` or whitespace, else nil.
func safeAgentChatID(_ chatID: String) -> String? {
    let id = trimmed(chatID)
    let prefix = id.prefix { $0.isASCII && ($0.isLetter || $0.isNumber || "._~-".contains($0)) }
    guard !prefix.isEmpty else { return nil }
    if prefix.endIndex == id.endIndex { return id }
    let next = id[prefix.endIndex]
    return next == "?" || next.isWhitespace ? String(prefix) : nil
}

/// `ACPTool` (`tools/ACPTool.tsx`).
@Sendable
func presentACPTool(_ tool: MergedTool, _ context: ToolPresentationContext) -> ToolPresentation? {
    let input = parseArgs(tool.args)
    let output = parseArgs(tool.result)
    // `ACPTool.tsx:81-89`: the session's labels come from earlier calls.
    let descriptor = ACPSessionKey(args: tool.args, result: tool.result).flatMap { context.acpSessions[$0] }
    let harnessID = acpHarnessID(input: input, output: output)
    let displayName = nonEmpty(asString(output?["harness_display_name"])) ?? descriptor?.displayName ?? ""
    let agentName = nonEmpty(displayName) ?? nonEmpty(harnessID) ?? L10n.string("tool.acp.fallbackAgent")
    let prompt = nonEmpty(asString(input?["prompt"])) ?? nonEmpty(asString(input?["message"])) ?? ""
    let title = nonEmpty(descriptor?.prompt) ?? nonEmpty(asString(input?["prompt"])) ?? L10n.string("tool.acp.fallbackAgent")
    let running = tool.status == .running
    let label = L10n.format(
        "tool.acp.\(acpActionName(tool.name)).\(running ? "running" : "completed")",
        agentName,
        title
    )

    // `getErrorMessage(parseArgs(rawError) ?? rawError)` (`ACPTool.tsx:91-92`).
    let error: String
    if let rawError = output?["error"], rawError != .null, rawError != .bool(false) {
        if let record = rawError.objectValue {
            error = asString(record["message"])
        } else {
            error = asString(rawError)
        }
    } else if tool.isError {
        error = tool.result?.stringValue ?? resultErrorText(tool.result)
    } else {
        error = ""
    }

    let waiting = tool.name == ACPToolName.waitAgent
    var sections: [ToolBody] = []
    if waiting {
        // A transcript shows one level, or a transcript inside another multiplies
        // with each level.
        let blocks = context.isInsideTranscript ? [] : parseACPTranscript(output?["messages"])
        // Answers and the preview smooth while the call runs, thinking only
        // while it is the last block (`ACPTool.tsx:158-184`).
        for (index, block) in blocks.enumerated() {
            switch block {
            case .tool(let nested):
                var nestedContext = context
                nestedContext.isInsideTranscript = true
                if let card = presentTool(nested, context: nestedContext) {
                    sections.append(.cards([card]))
                }
            case .response(let text):
                sections.append(running ? .streamingMarkdown(text) : .markdown(text))
            case .thinking(let text):
                sections.append(running && index == blocks.count - 1 ? .streamingMarkdown(text) : .markdown(text))
            }
        }
        if sections.isEmpty {
            // No transcript yet: the flat output or an empty state.
            let preview = nonEmpty(asString(output?["output"])) ?? nonEmpty(asString(output?["response"]))
            if let preview {
                sections.append(running ? .streamingMarkdown(preview) : .markdown(preview))
            } else {
                sections.append(.text(
                    L10n.string(running ? "tool.acp.waitingActivity" : "tool.acp.noActivity"),
                    isError: false
                ))
            }
        }
        if output?["timed_out"] == .bool(true) {
            sections.append(.text(L10n.string("tool.acp.waitTimedOut"), isError: false))
        }
        if tool.status == .completed {
            sections.append(.text(L10n.string("tool.acp.transcriptNote"), isError: false))
        }
    } else if !prompt.isEmpty {
        sections.append(.markdown(prompt))
    }
    if !error.isEmpty {
        sections.append(.text(error, isError: true))
    }

    var presentation = ToolPresentation(
        icon: "person.crop.circle.badge",
        label: label,
        trailing: nil,
        body: sections.isEmpty ? nil : sections.count == 1 ? sections[0] : .stack(sections),
        defaultState: .expanded,
        errorMessage: error.isEmpty ? L10n.string("tool.callFailed") : error,
        status: tool.status,
        isError: tool.isError || !error.isEmpty
    )
    presentation.harnessIcon = acpHarnessIcon(harnessID: harnessID, displayName: displayName)
    return presentation
}

private func acpActionName(_ name: String) -> String {
    switch name {
    case ACPToolName.spawnAgent: "spawn"
    case ACPToolName.waitAgent: "wait"
    case ACPToolName.messageAgent: "message"
    default: "interrupt"
    }
}

// MARK: Sub-agent status helpers (`tools/utils.ts:110-165`)

private func normalizeStatus(_ status: String) -> String {
    status.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
}

private func isSubagentSuccessStatus(_ status: String) -> Bool {
    switch normalizeStatus(status) {
    case "completed", "reported": true
    default: false
    }
}

private func isSubagentRunningStatus(_ status: String) -> Bool {
    switch normalizeStatus(status) {
    case "pending", "running", "awaiting": true
    default: false
    }
}

private func mapSubagentStatusToToolStatus(_ subagentStatus: String, _ fallback: ToolStatus) -> ToolStatus {
    // A failed call stays failed even if its child keeps running or later succeeds.
    if fallback == .error { return .error }
    let normalized = normalizeStatus(subagentStatus)
    if normalized.isEmpty { return fallback }
    if isSubagentSuccessStatus(normalized) { return .completed }
    if isSubagentRunningStatus(normalized) {
        // If the tool call itself has already completed, do not override to
        // running: the call is done even if the child keeps working.
        return fallback == .completed ? .completed : .running
    }
    switch normalized {
    case "waiting", "terminated", "paused": return .completed
    case "error": return .error
    default: return fallback
    }
}

// MARK: ACP transcript blocks (`tools/acpTranscript.ts:96-146`)

private enum ACPTranscriptBlock: Hashable, Sendable {
    case response(String)
    case thinking(String)
    case tool(MergedTool)
}

private func isACPTranscriptPart(_ value: JSONValue?) -> Bool {
    guard let part = value?.objectValue else { return false }
    switch part["type"]?.stringValue {
    case "text", "reasoning":
        return part["text"]?.stringValue != nil
    case "tool-call", "tool-result":
        guard part["tool_call_id"]?.stringValue != nil else { return false }
        if let name = part["tool_name"] { return name.stringValue != nil }
        return true
    default:
        return false
    }
}

private func acpTranscriptMessages(_ value: JSONValue?) -> [JSONValue] {
    guard let items = value?.arrayValue else { return [] }
    return items.compactMap { item in
        guard let message = item.objectValue,
              message["role"] == .string("assistant") || message["role"] == .string("tool"),
              let content = message["content"]?.arrayValue
        else { return nil }
        return .object(["role": message["role"]!, "content": .array(content.filter { isACPTranscriptPart($0) })])
    }
}

/// `parseACPTranscript`: the user-visible transcript as activity blocks.
private func parseACPTranscript(_ messages: JSONValue?) -> [ACPTranscriptBlock] {
    let parts = acpTranscriptMessages(messages).flatMap {
        $0.objectValue?["content"]?.arrayValue ?? []
    }
    var results: [String: JSONValue] = [:]
    for part in parts {
        if part.objectValue?["type"]?.stringValue == "tool-result",
           let id = part.objectValue?["tool_call_id"]?.stringValue {
            results[id] = part
        }
    }
    var blocks: [ACPTranscriptBlock] = []
    for part in parts {
        let record = part.objectValue
        switch record?["type"]?.stringValue {
        case "text":
            let text = asString(record?["text"])
            if !text.isEmpty { blocks.append(.response(text)) }
        case "reasoning":
            let text = asString(record?["text"])
            if !text.isEmpty { blocks.append(.thinking(text)) }
        case "tool-call":
            let id = asString(record?["tool_call_id"])
            let resultPart = results[id]
            let result = parseArgs(resultPart?["result"])
            let failed = resultPart?["is_error"] == .bool(true)
                || asString(result?["status"]) == "failed"
            let content = result?["content"]?.arrayValue.map { items in
                items.compactMap { item -> String? in
                    guard let inner = item.objectValue?["content"]?.objectValue,
                          inner["type"]?.stringValue == "text"
                    else { return nil }
                    return asString(inner["text"])
                }.joined(separator: "\n\n")
            } ?? ""
            let nestedResult: JSONValue? = content.isEmpty
                ? (result?["output"] ?? resultPart?["result"])
                : .string(content)
            blocks.append(.tool(MergedTool(
                id: id,
                name: nonEmpty(asString(record?["tool_name"])) ?? "Tool",
                args: record?["args"],
                result: nestedResult,
                isError: failed,
                status: failed
                    ? .error
                    : asString(result?["status"]) == "completed" ? .completed : .running
            )))
        default:
            break
        }
    }
    return blocks
}
