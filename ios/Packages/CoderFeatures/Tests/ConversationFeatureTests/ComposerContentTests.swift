import CoderAPI
import CoderModels
import Foundation
import Testing
@testable import ConversationFeature

/// Content builders, file name sanitizing, media type rules, image budgets,
/// attachment errors and edit payloads from `chatInputContent.ts`,
/// `pendingContent.ts`, `messageParsing.ts`, `chatAttachments.ts`,
/// `fileAttachmentLimits.ts`, `imageBudget.ts`, `useChatDraftAttachments.ts`
/// and `submitChatTurn.ts`.
@Suite("Composer content")
struct ComposerContentTests {
    @Test("sanitizeChatFileName replaces unsafe characters and collapses runs")
    func fileNameSanitizing() {
        #expect(sanitizeChatFileName("foo (final).pdf") == "foo_final_.pdf")
        #expect(sanitizeChatFileName("a  b.txt") == "a_b.txt")
        #expect(sanitizeChatFileName("résumé.pdf") == "résumé.pdf")
        #expect(sanitizeChatFileName("../etc/passwd") == "etc_passwd")
        #expect(sanitizeChatFileName("___") == "file")
        #expect(sanitizeChatFileName("...") == "file")
        #expect(sanitizeChatFileName("a__b") == "a_b")
        #expect(sanitizeChatFileName("日本語.png") == "日本語.png")
    }

    @Test("imageBudgetForProvider gives Anthropic its inline cap and everything else the chat limit")
    func imageBudgets() {
        let anthropicBudget = 5_242_880 - 16 * 1024
        let defaultBudget = 10_485_760 - 16 * 1024
        #expect(imageBudgetForProvider("anthropic") == anthropicBudget)
        #expect(imageBudgetForProvider(" Bedrock ") == anthropicBudget)
        #expect(imageBudgetForProvider("openai") == defaultBudget)
        #expect(imageBudgetForProvider(nil) == defaultBudget)
    }

    @Test("Only raster images count as pictures")
    func rasterImageMediaTypes() {
        #expect(isRasterImageMediaType("image/png") == true)
        #expect(isRasterImageMediaType("image/jpeg") == true)
        #expect(isRasterImageMediaType("image/svg+xml") == false)
        #expect(isRasterImageMediaType("text/plain") == false)
    }

    @Test("An unknown media type still counts as a chat attachment")
    func chatAttachmentMediaTypes() {
        #expect(isChatAttachmentMediaType("") == true)
        #expect(isChatAttachmentMediaType("application/octet-stream") == true)
        #expect(isChatAttachmentMediaType("application/pdf") == true)
        #expect(isChatAttachmentMediaType("text/markdown") == true)
        #expect(isChatAttachmentMediaType("application/zip") == false)
        #expect(isChatAttachmentMediaType("video/mp4") == false)
    }

    @Test("buildChatInputContent orders chips, text, chat files and workspace files")
    func inputContent() {
        #expect(buildChatInputContent(ComposerTurn(message: "  ")) == [])
        #expect(buildChatInputContent(ComposerTurn(message: "hi")) == [.text("hi")])
        let chips = ComposerTurn(
            message: "go",
            chips: [.skill(source: .personal, name: "deploy")]
        )
        #expect(buildChatInputContent(chips) == [
            .skillInvocation(source: .personal, name: "deploy"),
            .text("go"),
        ])
        let turn = ComposerTurn(
            message: "",
            attachments: [
                ComposerAttachment(name: "a.png", mediaType: "image/png", size: 3, route: .chatFile, status: .uploaded, fileID: "f1"),
                ComposerAttachment(
                    name: "x.zip",
                    mediaType: "",
                    size: 9,
                    route: .workspace,
                    status: .uploaded,
                    workspaceFile: WorkspaceFileRef(
                        path: "/home/coder/x.zip",
                        name: "x.zip",
                        size: 9,
                        mediaType: "",
                        workspaceID: "ws1"
                    )
                ),
            ]
        )
        #expect(buildChatInputContent(turn) == [
            .file(fileID: "f1"),
            .workspaceFileReference(path: "/home/coder/x.zip", name: "x.zip", size: 9, mediaType: "application/octet-stream", workspaceID: "ws1"),
        ])
    }

    @Test("A line comment sends its file reference, then its text, before the message")
    func lineCommentContent() {
        let comment = ComposerLineComment(fileName: "a/runner.go", startLine: 4, endLine: 5, content: "x\ny", text: "Use the clock")
        let turn = ComposerTurn(message: "Thanks", chips: [.lineComment(comment)])
        #expect(buildChatInputContent(turn) == [
            .fileReference(fileName: "a/runner.go", startLine: 4, endLine: 5, content: "x\ny"),
            .text("Use the clock"),
            .text("Thanks"),
        ])
    }

    @Test("buildPendingContent resolves file media types and reuses original parts")
    func pendingContent() {
        #expect(buildPendingContent([.text("hi")], original: nil, mediaTypes: [:]) == [.text(ChatTextPart(text: "hi"))])
        #expect(
            buildPendingContent([.file(fileID: "f1")], original: nil, mediaTypes: ["f1": "image/png"])
                == [.file(ChatFilePart(mediaType: "image/png", fileID: "f1"))]
        )
        #expect(
            buildPendingContent([.file(fileID: "f1")], original: nil, mediaTypes: [:])
                == [.file(ChatFilePart(mediaType: "application/octet-stream", fileID: "f1"))]
        )
        let original: [ChatMessagePart] = [.file(ChatFilePart(mediaType: "image/jpeg", name: "cat.jpg", fileID: "f1"))]
        #expect(buildPendingContent([.file(fileID: "f1")], original: original, mediaTypes: [:]) == original)
    }

    @Test("editableContentPayload joins text, collects chips and keeps only allowlisted files")
    func editablePayload() {
        let content: [ChatMessagePart] = [
            .text(ChatTextPart(text: "Hello ")),
            .skillInvocation(ChatSkillInvocationPart(skillName: "deploy", skillSource: .org)),
            .text(ChatTextPart(text: "world")),
            .file(ChatFilePart(mediaType: "image/png", fileID: "f1")),
            .file(ChatFilePart(mediaType: "video/mp4", fileID: "f2")),
        ]
        let payload = editableContentPayload(content)
        #expect(payload.content.text == "Hello world")
        #expect(payload.content.chips == [.skill(source: .org, name: "deploy")])
        #expect(payload.fileParts == [.file(ChatFilePart(mediaType: "image/png", fileID: "f1"))])
        let empty = editableContentPayload(nil)
        #expect(empty.content.text == "")
        #expect(empty.content.chips == [])
        #expect(empty.fileParts == [])
    }

    @Test("ComposerAttachment(existing:) rebuilds edit attachments and drops the rest")
    func existingAttachments() throws {
        let text = try #require(ComposerAttachment(
            existing: .file(ChatFilePart(mediaType: "text/plain", fileID: "f1")),
            index: 2,
            workspaceID: nil
        ))
        #expect(text.name == "attachment-2.txt")
        #expect(text.mediaType == "text/plain")
        #expect(text.route == .chatFile)
        #expect(text.status == .uploaded)
        #expect(text.fileID == "f1")

        let webp = try #require(ComposerAttachment(
            existing: .file(ChatFilePart(mediaType: "image/webp", fileID: "f3")),
            index: 0,
            workspaceID: nil
        ))
        #expect(webp.name == "attachment-0.webp")

        #expect(ComposerAttachment(existing: .file(ChatFilePart(mediaType: "text/plain")), index: 0, workspaceID: "ws1") == nil)

        let workspacePart = ChatWorkspaceFileReferencePart(
            workspaceFilePath: "/home/coder/x.zip",
            workspaceFileName: "x.zip",
            workspaceFileSize: 9,
            workspaceFileWorkspaceID: "ws1"
        )
        let ref = try #require(ComposerAttachment(
            existing: .workspaceFileReference(workspacePart),
            index: 1,
            workspaceID: "ws1"
        ))
        #expect(ref.route == .workspace)
        #expect(ref.status == .uploaded)
        #expect(ref.name == "x.zip")
        #expect(ref.mediaType == "application/octet-stream")
        #expect(ref.workspaceFile?.path == "/home/coder/x.zip")
        #expect(ComposerAttachment(existing: .workspaceFileReference(workspacePart), index: 1, workspaceID: "ws2") == nil)
        #expect(ComposerAttachment(existing: .workspaceFileReference(workspacePart), index: 1, workspaceID: nil) == nil)
    }

    @Test("The too large error names the actual and maximum sizes")
    func tooLargeError() {
        #expect(attachmentTooLargeError(15_728_640) == "File too large (15.0 MiB). Maximum is 10 MiB.")
    }

    @Test("attachmentUploadError appends the envelope detail and falls back")
    func uploadErrors() {
        func http(_ message: String, _ detail: String?) -> APIError {
            .http(status: 400, response: APIErrorResponse(message: message, detail: detail), body: nil)
        }
        #expect(attachmentUploadError(http("Bad file", "Type not allowed")) == "Bad file. Type not allowed")
        #expect(attachmentUploadError(http("Bad file.", "Type not allowed")) == "Bad file. Type not allowed")
        #expect(attachmentUploadError(http("Bad file", nil)) == "Bad file")
        #expect(attachmentUploadError(APIError.transport(code: -1, description: "x")) == "Upload failed")
    }

    @Test("resolveEditModelConfigID overrides only a changed selectable model or an unavailable one")
    func editModelConfigID() {
        let options = [
            ModelSelectorOption(id: "m1", provider: "anthropic", providerID: "provider-1", model: "claude-opus", displayName: "Claude Opus"),
            ModelSelectorOption(id: "m2", provider: "openai", providerID: "provider-2", model: "gpt-6", displayName: "GPT-6"),
        ]
        #expect(resolveEditModelConfigID(picker: nil, original: "m1", options: options) == nil)
        #expect(resolveEditModelConfigID(picker: "m1", original: "m1", options: options) == nil)
        #expect(resolveEditModelConfigID(picker: "m2", original: "m1", options: options) == "m2")
        #expect(resolveEditModelConfigID(picker: "m2", original: "gone", options: options) == "m2")
        #expect(resolveEditModelConfigID(picker: "m2", original: nil, options: options) == nil)
        #expect(resolveEditModelConfigID(picker: "m2", original: "00000000-0000-0000-0000-000000000000", options: options) == nil)
    }
}