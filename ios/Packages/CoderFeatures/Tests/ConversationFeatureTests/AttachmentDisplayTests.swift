import CoderModels
import Foundation
import Testing
@testable import ConversationFeature

/// Attachment naming, message attachment grouping and turn pill placement
/// from `AttachmentBlocks.tsx`, `messageHelpers.ts:318-428` and
/// `workingBlockGrouping.ts`.
@Suite("Attachment display")
struct AttachmentDisplayTests {
    private func message(
        _ id: Int64, _ role: ChatMessageRole, _ parts: [ChatMessagePart]
    ) throws -> ChatMessage {
        let json = """
        {
            "id": \(id), "chat_id": "c", "created_at": "2026-01-01T00:00:00Z",
            "role": "\(role.rawValue)", "content": []
        }
        """
        var decoded = try WireJSON.decoder.decode(ChatMessage.self, from: Data(json.utf8))
        decoded.content = parts
        return decoded
    }

    private func file(
        _ mediaType: String, _ name: String? = nil, fileID: String? = nil, data: String? = nil
    ) -> ChatFilePart {
        ChatFilePart(mediaType: mediaType, name: name, data: data, fileID: fileID)
    }

    private func entry(_ message: ChatMessage) -> ParsedMessageEntry {
        ParsedMessageEntry(message: message, parsed: parseMessageContent(message.content))
    }

    private func rows(_ messages: [ChatMessage]) -> [TimelineRow] {
        assignTimelineRows(messages.map(entry), hasLiveAssistant: false)
    }

    // MARK: Display names

    @Test("Display name falls back to a kind label only when the name is blank")
    func displayNames() {
        #expect(attachmentDisplayName(mediaType: "image/png", name: "shot.png") == "shot.png")
        #expect(attachmentDisplayName(mediaType: "image/png", name: "  ") == L10n.string("attachment.image"))
        #expect(attachmentDisplayName(mediaType: "text/plain", name: nil) == L10n.string("attachment.pastedText"))
        #expect(attachmentDisplayName(mediaType: "text/markdown", name: nil) == L10n.string("attachment.pastedText"))
        #expect(attachmentDisplayName(mediaType: "text/csv", name: nil) == L10n.string("attachment.pastedText"))
        #expect(attachmentDisplayName(mediaType: "application/json", name: nil) == L10n.string("attachment.pastedText"))
        #expect(attachmentDisplayName(mediaType: "application/pdf", name: nil) == L10n.string("attachment.file"))
        // SVG is text for the model, never a raster picture.
        #expect(attachmentDisplayName(mediaType: "image/svg+xml", name: nil) == L10n.string("attachment.file"))
    }

    // MARK: Download names

    @Test("Download names fill a missing extension from the media type")
    func downloadNames() {
        #expect(attachmentDownloadName(mediaType: "image/png", name: nil) == "attachment.png")
        #expect(attachmentDownloadName(mediaType: "application/octet-stream", name: "") == "attachment.bin")
        #expect(attachmentDownloadName(mediaType: "text/markdown", name: "notes") == "notes.md")
        #expect(attachmentDownloadName(mediaType: "application/pdf", name: "report.pdf") == "report.pdf")
        #expect(attachmentDownloadName(mediaType: "image/png", name: ".gitignore") == ".gitignore")
        // A mapped type wins over the name even when the name has an extension.
        #expect(attachmentDownloadName(mediaType: "text/csv", name: nil) == "attachment.csv")
        // An unmapped application subtype is not assumed to be an extension.
        #expect(attachmentDownloadName(mediaType: "application/x-unknown", name: nil) == "attachment.xunk")
        #expect(attachmentDownloadName(mediaType: "foo", name: nil) == "attachment")
        #expect(attachmentDownloadName(mediaType: "application/x-unknown", name: "run") == "run")
    }

    // MARK: Badge labels

    @Test("Badge labels show the extension in caps, or nothing for a generic file")
    func badgeLabels() {
        #expect(attachmentBadgeLabel(mediaType: "application/pdf", name: nil) == "PDF")
        #expect(attachmentBadgeLabel(mediaType: "image/svg+xml", name: nil) == "SVG")
        #expect(attachmentBadgeLabel(mediaType: "application/x-unknown", name: nil) == "XUNK")
        #expect(attachmentBadgeLabel(mediaType: "foo", name: nil) == "")
        #expect(attachmentBadgeLabel(mediaType: "image/png", name: "unmapped.type") == "TYPE")
    }

    // MARK: Message attachments

    @Test("Parts without a file ID and without inline data produce no attachment")
    func messageFileAttachmentsSkipsEmptyParts() throws {
        var user = try message(7, .user, [
            .file(file("image/png", fileID: "f1")),
            .file(file("image/png", "inline.png", data: "aGk=")),
            .file(file("image/png", "empty.png", fileID: "", data: "")),
            .text(ChatTextPart(text: "here")),
            .file(file("image/png", "no-payload.png")),
        ])
        user.createdBy = "viewer"
        let attachments = messageFileAttachments(user)
        #expect(attachments.map(\.createdBy) == ["viewer", "viewer"])
        #expect(attachments.map(\.id) == ["7:0", "7:1"])
        #expect(attachments[0].role == .user)
        #expect(attachments[0].file.fileID == "f1")
    }

    @Test("User and assistant attachments come back newest first")
    func messageAttachmentsOrder() throws {
        let older = try message(1, .user, [.file(file("image/png", fileID: "f1"))])
        let tool = try message(2, .tool, [.file(file("image/png", fileID: "f2"))])
        let newer = try message(3, .assistant, [.file(file("application/pdf", fileID: "f3"))])
        let attachments = messageAttachments([older, tool, newer])
        #expect(attachments.map(\.id) == ["3:0", "1:0"])
    }

    @Test("Earlier attachments key like loaded attachments")
    func earlierAttachments() {
        let attachment = ChatAttachment(
            messageID: 9, partIndex: 2, role: .assistant, file: file("image/png", fileID: "f1")
        )
        let attachments = earlierMessageAttachments([attachment])
        #expect(attachments.map(\.id) == ["9:2"])
    }

    // MARK: Evicted file IDs

    private func metadata(_ id: String) throws -> ChatFileMetadata {
        try WireJSON.decoder.decode(
            ChatFileMetadata.self,
            from: Data("""
            {"id":"\(id)","owner_id":"o","organization_id":"org","name":"\(id).png",
            "mime_type":"image/png","size_bytes":1,"created_at":"2026-01-01T00:00:00Z"}
            """.utf8)
        )
    }

    @Test("Nil chat files evict nothing")
    func evictedNil() throws {
        let referenced = try message(1, .assistant, [
            .toolResult(ChatToolResultPart(result: .object(["recording_file_id": .string("r1")])))
        ])
        #expect(deriveEvictedFileIDs(entries: [entry(referenced)], chatFiles: nil).isEmpty)
    }

    @Test("A reference before the newest linked one that the record lacks is evicted")
    func evictedBeforeNewest() throws {
        let chatFiles = [try metadata("f2")]
        let parts: [ChatMessagePart] = [
            .file(file("image/png", fileID: "f1")),
            .file(file("image/png", fileID: "f2")),
            .file(file("image/png", fileID: "f3")),
        ]
        let evicted = deriveEvictedFileIDs(entries: [entry(try message(1, .assistant, parts))], chatFiles: chatFiles)
        #expect(evicted == ["f1"])
    }

    @Test("Earlier IDs the record lacks are evicted")
    func evictedEarlierIDs() throws {
        let chatFiles = [try metadata("f1")]
        let parts: [ChatMessagePart] = [.file(file("image/png", fileID: "f1"))]
        let evicted = deriveEvictedFileIDs(
            entries: [entry(try message(1, .assistant, parts))],
            chatFiles: chatFiles,
            earlierFileIDs: ["e1", "f1"]
        )
        #expect(evicted == ["e1"])
    }

    // MARK: Turn pills

    @Test("A finished turn's pill gathers the turn's assistant files on its last answer row")
    func pillOnFinishedTurn() throws {
        let user = try message(1, .user, [.text(ChatTextPart(text: "hi"))])
        let working = try message(2, .assistant, [
            .reasoning(ChatReasoningPart(text: "thinking")),
            .toolCall(ChatToolCallPart(toolCallID: "t1", toolName: "execute")),
            .file(file("image/png", fileID: "f1")),
        ])
        let answer = try message(3, .assistant, [
            .text(ChatTextPart(text: "done")),
            .file(file("application/pdf", fileID: "f2")),
        ])
        let byRow = turnAttachmentsByRow(rows([user, working, answer]), options: TurnPillOptions())
        let key = displayMessageKey(entry(answer))
        #expect(byRow.count == 1)
        #expect(byRow[key]?.map(\.id) == ["2:2", "3:1"])
    }

    @Test("The newest turn of an active chat with no answer hosts no pill")
    func activeTurnWithoutAnswer() throws {
        let user = try message(1, .user, [.text(ChatTextPart(text: "hi"))])
        let working = try message(2, .assistant, [.file(file("image/png", fileID: "f1"))])
        let byRow = turnAttachmentsByRow(
            rows([user, working]),
            options: TurnPillOptions(isChatActive: true)
        )
        #expect(byRow.isEmpty)
    }

    @Test("A context boundary row cannot host the pill")
    func contextBoundaryCannotHost() throws {
        let user = try message(1, .user, [.text(ChatTextPart(text: "hi"))])
        let boundary = try message(2, .assistant, [
            .toolResult(ChatToolResultPart(toolName: "chat_cleared", result: .object(["ok": .bool(true)])))
        ])
        let byRow = turnAttachmentsByRow(
            rows([user, boundary]),
            options: TurnPillOptions(isChatActive: true, isCompacting: true)
        )
        #expect(byRow.isEmpty)
    }

    @Test("A text's preview is its first lines, without leading blank ones", arguments: [
        ("\n  \na\r\n\n  b\nc", "a\n\n  b"), ("", nil), (" \n\n", nil), (String(repeating: "x", count: 5000), String(repeating: "x", count: 80)),
    ])
    func textPreview(content: String, expected: String?) throws {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try Data(content.utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(textFilePreview(at: url, maxLines: 3) == expected)
    }
}
