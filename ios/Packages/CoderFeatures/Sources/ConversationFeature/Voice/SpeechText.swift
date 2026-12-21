import Foundation
import MarkdownKit

/// What voice mode reads aloud for a markdown answer: one utterance per
/// paragraph, heading, list item or placeholder.
public func speechUtterances(fromMarkdown source: String) -> [String] {
    blocksUtterances(parseMarkdown(source))
}

private func blocksUtterances(_ blocks: [MarkdownBlock]) -> [String] {
    blocks.flatMap(blockUtterance).filter { !$0.isEmpty }
}

private func blockUtterance(_ block: MarkdownBlock) -> [String] {
    switch block {
    case let .paragraph(inlines), let .heading(_, inlines):
        return [inlineText(inlines)]
    case let .code(_, text):
        let lines = text.isEmpty ? 0 : text.components(separatedBy: "\n").count
        let key = lines == 1 ? "voice.speech.code.one" : "voice.speech.code.other"
        return [L10n.format(key, lines)]
    case let .list(_, _, items):
        return items.flatMap { item in blocksUtterances(item.blocks) }
    case let .quote(blocks):
        return blocksUtterances(blocks)
    case .table:
        return [L10n.string("voice.speech.table")]
    case .thematicBreak:
        return []
    }
}

private func inlineText(_ inlines: [MarkdownInline]) -> String {
    let raw = inlines.map(inlineText).joined()
    return raw
        .components(separatedBy: .whitespacesAndNewlines)
        .filter { !$0.isEmpty }
        .joined(separator: " ")
}

private func inlineText(_ inline: MarkdownInline) -> String {
    switch inline {
    case let .text(text):
        return text
    case let .code(code):
        return code
    case let .emphasis(children), let .strong(children), let .strikethrough(children), let .link(_, children):
        return children.map(inlineText).joined()
    case .image:
        return L10n.string("voice.speech.image")
    case .lineBreak:
        return " "
    }
}