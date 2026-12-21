import CoderModels
import Foundation

/// A chip inside a user message's inline content (`UserMessageContent.tsx:36-80`).
enum UserInlineChip: Hashable, Sendable {
    case skill(ChatSkillInvocationPart)
    case fileReference(ChatFileReferencePart)

    /// The chip's text: the skill alias or the file reference title.
    var text: String {
        switch self {
        case .skill(let part):
            skillAlias(source: part.skillSource, name: part.skillName)
        case .fileReference(let part):
            fileReferenceTitle(fileName: part.fileName, startLine: part.startLine, endLine: part.endLine)
        }
    }
}

/// A run of a user message's inline content: markdown text, or the chips
/// between two texts.
enum UserInlineSegment: Hashable, Sendable {
    case text(String)
    case chips([UserInlineChip])
}

/// `getUserMessageParts` (`UserMessageContent.tsx:89-96`) in order. The
/// chips of a run share one row; blank text between chips is dropped.
func userInlineSegments(_ blocks: [RenderBlock]) -> [UserInlineSegment] {
    var segments: [UserInlineSegment] = []
    var text = ""
    var chips: [UserInlineChip] = []
    func flushText() {
        if !isBlank(text) { segments.append(.text(text)) }
        text = ""
    }
    func flushChips() {
        if !chips.isEmpty { segments.append(.chips(chips)) }
        chips = []
    }
    for block in blocks {
        switch block {
        case .response(let value, _, _):
            text += value
            if !isBlank(text) { flushChips() }
        case .skillInvocation(let part):
            flushText()
            chips.append(.skill(part))
        case .fileReference(let part):
            flushText()
            chips.append(.fileReference(part))
        default:
            break
        }
    }
    flushText()
    flushChips()
    return segments
}

/// The copied text of a user message with chips: each chip's text, as the
/// web's inline nodes carry it, between the texts.
func userInlineCopyText(_ segments: [UserInlineSegment]) -> String {
    segments.flatMap { segment -> [String] in
        switch segment {
        case .text(let text): [text.trimmingCharacters(in: .whitespacesAndNewlines)]
        case .chips(let chips): chips.map(\.text)
        }
    }
    .filter { !$0.isEmpty }
    .joined(separator: " ")
}

/// `getFileReferenceDisplay` title (`fileReferenceDisplay.ts:14-29`):
/// `{fileName}:L{start}` or `{fileName}:L{start}-L{end}`.
func fileReferenceTitle(fileName: String, startLine: Int, endLine: Int) -> String {
    let lines = startLine == endLine ? "L\(startLine)" : "L\(startLine)-L\(endLine)"
    return "\(fileName):\(lines)"
}
