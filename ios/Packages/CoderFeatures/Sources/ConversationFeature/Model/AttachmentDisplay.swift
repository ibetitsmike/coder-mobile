import CoderModels
import Foundation

// Attachment naming, message attachment grouping and turn pill attachment
// placement from `chatAttachments.ts`, `messageHelpers.ts:318-428` and
// `workingBlockGrouping.ts:105-120,287-436`.

private let textAttachmentMediaTypes: Set<String> = [
    "text/plain", "text/markdown", "text/csv", "application/json",
]

private let attachmentFallbackExtensions: [String: String] = [
    "application/json": "json",
    "application/octet-stream": "bin",
    "application/pdf": "pdf",
    "application/vnd.openxmlformats-officedocument.presentationml.presentation": "pptx",
    "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet": "xlsx",
    "application/vnd.openxmlformats-officedocument.wordprocessingml.document": "docx",
    "application/x-tar": "tar",
    "application/xml": "xml",
    "image/jpeg": "jpg",
    "image/svg+xml": "svg",
    "text/csv": "csv",
    "text/markdown": "md",
    "text/plain": "txt",
]

/// `sanitizeAttachmentExtension` (`AttachmentBlocks.tsx:73-78`).
private func sanitizeAttachmentExtension(_ value: String) -> String {
    let letters = value.unicodeScalars.filter { scalar in
        scalar.isASCII && CharacterSet.alphanumerics.contains(scalar)
    }
    let suffix = String(String.UnicodeScalarView(letters.prefix(4))).lowercased()
    return suffix.isEmpty ? "file" : suffix
}

/// `getMediaTypeExtension` (`AttachmentBlocks.tsx:80-92`). Unmapped non-image
/// subtypes are not assumed to be filename extensions.
private func mediaTypeExtension(_ mediaType: String) -> String? {
    if mediaType == "application/octet-stream" {
        return nil
    }
    if let mapped = attachmentFallbackExtensions[mediaType] {
        return mapped
    }
    let halves = mediaType.split(separator: "/", omittingEmptySubsequences: false)
    let type = halves.first.map(String.init) ?? ""
    let subtype = halves.count > 1 ? String(halves[1]) : ""
    let isSimpleSubtype = !subtype.isEmpty && subtype.count <= 8
        && subtype.unicodeScalars.allSatisfy { scalar in
            scalar.isASCII && CharacterSet.alphanumerics.contains(scalar)
        }
    guard type == "image", isSimpleSubtype else { return nil }
    return subtype.lowercased()
}

/// `getNameExtension` (`AttachmentBlocks.tsx:94-98`).
private func nameExtension(_ name: String) -> String? {
    guard let lastDot = name.lastIndex(of: ".") else { return nil }
    guard lastDot > name.startIndex, name.index(after: lastDot) < name.endIndex else { return nil }
    return String(name[name.index(after: lastDot)...])
}

/// `getAttachmentExtension` (`AttachmentBlocks.tsx:100-113`).
func attachmentExtension(mediaType: String, name: String?) -> String {
    if let mapped = attachmentFallbackExtensions[mediaType] {
        return mapped
    }
    if let extensionName = nameExtension(name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "") {
        return sanitizeAttachmentExtension(extensionName)
    }
    let fallbackSubtype = mediaType.split(separator: "/", omittingEmptySubsequences: false).count > 1
        ? String(mediaType.split(separator: "/", omittingEmptySubsequences: false)[1])
        : ""
    return mediaTypeExtension(mediaType) ?? sanitizeAttachmentExtension(fallbackSubtype)
}

/// `isTextPreviewAttachmentMediaType` (`AttachmentBlocks.tsx:116-117`). Plain
/// text, Markdown, CSV and JSON open in the text preview, whatever the name.
func isTextPreviewAttachmentMediaType(_ mediaType: String) -> Bool {
    textAttachmentMediaTypes.contains(mediaType)
}

/// `getAttachmentDisplayName` (`AttachmentBlocks.tsx:120-131`): the file's
/// name, or a label for its kind when it has none.
public func attachmentDisplayName(mediaType: String, name: String?) -> String {
    let trimmedName = name?.trimmingCharacters(in: .whitespacesAndNewlines)
    if let trimmedName, !trimmedName.isEmpty {
        return trimmedName
    }
    if isRasterImageMediaType(mediaType) {
        return L10n.string("attachment.image")
    }
    if isTextPreviewAttachmentMediaType(mediaType) {
        return L10n.string("attachment.pastedText")
    }
    return L10n.string("attachment.file")
}

/// `getAttachmentDownloadName` (`AttachmentBlocks.tsx:133-147`). A name's own
/// extension is kept even when it disagrees with the media type.
public func attachmentDownloadName(mediaType: String, name: String?) -> String {
    let trimmedName = name?.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let trimmedName, !trimmedName.isEmpty else {
        let extensionName = attachmentExtension(mediaType: mediaType, name: name)
        return extensionName == "file" ? "attachment" : "attachment.\(extensionName)"
    }
    if trimmedName.hasPrefix(".") || nameExtension(trimmedName) != nil {
        return trimmedName
    }
    guard let mediaExtension = mediaTypeExtension(mediaType) else { return trimmedName }
    return "\(trimmedName).\(mediaExtension)"
}

/// `getAttachmentBadgeLabel` (`AttachmentBlocks.tsx:149-153`).
func attachmentBadgeLabel(mediaType: String, name: String?) -> String {
    let extensionName = attachmentExtension(mediaType: mediaType, name: name)
    return extensionName == "file" ? "" : extensionName.uppercased()
}

/// `getAttachmentHref` (`chatAttachments.ts:18-28`): where a file part
/// downloads from, or nil when it holds neither a file ID nor inline data.
func attachmentHref(_ file: ChatFilePart) -> String? {
    if let fileID = nonEmpty(file.fileID) {
        return "/api/v2/chats/files/\(fileID)"
    }
    if let data = nonEmpty(file.data) {
        return "data:\(file.mediaType);base64,\(data)"
    }
    return nil
}

/// `MessageAttachment` (`messageHelpers.ts:370-376`): a downloadable file in
/// a chat message, keyed by message and part.
public struct MessageAttachment: Hashable, Sendable, Identifiable {
    public var id: String
    public var messageID: Int64
    public var partIndex: Int
    public var role: ChatMessageRole
    public var createdBy: String?
    public var file: ChatFilePart

    public init(messageID: Int64, partIndex: Int, role: ChatMessageRole, file: ChatFilePart, createdBy: String? = nil) {
        self.messageID = messageID
        self.partIndex = partIndex
        self.role = role
        self.createdBy = createdBy
        self.file = file
        self.id = "\(messageID):\(partIndex)"
    }
}

/// `toMessageAttachments` (`messageHelpers.ts:378-386`). Parts that hold
/// neither a file ID nor inline data produce no attachment.
private func messageAttachments(
    messageID: Int64, partIndex: Int, role: ChatMessageRole, file: ChatFilePart, createdBy: String?
) -> [MessageAttachment] {
    guard attachmentHref(file) != nil else { return [] }
    return [MessageAttachment(messageID: messageID, partIndex: partIndex, role: role, file: file, createdBy: createdBy)]
}

/// `getMessageFileAttachments` (`messageHelpers.ts:388-399`): the message's
/// downloadable files, in part order.
func messageFileAttachments(_ message: ChatMessage) -> [MessageAttachment] {
    guard let content = message.content else { return [] }
    var attachments: [MessageAttachment] = []
    for (partIndex, part) in content.enumerated() {
        guard case .file(let file) = part else { continue }
        attachments.append(contentsOf: messageAttachments(
            messageID: message.id, partIndex: partIndex, role: message.role, file: file, createdBy: message.createdBy
        ))
    }
    return attachments
}

/// `getMessageAttachments` (`messageHelpers.ts:401-412`): downloadable files
/// the user uploaded and the agent attached, newest first.
func messageAttachments(_ messages: [ChatMessage]) -> [MessageAttachment] {
    messages
        .filter { $0.role == .user || $0.role == .assistant }
        .flatMap(messageFileAttachments)
        .reversed()
}

/// `getEarlierMessageAttachments` (`messageHelpers.ts:414-428`): the server's
/// attachments from messages before the loaded ones, newest first, keyed like
/// loaded attachments.
func earlierMessageAttachments(_ attachments: [ChatAttachment]) -> [MessageAttachment] {
    attachments.flatMap { attachment in
        messageAttachments(
            messageID: attachment.messageID,
            partIndex: attachment.partIndex,
            role: attachment.role,
            file: attachment.file,
            createdBy: attachment.createdBy
        )
    }
}

/// `partFileIds` (`messageHelpers.ts:323-337`). A wait_agent result stores its
/// recording before its thumbnail.
func partFileIDs(_ part: ChatMessagePart) -> [String] {
    switch part {
    case .file(let file):
        return nonEmpty(file.fileID).map { [$0] } ?? []
    case .toolResult(let result):
        let record = result.result?.objectValue
        return [record?["recording_file_id"], record?["thumbnail_file_id"]]
            .compactMap(\.?.stringValue)
            .filter { !$0.isEmpty }
    default:
        return []
    }
}

/// `deriveEvictedFileIds` (`messageHelpers.ts:347-368`). Eviction removes a
/// chat's oldest attachments first, and the chat record lists the attachments
/// that remain. An attachment referenced before the newest remaining one but
/// absent from the record has been evicted. `earlierFileIDs` predate the
/// record, so one the record lacks has been evicted.
func deriveEvictedFileIDs(
    entries: [ParsedMessageEntry],
    chatFiles: [ChatFileMetadata]?,
    earlierFileIDs: [String] = []
) -> Set<String> {
    guard let chatFiles else { return [] }
    let linkedFileIDs = Set(chatFiles.map(\.id))
    let referencedFileIDs = entries.flatMap { entry in
        (entry.message.content ?? []).flatMap(partFileIDs)
    }
    let newestLinkedIndex = referencedFileIDs.lastIndex { linkedFileIDs.contains($0) } ?? -1
    let beforeNewest = newestLinkedIndex > 0 ? referencedFileIDs.prefix(newestLinkedIndex) : []
    return Set(
        (earlierFileIDs + beforeNewest).filter { !linkedFileIDs.contains($0) }
    )
}

/// `TurnPillOptions` (`workingBlockGrouping.ts:320-331`): controls pill
/// placement without exposing an unfinished turn's files or citations.
struct TurnPillOptions: Hashable, Sendable {
    /// The chat may still add to its newest turn.
    var isChatActive: Bool = false
    /// A streaming compaction adds no answer or file to a turn.
    var isCompacting: Bool = false
}

/// `CONTEXT_BOUNDARY_TOOLS` (`workingBlockGrouping.ts:105-108`).
let contextBoundaryTools: Set<String> = ["chat_summarized", "chat_cleared"]

/// `isAgentAttachmentOnlyRow` (`workingBlockGrouping.ts:287-300`): true for an
/// agent message row left empty once its attachments are hidden.
func isAgentAttachmentOnlyRow(_ entry: ParsedMessageEntry) -> Bool {
    guard entry.message.role == .assistant, entry.parsed.hookNotices.isEmpty else { return false }
    let visibleBlocks = visibleContent(blocks: entry.parsed.blocks, tools: entry.parsed.tools).blocks
    guard !visibleBlocks.isEmpty else { return false }
    return visibleBlocks.allSatisfy { block in
        if case .file = block { return true }
        return false
    }
}

/// `isContextBoundaryRow` (`workingBlockGrouping.ts:302-303`).
func isContextBoundaryRow(_ entry: ParsedMessageEntry) -> Bool {
    entry.parsed.tools.contains { contextBoundaryTools.contains($0.name) }
}

/// `isStepBlock` (`workingBlockGrouping.ts:305-309`).
func isStepBlock(_ block: RenderBlock) -> Bool {
    switch block {
    case .thinking, .tool:
        return true
    case .response(_, let beforeProviderTool, let narration):
        return beforeProviderTool || narration
    default:
        return false
    }
}

/// `hasAnswer` (`workingBlockGrouping.ts:312-318`): the row shows text after
/// its last step; attached files are not steps.
private func hasAnswer(_ entry: ParsedMessageEntry) -> Bool {
    let visibleBlocks = visibleContent(blocks: entry.parsed.blocks, tools: entry.parsed.tools).blocks
    let afterLastStep = visibleBlocks.dropFirst((visibleBlocks.lastIndex(where: isStepBlock) ?? -1) + 1)
    return afterLastStep.contains { block in
        if case .response = block { return true }
        return false
    }
}

/// `splitIntoTurns` (`workingBlockGrouping.ts:333-350`): user rows start a
/// turn, assistant rows fill it, and non-message rows are skipped.
private func splitIntoTurns(_ rows: [TimelineRow]) -> [(prompt: String?, entries: [ParsedMessageEntry])] {
    var turns: [(prompt: String?, entries: [ParsedMessageEntry])] = [(nil, [])]
    for row in rows {
        guard case .message(let entry, _, _) = row else { continue }
        switch entry.message.role {
        case .user:
            turns.append((row.id, []))
        case .assistant:
            turns[turns.count - 1].entries.append(entry)
        default:
            break
        }
    }
    return turns
}

/// `hasNewestTurnEnded` (`workingBlockGrouping.ts:370-384`). A running chat
/// can still add files or text to its newest turn, even after an answer, so
/// the pill waits for the chat to stop unless a compaction or context clear
/// follows the answer.
private func hasNewestTurnEnded(
    _ turnEntries: [ParsedMessageEntry], pillEntryIndex: Int, options: TurnPillOptions
) -> Bool {
    if !options.isChatActive {
        return true
    }
    guard hasAnswer(turnEntries[pillEntryIndex]) else {
        return false
    }
    return options.isCompacting
        || turnEntries.dropFirst(pillEntryIndex + 1).contains(where: isContextBoundaryRow)
}

/// The assistant row that shows a turn's pills. A row of only files is hidden
/// once the pill lists them, so it hosts only when nothing else is loaded, as
/// when the files' tool call is on an older page.
private func pillEntryIndex(_ turnEntries: [ParsedMessageEntry]) -> Int? {
    turnEntries.lastIndex { !isContextBoundaryRow($0) && !isAgentAttachmentOnlyRow($0) }
        ?? turnEntries.lastIndex(where: isAgentAttachmentOnlyRow)
}

/// Each completed turn's user row, pill row and assistant rows, and the newest
/// turn's rows of only files while it may still add some
/// (`getTurnPillsByRow`, coder/coder#33939).
private func turnPills(
    _ rows: [TimelineRow], options: TurnPillOptions
) -> (hosts: [TurnPillHost], inlineKeys: Set<String>) {
    let turns = splitIntoTurns(rows)
    var hosts: [TurnPillHost] = []
    var inlineKeys: Set<String> = []
    for (turnIndex, (prompt, turnEntries)) in turns.enumerated() {
        guard let pillEntryIndex = pillEntryIndex(turnEntries) else { continue }
        if turnIndex == turns.count - 1, !hasNewestTurnEnded(turnEntries, pillEntryIndex: pillEntryIndex, options: options) {
            inlineKeys = Set(turnEntries.filter(isAgentAttachmentOnlyRow).map(displayMessageKey))
            continue
        }
        hosts.append(TurnPillHost(prompt: prompt, entry: turnEntries[pillEntryIndex], entries: turnEntries))
    }
    return (hosts, inlineKeys)
}

private struct TurnPillHost {
    var prompt: String?
    var entry: ParsedMessageEntry
    var entries: [ParsedMessageEntry]
    var key: String { displayMessageKey(entry) }
}

/// The time half of `getTurnPillsByRow`: a turn ended when its pill row did.
func turnTimes(_ rows: [TimelineRow], options: TurnPillOptions) -> TurnTimes {
    var times = TurnTimes()
    for host in turnPills(rows, options: options).hosts {
        let date = (host.entry.latestCreatedAt ?? host.entry.message.createdAt).date
        times.byRow[host.key] = date
        if let prompt = host.prompt { times.byPrompt[prompt] = date }
        times.newestRow = host.key
    }
    return times
}

func inlineAttachmentRowKeys(_ rows: [TimelineRow], options: TurnPillOptions) -> Set<String> {
    turnPills(rows, options: options).inlineKeys
}

/// The attachments half of `getTurnPillsByRow` (`workingBlockGrouping.ts:390-436`):
/// files, newest first (coder/coder#33948), keyed by each completed turn's
/// last eligible assistant row.
func turnAttachmentsByRow(_ rows: [TimelineRow], options: TurnPillOptions) -> [String: [MessageAttachment]] {
    var attachmentsByRow: [String: [MessageAttachment]] = [:]
    for host in turnPills(rows, options: options).hosts {
        let attachments = messageAttachments(host.entries.map(\.message))
        if !attachments.isEmpty {
            attachmentsByRow[host.key] = attachments
        }
    }
    return attachmentsByRow
}

/// The sources half of `getTurnPillsByRow` (`workingBlockGrouping.ts:413-433`):
/// the turn's citations by URL in first-seen order. A later citation with a
/// title replaces one whose title is missing or only its URL.
func turnSourcesByRow(_ rows: [TimelineRow], options: TurnPillOptions) -> [String: [SourceLink]] {
    var sourcesByRow: [String: [SourceLink]] = [:]
    for host in turnPills(rows, options: options).hosts {
        var sources: [SourceLink] = []
        var indexByURL: [String: Int] = [:]
        for source in host.entries.flatMap(\.parsed.sources) {
            guard let index = indexByURL[source.url] else {
                indexByURL[source.url] = sources.count
                sources.append(source)
                continue
            }
            let previous = sources[index]
            if (previous.title.isEmpty || previous.title == previous.url) && !source.title.isEmpty {
                sources[index] = source
            }
        }
        if !sources.isEmpty {
            sourcesByRow[host.key] = sources
        }
    }
    return sourcesByRow
}
