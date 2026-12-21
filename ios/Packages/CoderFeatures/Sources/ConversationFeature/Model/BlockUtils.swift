import CoderModels
import Foundation

// Ports of AP/components/ChatConversation/blockUtils.ts and the block helpers
// in messageParsing.ts. Functions that the web compares by identity
// (`blocks === nextState.blocks`) return nil here when nothing changed.

enum TextBlockKind {
    case response
    case thinking
}

/// JavaScript truthiness for an optional string: nil and "" are false.
func nonEmpty(_ value: String?) -> String? {
    guard let value, !value.isEmpty else { return nil }
    return value
}

/// JavaScript truthiness for a JSON value that may be absent.
func isTruthy(_ value: JSONValue?) -> Bool {
    switch value {
    case nil, .null?: false
    case .bool(let flag)?: flag
    case .number(let number)?: number != 0 && !number.isNaN
    case .string(let string)?: !string.isEmpty
    case .array?, .object?: true
    }
}

/// `String.prototype.trim` is empty.
func isBlank(_ text: String) -> Bool {
    text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
}

private func textBlock(_ kind: TextBlockKind, _ text: String, narration: Bool) -> RenderBlock {
    switch kind {
    case .response: .response(text: text, narration: narration)
    case .thinking: .thinking(text: text)
    }
}

/// Appends a text or thinking block, merging with the previous block when the
/// kinds match. Text never merges across a provider-executed call or between
/// narration and an answer. Whitespace-only text extends a matching block but
/// never starts one, because models stream paragraph breaks as separate
/// deltas (`blockUtils.ts:16-51`).
func appendTextBlock(
    _ blocks: [RenderBlock],
    _ kind: TextBlockKind,
    _ text: String,
    narration: Bool = false
) -> [RenderBlock]? {
    var lastText: String?
    var keepsApart = false
    switch (blocks.last, kind) {
    case (.response(let existing, let beforeProviderTool, let lastNarration)?, .response):
        lastText = existing
        keepsApart = beforeProviderTool || lastNarration != narration
    case (.thinking(let existing)?, .thinking):
        lastText = existing
    default:
        break
    }
    if let lastText, !keepsApart {
        if text.isEmpty { return nil }
        var next = blocks
        next[next.count - 1] = textBlock(kind, lastText + text, narration: narration)
        return next
    }
    if isBlank(text) { return nil }
    return blocks + [textBlock(kind, text, narration: narration)]
}

/// Appends answer text before a trailing block of citations, so citations
/// follow the text they cite (`blockUtils.ts:53-71`).
func appendResponseText(_ blocks: [RenderBlock], _ text: String, narration: Bool = false) -> [RenderBlock]? {
    guard let last = blocks.last, last.isSources else {
        return appendTextBlock(blocks, .response, text, narration: narration)
    }
    let head = Array(blocks.dropLast())
    guard let appended = appendTextBlock(head, .response, text, narration: narration) else { return nil }
    return appended + [last]
}

/// `messageParsing.ts:93-101`.
func ensureToolBlock(_ blocks: [RenderBlock], _ id: String) -> [RenderBlock] {
    if blocks.contains(where: { $0.toolID == id }) { return blocks }
    return blocks + [.tool(id: id)]
}

/// Marks the text before a hidden provider-executed call so later text starts
/// a new block. Skips citations that streamed after the text
/// (`messageParsing.ts:103-117`).
func markTextBeforeProviderTool(_ blocks: [RenderBlock]) -> [RenderBlock]? {
    guard let index = blocks.lastIndex(where: { !$0.isSources }),
          case .response(let text, let beforeProviderTool, let narration) = blocks[index],
          !beforeProviderTool
    else { return nil }
    var next = blocks
    next[index] = .response(text: text, beforeProviderTool: true, narration: narration)
    return next
}

/// One group in the timeline after sequential `read_file` calls are folded
/// (`blockUtils.ts:73-118`).
public enum TimelineRenderBlock: Hashable, Sendable {
    case block(RenderBlock)
    case toolGroup(ids: [String])
}

func groupSequentialReadFileBlocks(_ blocks: [RenderBlock], tools: [MergedTool]) -> [TimelineRenderBlock] {
    let toolByID = Dictionary(tools.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
    var grouped: [TimelineRenderBlock] = []
    var currentReadFileIDs: [String] = []

    func flush() {
        switch currentReadFileIDs.count {
        case 0: return
        case 1: grouped.append(.block(.tool(id: currentReadFileIDs[0])))
        default: grouped.append(.toolGroup(ids: currentReadFileIDs))
        }
        currentReadFileIDs = []
    }

    for block in blocks {
        if let id = block.toolID, toolByID[id]?.name == "read_file" {
            currentReadFileIDs.append(id)
            continue
        }
        flush()
        grouped.append(.block(block))
    }
    flush()
    return grouped
}
