import CoderModels
import Foundation

// Workspace, template, skill and tool-search cards.

let workspaceToolPresenters: [String: ToolPresenter] = [
    "create_workspace": presentCreateWorkspace,
    "request_workspace": presentRequestWorkspace,
    "start_workspace": presentStartWorkspace,
    "stop_workspace": presentStopWorkspace,
    "list_templates": presentListTemplates,
    "list_agents": presentListAgents,
    "list_subagent_models": presentListSubagentModels,
    "read_template": presentReadTemplate,
    "read_skill": presentReadSkill,
    "read_skill_file": presentReadSkillFile,
    "find_tools": presentFindTools,
    "open_preview": presentOpenPreview,
]

/// `Boolean(rec?.error)` in the workspace renderers: a present error field
/// promotes the call to an error unless it is null, empty, false or zero.
private func hasErrorInResult(_ record: [String: JSONValue]?) -> Bool {
    guard let value = record?["error"] else { return false }
    switch value {
    case .null, .bool(false), .number(0): return false
    case .string(let text): return !text.isEmpty
    default: return true
    }
}

/// `getWorkspaceQuotaTitle` (`Tool.tsx:202-209`).
private func workspaceQuotaTitle(_ record: [String: JSONValue]?) -> String? {
    guard asString(record?["error_code"]) == "INSUFFICIENT_QUOTA" else { return nil }
    let title = trimmed(asString(record?["title"]))
    return title.isEmpty ? L10n.string("tool.createWorkspace.quotaReached") : title
}

/// `asString(rec.error || rec.reason)` on a workspace result record.
private func workspaceErrorText(_ record: [String: JSONValue]?) -> String {
    let error = asString(record?["error"])
    return error.isEmpty ? asString(record?["reason"]) : error
}

/// `CreateWorkspaceTool.tsx:35-88`, `Tool.tsx:427-452`. The body is the
/// build log and the agent startup log.
@Sendable
func presentCreateWorkspace(_ tool: MergedTool, _ context: ToolPresentationContext) -> ToolPresentation? {
    let record = tool.result?.objectValue
    let workspaceName = asString(record?["workspace_name"])
    let subject = workspaceName.isEmpty ? "workspace" : workspaceName
    let isError = tool.isError || hasErrorInResult(record)
    let isRunning = tool.status == .running
    let label: String
    if isRunning {
        label = L10n.string("tool.createWorkspace.creating")
    } else if let quota = workspaceQuotaTitle(record) {
        label = quota
    } else if isError {
        label = L10n.format("tool.createWorkspace.failed", subject)
    } else if record?["created"] != .bool(false) {
        label = L10n.format("tool.createWorkspace.created", subject)
    } else {
        label = L10n.format("tool.createWorkspace.alreadyExists", workspaceName)
    }
    let error = workspaceErrorText(record)
    let ownerName = asString(record?["owner_name"])
    let buildID = nonEmpty(asString(record?["build_id"]))
    return ToolPresentation(
        icon: toolIconNames["create_workspace"] ?? "wrench",
        label: label,
        body: isRunning || buildID != nil
            ? .buildLog(ToolBuildLog(buildID: buildID, isRunning: isRunning, showsAgentLogs: true)) : nil,
        defaultState: isRunning ? .expanded : .collapsed,
        errorMessage: error.isEmpty ? L10n.string("tool.createWorkspace.errorFallback") : error,
        status: tool.status,
        isError: isError,
        link: isRunning || ownerName.isEmpty || workspaceName.isEmpty
            ? nil : .workspace(owner: ownerName, name: workspaceName)
    )
}

/// `ForkRequestWorkspaceTool.tsx` in ibetitsmike/coder.
@Sendable
func presentRequestWorkspace(_ tool: MergedTool, _ context: ToolPresentationContext) -> ToolPresentation? {
    let record = tool.result?.objectValue
    guard !tool.isError, let workspace = record?["workspace"]?.objectValue else { return presentGenericTool(tool, context: context) }
    let name = "\(asString(workspace["owner"]))/\(asString(workspace["name"]))"
    let isAttached = asString(record?["outcome"]) == "attached"
    return ToolPresentation(
        icon: toolIconNames[requestWorkspaceTool] ?? "wrench",
        label: L10n.format(isAttached ? "tool.requestWorkspace.attached" : "tool.requestWorkspace.asked", name),
        errorMessage: "",
        status: tool.status,
        isError: false
    )
}

/// `WorkspaceLifecycleTool.tsx:27-61`, `Tool.tsx:1128-1153`. The body is
/// the build log, and on a start card the agent startup log, unless the
/// result says no build ran.
private func presentWorkspaceLifecycle(_ tool: MergedTool, isStart: Bool) -> ToolPresentation? {
    let record = tool.result?.objectValue
    let workspaceName = asString(record?["workspace_name"])
    let subject = workspaceName.isEmpty ? "workspace" : workspaceName
    let isError = tool.isError || hasErrorInResult(record)
    let isRunning = tool.status == .running
    let label: String
    if isRunning {
        label = L10n.string(isStart ? "tool.startWorkspace.starting" : "tool.stopWorkspace.stopping")
    } else if let quota = workspaceQuotaTitle(record) {
        label = quota
    } else if isError {
        label = L10n.format(isStart ? "tool.startWorkspace.failed" : "tool.stopWorkspace.failed", subject)
    } else {
        label = L10n.format(isStart ? "tool.startWorkspace.started" : "tool.stopWorkspace.stopped", subject)
    }
    let error = workspaceErrorText(record)
    let fallbackKey = isStart ? "tool.startWorkspace.errorFallback" : "tool.stopWorkspace.errorFallback"
    let buildID = nonEmpty(asString(record?["build_id"]))
    let hasBuildLog = (isRunning || buildID != nil) && !isTruthy(record?["no_build"])
    return ToolPresentation(
        icon: toolIconNames[isStart ? "start_workspace" : "stop_workspace"] ?? "wrench",
        label: label,
        body: hasBuildLog ? .buildLog(ToolBuildLog(buildID: buildID, isRunning: isRunning, showsAgentLogs: isStart)) : nil,
        defaultState: isRunning ? .expanded : .collapsed,
        errorMessage: error.isEmpty ? L10n.string(fallbackKey) : error,
        status: tool.status,
        isError: isError
    )
}

@Sendable
func presentStartWorkspace(_ tool: MergedTool, _ context: ToolPresentationContext) -> ToolPresentation? {
    presentWorkspaceLifecycle(tool, isStart: true)
}

@Sendable
func presentStopWorkspace(_ tool: MergedTool, _ context: ToolPresentationContext) -> ToolPresentation? {
    presentWorkspaceLifecycle(tool, isStart: false)
}

/// `ListTemplatesTool.tsx:21-66`, `Tool.tsx:558-578`. An entry with a
/// name links to its template page.
@Sendable
func presentListTemplates(_ tool: MergedTool, _ context: ToolPresentationContext) -> ToolPresentation? {
    let record = tool.result?.objectValue
    let templates = record?["templates"]?.arrayValue ?? []
    let count = record.flatMap { asNumber($0["count"], parseString: true) } ?? Double(templates.count)
    let isRunning = tool.status == .running
    let label: String
    if isRunning || Int(clampingRounded: count) == 0 {
        label = L10n.string("tool.listTemplates.listing")
    } else if count == 1 {
        label = L10n.string("tool.listTemplates.listedOne")
    } else {
        label = L10n.format("tool.listTemplates.listedMany", Int(clampingRounded: count))
    }
    let rows: [ToolRow] = templates.enumerated().compactMap { index, template in
        guard let entry = template.objectValue else { return nil }
        let displayName = asString(entry["display_name"])
        let name = asString(entry["name"])
        var title = displayName.isEmpty ? name : displayName
        if title.isEmpty {
            title = L10n.format("tool.listTemplates.fallbackName", index + 1)
        }
        return ToolRow(title: title, link: name.isEmpty ? nil : .app(.template(name: name)))
    }
    let error = resultErrorText(tool.result)
    return ToolPresentation(
        icon: toolIconNames["list_templates"] ?? "wrench",
        label: label,
        body: rows.isEmpty ? nil : .rows(rows),
        errorMessage: error.isEmpty ? L10n.string("tool.listTemplates.errorFallback") : error,
        status: tool.status,
        isError: tool.isError
    )
}

/// `ListAgentsTool.tsx:24-90`, `Tool.tsx:580-606`. Each entry is a
/// "title (type, status)" row that links to its chat when the ID is safe.
@Sendable
func presentListAgents(_ tool: MergedTool, _ context: ToolPresentationContext) -> ToolPresentation? {
    let record = tool.result?.objectValue
    let agents = record?["agents"]?.arrayValue ?? []
    let total = record.flatMap { asNumber($0["total"], parseString: true) } ?? Double(agents.count)
    let isRunning = tool.status == .running
    let label: String
    if isRunning {
        label = L10n.string("tool.listAgents.listing")
    } else if !agents.isEmpty {
        label = L10n.format("tool.listAgents.listed", agents.count, Int(clampingRounded: total))
    } else {
        label = L10n.string("tool.listAgents.listedNone")
    }
    let rows: [ToolRow] = agents.compactMap { agent in
        guard let entry = agent.objectValue else { return nil }
        let title = orFallback(asString(entry["title"]), "untitled")
        let chatStatus = orFallback(asString(entry["status"]), "unknown")
        let type = orFallback(asString(entry["type"]), "general")
        let link = safeAgentChatID(asString(entry["chat_id"])).map { ToolRowLink.app(.chat(id: $0)) }
        return ToolRow(title: "\(title) (\(type), \(chatStatus))", link: link)
    }
    // The web also surfaces a plain string error result verbatim.
    let error: String
    if let record {
        let recorded = asString(record["error"])
        error = recorded.isEmpty ? asString(record["message"]) : recorded
    } else if tool.isError, case .string(let text)? = tool.result {
        error = text
    } else {
        error = ""
    }
    return ToolPresentation(
        icon: toolIconNames["list_agents"] ?? "wrench",
        label: label,
        body: rows.isEmpty ? nil : .rows(rows),
        errorMessage: error.isEmpty ? L10n.string("tool.listAgents.errorFallback") : error,
        status: tool.status,
        isError: tool.isError
    )
}

private func orFallback(_ value: String, _ fallback: String) -> String {
    value.isEmpty ? fallback : value
}

/// `ListSubagentModelsTool.tsx:114-126` and `ModelRow` (`:8-49`). The web
/// groups rows under provider headings; this listing stays flat, with the
/// effort range and context limit as the row detail.
@Sendable
func presentListSubagentModels(_ tool: MergedTool, _ context: ToolPresentationContext) -> ToolPresentation? {
    let record = tool.result?.objectValue
    let models = record?["models"]?.arrayValue ?? []
    let isRunning = tool.status == .running
    let label: String
    if isRunning {
        label = L10n.string("tool.listSubagentModels.listing")
    } else if models.count == 1 {
        label = L10n.string("tool.listSubagentModels.listedOne")
    } else {
        label = L10n.format("tool.listSubagentModels.listedMany", models.count)
    }
    let rows: [ToolRow] = models.compactMap { model in
        guard let entry = model.objectValue else { return nil }
        let displayName = trimmed(asString(entry["display_name"]))
        let modelName = trimmed(asString(entry["model"]))
        let title = orFallback(displayName.isEmpty ? modelName : displayName, "Unknown model")
        let efforts = (entry["reasoning_efforts"]?.arrayValue ?? [])
            .map(asString)
            .filter { !trimmed($0).isEmpty }
        var detailParts: [String] = []
        if efforts.count > 1 {
            detailParts.append("\(efforts[0]) - \(efforts[efforts.count - 1])")
        } else if let effort = efforts.first {
            detailParts.append(effort)
        }
        if let contextLimit = asNumber(entry["context_limit"]), contextLimit > 0 {
            detailParts.append("(\(formatContextLimit(contextLimit)))")
        }
        return ToolRow(title: title, detail: detailParts.isEmpty ? nil : detailParts.joined(separator: " "))
    }
    let error = resultErrorText(tool.result)
    return ToolPresentation(
        icon: toolIconNames["list_subagent_models"] ?? "wrench",
        label: label,
        body: rows.isEmpty ? nil : .rows(rows),
        errorMessage: error.isEmpty ? L10n.string("tool.listSubagentModels.errorFallback") : error,
        status: tool.status,
        isError: tool.isError
    )
}

/// `ReadTemplateTool.tsx:15-31`, `Tool.tsx:626-645`: a header with no
/// expandable content.
@Sendable
func presentReadTemplate(_ tool: MergedTool, _ context: ToolPresentationContext) -> ToolPresentation? {
    let template = tool.result?.objectValue?["template"]?.objectValue
    let displayName = asString(template?["display_name"])
    let name = displayName.isEmpty ? asString(template?["name"]) : displayName
    let label: String
    if tool.status == .running {
        label = L10n.string("tool.readTemplate.reading")
    } else if name.isEmpty {
        label = L10n.string("tool.readTemplate.readNoName")
    } else {
        label = L10n.format("tool.readTemplate.read", name)
    }
    let error = resultErrorText(tool.result)
    return ToolPresentation(
        icon: toolIconNames["read_template"] ?? "wrench",
        label: label,
        errorMessage: error.isEmpty ? L10n.string("tool.readTemplate.errorFallback") : error,
        status: tool.status,
        isError: tool.isError
    )
}

/// `ReadSkillTool.tsx:12-43`, shared by `read_skill` and `read_skill_file`.
private func presentSkillReadout(_ tool: MergedTool, subject: String, content: String) -> ToolPresentation {
    let label = tool.status == .running
        ? L10n.format("tool.readSkill.reading", subject)
        : L10n.format("tool.readSkill.read", subject)
    let error = resultErrorText(tool.result)
    return ToolPresentation(
        icon: toolIconNames[tool.name] ?? "doc.text",
        label: label,
        body: content.isEmpty ? nil : .markdown(content),
        errorMessage: error.isEmpty ? L10n.string("tool.readSkill.errorFallback") : error,
        status: tool.status,
        isError: tool.isError
    )
}

/// `ReadSkillRenderer` (`Tool.tsx:319-339`).
@Sendable
func presentReadSkill(_ tool: MergedTool, _ context: ToolPresentationContext) -> ToolPresentation? {
    let skillName = asString(parseArgs(tool.args)?["name"])
    let body = asString(tool.result?.objectValue?["body"])
    return presentSkillReadout(tool, subject: skillName.isEmpty ? "skill" : "skill \(skillName)", content: body)
}

/// `ReadSkillFileRenderer` (`Tool.tsx:341-366`).
@Sendable
func presentReadSkillFile(_ tool: MergedTool, _ context: ToolPresentationContext) -> ToolPresentation? {
    let args = parseArgs(tool.args)
    let skillName = asString(args?["name"])
    let filePath = asString(args?["path"])
    let subject: String
    if !skillName.isEmpty && !filePath.isEmpty {
        subject = "\(skillName)/\(filePath)"
    } else if skillName.isEmpty && filePath.isEmpty {
        subject = "skill file"
    } else {
        subject = skillName.isEmpty ? filePath : skillName
    }
    let content = asString(tool.result?.objectValue?["content"])
    return presentSkillReadout(tool, subject: subject, content: content)
}

/// A JSON array value, or a string that decodes to one
/// (`parseArray`, `tools/utils.ts:187-197`).
private func jsonArrayValue(_ value: JSONValue?) -> [JSONValue]? {
    if case .string(let text) = value, let data = text.data(using: .utf8),
       let parsed = try? WireJSON.decoder.decode(JSONValue.self, from: data) {
        return parsed.arrayValue
    }
    return value?.arrayValue
}

/// `parseStringList` (`tools/utils.ts:200-202`): trimmed, non-empty
/// strings of a string array, or nil for any other value.
private func parseStringList(_ value: JSONValue?) -> [String]? {
    guard let items = jsonArrayValue(value) else { return nil }
    var out: [String] = []
    for item in items {
        guard case .string(let text) = item else { return nil }
        let candidate = trimmed(text)
        if !candidate.isEmpty { out.append(candidate) }
    }
    return out
}

/// `parseFindToolsMatches` (`Tool.tsx:1050-1058`): every entry must be an
/// object with a string name and description, else nil (generic fallback).
private func parseFindToolsMatches(_ value: JSONValue?) -> [(name: String, description: String)]? {
    guard let items = jsonArrayValue(value) else { return nil }
    var matches: [(name: String, description: String)] = []
    for item in items {
        guard let entry = item.objectValue,
              case .string(let name)? = entry["name"],
              case .string(let description)? = entry["description"]
        else { return nil }
        matches.append((name, description))
    }
    return matches
}

/// A result names no server, so the longest slug that starts the tool's
/// name is taken, as one slug can start another.
private func mcpIcon(owning tool: String, _ context: ToolPresentationContext) -> String? {
    let owner = context.mcpSlugIcons.filter { !$0.key.isEmpty && tool.hasPrefix("\($0.key)__") }.max { $0.key.count < $1.key.count }
    return nonEmpty(owner?.value)
}

/// `FindToolsTool.tsx:29-65`, `Tool.tsx:1060-1108`. The search terms lead
/// the failure and no-match labels; matched tool names lead the success
/// label and absorb any overflow.
@Sendable
func presentFindTools(_ tool: MergedTool, _ context: ToolPresentationContext) -> ToolPresentation? {
    guard let args = parseArgs(tool.args) else {
        return presentGenericTool(tool, context: context)
    }
    let queries = args["queries"] == nil ? [] : parseStringList(args["queries"])
    let names = args["names"] == nil ? [] : parseStringList(args["names"])
    guard let queries, let names else {
        return presentGenericTool(tool, context: context)
    }
    let searchTerms = (queries + names).joined(separator: ", ")
    let suffix = searchTerms.isEmpty ? "" : ": \(searchTerms)"
    let isRunning = tool.status == .running
    var label: String
    var rows: [ToolRow]?
    if isRunning {
        label = L10n.format("tool.findTools.searching", suffix)
    } else if tool.isError {
        label = L10n.format("tool.findTools.failed", suffix)
    } else {
        // A running call without a result yet has no matches to parse.
        let matches: [(name: String, description: String)]
        if isRunning && tool.result == nil {
            matches = []
        } else {
            guard let parsed = parseFindToolsMatches(parseArgs(tool.result)?["matches"]) else {
                return presentGenericTool(tool, context: context)
            }
            matches = parsed
        }
        let matchedNames = matches.map(\.name).joined(separator: ", ")
        if matches.isEmpty {
            label = L10n.format("tool.findTools.none", suffix)
        } else if matches.count == 1 {
            label = L10n.format("tool.findTools.matchedOne", matchedNames)
        } else {
            label = L10n.format("tool.findTools.matchedMany", matches.count, matchedNames)
        }
        rows = matches.map { match in
            ToolRow(
                title: match.name, detail: nonEmpty(trimmed(match.description)),
                toolIcon: ToolRowIcon(symbol: toolIconNames[match.name] ?? "wrench", mcpIcon: mcpIcon(owning: match.name, context))
            )
        }
    }
    let parsedResult = parseArgs(tool.result)
    let error: String
    if let record = parsedResult {
        let recorded = asString(record["error"])
        error = recorded.isEmpty ? asString(record["message"]) : recorded
    } else if case .string(let text)? = tool.result {
        error = text
    } else {
        error = ""
    }
    return ToolPresentation(
        icon: toolIconNames["find_tools"] ?? "wrench",
        label: label,
        body: (rows?.isEmpty ?? true) ? nil : .rows(rows ?? []),
        errorMessage: error.isEmpty ? L10n.string("tool.findTools.errorFallback") : error,
        status: tool.status,
        isError: tool.isError
    )
}

// MARK: open_preview

/// `OpenPreviewTool.tsx`: a header-only card whose action opens the
/// preview, or says why this reader cannot.
@Sendable
func presentOpenPreview(_ tool: MergedTool, _ context: ToolPresentationContext) -> ToolPresentation? {
    let isFailed = tool.status != .running && (tool.isError || tool.status == .error)
    let preview = isFailed ? nil : parseOpenPreviewResult(tool.result, toolID: tool.id)
    let title = preview?.title ?? nonEmpty(trimmed(asString(parseArgs(tool.args)?["title"])))
        ?? L10n.string("tool.openPreview.defaultTitle")
    let label = if tool.status == .running {
        L10n.format("tool.openPreview.preparing", title)
    } else if isFailed {
        L10n.format("tool.openPreview.failed", title)
    } else {
        title
    }
    let error = asString(tool.result?.objectValue?["error"])
    var presentation = ToolPresentation(
        icon: toolIconNames["open_preview"] ?? "wrench",
        label: label,
        errorMessage: error.isEmpty ? L10n.string("tool.openPreview.errorFallback") : error,
        status: tool.status,
        isError: tool.isError
    )
    if let preview, let access = context.previewAccess {
        presentation.preview = access.action(for: preview, mcpServerConfigID: tool.mcpServerConfigID)
    }
    return presentation
}

extension ToolPreviewAccess {
    func action(for preview: AppPreviewTarget, mcpServerConfigID: String?) -> ToolPreviewAction {
        // An MCP server can name its own tool `open_preview`.
        if nonEmpty(mcpServerConfigID) != nil {
            return .unavailable(L10n.string("tool.openPreview.builtInOnly"))
        }
        if preview.workspaceID != workspaceID || preview.agentName != agentName {
            return .unavailable(L10n.string("tool.openPreview.otherWorkspace"))
        }
        return unavailableReason.map(ToolPreviewAction.unavailable) ?? .open(preview)
    }

    /// The previews that new messages published and this reader may open
    /// (`livePreviews`, `OpenPreviewTool.tsx`).
    public func livePreviews(in messages: [ChatMessage]) -> [AppPreviewTarget] {
        messages.filter { $0.role == .tool }.flatMap { parseMessageContent($0.content).toolResults }.compactMap { tool in
            guard tool.name == "open_preview", !tool.isError,
                  let preview = parseOpenPreviewResult(tool.result, toolID: tool.id),
                  case .open = action(for: preview, mcpServerConfigID: tool.mcpServerConfigID) else { return nil }
            return preview
        }
    }
}

/// `parseOpenPreviewResult` (`OpenPreviewTool.tsx:20-50`). coderd checks the
/// slug and path in full on every request, so only their shape is checked.
func parseOpenPreviewResult(_ result: JSONValue?, toolID: String) -> AppPreviewTarget? {
    guard let record = result?.objectValue,
          case .string(let title)? = record["title"], isPreviewTitle(title),
          case .string(let workspaceID)? = record["workspace_id"],
          case .string(let agentName)? = record["agent_name"],
          case .string(let slug)? = record["preview_slug"], slug.hasPrefix("preview--")
    else { return nil }
    var urlPath: String?
    if let value = record["url_path"] {
        guard case .string(let path) = value, path.hasPrefix("/") else { return nil }
        urlPath = path
    }
    return AppPreviewTarget(id: toolID, title: title, workspaceID: workspaceID, agentName: agentName, slug: slug, urlPath: urlPath)
}

/// 1 to 80 code points, none a control, format (bidirectional overrides
/// among them), line or paragraph separator, which could disguise the
/// title the user decides to open.
private func isPreviewTitle(_ title: String) -> Bool {
    let scalars = title.unicodeScalars
    guard (1...80).contains(scalars.count) else { return false }
    return !scalars.contains { scalar in
        switch scalar.properties.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator: true
        default: false
        }
    }
}
