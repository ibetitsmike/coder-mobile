import CoderModels
import DiffKit
import Foundation

// The native counterpart of AP/components/ChatElements/tools/Tool.tsx: each
// tool name maps to a presenter that turns a merged call and result into
// what the card shows. The card view is shared (ToolCardView).

/// `ToolCallView` (`tools/ToolCall.tsx:28-36`).
public enum ToolCardState: Hashable, Sendable {
    case collapsed
    case preview
    case expanded
}

/// `AgentDisplayMode` (`tools/displayMode.ts`), from the user's chat
/// preferences `shell_tool_display_mode` and `code_diff_display_mode`.
public enum ToolDisplayMode: Hashable, Sendable {
    case auto
    case alwaysExpanded
    case alwaysCollapsed

    func resolve(_ autoState: ToolCardState) -> ToolCardState {
        switch self {
        case .auto: autoState
        case .alwaysExpanded: .expanded
        case .alwaysCollapsed: .collapsed
        }
    }

    /// Nil for a mode this client does not know.
    init?(_ mode: AgentDisplayMode) {
        switch mode {
        case .auto: self = .auto
        case .alwaysExpanded: self = .alwaysExpanded
        case .alwaysCollapsed: self = .alwaysCollapsed
        case .unknown: return nil
        }
    }
}

/// `ThinkingDisplayMode` (`ChatConversation/MessageText.tsx:23-56`), from the
/// user's chat preference `thinking_display_mode`.
public enum ThinkingDisclosureMode: Hashable, Sendable {
    case auto
    case preview
    case alwaysExpanded
    case alwaysCollapsed

    /// Nil for a mode this client does not know.
    init?(_ mode: ThinkingDisplayMode) {
        switch mode {
        case .auto: self = .auto
        case .preview: self = .preview
        case .alwaysExpanded: self = .alwaysExpanded
        case .alwaysCollapsed: self = .alwaysCollapsed
        case .unknown: return nil
        }
    }
}

public struct ToolPresentationContext: Hashable, Sendable {
    /// The web client defaults: `always_collapsed` and `auto`
    /// (`ChatConversation/MessageBlocks.tsx:106-109`).
    public var shellDisplayMode: ToolDisplayMode = .alwaysCollapsed
    public var codeDiffDisplayMode: ToolDisplayMode = .auto
    public var thinkingDisplayMode: ThinkingDisclosureMode = .auto
    public var subagentTitles: [String: String] = [:]
    public var subagentVariants: [String: SubagentVariant] = [:]
    public var subagentStatusOverrides: [String: ChatStatus] = [:]
    /// The fetched model configs spawn rows name, keyed by model ID.
    public var spawnModels: [String: ChatModel] = [:]
    public var acpSessions: [ACPSessionKey: ACPSessionDescriptor] = [:]
    public var askUserQuestions = AskUserQuestionTimeline()
    /// What `open_preview` cards offer this reader. Nil shows no action.
    public var previewAccess: ToolPreviewAccess?
    /// The `icon_url` of each MCP server that has one, keyed by server ID.
    public var mcpIcons: [String: String] = [:]
    /// The name of every MCP server, keyed by server ID. Nil until they load.
    public var mcpNames: [String: String]?
    /// The `icon_url` of every MCP server, empty without one, keyed by the
    /// slug its tools' names start with.
    public var mcpSlugIcons: [String: String] = [:]
    /// The slug of each MCP server, keyed by server ID.
    public var mcpSlugs: [String: String] = [:]
    /// The server has not confirmed the chat, so no card may look live (DECISIONS.md P82).
    public var isStale = false
    /// The chat waits for a client (`requires_action`), so its running `bash` calls do too (DECISIONS.md O17).
    public var waitsForClient = false
    /// The card belongs to the transcript of an agent. It does not open a transcript of its own.
    public var isInsideTranscript = false

    public init() {}

    /// The reader's display preferences (`MessageBlocks.tsx:103-109`).
    /// Without them, or for a mode this client does not know, the current
    /// values stay: the web's defaults unless the caller set others.
    public mutating func apply(_ preferences: UserPreferenceSettings?) {
        guard let preferences else { return }
        if let mode = ToolDisplayMode(preferences.shellToolDisplayMode) { shellDisplayMode = mode }
        if let mode = ToolDisplayMode(preferences.codeDiffDisplayMode) { codeDiffDisplayMode = mode }
        if let mode = ThinkingDisclosureMode(preferences.thinkingDisplayMode) { thinkingDisplayMode = mode }
    }
}

/// `previewAccess` with the chat's workspace and agent
/// (`ChatWorkspaceContext`).
public struct ToolPreviewAccess: Hashable, Sendable {
    public var workspaceID: String
    public var agentName: String
    /// Why this reader cannot open previews here; nil when they can.
    public var unavailableReason: String?

    public init(workspaceID: String, agentName: String, unavailableReason: String? = nil) {
        self.workspaceID = workspaceID
        self.agentName = agentName
        self.unavailableReason = unavailableReason
    }

    /// `AgentChatPageView.tsx:608-617`: nil unless the `open-preview`
    /// experiment is on and the chat has a workspace and an agent; only the
    /// workspace owner may open.
    public init?(experiments: [Experiment], workspace: Workspace?, agentName: String?, currentUserID: String) {
        guard experiments.contains(.openPreview), let workspace, let agentName else { return nil }
        self.init(
            workspaceID: workspace.id,
            agentName: agentName,
            unavailableReason: workspace.ownerID == currentUserID ? nil : L10n.string("tool.openPreview.ownerOnly")
        )
    }
}

/// The `open_preview` header action (`OpenPreviewTool.tsx:87-108`).
public enum ToolPreviewAction: Hashable, Sendable {
    /// The "Open preview" button.
    case open(AppPreviewTarget)
    /// Secondary text in place of the button.
    case unavailable(String)
}

public enum ToolBadgeTone: Hashable, Sendable {
    case neutral
    case error
}

/// What sits at the end of the card header before the chevron.
public enum ToolTrailing: Hashable, Sendable {
    case badge(String, ToolBadgeTone)
    case diffStat(additions: Int, deletions: Int)
    /// Secondary text such as a duration.
    case meta(String)
}

/// One entry of a listing card, such as a template or a matched tool.
public struct ToolRow: Hashable, Sendable {
    public var title: String
    public var detail: String?
    public var isMonospaced: Bool
    public var link: ToolRowLink?
    /// Set for a matched tool, whose long description opens on a tap.
    public var toolIcon: ToolRowIcon?

    public init(
        title: String, detail: String? = nil, isMonospaced: Bool = false, link: ToolRowLink? = nil, toolIcon: ToolRowIcon? = nil
    ) {
        self.title = title
        self.detail = detail
        self.isMonospaced = isMonospaced
        self.link = link
        self.toolIcon = toolIcon
    }
}

/// A matched tool's icon: its MCP server's, else its symbol.
public struct ToolRowIcon: Hashable, Sendable {
    public var symbol: String
    public var mcpIcon: String?
}

/// Where a listing row goes when tapped.
public enum ToolRowLink: Hashable, Sendable {
    /// A found page, opened in the browser.
    case page(URL)
    /// A screen the app injects through `openToolLink`.
    case app(ToolLink)
}

public struct ToolFileDiff: Hashable, Sendable {
    public var path: String
    public var diff: FileDiff?
}

/// `ToolResultImage`: base64 image data a tap opens full screen.
public struct ToolImage: Hashable, Sendable {
    /// The result's base64 text, decoded only off the main thread when a
    /// thumbnail is drawn: decoding it on every card update cost about a
    /// millisecond per screenshot.
    public var base64: String
    public var mediaType: String
    /// The oriented size in pixels, read from the header so the card has
    /// its final height before the thumbnail is decoded. Nil when the
    /// bytes are not an image ImageIO reads; the card then shows nothing,
    /// as `UIImage(data:)` failing did.
    public var pixelSize: CGSize?
    /// Names the image in the thumbnail cache: the tool call and the
    /// result's length.
    public var cacheKey: String
    /// The web's `alt` text.
    public var label: String
    /// The file name Quick Look and Share show.
    public var fileName: String

    /// What a tap opens: the result's own bytes, name and type.
    var file: ChatFilePart {
        ChatFilePart(mediaType: mediaType, name: fileName, data: base64)
    }
}

/// A finished sub-agent's screen recording (`RecordingPreview.tsx`), shown
/// under the header whether or not the card is expanded.
public struct ToolRecording: Hashable, Sendable {
    /// The chat file holding the MP4.
    public var fileID: String
    /// The chat file holding the JPEG thumbnail.
    public var thumbnailFileID: String?
}

/// `WorkspaceBuildLogSection`: the build log of a workspace tool call.
public struct ToolBuildLog: Hashable, Sendable {
    /// The result's `build_id`, the build a finished call shows.
    public var buildID: String?
    /// A running call streams the chat's current build instead.
    public var isRunning: Bool
    /// `WorkspaceAgentLogSection` follows the build log: create and start
    /// calls, not stop calls, whose build no agent waits for.
    public var showsAgentLogs = false
}

/// The expandable content of a card.
public enum ToolBody: Hashable, Sendable {
    /// A shell transcript: output and error blocks. `runningSince` shows a
    /// live elapsed time while the command runs in the foreground.
    case terminal(command: String, blocks: [ExecuteRenderData.Block], runningSince: Timestamp?)
    /// A read-only file viewer.
    case file(path: String, content: String)
    /// One diff box per file.
    case diffs([ToolFileDiff])
    case markdown(String)
    /// Markdown still arriving, revealed at the smooth streaming cadence.
    case streamingMarkdown(String)
    /// The generic card's "Input" and "Output" boxes.
    case inputOutput(input: String?, output: String?)
    /// Plain detail text, red when it is an error.
    case text(String, isError: Bool)
    /// A listing, one row per entry.
    case rows([ToolRow])
    /// An inline image, such as a computer tool screenshot.
    case image(ToolImage)
    /// A workspace build log, loaded or streamed when shown.
    case buildLog(ToolBuildLog)
    /// Several sections stacked in order.
    case stack([ToolBody])
    /// Nested cards, one per member of a grouped call.
    indirect case cards([ToolPresentation])
}

/// A card the user acts on, drawn by its own view instead of the generic
/// tool card.
public enum ToolInteraction: Hashable, Sendable {
    case question(QuestionForm)
    case plan(PlanDocument)
}

/// The `ask_user_question` form (`AskUserQuestionTool.tsx`).
public struct QuestionForm: Hashable, Sendable {
    public var toolID: String
    /// The oldest call on a gathered card, which later calls do not change.
    var cardID: String
    /// Options the model labelled "other" are already removed.
    public var questions: [QuestionPrompt]
    public var status: ToolStatus
    /// No user message has come after the call.
    public var isOpen: Bool
    /// The text of the user message that answered it.
    public var previousResponseText: String?
    /// The answer is a secret, which must never be a chat message.
    public var isSecret = false
    /// The agent works on, and only an answer that names the call ends it.
    public var isAsync = false

    public init(toolID: String, questions: [QuestionPrompt], status: ToolStatus, isOpen: Bool, previousResponseText: String?) {
        self.toolID = toolID
        cardID = toolID
        self.questions = questions
        self.status = status
        self.isOpen = isOpen
        self.previousResponseText = previousResponseText
    }
}

/// The `propose_plan` card (`ProposePlanTool.tsx`).
public struct PlanDocument: Hashable, Sendable {
    public var filename: String
    /// Inline plan text from the result, else empty.
    public var content: String
    /// Set when the text must be fetched (`GET /api/v2/chats/files/{file}`).
    public var fileID: String?
    public var status: ToolStatus
    public var isError: Bool
}

/// A screen a tool card header links to.
public enum ToolLink: Hashable, Sendable {
    /// `safeBuildAgentChatPath` (`utils/navigation.ts:20-38`).
    case chat(id: String)
    /// `/@{owner}/{workspace}` (`CreateWorkspaceTool.tsx:38`).
    case workspace(owner: String, name: String)
    /// `/templates/{name}` (`ListTemplatesTool.tsx:58-59`).
    case template(name: String)
}

/// Text a tool card copies, with the web button's label.
public struct ToolCopy: Hashable, Sendable {
    public var label: String
    public var text: String
}

public struct ToolPresentation: Hashable, Sendable {
    /// An SF Symbol (docs/09 icon table, `tools/ToolIcon.tsx`).
    public var icon: String
    /// A known ACP client's logo, an asset drawn instead of `icon`
    /// (`ACPTool.tsx:107-111`).
    public var harnessIcon: String?
    /// The `icon_url` of the MCP server the tool belongs to, drawn instead
    /// of `icon` once it loads (`Tool.tsx`, `mcpServer?.icon_url`).
    public var mcpIcon: String?
    /// The tool and the MCP server that ran it, as far as the label does not
    /// name them. The opened card starts with it (DECISIONS P100).
    public var origin: String?
    /// Set on a `bash` call that ended. Its opened card shows the tools it ran.
    var innerCalls: InnerCallHost?
    /// A quiet line below the card says so.
    var waitsForClient = false
    /// The web's header label, also the start of the accessibility label.
    public var label: String
    /// Text after the label that stays whole while the label truncates:
    /// the command's duration (`ExecuteTool.tsx:95-99`).
    public var labelSuffix: String?
    var receiptTime: TimeInterval?
    var startedAt: Date?
    public var trailing: ToolTrailing?
    public var body: ToolBody?
    public var defaultState: ToolCardState
    /// The failure tooltip (`ToolCall.tsx:310-330`).
    public var errorMessage: String
    public var status: ToolStatus
    public var isError: Bool
    public var interaction: ToolInteraction?
    /// The header's open link (`ToolCall.HeaderActions`).
    public var link: ToolLink?
    /// The header's copy button (`ToolCall.HeaderActions`).
    public var copy: ToolCopy?
    public var preview: ToolPreviewAction?
    public var recording: ToolRecording?
    /// `hook_rewritten`: a lifecycle hook rewrote the call
    /// (`ToolCall.tsx:58-83`).
    public var hookRewritten = false

    public init(
        icon: String,
        label: String,
        labelSuffix: String? = nil,
        trailing: ToolTrailing? = nil,
        body: ToolBody? = nil,
        defaultState: ToolCardState = .collapsed,
        errorMessage: String,
        status: ToolStatus,
        isError: Bool,
        interaction: ToolInteraction? = nil,
        link: ToolLink? = nil,
        copy: ToolCopy? = nil,
        recording: ToolRecording? = nil
    ) {
        self.recording = recording
        self.interaction = interaction
        self.link = link
        self.copy = copy
        self.icon = icon
        self.label = label
        self.labelSuffix = labelSuffix
        self.trailing = trailing
        self.body = body
        self.defaultState = defaultState
        self.errorMessage = errorMessage
        self.status = status
        self.isError = isError
    }

    public var isRunning: Bool { status == .running }
    /// `ToolCall.tsx:159`: a failure shows once the call is not running.
    public var isFailed: Bool { !isRunning && (status == .error || isError) }
}

/// Builds a card for one tool, or nil when the tool renders nothing.
typealias ToolPresenter = @Sendable (MergedTool, ToolPresentationContext) -> ToolPresentation?

/// Every registered presenter. Each file contributes its own table so the
/// registry has no single file every tool must edit.
let toolPresenters: [String: ToolPresenter] = [
    coreToolPresenters,
    workspaceToolPresenters,
    agentToolPresenters,
    interactiveToolPresenters,
].reduce(into: [:]) { result, table in
    result.merge(table) { first, _ in first }
}

/// Dispatch (`tools/Tool.tsx:1178-1206`): sub-agent lifecycle names, then
/// the registry, then the generic card.
public func presentTool(_ tool: MergedTool, context: ToolPresentationContext = ToolPresentationContext()) -> ToolPresentation? {
    var presentation = presentRegisteredTool(tool, context: context)
    presentation?.hookRewritten = tool.hookRewritten == true
    presentation?.startedAt = tool.startedAt?.date
    if let label = presentation?.label { presentation?.origin = toolOrigin(tool, label: label, names: context.mcpNames) }
    // A preview has its own symbol.
    if tool.name != "open_preview" { presentation?.mcpIcon = tool.mcpServerConfigID.flatMap { context.mcpIcons[$0] } }
    if !tool.isShellCall {
        switch presentation?.trailing {
        case .diffStat?: break
        default: presentation?.receiptTime = tool.duration(execute: nil)
        }
    }
    if tool.name == "bash", tool.isShellCall, tool.status == .running || tool.result != nil, let messageID = tool.messageID {
        presentation?.innerCalls = InnerCallHost(messageID: messageID, bash: tool)
    }
    presentation?.waitsForClient = tool.waitsForClient(context)
    if context.isStale, presentation?.status == .running {
        presentation?.status = .completed
    }
    return presentation
}

extension MergedTool {
    func waitsForClient(_ context: ToolPresentationContext) -> Bool {
        context.waitsForClient && !context.isStale && name == "bash" && isShellCall && status == .running && providerExecuted != true
    }
}

private func toolOrigin(_ tool: MergedTool, label: String, names: [String: String]?) -> String? {
    let intent = formatModelIntentLabel(tool.modelIntent)
    let name = !intent.isEmpty && label == intent
        ? humanizeMCPToolName(slug: "", tool.name.components(separatedBy: "__").last ?? tool.name) : nil
    guard let id = nonEmpty(tool.mcpServerConfigID), let names else { return name }
    let server = names[id].map { HiddenCharacters.shown($0, isFile: false) } ?? L10n.string("tool.origin.unlisted")
    return name.map { L10n.format("tool.origin.named", $0, server) } ?? L10n.format("tool.origin.through", server)
}

private func presentRegisteredTool(_ tool: MergedTool, context: ToolPresentationContext) -> ToolPresentation? {
    guard shouldRenderTool(name: tool.name, status: tool.status, args: tool.args, result: tool.result) else { return nil }
    // Sub-agent lifecycle calls render before the registry, mirroring
    // `tools/Tool.tsx:1250-1252`.
    if isSubagentToolName(tool.name) {
        return presentSubagentTool(tool, context)
    }
    if let presenter = toolPresenters[tool.name] {
        return presenter(tool, context)
    }
    return presentGenericTool(tool, context: context)
}

// MARK: Shared helpers

/// `getPathBasename`: the last path component, or the path itself, as it is shown.
func pathBasename(_ path: String) -> String {
    let path = HiddenCharacters.shown(path, isFile: false)
    let parts = path.split(separator: "/", omittingEmptySubsequences: true)
    return parts.last.map(String.init) ?? path
}

/// `asString(rec.error || rec.message)` on a result record.
func resultErrorText(_ result: JSONValue?) -> String {
    guard let record = result?.objectValue else { return "" }
    let error = asString(record["error"])
    return error.isEmpty ? asString(record["message"]) : error
}

/// `formatModelIntentLabel` (`tools/utils.ts:70-78`).
func formatModelIntentLabel(_ intent: String?) -> String {
    let text = intent?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    guard let first = text.first else { return "" }
    return first.uppercased() + text.dropFirst()
}

/// `formatShellDurationMs` (`tools/utils.ts:82-105`).
func formatShellDuration(milliseconds: Double?) -> String {
    guard let milliseconds, milliseconds >= 0, milliseconds < Double(Int.max) else { return "" }
    if milliseconds < 1000 { return "\(Int(milliseconds.rounded()))ms" }
    let seconds = roundToTenths(milliseconds / 1000)
    if seconds < 60 { return "\(formatTenths(seconds))s" }
    let minutes = roundToTenths(milliseconds / 60_000)
    if minutes < 60 { return "\(formatTenths(minutes))m" }
    return "\(formatTenths(roundToTenths(milliseconds / 3_600_000)))h"
}

private func roundToTenths(_ value: Double) -> Double { (value * 10).rounded() / 10 }

/// JavaScript prints 2.0 as "2".
private func formatTenths(_ value: Double) -> String {
    value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)
}

/// `summarizeParsedCommands` (`tools/utils.ts:694-732`).
func summarizeParsedCommands(_ parsed: [[String]]) -> String {
    let multiVerbTools: Set<String> = [
        "git", "gh", "kubectl", "docker", "podman", "npm", "pnpm", "yarn",
        "go", "cargo", "make", "helm", "terraform", "systemctl", "brew",
    ]
    var labels: [String] = []
    for entry in parsed {
        guard let program = entry.first, !program.isEmpty else { continue }
        let verb = entry.count > 1 ? entry[1] : ""
        let label = multiVerbTools.contains(program) && !verb.isEmpty ? "\(program) \(verb)" : program
        if labels.last != label { labels.append(label) }
    }
    return labels.joined(separator: ", ")
}

/// `JSON.stringify(value, null, 2)`. Keys are sorted, because decoded
/// objects do not keep their wire order.
func prettyJSON(_ value: JSONValue, indent: String = "") -> String {
    let inner = indent + "  "
    switch value {
    case .null: return "null"
    case .bool(let flag): return flag ? "true" : "false"
    case .number(let number):
        if number == number.rounded(), abs(number) < 1e15 { return String(Int64(number)) }
        return String(number)
    case .string(let text): return jsonQuoted(text)
    case .array(let items):
        guard !items.isEmpty else { return "[]" }
        let body = items.map { inner + prettyJSON($0, indent: inner) }.joined(separator: ",\n")
        return "[\n\(body)\n\(indent)]"
    case .object(let object):
        guard !object.isEmpty else { return "{}" }
        let body = object.keys.sorted().map { key in
            "\(inner)\(jsonQuoted(key)): \(prettyJSON(object[key] ?? .null, indent: inner))"
        }.joined(separator: ",\n")
        return "{\n\(body)\n\(indent)}"
    }
}

private func jsonQuoted(_ text: String) -> String {
    var out = "\""
    for scalar in text.unicodeScalars {
        switch scalar {
        case "\"": out += "\\\""
        case "\\": out += "\\\\"
        case "\n": out += "\\n"
        case "\r": out += "\\r"
        case "\t": out += "\\t"
        default:
            if scalar.value < 0x20 {
                out += String(format: "\\u%04x", scalar.value)
            } else {
                out.unicodeScalars.append(scalar)
            }
        }
    }
    return out + "\""
}
