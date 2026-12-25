import CoderModels
import Foundation
import ImageIO
import Testing
import UIKit
import UniformTypeIdentifiers
@testable import ConversationFeature

/// Text file chips and "Paste inline" (`AttachmentPreview.tsx:131-189`,
/// `AgentChatInput.tsx:667-675`, `useChatDraftAttachments.ts:436-471`).
@MainActor
@Suite("Composer files")
struct ComposerFilesTests {
    @Test("Only text/plain up to 1 MiB keeps its text")
    func textContentRule() {
        #expect(composerTextContent(Data("log".utf8), mediaType: "text/plain") == "log")
        let limit = Data(repeating: 0x61, count: maxTextPreviewBytes)
        #expect(composerTextContent(limit, mediaType: "text/plain")?.count == maxTextPreviewBytes)
        #expect(composerTextContent(limit + Data([0x61]), mediaType: "text/plain") == nil)
        #expect(composerTextContent(Data("# notes".utf8), mediaType: "text/markdown") == nil)
        #expect(composerTextContent(Data("{}".utf8), mediaType: "application/json") == nil)
    }

    @Test("A handed file carries its text or its thumbnail, not both")
    func handedFile() {
        var seen: [(String, Data?, String?)] = []
        let record = AttachHandler(
            attach: { name, _, _, preview, text, _ in seen.append((name, preview, text)) },
            attachPreparing: { name, _, _ in Issue.record("\(name) is not an image") }
        )
        handAttachment(Data("a\nb".utf8), name: "notes.txt", mediaType: "text/plain", to: record)
        handAttachment(Data("a\nb".utf8), name: "notes.md", mediaType: "text/markdown", to: record)
        #expect(seen.map(\.0) == ["notes.txt", "notes.md"])
        #expect(seen.map(\.2) == ["a\nb", nil])
        #expect(seen.allSatisfy { $0.1 == nil })
    }

    @Test("The open chat's chip keeps the text it was handed")
    func composerChipKeepsText() throws {
        let composer = try ComposerFixture().composer
        composer.attach(name: "notes.txt", mediaType: "text/plain", size: 3, textContent: "abc") { _ in AttachmentBytes(data: Data("abc".utf8)) }
        #expect(composer.attachments.map(\.textContent) == ["abc"])
    }

    @Test("Paste inline replaces the selection, moves the caret after it and removes the chip")
    func pasteInlineReplacesSelection() throws {
        let composer = try ComposerFixture().composer
        composer.attach(name: "notes.txt", mediaType: "text/plain", size: 5, textContent: "there") { _ in AttachmentBytes(data: Data("there".utf8)) }
        let id = try #require(composer.attachments.first?.id)
        composer.text = "Hello world!"
        composer.pasteInline(id, text: "there", replacing: 6..<11)
        #expect(composer.text == "Hello there!")
        #expect(composer.caretRequest?.offset == 11)
        #expect(composer.attachments.isEmpty)
    }

    @Test("Without a selection the text goes at the end; a stale one is clamped")
    func pasteInlineAtEnd() throws {
        let composer = try ComposerFixture().composer
        composer.text = "Logs:"
        composer.pasteInline(UUID(), text: " ok", replacing: nil)
        #expect(composer.text == "Logs: ok")
        #expect(composer.caretRequest?.offset == 8)
        composer.pasteInline(UUID(), text: "!", replacing: 40..<50)
        #expect(composer.text == "Logs: ok!")
        #expect(composer.caretRequest?.offset == 9)
    }

    @Test("Text that fails to load shows the preview error and keeps the chip; loaded text uses the selection after the load")
    func pasteInlineLoading() async throws {
        let composer = try ComposerFixture().composer
        composer.attach(name: "notes.txt", mediaType: "text/plain", size: 2) { _ in AttachmentBytes(data: Data("ok".utf8)) }
        let id = try #require(composer.attachments.first?.id)
        composer.text = "Logs:"
        await composer.pasteInline(id, loading: { nil }, replacing: { nil })
        #expect(composer.text == "Logs:")
        #expect(composer.attachments.map(\.id) == [id])
        #expect(composer.notice?.text == "Couldn't load preview. Select again to retry.")
        #expect(composer.notice?.style == .error)
        var caret = 0
        await composer.pasteInline(id, loading: { caret = 4; return " ok" }, replacing: { caret..<caret })
        #expect(composer.text == "Logs ok:")
        #expect(composer.attachments.isEmpty)
    }

    @Test("A clipboard item is named as it suggests, else from its type, with its file's extension")
    func pastedFileNames() {
        #expect(pastedFileName(suggested: "diagram", type: .png, fileExtension: "png") == "diagram.png")
        #expect(pastedFileName(suggested: "notes.txt", type: .plainText, fileExtension: "txt") == "notes.txt")
        #expect(pastedFileName(suggested: nil, type: .png, fileExtension: "png") == "image.png")
        #expect(pastedFileName(suggested: nil, type: .pdf, fileExtension: "pdf") == "PDF_document.pdf")
        #expect(pastedFileName(suggested: "", type: nil, fileExtension: "") == "file")
    }

    @Test("A pasted HEIC image goes up as JPEG, as a picked photo does")
    func pastedHEICImage() async throws {
        let board = UIPasteboard.withUniqueName()
        defer { UIPasteboard.remove(withName: board.name) }
        board.setData(try #require(Self.heicImage()), forPasteboardType: UTType.heic.identifier)
        let provider = try #require(ComposerClipboard.read(board, isPlainText: false).files.first)
        var handed: [(name: String, mediaType: String, prepare: @Sendable () async -> PreparedAttachment?)] = []
        let record = AttachHandler(
            attach: { name, _, _, _, _, _ in Issue.record("\(name) was handed as a file") },
            attachPreparing: { handed.append(($0, $1, $2)) }
        )
        await loadPastedFile(provider)?.hand(to: record)
        #expect(handed.map(\.name) == ["image.jpg"])
        #expect(handed.map(\.mediaType) == ["image/jpeg"])
        let prepared = try #require(await handed.first?.prepare())
        #expect(prepared.data.starts(with: [0xFF, 0xD8, 0xFF]))
        #expect(prepared.previewData != nil)
    }

    private static func heicImage() -> Data? {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 40)).image { context in
            UIColor.systemBlue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 64, height: 40))
        }
        let data = NSMutableData()
        guard let cgImage = image.cgImage,
              let destination = CGImageDestinationCreateWithData(data, UTType.heic.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, cgImage, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    @Test("Pasted text keeps the invisible Unicode warning current")
    func pasteInlineWarns() throws {
        let composer = try ComposerFixture().composer
        composer.pasteInline(UUID(), text: "Run\u{200B} it", replacing: nil)
        #expect(composer.invisibleCharacterCount == 1)
    }

    @Test("The new chat page pastes inline the same way")
    func newChatPasteInline() async throws {
        let fixture = try NewChatFixture()
        try await fixture.start()
        defer { fixture.stop() }
        let model = fixture.model
        model.attach(name: "log.txt", mediaType: "text/plain", size: 3, textContent: "a\u{200B}c") { _ in AttachmentBytes(data: Data("abc".utf8)) }
        let attachment = try #require(model.attachments.first)
        #expect(attachment.textContent == "a\u{200B}c")
        model.text = "See "
        model.pasteInline(attachment.id, text: "a\u{200B}c", replacing: nil)
        #expect(model.text == "See a\u{200B}c")
        #expect(model.caretRequest?.offset == 7)
        #expect(model.attachments.isEmpty)
        #expect(model.invisibleCharacterCount == 1)
    }

    @Test("What another app shares joins the draft: text on a new line, files as attachments")
    func newChatTakesShare() async throws {
        let fixture = try NewChatFixture()
        try await fixture.start()
        defer { fixture.stop() }
        let model = fixture.model
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).txt")
        try Data("log".utf8).write(to: file)
        model.addShared(text: "https://coder.com", files: [])
        #expect(model.text == "https://coder.com")
        model.addShared(text: "Look", files: [file])
        model.addShared(text: " \n", files: [])
        try FileManager.default.removeItem(at: file)
        #expect(model.text == "https://coder.com\nLook")
        #expect(model.attachments.map(\.name) == [file.lastPathComponent])
        try await fixture.until { model.attachments.allSatisfy(\.isUploaded) }
        #expect(fixture.server.uploads.map(\.data) == [Data("log".utf8)])
    }
}
