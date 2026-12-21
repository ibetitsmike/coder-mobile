import Foundation
import Testing
@testable import ConversationFeature

/// `pasteHelpers.test.ts` and `PasteSanitizationPlugin`
/// (`ChatMessageInput.tsx:189-338`).
@Suite("Paste routing")
struct PasteRoutingTests {
    private let now = Date(timeIntervalSince1970: 1_795_000_000)
    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func route(_ paste: ClipboardPaste, allowsAttachments: Bool = true, accepts: Set<String> = ["image/png"]) -> PasteRoute {
        routePaste(paste, allowsAttachments: allowsAttachments, acceptsFile: { accepts.contains($0) }, now: now, calendar: utc)
    }

    @Test("isLargePaste thresholds")
    func largePaste() {
        #expect(!isLargePaste("Hello world"))
        #expect(!isLargePaste(""))
        #expect(!isLargePaste(Array(repeating: "line", count: 9).joined(separator: "\n")))
        #expect(isLargePaste(Array(repeating: "line", count: 10).joined(separator: "\n")))
        #expect(isLargePaste(String(repeating: "x", count: 1000)))
        #expect(!isLargePaste(String(repeating: "x", count: 999)))
        let nineLines = (Array(repeating: String(repeating: "x", count: 110), count: 8) + [String(repeating: "x", count: 111)]).joined(separator: "\n")
        #expect(nineLines.utf16.count == 999)
        #expect(!isLargePaste(nineLines))
        #expect(isLargePaste(Array(repeating: String(repeating: "x", count: 100), count: 15).joined(separator: "\n")))
    }

    @Test("Lines and length count like JavaScript")
    func javaScriptCounting() {
        // A trailing newline is another line, and CRLF splits on its LF.
        #expect(isLargePaste(String(repeating: "a\r\n", count: 9)))
        #expect(!isLargePaste(String(repeating: "a\r\n", count: 8)))
        // UTF-16 code units, not characters: 500 emoji are 1000 units.
        #expect(isLargePaste(String(repeating: "😀", count: 500)))
        #expect(!isLargePaste(String(repeating: "😀", count: 499)))
    }

    @Test("The pasted text file is named by local time")
    func fileName() {
        #expect(pastedTextFileName(now: now, calendar: utc) == "pasted-text-2026-11-18-11-06-40.txt")
    }

    @Test("Short text pastes inline, long text becomes a file")
    func textRoutes() {
        #expect(route(ClipboardPaste(text: "hi")) == PasteRoute(text: .inline("hi")))
        let long = String(repeating: "x", count: 1000)
        #expect(route(ClipboardPaste(text: long)) == PasteRoute(text: .file(name: "pasted-text-2026-11-18-11-06-40.txt", text: long)))
        #expect(route(ClipboardPaste(text: long, isPlainText: true)) == PasteRoute(text: .inline(long)))
        #expect(route(ClipboardPaste(text: long), allowsAttachments: false) == PasteRoute(text: .inline(long)))
        #expect(route(ClipboardPaste(text: "")) == PasteRoute())
        #expect(route(ClipboardPaste()) == PasteRoute())
    }

    @Test("Files win over text; the text pastes only when every file is refused")
    func fileRoutes() {
        #expect(route(ClipboardPaste(fileMediaTypes: ["image/png"], text: "caption")) == PasteRoute(attachesFiles: true))
        #expect(route(ClipboardPaste(fileMediaTypes: ["application/zip", "image/png"], text: "caption")) == PasteRoute(attachesFiles: true))
        #expect(route(ClipboardPaste(fileMediaTypes: ["application/zip"], text: "caption")) == PasteRoute(attachesFiles: true, text: .inline("caption")))
        #expect(route(ClipboardPaste(fileMediaTypes: ["application/zip"])) == PasteRoute(attachesFiles: true))
        #expect(route(ClipboardPaste(fileMediaTypes: ["image/png"], text: "caption"), allowsAttachments: false) == PasteRoute(text: .inline("caption")))
    }
}
