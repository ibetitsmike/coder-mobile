import CoderModels
import Foundation

// The tools that a command of a `bash` call ran, each with the card of a
// direct call (`forkNestedTools.ts` in ibetitsmike/coder, DECISIONS O17).

/// The `bash` call whose opened card shows its tools.
struct InnerCallHost: Hashable, Sendable {
    var messageID: Int64
    var bash: MergedTool

    var hasEnded: Bool { bash.status != .running && bash.result != nil }
}

enum InnerNote: Hashable, Sendable {
    case canceled(String?)
    case denied(String?)
    case uncertain(String?)
    case dropped
    case inputOmitted
    case policyPaths
    case policyInput
    case notice(String)
}

struct InnerTool: Hashable, Sendable {
    var tool: MergedTool
    var notes: [InnerNote] = []

    private var waits: Bool { keptTools.contains(tool.name) }
    /// The group's label counts these.
    var isFailure: Bool { tool.isError && !waits }
    /// Shows also in a closed group.
    var isPinned: Bool { tool.status == .running || tool.isError || waits }
    var isPlainRead: Bool { tool.name == "read_file" && tool.status == .completed && notes.isEmpty }
}

// UNCOLLAPSIBLE_TOOLS (workingBlockGrouping.ts).
private let keptTools: Set<String> = ["ask_user_question", "propose_plan", requestWorkspaceTool, "open_preview", "chat_summarized", "chat_cleared"]
// WHOLE_CALL_TOOLS (forkNestedTools.ts). A command runs these only alone, so the bash call has their result.
private let wholeCallTools: Set<String> = interactiveToolNames.union([
    "Task", "acp_interrupt_agent", "acp_message_agent", "acp_spawn_agent", "acp_wait_agent", "advisor", "archive_agent",
    "await_workflow", "consolidate_memory", "create_workspace", "delete_memory", "interrupt_agent", "list_agents",
    "list_family_chats", "list_workflows", "list_workspaces", "manage_automations", "message_agent", "message_family_chat",
    "new_context", "notify_user", "read_chat_transcript", "read_memory", "recall_memory", "request_workspace", "run_workflow",
    "save_memory", "schedule_wakeup", "search_chats", "spawn_agent", "start_workspace", "stop_workspace", "wait_agent",
    "wait_for_events", "workflow_report",
])

/// The name as a direct call has it, so a tool of an MCP server never gets the card of a builtin.
private func toolIdentity(_ toolID: String, slugs: [String: String]) -> (name: String, serverID: String?) {
    let parts = toolID.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
    guard parts.count == 2, !parts[1].isEmpty else { return (toolID, nil) }
    guard parts[0].hasPrefix("mcp") else { return (parts[1], nil) }
    let scoped = parts[1].split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
    let name = scoped.last ?? parts[1]
    // The ID has the routing name, which has the server's name in it.
    if parts[0] == "mcp_workspace" { return (name, nil) }
    let serverID = scoped.count == 2 ? scoped[0] : ""
    return ("\(slugs[serverID] ?? "mcp")__\(name)", serverID)
}

/// Without their content these cards show only the paths.
private func pathsOnly(_ input: JSONValue?) -> JSONValue {
    let input = input?.objectValue
    guard let files = input?["files"]?.arrayValue else { return .object(["path": input?["path"] ?? .null]) }
    return .object(["files": .array(files.map {
        .object(["path": $0.objectValue?["path"] ?? .null, "edits": .array([])])
    })])
}

extension ChatNestedCall {
    var isRunning: Bool { state == "started" || state == "associated" }

    /// `toMergedTool` and `attachToTool` (`forkNestedTools.ts`).
    func innerTool(bash: MergedTool, slugs: [String: String]) -> InnerTool {
        let (name, serverID) = toolIdentity(toolID, slugs: slugs)
        let isRewritten = nonEmpty(rewrittenBy) != nil
        let writesFiles = name == "write_file" || name == "edit_files"
        let failed = !isRunning && result?.status != "completed"
        let args = nestedArgs(input)
        // The result of edit_files has the diff of the changed input. A call that runs can still get a new input.
        let hidesContent = writesFiles && (isRunning || isRewritten)
        // Without the original, the card would show the changed questions.
        let hidesResult = hidesContent && !failed || name == "ask_user_question" && isRewritten && args == nil
        let own = hidesResult ? nil : userResult ?? failure(of: name) ?? result?.content?.first.flatMap(nestedValue)
        // The journal drops large and old results, so a link or an answer comes from the bash call.
        let usesBash = own == nil && !hidesResult && wholeCallTools.contains(name) && !isRunning && !failed && !bash.isError
        let fallback = usesBash ? bash.shellResult : nil
        let isComplete = fallback != nil && !isRewritten && (args != nil || interactiveToolNames.contains(name))
        return InnerTool(
            tool: MergedTool(
                id: key.requestID, name: name, args: hidesContent ? pathsOnly(args) : args,
                result: isRunning ? nil : own ?? fallback, isError: failed,
                status: isRunning ? .running : failed ? .error : .completed,
                mcpServerConfigID: serverID, startedAt: createdAt
            ),
            notes: isComplete ? [] : notes(writesFiles: writesFiles, isRewritten: isRewritten, showsNotices: bash.shellMedia == nil)
        )
    }

    private func failure(of name: String) -> JSONValue? {
        guard let error = result?.error else { return nil }
        let message = error.message ?? ""
        if isSubagentToolName(name),
           let value = try? WireJSON.decoder.decode(JSONValue.self, from: Data(message.utf8)),
           nonEmpty(asString(value.objectValue?["error"])) != nil { return value }
        return .object(["error": .string(message)])
    }

    /// The card of a `bash` call with an image has the right notices itself.
    private func notes(writesFiles: Bool, isRewritten: Bool, showsNotices: Bool) -> [InnerNote] {
        let isDropped = result != nil && input == nil
        let reason = isDropped ? nil : nonEmpty(result?.error?.message)
        var notes: [InnerNote] = switch state {
        case "canceled": [.canceled(reason)]
        case "denied": [.denied(reason)]
        case "uncertain": [.uncertain(reason)]
        default: []
        }
        if isDropped { return notes + [.dropped] }
        if input != nil, nestedArgs(input) == nil { notes.append(.inputOmitted) }
        if isRewritten { notes.append(writesFiles ? .policyPaths : .policyInput) }
        if showsNotices, input != nil { notes += (result?.notices ?? []).map(InnerNote.notice) }
        return notes
    }
}

/// An open group shows `first` before the button for more, then the `pinned` rest.
struct InnerGroup {
    static let step = 100

    let failures: Int
    let isFoldable: Bool
    let isOpen: Bool
    let first: [InnerTool]
    let pinned: [InnerTool]
    let hidden: Int

    init(_ calls: [InnerTool], choice: Bool?, limit: Int) {
        let failed = calls.filter(\.isFailure)
        let folded = Set(failed.dropLast(20).map(\.tool.id))
        let kept = calls.map { $0.isPinned && !folded.contains($0.tool.id) }
        failures = failed.count
        isFoldable = kept.contains(false)
        isOpen = choice ?? (calls.count <= 20)
        first = isOpen ? Array(calls.prefix(limit)) : []
        pinned = zip(calls, kept).dropFirst(first.count).filter(\.1).map(\.0)
        hidden = calls.count - first.count - pinned.count
    }
}

/// Reads next to each other share a row, as direct calls do.
func groupedReads(_ calls: [InnerTool]) -> [[InnerTool]] {
    calls.reduce(into: []) { groups, call in
        if call.isPlainRead, groups.last?[0].isPlainRead == true {
            groups[groups.count - 1].append(call)
        } else {
            groups.append([call])
        }
    }
}
