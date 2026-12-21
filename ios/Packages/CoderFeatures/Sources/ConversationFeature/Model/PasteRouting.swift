import Foundation

/// What the clipboard holds when the user pastes into a composer: the
/// media type of each file item and the plain text.
struct ClipboardPaste: Equatable, Sendable {
    var fileMediaTypes: [String] = []
    var text: String?
    /// Paste and Match Style, the web's Cmd+Shift+V: the text always goes
    /// inline.
    var isPlainText = false
}

/// Where a paste goes (`PasteSanitizationPlugin`,
/// `ChatMessageInput.tsx:189-338`).
struct PasteRoute: Equatable, Sendable {
    enum Text: Equatable, Sendable {
        case inline(String)
        /// A large paste becomes a `text/plain` file (`createPasteFile`).
        case file(name: String, text: String)
    }

    /// Every file goes to the attach path, which reports the ones it
    /// refuses (`routeFiles`, `AgentChatInput.tsx:610-655`).
    var attachesFiles = false
    var text: Text?
}

/// `acceptsFile` says whether the attach path takes a file of that media
/// type. The text pastes only when no file is taken
/// (`ChatMessageInput.tsx:268-288`). Without `allowsAttachments` (the web's
/// missing `onFilePaste`) files are ignored and long text pastes inline.
func routePaste(
    _ paste: ClipboardPaste,
    allowsAttachments: Bool,
    acceptsFile: (String) -> Bool,
    now: Date = Date(),
    calendar: Calendar = .current
) -> PasteRoute {
    var route = PasteRoute()
    if allowsAttachments, !paste.fileMediaTypes.isEmpty {
        route.attachesFiles = true
        if paste.fileMediaTypes.contains(where: acceptsFile) { return route }
    }
    guard let text = paste.text, !text.isEmpty else { return route }
    if !paste.isPlainText, allowsAttachments, isLargePaste(text) {
        route.text = .file(name: pastedTextFileName(now: now, calendar: calendar), text: text)
    } else {
        route.text = .inline(text)
    }
    return route
}

/// `isLargePaste` (`pasteHelpers.ts:41-50`): 10 or more lines, or 1000 or
/// more UTF-16 code units. A trailing newline counts as another line.
func isLargePaste(_ text: String) -> Bool {
    let lineCount = text.utf16.reduce(1) { $1 == 0x0A ? $0 + 1 : $0 }
    return lineCount >= 10 || text.utf16.count >= 1000
}

/// `createPasteFile` (`pasteHelpers.ts:56-63`), in local time.
func pastedTextFileName(now: Date, calendar: Calendar = .current) -> String {
    let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: now)
    let pad = { (value: Int?) in String(format: "%02d", value ?? 0) }
    return "pasted-text-\(parts.year ?? 0)-\(pad(parts.month))-\(pad(parts.day))-\(pad(parts.hour))-\(pad(parts.minute))-\(pad(parts.second)).txt"
}
