import CoderModels
import Foundation
import MarkdownKit

extension MergedTool {
    var commandLabel: String {
        let summary = parsedCommands.map(summarizeParsedCommands) ?? ""
        let raw = summary.isEmpty ? asString(parseArgs(args)?["command"]) : summary
        return raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    var positiveExitCode: Int? {
        guard name == "execute" || name == "process_output",
              let value = asNumber(result?["exit_code"], parseString: true), value > 0 else { return nil }
        return Int(exactly: value)
    }

    var stopSignal: Signal? { killedBySignal ?? (result?["canceled"] == .bool(true) ? .kill : nil) }

    func duration(execute: ExecuteRenderData?) -> TimeInterval? {
        guard status != .running, execute?.isBackgrounded != true else { return nil }
        if let milliseconds = execute?.durationMilliseconds { return milliseconds / 1000 }
        guard let startedAt, let endedAt else { return nil }
        return endedAt.date.timeIntervalSince(startedAt.date)
    }
}

struct ReceiptLine: Equatable {
    var id: String
    var icon: String
    var label: String
    var running = false
    var failed = false
    var policy = false
    var exitCode: Int?
    var signal: MergedTool.Signal?
    var added = 0
    var removed = 0
    var count: String?
    var duration: TimeInterval?
    var startedAt: Date?

    var warning: Bool { failed && exitCode == nil }
    var signalText: String? { signal.map { L10n.string("receipt.\($0.rawValue)") } }

    func time(now: Date) -> String? {
        receiptDuration(running ? startedAt.map { now.timeIntervalSince($0) } : duration)
    }

    var spoken: String {
        var facts = [label.trimmingCharacters(in: CharacterSet(charactersIn: "…"))]
        if added > 0 { facts.append(receiptCount(added, "line")) }
        if removed > 0 { facts.append(L10n.format("receipt.removed", removed)) }
        if let exitCode { facts.append(L10n.format("receipt.exitSpoken", exitCode)) }
        if warning { facts.append(L10n.string("receipt.failedSpoken")) }
        if let signalText { facts.append(signalText.lowercased()) }
        if policy { facts.append(L10n.string("tool.policy.modifiedSpoken")) }
        if let count { facts.append(count) }
        if let span = receiptDuration(duration, spoken: true) { facts.append(span) }
        return facts.joined(separator: ", ")
    }
}

private func receiptCount(_ count: Int, _ group: String) -> String {
    L10n.format("receipt.\(group).\(count == 1 ? "one" : "many")", count)
}

private enum Group: String, CaseIterable {
    case command, edit, read, search, agent, other

    init(_ tool: MergedTool) {
        switch tool.name {
        case "execute": self = .command
        case "edit_files", "write_file": self = .edit
        case "read_file", "read_skill", "read_skill_file", "read_template": self = .read
        case "web_search" where tool.providerExecuted == true: self = .search
        case "spawn_agent", "spawn_explore_agent", "spawn_computer_use_agent", "spawn_subagent", "acp_spawn_agent": self = .agent
        default: self = .other
        }
    }
}

private struct Fact {
    enum State { case running, killed, unknown, failed, ok }
    let tool: MergedTool
    let group: Group
    let state: State
    let duration: TimeInterval?
    let background: Bool

    init?(_ tool: MergedTool) {
        guard !isHiddenProviderExecuted(providerExecuted: tool.providerExecuted, toolName: tool.name),
              shouldRenderTool(name: tool.name, status: tool.status, args: tool.args, result: tool.result) else { return nil }
        self.tool = tool
        group = Group(tool)
        let command = tool.name == "execute" ? ExecuteRenderData(args: tool.args, result: tool.result) : nil
        duration = tool.duration(execute: command)
        background = command?.isBackgrounded == true
        let result = tool.result
        let commandError = (tool.name == "execute" || tool.name == "process_output") && !trimmed(asString(result?["error"])).isEmpty
        if tool.status == .running { state = .running }
        else if tool.stopSignal != nil { state = .killed }
        else if tool.isError || tool.positiveExitCode != nil || commandError || result?["timed_out"] == .bool(true)
                    || (tool.name == "advisor" && result?["type"] == .string("error")) { state = .failed }
        else if result == nil && tool.endedAt == nil { state = .unknown }
        else { state = .ok }
    }

    var paths: [String] {
        if tool.name == "edit_files" { return parseEditFilesArgs(tool.args).map(\.path) }
        return [nonEmpty(asString(parseArgs(tool.args)?["path"]))].compactMap { $0 }
    }

    var retryKey: String {
        switch tool.name {
        case "execute": return "command:\(tool.commandLabel)"
        case "edit_files", "write_file", "read_file": return "files:" + paths.sorted().joined(separator: "\n")
        default:
            let args = parseArgs(tool.args)
            let target = ["chat_id", "workspace_name", "workspace", "name", "url", "process_id", "query"]
                .compactMap { args?[$0]?.stringValue }.first ?? ""
            return "\(tool.name):\(target)"
        }
    }

    var lookup: Bool {
        ["read_skill", "read_skill_file", "read_template", "list_templates", "list_agents", "list_subagent_models",
         "find_tools", "process_list"].contains(tool.name)
    }

    var workspace: Bool { ["create_workspace", "start_workspace", "stop_workspace"].contains(tool.name) }

    // Defer potentially expensive diff parsing until an edit wins a line.
    func line(_ context: ToolPresentationContext) -> ReceiptLine {
        let card = presentTool(tool, context: context)
        var line = ReceiptLine(id: tool.id, icon: card?.icon ?? "wrench", label: card?.label ?? tool.name,
                               running: state == .running, failed: state == .failed, policy: tool.hookRewritten == true,
                               exitCode: state == .failed ? tool.positiveExitCode : nil,
                               signal: state == .killed ? tool.stopSignal : nil, duration: duration, startedAt: tool.startedAt?.date)
        if state == .ok, case .diffStat(let added, let removed) = card?.trailing {
            line.added = added
            line.removed = removed
        }
        if group == .search { line.count = pageCount(tool.foundPages?.count ?? 0) }
        return line
    }
}

private func pageCount(_ count: Int) -> String? {
    guard count > 0 else { return nil }
    return count == 1 ? L10n.string("tool.webSearch.onePage") : L10n.format("tool.webSearch.pages", count)
}

struct ReceiptSummary: Equatable {
    enum Shape: String { case header, line, card }
    let shape: Shape
    var lines: [ReceiptLine] = []
    var tally: [String] = []
    var failures = 0

    init(tools: [MergedTool], live: Bool, thinking: StreamState? = nil, context: ToolPresentationContext) {
        if live {
            shape = .card
            lines = tools.lazy.filter { $0.status == .running }.compactMap(Fact.init).prefix(2).map { $0.line(context) }
            if lines.isEmpty, let thinking, thinking.thinkingEndedAt == nil, case .thinking(let text) = thinking.blocks.last {
                let title = thinkingDisclosureDisplay(text, isStreaming: true).title
                lines = [ReceiptLine(id: "thinking", icon: "lightbulb", label: title, running: true, startedAt: thinking.thinkingStartedAt?.date)]
            }
            return
        }
        let facts = tools.compactMap(Fact.init)
        if facts.count < 2 {
            shape = facts.isEmpty ? .header : .line
            lines = facts.map { $0.line(context) }
        } else {
            shape = .card
            let counts = Dictionary(grouping: facts, by: \.group)
            tally = Group.allCases.compactMap { group in counts[group].map { receiptCount($0.count, group.rawValue) } }
            failures = facts.count { $0.state == .failed }
            if failures > 0 { tally.append(L10n.format("receipt.failed", failures)) }
            lines = Self.pick(facts, hasFailures: failures > 0, context: context)
        }
    }

    private static func pick(_ facts: [Fact], hasFailures: Bool, context: ToolPresentationContext) -> [ReceiptLine] {
        var lines: [ReceiptLine] = []
        if hasFailures {
            var successes = Set<String>()
            for fact in facts.reversed() {
                if fact.state == .ok { successes.insert(fact.retryKey) }
                if fact.state == .failed, !successes.contains(fact.retryKey) {
                    lines.append(fact.line(context))
                    if lines.count == 2 { return lines }
                }
            }
        }
        // Recovered failures stay in the tally but cannot win longest command.
        let remaining = facts.filter { $0.state != .failed }
        let edits = remaining.filter { $0.group == .edit && $0.state == .ok }
        if !edits.isEmpty {
            let paths = Set(edits.flatMap(\.paths))
            let parts = edits.map { $0.line(context) }
            var edit = parts[0]
            if paths.count > 1 {
                edit.label = L10n.format("tool.editFiles.edited", L10n.format("tool.editFiles.count", paths.count))
            } else if let path = paths.first, edits.contains(where: { $0.tool.name == "edit_files" }) {
                edit.label = L10n.format("tool.editFiles.edited", pathBasename(path))
            }
            edit.added = parts.reduce(0) { $0 + $1.added }
            edit.removed = parts.reduce(0) { $0 + $1.removed }
            edit.policy = parts.contains(where: \.policy)
            edit.duration = nil
            lines.append(edit)
        }
        if lines.count == 2 { return lines }
        let commands = remaining.filter { $0.group == .command }
        let foreground = commands.filter { !$0.background }
        if let command = (foreground.isEmpty ? commands : foreground).reversed().max(by: { ($0.duration ?? -1) < ($1.duration ?? -1) }) {
            lines.append(command.line(context))
        }
        if lines.count < 2, let workspace = remaining.last(where: \.workspace) { lines.append(workspace.line(context)) }
        if lines.count == 2 { return lines }
        let agents = remaining.filter { $0.group == .agent }
        if let agent = agents.last {
            var line = agent.line(context)
            if agents.count > 1 { line.label = L10n.format("receipt.spawned", agents.count) }
            line.duration = nil
            lines.append(line)
        }
        if lines.count < 2, let search = remaining.last(where: { $0.group == .search }) {
            var line = search.line(context)
            line.count = pageCount(remaining.filter { $0.group == .search }.reduce(0) { $0 + ($1.tool.foundPages?.count ?? 0) })
            line.duration = nil
            lines.append(line)
        }
        if lines.count < 2, let other = remaining.last(where: { $0.group == .other && !$0.workspace && !$0.lookup }) {
            var line = other.line(context)
            if other.tool.name == "computer" {
                line.label = L10n.string("receipt.computer")
                line.count = receiptCount(remaining.count { $0.tool.name == "computer" }, "action")
                line.duration = nil
            }
            lines.append(line)
        }
        guard lines.isEmpty else { return lines }
        let reads = remaining.filter { $0.tool.name == "read_file" }
        if let read = reads.last {
            var line = read.line(context)
            if reads.count > 1 { line.label = L10n.format("tool.readFiles.read", reads.count) }
            line.duration = nil
            return [line]
        }
        if let lookup = remaining.last(where: \.lookup) { return [lookup.line(context)] }
        return []
    }

    func spoken(header: ReceiptHeader, expanded: Bool) -> String {
        var sentences: [String] = []
        if shape != .line || expanded { sentences.append([header.title, header.steps].compactMap { $0 }.joined(separator: ", ")) }
        if !expanded {
            sentences += lines.map(\.spoken)
            if !tally.isEmpty { sentences.append(tally.joined(separator: ", ")) }
        }
        return sentences.joined(separator: ". ") + "."
    }
}

extension TranscriptBlock {
    func receipt(transcript: ConversationTranscript, context: ToolPresentationContext) -> ReceiptSummary {
        var tools: [MergedTool] = []
        var seen: Set<String> = []
        var thinking: StreamState?
        for member in slices {
            let blocks: [RenderBlock]
            let calls: [MergedTool]
            switch member.row {
            case .message(let entry, _, _):
                blocks = entry.parsed.blocks
                calls = entry.parsed.tools
            case .live:
                blocks = transcript.liveBlocks
                calls = transcript.liveTools
                if case .thinking = blocks.last { thinking = transcript.liveStream }
            }
            let content = sliceContent(blocks: blocks, tools: calls, pieceRange: member.slice.pieceRange, hideAttachments: true)
            tools += content.tools.filter { seen.insert($0.id).inserted }
        }
        return ReceiptSummary(tools: tools, live: block.isLive, thinking: thinking, context: context)
    }
}
