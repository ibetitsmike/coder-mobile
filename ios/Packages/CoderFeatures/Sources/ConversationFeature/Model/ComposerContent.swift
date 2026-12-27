import CoderAPI
import CoderModels
import Foundation

// Request content and attachments of the composer: `chatInputContent.ts`,
// `pendingContent.ts`, `chatAttachments.ts`, `fileAttachmentLimits.ts`,
// `imageBudget.ts` and `useChatDraftAttachments.ts`.

/// `ChatAttachmentMediaTypes` (`codersdk/chats.go`).
let chatAttachmentMediaTypes: Set<String> = [
    "application/json", "application/pdf", "image/gif", "image/jpeg", "image/png",
    "image/svg+xml", "image/webp", "text/csv", "text/markdown", "text/plain",
]
/// `MaxChatFileSizeBytes`.
public let maxChatFileSizeBytes = 10_485_760
/// `AnthropicInlineImageCapBytes`.
let anthropicInlineImageCapBytes = 5_242_880
private let framingMarginBytes = 16 * 1024

/// `isChatAttachmentFile`: an unknown type also passes, and the server
/// classifies the bytes.
func isChatAttachmentMediaType(_ mediaType: String) -> Bool {
    mediaType.isEmpty || mediaType == "application/octet-stream" || chatAttachmentMediaTypes.contains(mediaType)
}

/// `isRasterImageMediaType`: SVG is text for the model, never a picture.
public func isRasterImageMediaType(_ mediaType: String) -> Bool {
    mediaType.hasPrefix("image/") && mediaType != "image/svg+xml"
}

/// `imageBudgetForProvider` (`imageBudget.ts`).
public func imageBudgetForProvider(_ provider: String?) -> Int {
    let normalized = provider?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if normalized == "anthropic" || normalized == "bedrock" {
        return anthropicInlineImageCapBytes - framingMarginBytes
    }
    return maxChatFileSizeBytes - framingMarginBytes
}

private func formatMiB(_ bytes: Int) -> String { String(format: "%.1f", Double(bytes) / 1024 / 1024) }

/// `formatAgentAttachmentTooLargeError` (`fileAttachmentLimits.ts`).
func attachmentTooLargeError(_ size: Int) -> String {
    L10n.format("composer.attachment.tooLarge", formatMiB(size), String(maxChatFileSizeBytes / 1024 / 1024))
}

/// `providerBudgetError` (`imageBudget.ts`).
func providerBudgetError(providerLabel: String?, actualBytes: Int, budgetBytes: Int) -> String {
    L10n.format(
        "composer.attachment.overProviderBudget",
        providerLabel ?? L10n.string("composer.attachment.thisProvider"),
        formatMiB(actualBytes),
        formatMiB(budgetBytes)
    )
}

/// `formatAgentAttachmentUploadError` (`fileAttachmentLimits.ts`).
func attachmentUploadError(_ error: any Error) -> String {
    if error is UploadStopped { return L10n.string("upload.stopped") }
    let message = errorMessage(error, fallback: L10n.string("composer.attachment.uploadFailed"))
        .trimmingCharacters(in: .whitespacesAndNewlines)
    guard let detail = (error as? APIError)?.responseDetail?.trimmingCharacters(in: .whitespacesAndNewlines),
          !detail.isEmpty else { return message }
    let separator = message.last.map { ".!?".contains($0) } == true ? " " : ". "
    return "\(message)\(separator)\(detail)"
}

/// `attachmentUploadError` for a file that goes to the workspace. It has no
/// size cap in the app, so a proxy may refuse it or the connection may drop
/// partway, and neither comes with a server message.
func workspaceUploadError(_ error: any Error) -> String {
    switch error as? APIError {
    case .http(status: 413, response: nil, _):
        return L10n.string("composer.workspace.refusedBySize")
    case .transport(code: NSURLErrorNetworkConnectionLost, _), .transport(code: NSURLErrorTimedOut, _):
        return L10n.string("composer.workspace.connectionLost")
    default:
        return attachmentUploadError(error)
    }
}

/// Reports each whole percent of `total` once.
func uploadPercentReporter(total: Int, _ report: @escaping @Sendable (_ fraction: Double) -> Void) -> @Sendable (_ bytes: Int64) -> Void {
    let last = LockedValue(-1)
    return { bytes in
        let percent = total > 0 ? min(100, Int(bytes * 100 / Int64(total))) : 100
        let isNew = last.withLock { last in
            defer { last = percent }
            return last != percent
        }
        if isNew { report(Double(percent) / 100) }
    }
}

private extension APIError {
    /// The envelope's `detail` only: upload errors render on compact chips,
    /// so they never get the validation fallback.
    var responseDetail: String? {
        if case .http(_, let response?, _) = self { return response.detail }
        return nil
    }
}

/// `sanitizeChatFileName` (`chatAttachments.ts`).
public func sanitizeChatFileName(_ name: String) -> String {
    let unsafe: Set<Character> = ["(", ")", "[", "]", "{", "}", "<", ">", "'", "\"", "`", ";", ",", ":", "*", "?", "|", "&", "#", "$", "\\", "/"]
    var replaced = ""
    for character in name {
        let isControl = character.unicodeScalars.contains { $0.properties.generalCategory == .control }
        if unsafe.contains(character) || character.isWhitespace || isControl {
            if replaced.last != "_" { replaced.append("_") }
        } else if character == "_" {
            if replaced.last != "_" { replaced.append("_") }
        } else {
            replaced.append(character)
        }
    }
    let edge: (Character) -> Bool = { $0 == "_" || $0 == "." || $0.isWhitespace }
    let trimmed = String(replaced.drop(while: edge).reversed().drop(while: edge).reversed())
    return trimmed.isEmpty ? "file" : trimmed
}

/// A workspace file the chat's agent can read, as a message part names it.
public struct WorkspaceFileRef: Hashable, Sendable {
    public var path: String
    public var name: String
    public var size: Int64
    public var mediaType: String
    public var workspaceID: String
}

/// One file in the composer: a chat attachment, or a file uploaded into the
/// chat's workspace for a type the attachment pipeline does not take.
public struct ComposerAttachment: Identifiable, Hashable, Sendable {
    public enum Route: Hashable, Sendable { case chatFile, workspace }
    public enum Status: Hashable, Sendable {
        /// An image is shrinking to the provider's inline budget.
        case processing
        /// The workspace is starting; the upload begins once it can.
        case waitingForWorkspace
        /// The workspace is stopped, with why its last start failed.
        case workspaceStopped(error: String?, updates: Bool)
        case uploading
        case uploaded
        case failed(String)
    }

    public let id: UUID
    public var name: String
    public var mediaType: String
    public var size: Int64
    public var route: Route
    public var status: Status
    /// How much of the file has left the device, 0 to 1. Only workspace
    /// uploads report it.
    public var uploadedFraction: Double?
    public var fileID: String?
    public var workspaceFile: WorkspaceFileRef?
    public var previewData: Data?
    /// A local `text/plain` file's text, for its tile and "Paste inline"
    /// (`useChatDraftAttachments.ts:436-471`).
    public var textContent: String?

    public init(
        id: UUID = UUID(),
        name: String,
        mediaType: String,
        size: Int64,
        route: Route,
        status: Status,
        fileID: String? = nil,
        workspaceFile: WorkspaceFileRef? = nil,
        previewData: Data? = nil,
        textContent: String? = nil
    ) {
        self.id = id
        self.name = name
        self.mediaType = mediaType
        self.size = size
        self.route = route
        self.status = status
        self.fileID = fileID
        self.workspaceFile = workspaceFile
        self.previewData = previewData
        self.textContent = textContent
    }

    /// An edited message's file kept for the edit (`ChatPageContent.tsx:544-650`).
    /// Workspace references survive only for the chat's current workspace.
    init?(existing part: ChatMessagePart, index: Int, workspaceID: String?) {
        switch part {
        case .file(let file):
            guard let fileID = file.fileID else { return nil }
            let ext = file.mediaType == "text/plain" ? "txt" : (file.mediaType.split(separator: "/").dropFirst().first.map(String.init) ?? "png")
            self.init(
                name: file.name ?? "attachment-\(index).\(ext)",
                mediaType: file.mediaType,
                size: 0,
                route: .chatFile,
                status: .uploaded,
                fileID: fileID
            )
        case .workspaceFileReference(let ref):
            guard let workspaceID, ref.workspaceFileWorkspaceID == workspaceID else { return nil }
            let mediaType = nonEmpty(ref.workspaceFileMediaType) ?? "application/octet-stream"
            self.init(
                name: ref.workspaceFileName,
                mediaType: mediaType,
                size: Int64(ref.workspaceFileSize),
                route: .workspace,
                status: .uploaded,
                workspaceFile: WorkspaceFileRef(
                    path: ref.workspaceFilePath,
                    name: ref.workspaceFileName,
                    size: Int64(ref.workspaceFileSize),
                    mediaType: mediaType,
                    workspaceID: ref.workspaceFileWorkspaceID
                )
            )
        default:
            return nil
        }
    }

    public var isUploaded: Bool { status == .uploaded }
    public var isInProgress: Bool { status == .processing || status == .uploading || status == .waitingForWorkspace }
    /// A send leaves the file out.
    public var isFailed: Bool {
        if case .failed = status { return true }
        return needsWorkspaceStart
    }
    public var needsWorkspaceStart: Bool {
        if case .workspaceStopped = status { return true }
        return false
    }
    /// Shows what the file waits for; nothing once the workspace is ready.
    mutating func hold(_ readiness: WorkspaceStartModel.Readiness) {
        switch readiness {
        case .ready: break
        case .starting: status = .waitingForWorkspace
        case .stopped(let error, let updates): status = .workspaceStopped(error: error, updates: updates)
        }
    }

    mutating func beginUpload() {
        status = .uploading
        uploadedFraction = nil
    }

    /// A report may arrive after the upload settled.
    mutating func reportUploaded(_ fraction: Double) {
        if status == .uploading { uploadedFraction = fraction }
    }

    public var failure: String? {
        if case .failed(let message) = status { return message }
        return nil
    }
}

/// `buildChatInputContent` (`chatInputContent.ts`). Chips lead, a line
/// comment's text right after its reference, then the text, the chat files
/// and the workspace files.
func buildChatInputContent(_ turn: ComposerTurn) -> [ChatInputPart] {
    var content: [ChatInputPart] = turn.chips.flatMap { chip -> [ChatInputPart] in
        switch chip {
        case .skill(let source, let name):
            return [.skillInvocation(source: source, name: name)]
        case .fileReference(let fileName, let startLine, let endLine, let text):
            return [.fileReference(fileName: fileName, startLine: startLine, endLine: endLine, content: text)]
        case .lineComment(let comment):
            let reference = ChatInputPart.fileReference(
                fileName: comment.fileName,
                startLine: comment.startLine,
                endLine: comment.endLine,
                content: comment.content
            )
            let isBlank = comment.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            return isBlank ? [reference] : [reference, .text(comment.text)]
        }
    }
    if !turn.message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        content.append(.text(turn.message))
    }
    for attachment in turn.attachments where attachment.route == .chatFile {
        if let fileID = attachment.fileID { content.append(.file(fileID: fileID)) }
    }
    for attachment in turn.attachments where attachment.route == .workspace {
        guard let file = attachment.workspaceFile else { continue }
        content.append(.workspaceFileReference(
            path: file.path,
            name: file.name,
            size: file.size,
            mediaType: nonEmpty(file.mediaType) ?? "application/octet-stream",
            workspaceID: file.workspaceID
        ))
    }
    return content
}

/// `buildPendingContent` (`pendingContent.ts`): what a pending message
/// shows until the server's copy arrives.
func buildPendingContent(
    _ content: [ChatInputPart],
    original: [ChatMessagePart]?,
    mediaTypes: [String: String]
) -> [ChatMessagePart] {
    var existingFiles: [String: ChatFilePart] = [:]
    for part in original ?? [] {
        if case .file(let file) = part, let fileID = file.fileID { existingFiles[fileID] = file }
    }
    return content.map { part in
        switch part.type {
        case .text:
            return .text(ChatTextPart(text: part.text ?? ""))
        case .fileReference:
            return .fileReference(ChatFileReferencePart(
                fileName: part.fileName ?? "",
                startLine: part.startLine ?? 1,
                endLine: part.endLine ?? 1,
                content: part.content ?? ""
            ))
        case .skillInvocation:
            return .skillInvocation(ChatSkillInvocationPart(skillName: part.skillName ?? "", skillSource: part.skillSource ?? .personal))
        case .workspaceFileReference:
            return .workspaceFileReference(ChatWorkspaceFileReferencePart(
                workspaceFilePath: part.workspaceFilePath ?? "",
                workspaceFileName: part.workspaceFileName ?? "",
                workspaceFileSize: Int(part.workspaceFileSize ?? 0),
                workspaceFileWorkspaceID: part.workspaceFileWorkspaceID ?? "",
                workspaceFileMediaType: part.workspaceFileMediaType
            ))
        default:
            let fileID = part.fileID ?? ""
            return .file(existingFiles[fileID] ?? ChatFilePart(
                mediaType: mediaTypes[fileID] ?? "application/octet-stream",
                fileID: part.fileID
            ))
        }
    }
}

/// `getEditableContentPayload` (`messageParsing.ts:400-427`): the text parts
/// joined verbatim, the chips, and the files an edit keeps.
func editableContentPayload(_ content: [ChatMessagePart]?) -> (content: EditorContent, fileParts: [ChatMessagePart]) {
    var text = ""
    var chips: [ComposerChip] = []
    var files: [ChatMessagePart] = []
    for part in content ?? [] {
        switch part {
        case .text(let textPart):
            text += textPart.text
        case .skillInvocation(let skill):
            chips.append(.skill(source: skill.skillSource, name: skill.skillName))
        case .fileReference(let reference):
            chips.append(.fileReference(
                fileName: reference.fileName,
                startLine: reference.startLine,
                endLine: reference.endLine,
                content: reference.content
            ))
        case .file(let file) where chatAttachmentMediaTypes.contains(file.mediaType):
            files.append(part)
        case .workspaceFileReference:
            files.append(part)
        default:
            break
        }
    }
    return (EditorContent(text: text, chips: chips), files)
}

// MARK: - Attaching

/// The bytes to upload, and their media type when reading changed it.
public struct AttachmentBytes: Sendable {
    public var data: Data
    public var mediaType: String?

    public init(data: Data, mediaType: String? = nil) {
        self.data = data
        self.mediaType = mediaType
    }
}

/// `toWebPFile`'s rename: the extension follows the new format.
func renamed(_ name: String, forMediaType mediaType: String) -> String {
    guard let ext = mediaType.split(separator: "/").last.map(String.init), !ext.isEmpty else { return name }
    let base = (name as NSString).deletingPathExtension
    return "\(base.isEmpty ? "file" : base).\(ext == "jpeg" ? "jpg" : ext)"
}

extension ComposerModel {
    /// The inline image budget of the selected model's provider.
    public var imageBudgetBytes: Int { imageBudgetForProvider(selectedModel?.provider) }

    /// Whether `attach` takes a file of this media type, without its
    /// notice: a paste falls back to its text when no file is taken
    /// (`routeFiles`, `AgentChatInput.tsx:610-655`).
    func acceptsAttachment(mediaType: String) -> Bool {
        isChatAttachmentMediaType(mediaType) || (chat?.workspaceID != nil && !isSubmissionPending)
    }

    /// `routeFiles` (`AgentChatInput.tsx:610-655`) and `addAttachments`
    /// (`useChatDraftAttachments.ts`): the upload starts at once. `load`
    /// reads the bytes, shrinking a raster image to the byte budget it gets.
    public func attach(
        name rawName: String,
        mediaType: String,
        size: Int,
        previewData: Data? = nil,
        textContent: String? = nil,
        replacing placeholderID: UUID? = nil,
        load: @escaping @Sendable (_ imageBudgetBytes: Int?) async throws -> AttachmentBytes
    ) {
        let name = sanitizeChatFileName(rawName)
        guard let route = attachmentRoute(mediaType: mediaType) else { return }
        var plan = planAttachmentUpload(name: name, mediaType: mediaType, size: size, previewData: previewData, route: route, budget: imageBudgetBytes)
        plan.attachment.textContent = textContent
        if let placeholderID {
            guard replaceAttachment(placeholderID, with: plan.attachment) else { return }
        } else {
            appendAttachment(plan.attachment)
        }
        guard !plan.attachment.isFailed else { return }
        startUpload(plan, load: load)
    }

    private func startUpload(
        _ plan: AttachmentUploadPlan,
        load: @escaping @Sendable (_ imageBudgetBytes: Int?) async throws -> AttachmentBytes
    ) {
        let id = plan.attachment.id
        let route = plan.attachment.route
        if route == .workspace {
            uploadRetries[id] = { [weak self] in self?.startUpload(plan, load: load) }
        }
        let service = service
        let uploads = uploads
        let chatID = chatID
        let organizationID = organizationID ?? ""
        let providerLabel = selectedModel.map { $0.providerLabel ?? $0.provider }
        uploadTasks[id] = Task {
            defer { self.uploadTasks[id] = nil }
            await runAttachmentUpload(plan, providerLabel: providerLabel, load: load, upload: { name, mediaType, data in
                switch route {
                case .chatFile:
                    let response = try await uploads.run(name: name, bytes: data.count, scope: chatID) { _ in
                        try await service.uploadFile(organizationID, name, mediaType, data)
                    }
                    return .chatFile(fileID: response.id)
                case .workspace:
                    try await self.holdUntilWorkspaceReady(id)
                    let response = try await uploads.run(
                        name: name, bytes: data.count, scope: chatID,
                        onProgress: { fraction in self.updateAttachment(id) { $0.reportUploaded(fraction) } },
                        operation: { try await service.uploadWorkspaceFile(name, mediaType, data, $0) }
                    )
                    return .workspace(WorkspaceFileRef(
                        path: response.path,
                        name: response.name,
                        size: response.size,
                        mediaType: response.mediaType,
                        workspaceID: response.workspaceID
                    ))
                }
            }, update: { self.updateAttachment(id, $0) })
            // The retry holds the file's bytes.
            if (self.draftAttachments + self.editAttachments).contains(where: { $0.id == id && $0.isUploaded }) { self.uploadRetries[id] = nil }
        }
    }

    /// An image still read or converted off the main thread: its chip
    /// shows at once, in the order picked, and processes, which holds a
    /// send back, until `prepare` returns. Nil from `prepare` drops it.
    public func attach(name: String, mediaType: String, preparing prepare: @escaping @Sendable () async -> PreparedAttachment?) {
        guard let route = attachmentRoute(mediaType: mediaType) else { return }
        let placeholder = preparingAttachment(name: name, mediaType: mediaType, route: route)
        appendAttachment(placeholder)
        let id = placeholder.id
        uploadTasks[id] = Task {
            let prepared = await prepare()
            guard !Task.isCancelled else { return }
            self.uploadTasks[id] = nil
            if let prepared {
                attach(name: name, mediaType: mediaType, size: prepared.data.count, previewData: prepared.previewData, replacing: id, load: prepared.load)
            }
            // Gone if the file took its place.
            removeAttachment(id)
        }
    }

    /// Where a file of this type uploads, or nil after the notice saying
    /// why it cannot.
    private func attachmentRoute(mediaType: String) -> ComposerAttachment.Route? {
        if isChatAttachmentMediaType(mediaType) { return .chatFile }
        guard chat?.workspaceID != nil else {
            showNotice(L10n.string("composer.attachment.workspaceRequired"), style: .error)
            return nil
        }
        guard !isSubmissionPending else {
            showNotice(L10n.string("composer.attachment.waitForSend"), style: .error)
            return nil
        }
        return .workspace
    }

    private func holdUntilWorkspaceReady(_ id: UUID) async throws {
        for await readiness in Observations({ [workspaceStart] in workspaceStart.readiness }) {
            if readiness == .ready {
                updateAttachment(id) { $0.beginUpload() }
                return
            }
            updateAttachment(id) { $0.hold(readiness) }
        }
        throw CancellationError()
    }

    /// Stops the uploads of files no longer attached and drops the bytes
    /// kept for their retries.
    func cancelUploads(leaving old: [ComposerAttachment], for new: [ComposerAttachment]) {
        cancelUploads(Set(old.map(\.id)).subtracting(new.map(\.id)))
    }

    func cancelUploads(_ ids: some Sequence<UUID>) {
        for id in ids {
            uploadTasks.removeValue(forKey: id)?.cancel()
            uploadRetries[id] = nil
        }
    }

    /// Uploads a workspace file again after a failure.
    public func retryAttachment(_ id: UUID) {
        guard let retry = uploadRetries[id], attachments.first(where: { $0.id == id })?.isFailed == true else { return }
        guard !isSubmissionPending else {
            showNotice(L10n.string("composer.attachment.waitForSend"), style: .error)
            return
        }
        updateAttachment(id) { $0.beginUpload() }
        retry()
    }

    public func canRetryAttachment(_ attachment: ComposerAttachment) -> Bool {
        !isOffline && attachment.failure != nil && uploadRetries[attachment.id] != nil
    }

    public func removeAttachment(_ id: UUID) {
        draftAttachments.removeAll { $0.id == id }
        editAttachments.removeAll { $0.id == id }
    }

    private func appendAttachment(_ attachment: ComposerAttachment) {
        if isEditingMessage { editAttachments.append(attachment) } else { draftAttachments.append(attachment) }
    }

    /// Puts `attachment` where the chip `id` is; false when it was removed.
    private func replaceAttachment(_ id: UUID, with attachment: ComposerAttachment) -> Bool {
        if let index = draftAttachments.firstIndex(where: { $0.id == id }) {
            draftAttachments[index] = attachment
            return true
        }
        if let index = editAttachments.firstIndex(where: { $0.id == id }) {
            editAttachments[index] = attachment
            return true
        }
        return false
    }

    private func updateAttachment(_ id: UUID, _ update: (inout ComposerAttachment) -> Void) {
        if let index = draftAttachments.firstIndex(where: { $0.id == id }) { update(&draftAttachments[index]) }
        if let index = editAttachments.firstIndex(where: { $0.id == id }) { update(&editAttachments[index]) }
    }
}

// MARK: - Upload pipeline

/// A picked image's bytes once read or converted, with its thumbnail and
/// the loader that may shrink it.
public struct PreparedAttachment: Sendable {
    public var data: Data
    public var previewData: Data?
    public var load: @Sendable (_ imageBudgetBytes: Int?) async throws -> AttachmentBytes

    public init(data: Data, previewData: Data?, load: @escaping @Sendable (_ imageBudgetBytes: Int?) async throws -> AttachmentBytes) {
        self.data = data
        self.previewData = previewData
        self.load = load
    }
}

/// The chip of an image `PreparedAttachment` is still being made for.
func preparingAttachment(name: String, mediaType: String, route: ComposerAttachment.Route) -> ComposerAttachment {
    ComposerAttachment(name: sanitizeChatFileName(name), mediaType: mediaType, size: 0, route: route, status: .processing)
}

/// A file about to upload: its chip, and whether its bytes must shrink to
/// the provider's inline image budget first.
struct AttachmentUploadPlan: Sendable {
    var attachment: ComposerAttachment
    var needsResize: Bool
    var budget: Int
}

enum AttachmentUploadResult: Sendable {
    case chatFile(fileID: String)
    case workspace(WorkspaceFileRef)
}

/// The chip a picked file starts as (`routeFiles`, `AgentChatInput.tsx:610-655`).
/// A chat file over the size cap that cannot shrink fails at once.
func planAttachmentUpload(
    name: String,
    mediaType: String,
    size: Int,
    previewData: Data?,
    route: ComposerAttachment.Route,
    budget: Int
) -> AttachmentUploadPlan {
    let needsResize = route == .chatFile && isRasterImageMediaType(mediaType) && size > budget
    var attachment = ComposerAttachment(
        name: name,
        mediaType: mediaType,
        size: Int64(size),
        route: route,
        status: needsResize ? .processing : .uploading,
        previewData: previewData
    )
    if route == .chatFile, size > maxChatFileSizeBytes, !needsResize {
        attachment.status = .failed(attachmentTooLargeError(size))
    }
    return AttachmentUploadPlan(attachment: attachment, needsResize: needsResize, budget: budget)
}

/// Reads, shrinks and uploads one planned file, reporting each step through
/// `update` (`useChatDraftAttachments.ts`).
@MainActor
func runAttachmentUpload(
    _ plan: AttachmentUploadPlan,
    providerLabel: String?,
    load: @escaping @Sendable (_ imageBudgetBytes: Int?) async throws -> AttachmentBytes,
    upload: @escaping @Sendable (_ name: String, _ mediaType: String, Data) async throws -> AttachmentUploadResult,
    update: (_ change: (inout ComposerAttachment) -> Void) -> Void
) async {
    let route = plan.attachment.route
    let budget = plan.budget
    let bytes: AttachmentBytes
    do {
        bytes = try await load(plan.needsResize ? budget : nil)
    } catch {
        update { $0.status = .failed(attachmentUploadError(error)) }
        return
    }
    if Task.isCancelled { return }
    let data = bytes.data
    // A shrunk image may change format, as the web's WebP re-encode does.
    let mediaType = bytes.mediaType ?? plan.attachment.mediaType
    let name = bytes.mediaType.map { renamed(plan.attachment.name, forMediaType: $0) } ?? plan.attachment.name
    if plan.needsResize, data.count > budget {
        let message = providerBudgetError(providerLabel: providerLabel, actualBytes: data.count, budgetBytes: budget)
        update { $0.status = .failed(message) }
        return
    }
    if route == .chatFile, data.count > maxChatFileSizeBytes {
        update { $0.status = .failed(attachmentTooLargeError(data.count)) }
        return
    }
    update {
        $0.name = name
        $0.mediaType = mediaType
        $0.size = Int64(data.count)
        $0.beginUpload()
    }
    do {
        let result = try await upload(name, mediaType, data)
        if Task.isCancelled { return }
        update {
            switch result {
            case .chatFile(let fileID): $0.fileID = fileID
            case .workspace(let file): $0.workspaceFile = file
            }
            $0.status = .uploaded
        }
    } catch {
        if Task.isCancelled { return }
        update { $0.status = .failed(route == .workspace ? workspaceUploadError(error) : attachmentUploadError(error)) }
    }
}
