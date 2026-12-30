import CoderModels
import Foundation

/// One piece of a queued row's preview: text or a skill chip.
enum QueuedPreviewPart: Hashable, Sendable {
    case text(String)
    case skill(source: ChatSkillSource, name: String)
}

/// `getQueuedMessageInfo` (`QueuedMessagesList.tsx:50-72`).
struct QueuedMessageInfo: Hashable, Sendable {
    var previewParts: [QueuedPreviewPart] = []
    var attachmentCount = 0
    var hookNotices: [String] = []

    init(_ message: ChatQueuedMessage) {
        for (index, part) in message.content.enumerated() {
            switch part {
            case .file, .workspaceFileReference:
                attachmentCount += 1
            case .text(let text):
                let value = index == 0 && (text.origin == nil || text.origin == "user")
                    ? parseAsyncAnswer(text.text)?.body ?? text.text : text.text
                // A blank line after a chip still ends the preview's first line.
                if !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || (!previewParts.isEmpty && value.contains("\n")) {
                    previewParts.append(.text(value))
                }
            case .skillInvocation(let skill):
                previewParts.append(.skill(source: skill.skillSource, name: skill.skillName))
            case .hookNotice(let notice):
                if !notice.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    hookNotices.append(notice.text)
                }
            default:
                break
            }
        }
    }
}

/// `getFirstLinePreview` (`QueuedMessagesList.tsx:74-97`): the parts up to
/// the first line break, trimming text only after the cut.
func firstLinePreview(_ parts: [QueuedPreviewPart]) -> (parts: [QueuedPreviewPart], isTruncated: Bool) {
    var firstLine: [QueuedPreviewPart] = []
    for (index, part) in parts.enumerated() {
        guard case .text(let raw) = part else {
            firstLine.append(part)
            continue
        }
        let text = firstLine.isEmpty ? String(raw.drop(while: \.isWhitespace)) : raw
        let breakIndex = text.firstIndex(of: "\n")
        let line = breakIndex.map { String(text[..<$0]) } ?? text
        let trimmedLine = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedLine.isEmpty { firstLine.append(.text(trimmedLine)) }
        if let breakIndex {
            let rest = text[breakIndex...].trimmingCharacters(in: .whitespacesAndNewlines)
            return (firstLine, !rest.isEmpty || index < parts.count - 1)
        }
    }
    return (firstLine, false)
}

/// The row's one-line preview as plain text, "[Queued message]" when it has
/// no text or chip.
func queuedMessagePreviewText(_ info: QueuedMessageInfo) -> String {
    guard !info.previewParts.isEmpty else { return L10n.string("queue.placeholder") }
    let preview = firstLinePreview(info.previewParts)
    let joined = preview.parts.map { part in
        switch part {
        case .text(let text): text
        case .skill(let source, let name): skillAlias(source: source, name: name)
        }
    }.joined(separator: " ")
    return preview.isTruncated ? "\(joined)\u{2026}" : joined
}
