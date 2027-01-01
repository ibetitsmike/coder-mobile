import CoderModels
import DiffKit
import Foundation

// Shell, file and transcript-marker tools, and the generic card.

let coreToolPresenters: [String: ToolPresenter] = [
    "execute": presentExecute,
    "bash": presentExecute,
    "process_output": presentProcessOutput,
    "process_signal": presentProcessSignal,
    "read_file": presentReadFile,
    "write_file": presentWriteFile,
    "edit_files": presentEditFiles,
    "chat_summarized": presentChatSummarized,
    "chat_cleared": presentChatCleared,
]

/// `ExecuteTool.tsx:55-173`, and `ForkBashTool.tsx` for the server's `bash`.
@Sendable
func presentExecute(_ tool: MergedTool, _ context: ToolPresentationContext) -> ToolPresentation? {
    guard tool.isShellCall else { return presentGenericTool(tool, context: context) }
    let data = ExecuteRenderData(tool)
    let isRunning = tool.status == .running
    let display = tool.commandLabel
    var label = if data.isBackgrounded {
        L10n.format("tool.execute.background", display)
    } else if isRunning {
        L10n.format("tool.execute.running", display)
    } else {
        L10n.format("tool.execute.ran", display)
    }
    if !isRunning && tool.isError {
        label = L10n.format("tool.execute.failed", display)
    }
    let description = tool.shellDescription
    if !description.isEmpty {
        label = data.isBackgrounded ? L10n.format("tool.bash.background", description) : description
    }
    let duration = data.isBackgrounded ? "" : formatShellDuration(milliseconds: data.durationMilliseconds)
    let command = ToolBody.terminal(
        command: data.command,
        blocks: data.blocks,
        runningSince: isRunning && !data.isBackgrounded ? tool.startedAt : nil
    )
    var extras: [ToolBody] = []
    if let media = tool.shellMedia { extras = mediaSections((media.data, media.mimeType, ""), key: tool.id) }
    if !data.note.isEmpty { extras.append(.text(data.note, isError: false)) }
    let autoState: ToolCardState = !data.blocks.isEmpty || !extras.isEmpty || isRunning || data.isBackgrounded || tool.killedBySignal != nil
        ? .preview : .collapsed

    var trailing: ToolTrailing?
    if let signal = tool.stopSignal, !isRunning {
        trailing = .badge(signalLabel(signal), .neutral)
    } else if !isRunning, let code = tool.positiveExitCode {
        trailing = .badge(L10n.format("tool.exitCode", code), .error)
    }
    let errorText = data.errorText
    var card = ToolPresentation(
        icon: "apple.terminal",
        label: label,
        labelSuffix: duration.isEmpty ? nil : L10n.format("tool.execute.durationSuffix", duration),
        trailing: trailing,
        body: extras.isEmpty ? command : .stack([command] + extras),
        defaultState: context.shellDisplayMode.resolve(autoState),
        errorMessage: errorText.isEmpty ? L10n.string("tool.execute.errorFallback") : errorText,
        status: tool.status,
        isError: tool.isError,
        copy: ToolCopy(label: L10n.string("tool.execute.copyCommand"), text: data.command)
    )
    card.receiptTime = tool.duration(execute: data)
    return card
}

/// `ProcessOutputTool.tsx:36-156`, `Tool.tsx:272-305`.
@Sendable
func presentProcessOutput(_ tool: MergedTool, _ context: ToolPresentationContext) -> ToolPresentation? {
    let record = tool.result?.objectValue
    let output = trimmed(asString(record?["output"]))
    let command = trimmed(asString(record?["command"]))
    let code = tool.positiveExitCode
    let processRunning = record?["running"] == .bool(true) && tool.killedBySignal != .kill
    let isRunning = tool.status == .running || processRunning
    let isFailed = code != nil
    let label: String
    if command.isEmpty {
        label = L10n.string("tool.processOutput.generic")
    } else if isRunning {
        label = L10n.format("tool.processOutput.checking", command)
    } else if isFailed {
        label = L10n.format("tool.processOutput.failed", command)
    } else {
        label = L10n.format("tool.processOutput.checked", command)
    }
    var trailing: ToolTrailing?
    if let signal = tool.stopSignal, !isRunning {
        trailing = .badge(signalLabel(signal), .neutral)
    } else if isFailed, let code {
        trailing = .badge(L10n.format("tool.exitCode", code), .error)
    }
    let error = resultErrorText(tool.result)
    return ToolPresentation(
        icon: "waveform.path.ecg",
        label: label,
        trailing: trailing,
        body: output.isEmpty ? nil : .terminal(command: "", blocks: [.init(kind: .output, text: output)], runningSince: nil),
        defaultState: context.shellDisplayMode.resolve(output.isEmpty ? .collapsed : .preview),
        errorMessage: error.isEmpty ? L10n.string("tool.processOutput.errorFallback") : error,
        status: tool.status,
        isError: tool.isError,
        copy: output.isEmpty ? nil : ToolCopy(label: L10n.string("tool.processOutput.copyOutput"), text: output)
    )
}

/// `ToolLabel.tsx:12-48`, `Tool.tsx:1116-1126`.
@Sendable
func presentProcessSignal(_ tool: MergedTool, _ context: ToolPresentationContext) -> ToolPresentation? {
    let args = parseArgs(tool.args)
    let signal = asString(args?["signal"])
    let processID = asString(args?["process_id"])
    let shortID = String(processID.prefix(8))
    let isKill = signal == "kill"
    let isTerminate = signal == "terminate"
    let label: String
    let succeeded = tool.result?["success"] == .bool(true)
    if tool.result == nil || tool.result == .null {
        label = L10n.string(isKill ? "tool.processSignal.killing" : isTerminate ? "tool.processSignal.terminating" : "tool.processSignal.sending")
    } else if succeeded {
        label = L10n.format(isKill ? "tool.processSignal.killed" : "tool.processSignal.terminated", shortID).trimmingCharacters(in: .whitespaces)
    } else {
        let key = isKill ? "tool.processSignal.failedKill" : isTerminate ? "tool.processSignal.failedTerminate" : "tool.processSignal.failedSignal"
        label = L10n.format(key, shortID).trimmingCharacters(in: .whitespaces)
    }
    // A result with success false is promoted to an error.
    let isError = tool.isError || (tool.result?.objectValue != nil && !succeeded)
    return genericCard(tool, label: label, isError: isError)
}

/// `ReadFileTool.tsx:40-108`.
@Sendable
func presentReadFile(_ tool: MergedTool, _ context: ToolPresentationContext) -> ToolPresentation? {
    let path = trimmed(asString(parseArgs(tool.args)?["path"]))
    let displayPath = path.isEmpty ? "file" : path
    let content = trimmed(asString(tool.result?.objectValue?["content"]))
    let name = pathBasename(displayPath)
    let error = resultErrorText(tool.result)
    let errorMessage = error.isEmpty ? L10n.string("tool.readFile.errorFallback") : error
    let body: ToolBody?
    if tool.isError {
        body = .text(errorMessage, isError: true)
    } else {
        body = content.isEmpty ? nil : .file(path: displayPath, content: content)
    }
    return ToolPresentation(
        icon: "doc.text",
        label: L10n.format(tool.status == .running ? "tool.readFile.reading" : "tool.readFile.read", name),
        body: body,
        errorMessage: errorMessage,
        status: tool.status,
        isError: tool.isError
    )
}

/// Consecutive `read_file` calls as one card (`ReadFilesTool.tsx:23-89`).
func presentReadFileGroup(_ tools: [MergedTool]) -> ToolPresentation? {
    let items = tools.compactMap { tool in
        presentReadFile(tool, ToolPresentationContext()).map { item in
            var item = item
            item.hookRewritten = tool.hookRewritten == true
            return item
        }
    }
    guard !items.isEmpty else { return nil }
    let isRunning = tools.contains { $0.status == .running }
    let isError = tools.contains(where: \.isError)
    let firstError = tools.lazy.map { resultErrorText($0.result) }.first { !$0.isEmpty }
    var group = ToolPresentation(
        icon: "doc.text",
        label: L10n.format(isRunning ? "tool.readFiles.reading" : "tool.readFiles.read", tools.count),
        body: .cards(items),
        errorMessage: firstError ?? L10n.string("tool.readFiles.errorFallback"),
        status: isRunning ? .running : isError ? .error : .completed,
        isError: isError
    )
    group.hookRewritten = tools.contains { $0.hookRewritten == true }
    return group
}

/// `WriteFileTool.tsx:21-90`, `Tool.tsx:368-390`.
@Sendable
func presentWriteFile(_ tool: MergedTool, _ context: ToolPresentationContext) -> ToolPresentation? {
    let args = parseArgs(tool.args)
    let path = trimmed(asString(args?["path"]))
    let content = asString(args?["content"])
    let name = pathBasename(path)
    let label: String
    if tool.status == .running {
        label = L10n.format("tool.writeFile.writing", name)
    } else if tool.isError {
        label = L10n.format("tool.writeFile.failed", name)
    } else {
        label = L10n.format("tool.writeFile.wrote", name)
    }
    let diff = path.isEmpty || content.isEmpty ? nil : buildWriteFileDiff(path: path, content: content)
    let error = resultErrorText(tool.result)
    let body: ToolBody?
    var trailing: ToolTrailing?
    if tool.isError {
        body = error.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : .text(trimmed(error), isError: true)
    } else if let diff {
        body = .diffs([ToolFileDiff(path: path, diff: diff)])
        trailing = .diffStat(additions: diff.additions, deletions: diff.deletions)
    } else {
        body = nil
    }
    return ToolPresentation(
        icon: "pencil.line",
        label: label,
        trailing: trailing,
        body: body,
        defaultState: context.codeDiffDisplayMode.resolve(.collapsed),
        errorMessage: error.isEmpty ? L10n.string("tool.writeFile.errorFallback") : error,
        status: tool.status,
        isError: tool.isError
    )
}

struct EditFilesEntry: Hashable {
    var path: String
    var edits: [EditPair]

    struct EditPair: Hashable {
        var search: String
        var replace: String
    }
}

/// `parseEditFilesArgs` and `normalizeEdit` (`tools/utils.ts:42-61`, `542-555`).
func parseEditFilesArgs(_ args: JSONValue?) -> [EditFilesEntry] {
    guard let files = parseArgs(args)?["files"]?.arrayValue else { return [] }
    return files.compactMap { file in
        guard let record = file.objectValue,
              case .string(let path)? = record["path"], !path.isEmpty,
              let edits = record["edits"]?.arrayValue
        else { return nil }
        let pairs: [EditFilesEntry.EditPair] = edits.compactMap { edit in
            guard let raw = edit.objectValue else { return nil }
            let search = raw["old_text"]?.stringValue ?? raw["search"]?.stringValue
            let replace = raw["new_text"]?.stringValue ?? raw["replace"]?.stringValue
            guard let search, !search.isEmpty, let replace else { return nil }
            return EditFilesEntry.EditPair(search: search, replace: replace)
        }
        return EditFilesEntry(path: path, edits: pairs)
    }
}

/// `parseServerEditResults` (`tools/utils.ts:637-654`): nil when the
/// result has no per-file array.
func parseServerEditResults(_ result: JSONValue?) -> [(path: String, diff: String)]? {
    guard let raw = result?.objectValue?["files"], raw != .null, let entries = raw.arrayValue else { return nil }
    return entries.compactMap { entry in
        guard let record = entry.objectValue else { return nil }
        let path = trimmed(asString(record["path"]))
        guard !path.isEmpty else { return nil }
        return (path, asString(record["diff"]))
    }
}

/// `EditFilesTool.tsx:22-99`, `Tool.tsx:392-423`.
@Sendable
func presentEditFiles(_ tool: MergedTool, _ context: ToolPresentationContext) -> ToolPresentation? {
    let files = parseEditFilesArgs(tool.args)
    let isRunning = tool.status == .running
    let subject: String
    switch files.count {
    case 0: subject = L10n.string("tool.editFiles.files")
    case 1: subject = pathBasename(files[0].path)
    default: subject = L10n.format("tool.editFiles.count", files.count)
    }
    let label: String
    if isRunning {
        label = L10n.format("tool.editFiles.editing", subject)
    } else if tool.isError {
        label = L10n.format("tool.editFiles.failed", subject)
    } else {
        label = L10n.format("tool.editFiles.edited", subject)
    }
    let error = resultErrorText(tool.result)
    let serverResults = parseServerEditResults(tool.result)
    var budget = editDiffBudget
    let diffs: [ToolFileDiff] = tool.isError ? [] : files.map { file in
        if let entry = serverResults?.first(where: { $0.path == file.path }), !entry.diff.isEmpty {
            return ToolFileDiff(path: file.path, diff: parseUnifiedDiff(entry.diff).first)
        }
        return ToolFileDiff(path: file.path, diff: buildEditDiff(path: file.path, edits: file.edits.map { ($0.search, $0.replace) }, budget: &budget))
    }
    let shown = diffs.filter { $0.diff != nil }
    var trailing: ToolTrailing?
    let body: ToolBody?
    if tool.isError {
        let detail = trimmed(error)
        body = detail.isEmpty ? nil : .text(detail, isError: true)
    } else if !shown.isEmpty {
        body = .diffs(shown)
        let additions = shown.reduce(0) { $0 + ($1.diff?.additions ?? 0) }
        let deletions = shown.reduce(0) { $0 + ($1.diff?.deletions ?? 0) }
        trailing = .diffStat(additions: additions, deletions: deletions)
    } else {
        body = nil
    }
    return ToolPresentation(
        icon: "pencil.line",
        label: label,
        trailing: trailing,
        body: body,
        defaultState: context.codeDiffDisplayMode.resolve(.preview),
        errorMessage: error.isEmpty ? L10n.string("tool.editFiles.errorFallback") : error,
        status: tool.status,
        isError: tool.isError
    )
}

/// `ChatSummarizedTool.tsx:19-52`, `Tool.tsx:662-688`.
@Sendable
func presentChatSummarized(_ tool: MergedTool, _ context: ToolPresentationContext) -> ToolPresentation? {
    let record = tool.result?.objectValue
    let summary = asString(record?["summary"]).isEmpty ? (tool.result?.stringValue ?? "") : asString(record?["summary"])
    let source = asString(record?["source"]).isEmpty ? asString(parseArgs(tool.args)?["source"]) : asString(record?["source"])
    let label: String
    if tool.status == .running {
        label = L10n.string("tool.chatSummarized.running")
    } else {
        label = L10n.string(source == "manual" ? "tool.chatSummarized.manual" : "tool.chatSummarized.done")
    }
    let error = resultErrorText(tool.result)
    return ToolPresentation(
        icon: "arrow.down.right.and.arrow.up.left",
        label: label,
        body: trimmed(summary).isEmpty ? nil : .markdown(summary),
        errorMessage: error.isEmpty ? L10n.string("tool.chatSummarized.errorFallback") : error,
        status: tool.status,
        isError: tool.isError
    )
}

/// `ChatClearedTool.tsx:5-19`.
@Sendable
func presentChatCleared(_ tool: MergedTool, _ context: ToolPresentationContext) -> ToolPresentation? {
    let error = resultErrorText(tool.result)
    return ToolPresentation(
        icon: "eraser",
        label: L10n.string("tool.chatCleared.label"),
        errorMessage: error.isEmpty ? L10n.string("tool.chatCleared.errorFallback") : error,
        status: tool.status,
        isError: tool.isError
    )
}

// MARK: Generic card

/// `GenericToolRenderer` (`Tool.tsx:960-1048`).
func presentGenericTool(_ tool: MergedTool, context: ToolPresentationContext) -> ToolPresentation {
    let intent = formatModelIntentLabel(tool.modelIntent)
    let label: String
    switch tool.name {
    case "process_list":
        label = intent.isEmpty ? L10n.string("tool.processList.label") : intent
    case "attach_file":
        if intent.isEmpty {
            let args = parseArgs(tool.args)
            let resultName = asString(tool.result?.objectValue?["name"])
            let argName = asString(args?["name"])
            let argPath = asString(args?["path"])
            let name = [resultName, argName, argPath.isEmpty ? "" : pathBasename(argPath)].first { !$0.isEmpty } ?? "file"
            label = L10n.format("tool.attachFile.label", name)
        } else {
            label = intent
        }
    default:
        if !intent.isEmpty {
            label = intent
        } else if nonEmpty(tool.mcpServerConfigID) != nil, let separator = tool.name.range(of: "__") {
            label = humanizeMCPToolName(slug: String(tool.name[..<separator.lowerBound]), tool.name)
        } else {
            label = HiddenCharacters.shown(tool.name, isFile: false)
        }
    }
    return genericCard(tool, label: label, isError: tool.isError)
}

func genericCard(_ tool: MergedTool, label: String, isError: Bool) -> ToolPresentation {
    let input = formatToolInput(tool.args)
    let media = tool.isMedia == true ? parseMediaToolResult(tool.result) : nil
    // Media payloads are base64 blobs; keep them out of the text formatter.
    let output = media == nil ? formatResultOutput(tool.result) : nil
    let error = resultErrorText(tool.result)
    var sections: [ToolBody] = []
    if input != nil || output != nil { sections.append(.inputOutput(input: input, output: output)) }
    if let media { sections.append(contentsOf: mediaSections(media, key: tool.id)) }
    let body: ToolBody? = sections.count > 1 ? .stack(sections) : sections.first
    return ToolPresentation(
        icon: toolIconNames[tool.name] ?? "wrench",
        label: label,
        body: body,
        errorMessage: error.isEmpty ? L10n.format("tool.generic.failed", humanizeMCPToolName(slug: "", tool.name)) : error,
        status: tool.status,
        isError: isError
    )
}

/// `parseMediaToolResult` (`tools/utils.ts:262-276`): a result the server
/// flagged with `is_media` that has string `data` and `mime_type`.
func parseMediaToolResult(_ result: JSONValue?) -> (data: String, mimeType: String, text: String)? {
    guard let record = result?.objectValue,
          case .string(let data)? = record["data"],
          case .string(let rawType)? = record["mime_type"]
    else { return nil }
    let mimeType = String(rawType.split(separator: ";", omittingEmptySubsequences: false).first ?? "")
        .trimmingCharacters(in: .whitespaces).lowercased()
    return (data, mimeType, asString(record["text"]))
}

/// `ToolResultMedia` (`tools/ToolResultMedia.tsx`): the image, or a note
/// that the type cannot be shown, then the result's text.
private func mediaSections(_ media: (data: String, mimeType: String, text: String), key: String) -> [ToolBody] {
    var sections: [ToolBody] = []
    if media.mimeType.hasPrefix("image/"), let image = toolImage(
        base64: media.data, mediaType: media.mimeType, label: L10n.string("tool.media.imageLabel"),
        fileName: attachmentDownloadName(mediaType: media.mimeType, name: L10n.string("tool.media.fileName")), key: key
    ) {
        sections.append(.image(image))
    } else if !media.mimeType.hasPrefix("image/") {
        sections.append(.text(L10n.format("tool.media.notPreviewable", media.mimeType), isError: false))
    }
    if !media.text.isEmpty { sections.append(.text(media.text, isError: false)) }
    return sections
}

/// `humanizeMCPToolName` (`tools/utils.ts:668-682`): "linear__list_issues"
/// with slug "linear" becomes "List issues". The server chose the name, so its
/// hidden characters show.
func humanizeMCPToolName(slug: String, _ name: String) -> String {
    let prefix = "\(slug)__"
    let raw = name.hasPrefix(prefix) ? String(name.dropFirst(prefix.count)) : name
    let words = HiddenCharacters.shown(raw, isFile: false).replacingOccurrences(of: "_+", with: " ", options: .regularExpression)
        .trimmingCharacters(in: .whitespaces)
    guard let first = words.first else { return HiddenCharacters.shown(name, isFile: false) }
    return first.uppercased() + words.dropFirst()
}

/// `toolIcons` (`tools/ToolIcon.tsx`), as SF Symbols (docs/09).
let toolIconNames: [String: String] = [
    "execute": "apple.terminal",
    "bash": "apple.terminal",
    "process_output": "waveform.path.ecg",
    "process_list": "apple.terminal",
    "process_signal": "apple.terminal",
    "read_file": "doc.text",
    "read_skill": "doc.text",
    "read_skill_file": "doc.text",
    "write_file": "pencil.line",
    "edit_files": "pencil.line",
    "list_templates": "square.grid.2x2",
    "read_template": "square.grid.2x2",
    "create_workspace": "server.rack",
    "request_workspace": "server.rack",
    "start_workspace": "power",
    "stop_workspace": "poweroff",
    "chat_cleared": "eraser",
    "chat_summarized": "arrow.down.right.and.arrow.up.left",
    "list_agents": "person.crop.circle.badge",
    "list_subagent_models": "cpu",
    "propose_plan": "doc.text",
    "ask_user_question": "questionmark.bubble",
    "advisor": "safari",
    "computer": "display",
    "find_tools": "magnifyingglass",
    "web_search": "globe",
    "open_preview": "network",
]

/// `formatToolInput` (`tools/utils.ts:205-258`).
func formatToolInput(_ args: JSONValue?) -> String? {
    var input = args
    if let record = args?.objectValue, record["model_intent"]?.stringValue != nil {
        if let properties = record["properties"] {
            input = properties
        } else {
            input = .object(record.filter { $0.key != "model_intent" })
        }
    }
    guard let input, input != .null else { return nil }
    if case .string(let text) = input {
        let value = trimmed(text)
        guard !value.isEmpty else { return nil }
        if let data = value.data(using: .utf8), let parsed = try? WireJSON.decoder.decode(JSONValue.self, from: data) {
            return formatToolInput(parsed)
        }
        return value
    }
    switch input {
    case .array(let items) where items.isEmpty: return nil
    case .object(let record) where record.isEmpty: return nil
    case .array, .object: return prettyJSON(input)
    default: return javaScriptString(input)
    }
}

/// `formatResultOutput` (`tools/utils.ts:278-300`).
func formatResultOutput(_ result: JSONValue?) -> String? {
    guard let result, result != .null else { return nil }
    if case .string(let text) = result {
        let value = trimmed(text)
        return value.isEmpty ? nil : value
    }
    if let record = result.objectValue {
        let output = trimmed(asString(record["output"]))
        if !output.isEmpty { return output }
        let content = trimmed(asString(record["content"]))
        if !content.isEmpty { return content }
    }
    switch result {
    case .array, .object: return prettyJSON(result)
    default: return javaScriptString(result)
    }
}

/// `String(value)` for a primitive.
private func javaScriptString(_ value: JSONValue) -> String {
    switch value {
    case .string(let text): text
    default: prettyJSON(value)
    }
}

/// `signalTooltipLabel` (`tools/utils.ts:691-692`).
func signalLabel(_ signal: MergedTool.Signal) -> String {
    L10n.string(signal == .kill ? "tool.signal.kill" : "tool.signal.terminate")
}
