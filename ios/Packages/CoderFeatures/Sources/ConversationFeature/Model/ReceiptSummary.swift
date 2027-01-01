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
        guard isShellCall || name == "process_output",
              let value = asNumber(shellResult?["exit_code"], parseString: true), value > 0 else { return nil }
        return Int(exactly: value)
    }

    var stopSignal: Signal? { killedBySignal ?? (shellResult?["canceled"] == .bool(true) ? .kill : nil) }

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
    var mcpIcon: String?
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
    var waitsForClient = false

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
        if waitsForClient { facts.append(L10n.string("tool.bash.waitingForClient")) }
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
        case _ where tool.isShellCall: self = .command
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
        let command = tool.isShellCall ? ExecuteRenderData(tool) : nil
        duration = tool.duration(execute: command)
        background = command?.isBackgrounded == true
        let result = tool.shellResult
        let commandError = (tool.isShellCall || tool.name == "process_output") && !trimmed(asString(result?["error"])).isEmpty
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
        case _ where tool.isShellCall: return "command:\(tool.commandLabel)"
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
        var line = ReceiptLine(id: tool.id, icon: card?.icon ?? "wrench", mcpIcon: card?.mcpIcon, label: card?.label ?? tool.name,
                               running: state == .running, failed: state == .failed, policy: tool.hookRewritten == true,
                               exitCode: state == .failed ? tool.positiveExitCode : nil,
                               signal: state == .killed ? tool.stopSignal : nil, duration: duration, startedAt: tool.startedAt?.date,
                               waitsForClient: tool.waitsForClient(context))
        if state == .ok, case .diffStat(let added, let removed) = card?.trailing {
            line.added = added
            line.removed = removed
            line.duration = nil
        }
        if group == .search { line.count = pageCount(tool.foundPages?.count ?? 0) }
        return line
    }
}

private func pageCount(_ count: Int) -> String? {
    guard count > 0 else { return nil }
    return count == 1 ? L10n.string("tool.webSearch.onePage") : L10n.format("tool.webSearch.pages", count)
}

/// One step of a working block that is still working, oldest first.
enum LiveStep {
    case tool(MergedTool)
    case thought(id: String, text: String, startedAt: Date?, running: Bool)
    /// The next step has not started streaming.
    case waiting
}

struct ReceiptSummary: Equatable {
    enum Shape: String { case header, line, card }
    let shape: Shape
    /// In the order the steps ran, so that they do not cross when the card opens.
    var lines: [ReceiptLine] = []
    var tally: [String] = []
    var failures = 0

    static let newestStepCount = 3

    /// The newest steps, finished or running (`getBlockPeek`,
    /// `WorkingBlockPeek.tsx`, coder/coder#32550).
    init(newest steps: [LiveStep], context: ToolPresentationContext) {
        shape = .card
        var index = steps.endIndex
        while index > steps.startIndex, lines.count < Self.newestStepCount {
            index -= 1
            switch steps[index] {
            case .waiting:
                lines.append(.thinking(id: "waiting", label: L10n.string("live.thinking"), running: true))
            case .thought(let id, let text, let startedAt, let running):
                let title = thinkingDisclosureDisplay(text, isStreaming: running).title
                lines.append(.thinking(id: id, label: title, running: running, startedAt: startedAt))
            case .tool(let tool):
                guard let fact = Fact(tool) else { continue }
                var line = fact.line(context)
                if tool.name == "read_file" {
                    // Consecutive reads are one row, as in the open block.
                    var reads = [tool]
                    while index > steps.startIndex, case .tool(let earlier) = steps[index - 1], earlier.name == "read_file" {
                        index -= 1
                        reads.append(earlier)
                    }
                    if reads.count > 1, let group = presentReadFileGroup(reads) {
                        line = ReceiptLine(id: reads[reads.count - 1].id, icon: group.icon, label: group.label,
                                           running: group.status == .running, failed: group.isError, policy: group.hookRewritten)
                    }
                }
                lines.append(line)
            }
        }
        lines.reverse()
    }

    init(tools: [MergedTool], context: ToolPresentationContext) {
        let facts = tools.compactMap(Fact.init)
        let counts = Dictionary(grouping: facts, by: \.group)
        tally = Group.allCases.compactMap { group in counts[group].map { receiptCount($0.count, group.rawValue) } }
        failures = facts.count { $0.state == .failed }
        if failures > 0 { tally.append(L10n.format("receipt.failed", failures)) }
        if facts.count < 2 {
            shape = facts.isEmpty ? .header : .line
            lines = facts.map { $0.line(context) }
        } else {
            shape = .card
            let positions = Dictionary(facts.enumerated().map { ($1.tool.id, $0) }, uniquingKeysWith: { first, _ in first })
            lines = Self.pick(facts, hasFailures: failures > 0, context: context)
                .sorted { positions[$0.id]! < positions[$1.id]! }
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
            if shape != .line && !tally.isEmpty { sentences.append(tally.joined(separator: ", ")) }
        }
        return sentences.joined(separator: ". ") + "."
    }
}

private extension ReceiptLine {
    static func thinking(id: String, label: String, running: Bool, startedAt: Date? = nil) -> ReceiptLine {
        ReceiptLine(id: id, icon: "lightbulb", label: label, running: running, startedAt: startedAt)
    }
}

extension TranscriptBlock {
    /// The steps the collapsed card previews: none once a reply streams.
    func liveSteps(transcript: ConversationTranscript) -> [LiveStep] {
        guard block.isLive, !block.isReplying else { return [] }
        var steps: [LiveStep] = []
        var seen: Set<String> = []
        var thoughts = 0
        for member in slices {
            var isLiveRow = false
            let blocks: [RenderBlock]
            let calls: [MergedTool]
            switch member.row {
            case .message(let entry, _, _):
                (blocks, calls) = (entry.parsed.blocks, entry.parsed.tools)
            case .live:
                (blocks, calls) = (transcript.liveBlocks, transcript.liveTools)
                isLiveRow = true
            }
            let content = sliceContent(blocks: blocks, tools: calls, pieceRange: member.slice.pieceRange, hideAttachments: true)
            let tools = Dictionary(content.tools.map { ($0.id, $0) }) { first, _ in first }
            for (index, block) in content.blocks.enumerated() {
                switch block {
                case .thinking(let text):
                    let isStreaming = isLiveRow && content.endsRow && index == content.blocks.count - 1
                        && transcript.liveStream?.thinkingEndedAt == nil
                    // Counted, so a thought keeps its ID when its step persists.
                    steps.append(.thought(id: "thought-\(thoughts)", text: text,
                                          startedAt: isStreaming ? transcript.liveStream?.thinkingStartedAt?.date : nil, running: isStreaming))
                    thoughts += 1
                case .tool(let id):
                    if let tool = tools[id], seen.insert(id).inserted { steps.append(.tool(tool)) }
                default: break
                }
            }
            if isLiveRow, content.endsRow,
               showsGenericThinking(phase: transcript.liveStatus.phase, blocks: content.blocks, tools: content.tools) {
                steps.append(.waiting)
            }
        }
        return steps
    }

    func receipt(transcript: ConversationTranscript, context: ToolPresentationContext) -> ReceiptSummary {
        if block.isLive { return ReceiptSummary(newest: liveSteps(transcript: transcript), context: context) }
        var tools: [MergedTool] = []
        var seen: Set<String> = []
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
            }
            let content = sliceContent(blocks: blocks, tools: calls, pieceRange: member.slice.pieceRange, hideAttachments: true)
            tools += content.tools.filter { seen.insert($0.id).inserted }
        }
        return ReceiptSummary(tools: tools, context: context)
    }
}
