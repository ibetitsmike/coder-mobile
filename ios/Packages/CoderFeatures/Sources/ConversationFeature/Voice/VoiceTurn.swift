import CoderModels
import Foundation

/// What voice mode reads when a turn ends: the
/// final answer, one line for the tool calls, the plan's tap prompt, and
/// the open questions to answer by voice.
public struct VoiceTurnReading: Hashable, Sendable {
    public var utterances: [String]
    public var secretLines: [String] = []
    /// A question from an earlier turn stays on its card: read again after every turn, it would take each spoken message for its answer.
    public var question: QuestionForm?
    /// The last turn asked for a secret. What is said next must not be sent.
    public var asksForSecret = false
}

/// The turn is everything after the last user message. The answer is the
/// text after its last tool call, as the narration before it was the
/// agent thinking aloud.
public func voiceTurnReading(_ entries: [ParsedMessageEntry]) -> VoiceTurnReading {
    let start = (entries.lastIndex { $0.message.role == .user }).map { $0 + 1 } ?? entries.startIndex
    let turn = entries[start...].filter { $0.message.role == .assistant }

    var answer: [String] = []
    var tools: [MergedTool] = []
    for entry in turn {
        let byID = Dictionary(entry.parsed.tools.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for block in entry.parsed.blocks {
            switch block {
            case .response(let text, _, _):
                answer.append(text)
            case .tool(let id):
                if let tool = byID[id] { tools.append(tool) }
                answer = []
            default:
                break
            }
        }
    }

    var utterances = speechUtterances(fromMarkdown: answer.joined(separator: "\n\n"))
    let steps = tools.filter { !interactiveToolNames.contains($0.name) }
    if !steps.isEmpty {
        utterances.append(toolSummary(steps: steps.count, files: changedFiles(steps).count))
    }
    if tools.contains(where: { $0.name == "propose_plan" && !$0.isError }) {
        utterances.append(L10n.string("voice.plan.ready"))
    }
    if askedForWorkspace(entries) != nil {
        utterances.append(L10n.string("workspaceRequest.title"))
    }
    let question = openQuestions(entries, timeline: buildAskUserQuestionTimeline(entries))?.form
    let isFresh = question.map { form in
        turn.flatMap(\.parsed.tools).contains { $0.id == form.toolID }
    } ?? false
    let asksForSecret = isFresh && question?.isSecret == true
    let freshSecretLines = asksForSecret ? question.map(secretLines) ?? [] : []
    if asksForSecret {
        utterances += freshSecretLines
    }
    return VoiceTurnReading(
        utterances: utterances,
        secretLines: freshSecretLines,
        question: isFresh && question?.isSecret == false ? question : nil,
        asksForSecret: asksForSecret
    )
}

func secretLines(_ form: QuestionForm) -> [String] {
    form.questions.map(\.question) + [L10n.string("voice.question.secret")]
}

/// The step line for a tool that just started, as its card names it. A
/// command is named by its leading words ("Running go test"), not read out
/// whole. A `bash` call says what it does.
public func voiceStepLine(_ tool: MergedTool, context: ToolPresentationContext) -> String? {
    guard !interactiveToolNames.contains(tool.name) else { return nil }
    if tool.isShellCall {
        let description = tool.shellDescription
        if !description.isEmpty { return description }
        let words = ExecuteRenderData(tool).command
            .split(whereSeparator: \.isWhitespace)
            .prefix { !$0.hasPrefix("-") && !$0.contains("/") && !$0.contains("=") }
            .prefix(3)
        return words.isEmpty ? nil : L10n.format("voice.step.running", words.joined(separator: " "))
    }
    guard let label = presentTool(tool, context: context)?.label, !label.isEmpty else { return nil }
    return label
}

let interactiveToolNames: Set<String> = ["ask_user_question", "propose_plan", requestWorkspaceTool]

private func changedFiles(_ tools: [MergedTool]) -> Set<String> {
    var paths: Set<String> = []
    for tool in tools where !tool.isError {
        switch tool.name {
        case "write_file":
            let path = asString(parseArgs(tool.args)?["path"]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !path.isEmpty { paths.insert(path) }
        case "edit_files":
            paths.formUnion(parseEditFilesArgs(tool.args).map(\.path))
        default:
            break
        }
    }
    return paths
}

private func toolSummary(steps: Int, files: Int) -> String {
    let ran = L10n.format(steps == 1 ? "voice.summary.step.one" : "voice.summary.step.other", steps)
    guard files > 0 else { return ran + "." }
    return L10n.format("voice.summary.withFiles", ran, L10n.format(files == 1 ? "voice.summary.file.one" : "voice.summary.file.other", files))
}
