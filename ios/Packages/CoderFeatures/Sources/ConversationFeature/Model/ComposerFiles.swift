import Foundation

/// `maxTextPreviewSize` (`useChatDraftAttachments.ts:31`).
let maxTextPreviewBytes = 1024 * 1024

/// The text a local file's tile shows and "Paste inline" inserts: only
/// `text/plain` up to 1 MiB is read (`useChatDraftAttachments.ts:436-471`).
func composerTextContent(_ data: Data, mediaType: String) -> String? {
    guard mediaType == "text/plain", data.count <= maxTextPreviewBytes else { return nil }
    return String(decoding: data, as: UTF8.self)
}

/// A composer whose `text/plain` chips can paste their text inline.
@MainActor
protocol InlinePasteHost: SlashMenuHost {
    func removeAttachment(_ id: UUID)
}

extension InlinePasteHost {
    /// `handleInlineText` (`AgentChatInput.tsx:667-675`): the file's text
    /// replaces the selection (in characters), or goes at the end without
    /// one, and the chip goes away.
    func pasteInline(_ id: UUID, text inserted: String, replacing selection: Range<Int>?) {
        let count = text.count
        let range = selection.map { min($0.lowerBound, count)..<min($0.upperBound, count) } ?? count..<count
        let start = text.index(text.startIndex, offsetBy: range.lowerBound)
        let end = text.index(start, offsetBy: range.count)
        text.replaceSubrange(start..<end, with: inserted)
        caretRequest = ComposerCaretRequest(offset: range.lowerBound + inserted.count)
        removeAttachment(id)
    }

    /// "Paste inline" on text that may need loading first. A failed load
    /// shows the web's preview error (`AttachmentPreview.tsx:75-114`,
    /// `fetchTextAttachment.ts:50-61`) and keeps the chip. The selection is
    /// read after the load, since the caret may move meanwhile.
    func pasteInline(_ id: UUID, loading text: () async -> String?, replacing selection: () -> Range<Int>?) async {
        guard let inserted = await text() else {
            showNotice(L10n.string("composer.attachment.previewFailed"), style: .error)
            return
        }
        pasteInline(id, text: inserted, replacing: selection())
    }
}

extension ComposerModel: InlinePasteHost {}
extension NewChatModel: InlinePasteHost {}
