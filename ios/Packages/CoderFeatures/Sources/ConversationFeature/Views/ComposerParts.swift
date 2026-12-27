import CoderModels
import DesignKit
import QuickLook
import SwiftUI
import UIKit

// MARK: - Queued messages

/// The queue above the text field: the "Next step" lane, then "After turn"
/// (`QueuedMessagesList.tsx`, docs/07 section 3.3).
struct QueuedMessagesView: View {
    @Bindable var model: ComposerModel
    /// The web hides the hint below its `sm` width; here a composer too
    /// narrow for one row has no room for it.
    var showsReturnHint = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private struct Item: Identifiable {
        var message: ChatQueuedMessage
        var info: QueuedMessageInfo
        var isUnderEdit: Bool
        var waitingTooltipKey: String?
        var id: Int64 { message.id }
    }

    private var items: [Item] {
        let messages = model.queuedMessages
        let markedID = model.markedID
        let underEditIndex = messages.firstIndex { $0.id == markedID }
        return messages.enumerated().map { index, message in
            var waiting: String?
            if let underEditIndex {
                // A steer row under edit also holds the rows ahead of it.
                if index > underEditIndex {
                    waiting = "queue.waitingAbove"
                } else if index < underEditIndex, messages[underEditIndex].busyBehavior == .steer {
                    waiting = "queue.waitingBelow"
                }
            }
            return Item(
                message: message,
                info: QueuedMessageInfo(message),
                isUnderEdit: message.id == markedID,
                waitingTooltipKey: waiting
            )
        }
    }

    var body: some View {
        let items = items
        let rows = VStack(alignment: .leading, spacing: 0) {
            ForEach(lanes, id: \.label) { lane in
                ForEach(items.filter { $0.message.busyBehavior == lane.behavior }) { item in
                    row(item, laneLabel: L10n.string(lane.label))
                }
            }
        }
        Group {
            if items.count > 3 {
                ScrollView { rows }.frame(maxHeight: 200)
            } else {
                rows
            }
        }
        .padding(.bottom, 6)
        .overlay(alignment: .bottom) { Rectangle().fill(CoderColor.border).frame(height: 1) }
    }

    private var lanes: [(behavior: ChatBusyBehavior, label: String)] {
        [(.steer, "queue.nextStep"), (.queue, "queue.afterTurn")]
    }

    private var canAct: Bool { !model.isOffline && !model.isViewerNotOwner && !model.isArchived }

    @ViewBuilder
    private func row(_ item: Item, laneLabel: String) -> some View {
        let isPending = isPendingRowID(item.id)
        let editBlocked = model.isChatPaused && model.markedID != nil && !item.isUnderEdit
        let isComposerRow = model.target == .queued(rowID: item.id)
        // At accessibility sizes the badges get a line of their own: beside
        // the preview "AFTER TURN" broke into "AFT", "ER", "TUR", "N".
        let stacks = dynamicTypeSize.isAccessibilitySize
        VStack(alignment: .leading, spacing: 0) {
            if stacks {
                HStack(spacing: 8) { badges(item, laneLabel: laneLabel) }
            }
            HStack(spacing: 8) {
                if !stacks { badges(item, laneLabel: laneLabel) }
                QueuedPreviewLine(info: item.info)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if item.info.attachmentCount > 0 {
                    Label("\(item.info.attachmentCount)", systemImage: "paperclip")
                        .labelStyle(.titleAndIcon)
                        .coderTextStyle(.meta)
                        .foregroundStyle(CoderColor.contentSecondary)
                        .accessibilityLabel(L10n.format(item.info.attachmentCount == 1 ? "queue.attachments.one" : "queue.attachments.other", item.info.attachmentCount))
                }
                // `showEnterToSendHint` (`QueuedMessagesList.tsx:436-447`).
                if showsReturnHint, model.sendsQueueHead, item.id == model.queuedMessages.first?.id {
                    Label(L10n.string("queue.toSend"), systemImage: "return")
                        .labelStyle(.titleAndIcon)
                        .coderTextStyle(.meta)
                        .foregroundStyle(CoderColor.contentSecondary)
                        .lineLimit(1)
                        .fixedSize()
                        .accessibilityLabel(L10n.string("queue.toSend.accessibility"))
                }
                if canAct {
                    if item.isUnderEdit {
                        iconButton("arrow.uturn.backward", label: model.isChatPaused ? "queue.cancelEditPaused" : "queue.cancelEdit") {
                            model.endQueuedEdit(item.id)
                        }
                        .disabled(isPending)
                    } else if !isComposerRow {
                        iconButton("pencil", label: "queue.edit") { model.editQueued(item.id) }
                            .disabled(isPending || editBlocked)
                            .accessibilityHint(editBlocked ? L10n.string("queue.finishEditFirst") : "")
                    }
                }
                // `canUpdateChatQueue` (`ChatPageContent.tsx:872-877`).
                if model.canUpdateQueue {
                    iconButton("xmark", label: "queue.remove") { Task { await model.deleteQueued(item.id) } }
                        .disabled(isPending)
                }
            }
        }
        .opacity(item.waitingTooltipKey != nil ? 0.5 : 1)
        .accessibilityHint(isPending ? L10n.string("queue.waitingForServer") : "")
        .contextMenu {
            if canAct, !isPending {
                if item.isUnderEdit {
                    Button(L10n.string(model.isChatPaused ? "queue.cancelEditPaused" : "queue.cancelEdit"), systemImage: "arrow.uturn.backward") {
                        model.endQueuedEdit(item.id)
                    }
                }
                if !isComposerRow, !editBlocked {
                    Button(L10n.string("queue.edit"), systemImage: "pencil") { model.editQueued(item.id) }
                }
                if model.canUpdateQueue {
                    if item.message.busyBehavior != .steer {
                        Button(L10n.string("queue.sendNow"), systemImage: "arrow.up") {
                            Task { await model.promoteQueued(item.id) }
                        }
                    }
                    Button(L10n.string("queue.remove"), systemImage: "trash", role: .destructive) {
                        Task { await model.deleteQueued(item.id) }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func badges(_ item: Item, laneLabel: String) -> some View {
        ToolBadge(text: laneLabel.uppercased(), tone: .neutral)
        if item.isUnderEdit {
            ToolBadge(text: L10n.string("queue.editing"), tone: .neutral)
                .foregroundStyle(CoderColor.warning)
                .accessibilityHint(L10n.string("queue.editingTooltip"))
        } else if let key = item.waitingTooltipKey {
            ToolBadge(text: L10n.string("queue.waiting"), tone: .neutral)
                .accessibilityHint(L10n.string(key))
        }
    }

    private func iconButton(_ systemImage: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .scaledGlyph(size: 15, weight: .medium)
                .foregroundStyle(CoderColor.contentSecondary)
                .frame(minWidth: 36, minHeight: CoderMetrics.touchTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.string(label))
    }
}

/// A queued row's first line: its text with skill chips in place
/// (`QueuedMessagesList.tsx:102-123`).
private struct QueuedPreviewLine: View {
    let info: QueuedMessageInfo
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let preview = firstLinePreview(info.previewParts)
        // At accessibility sizes the text wraps under a skill chip: one
        // line beside it kept "Also add a c…".
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(FlowRow(spacing: 4))
            : AnyLayout(HStackLayout(spacing: 4))
        layout {
            if preview.parts.isEmpty {
                previewText(L10n.string("queue.placeholder"))
            }
            ForEach(Array(preview.parts.enumerated()), id: \.offset) { _, part in
                switch part {
                case .text(let text): previewText(text)
                case .skill(let source, let name): SkillChip(source: source, name: name).layoutPriority(1)
                }
            }
            if preview.isTruncated { previewText("\u{2026}") }
        }
        .lineLimit(1, atAccessibilitySizes: 3)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(queuedMessagePreviewText(info))
    }

    private func previewText(_ text: String) -> some View {
        Text(verbatim: text)
            .coderTextStyle(.callout)
            .foregroundStyle(CoderColor.contentSecondary)
            .lineLimit(1, atAccessibilitySizes: 3)
    }
}

// MARK: - Attachments and chips

/// Chips above the text field (`AttachmentPreview.tsx`, `WorkspaceUploadPreview.tsx`).
struct AttachmentStrip: View {
    @Bindable var model: ComposerModel
    /// The editor's selection in characters, for "Paste inline".
    let selection: () -> Range<Int>?

    var body: some View {
        let indexed = Array(model.chips.enumerated())
        let comments = indexed.compactMap { index, chip -> (Int, ComposerLineComment)? in
            if case .lineComment(let comment) = chip { (index, comment) } else { nil }
        }
        let inline = indexed.filter { _, chip in
            if case .lineComment = chip { false } else { true }
        }
        VStack(alignment: .leading, spacing: 10) {
            ForEach(comments, id: \.0) { index, comment in
                LineCommentChip(comment: comment) { model.removeChip(at: index) }
            }
            if !inline.isEmpty || !model.attachments.isEmpty {
                ComposerChipRow {
                    ForEach(inline, id: \.offset) { index, chip in
                        chipView(chip, index: index)
                    }
                    ForEach(model.attachments) { attachment in
                        AttachmentChip(
                            attachment: attachment,
                            onRemove: { model.removeAttachment(attachment.id) },
                            onRetry: model.canRetryAttachment(attachment) ? { model.retryAttachment(attachment.id) } : nil,
                            onStartWorkspace: { model.workspaceStart.start() },
                            isStartDisabled: model.isOffline
                        ) {
                            await model.pasteInline(attachment.id, loading: $0, replacing: selection)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func chipView(_ chip: ComposerChip, index: Int) -> some View {
        if case .skill(let source, let name) = chip {
            SkillChip(source: source, name: name) { model.removeChip(at: index) }
        } else {
            removableChip(chip, index: index)
        }
    }

    private func removableChip(_ chip: ComposerChip, index: Int) -> some View {
        let label: String = switch chip {
        case .skill(_, let name): "/\(name)"
        case .fileReference(let fileName, let startLine, let endLine, _):
            startLine == endLine ? "\(fileName):\(startLine)" : "\(fileName):\(startLine)-\(endLine)"
        case .lineComment(let comment): lineCommentTitle(comment)
        }
        return HStack(spacing: 4) {
            Text(verbatim: label)
                .coderTextStyle(.code)
                .foregroundStyle(CoderColor.contentPrimary)
                .lineLimit(1)
            Button {
                model.removeChip(at: index)
            } label: {
                Image(systemName: "xmark").scaledGlyph(size: 10, weight: .semibold, side: 28)
            }
            .accessibilityLabel(L10n.format("composer.attachment.remove", label))
        }
        .padding(.leading, 10)
        .background(Capsule().fill(CoderColor.surfaceTertiary))
    }
}

/// `{fileName}:L{start}` or `{fileName}:L{start}-L{end}`, the web chip's
/// title (`fileReferenceDisplay.ts:14-29`).
func lineCommentTitle(_ comment: ComposerLineComment) -> String {
    fileReferenceTitle(fileName: comment.fileName, startLine: comment.startLine, endLine: comment.endLine)
}

/// A pending diff line comment above the text field (design 30): the line
/// label, the comment and a remove button that drops both.
struct LineCommentChip: View {
    let comment: ComposerLineComment
    let onRemove: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            // At accessibility sizes the comment goes under the line label:
            // beside it the label broke into "LINE", "215" in an oval.
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 10) {
                        label
                        Spacer(minLength: 0)
                        removeButton
                    }
                    text
                }
            } else {
                HStack(spacing: 10) {
                    label
                    text
                    removeButton
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var label: some View {
        Text(verbatim: lineLabel)
            .coderTextStyle(.label)
            .foregroundStyle(CoderColor.contentLink)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(CoderColor.contentLink.opacity(0.16)))
    }

    private var text: some View {
        Text(verbatim: comment.text)
            .coderTextStyle(.callout)
            .foregroundStyle(CoderColor.contentPrimary)
            .lineLimit(1, atAccessibilitySizes: 3)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var removeButton: some View {
        Button(action: onRemove) {
            Image(systemName: "xmark").scaledGlyph(size: 13, weight: .semibold, side: 32)
        }
        .foregroundStyle(CoderColor.contentSecondary)
        .accessibilityLabel(L10n.format("composer.attachment.remove", lineCommentTitle(comment)))
    }

    private var lineLabel: String {
        comment.startLine == comment.endLine
            ? L10n.format("composer.lineComment.line", comment.startLine)
            : L10n.format("composer.lineComment.lines", comment.startLine, comment.endLine)
    }
}

struct AttachmentChip: View {
    let attachment: ComposerAttachment
    let onRemove: () -> Void
    /// Nil when the file cannot upload again.
    var onRetry: (() -> Void)?
    var onStartWorkspace: () -> Void = {}
    var isStartDisabled = false
    /// Inserts a `text/plain` file's text into the editor, given a loader
    /// of the text that returns nil when it cannot be read.
    var onPasteInline: (@MainActor (_ load: @MainActor () async -> String?) async -> Void)?
    @Environment(AttachmentPresenter.self) private var presenter: AttachmentPresenter?
    @Environment(AttachmentLoader.self) private var loader: AttachmentLoader?
    @State private var textPreviewURL: URL?
    /// Grows the fixed tile and name widths with Dynamic Type.
    @ScaledMetric(relativeTo: .caption) private var scale: CGFloat = 1
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if isTextTile {
            textTile
        } else {
            fileChip
        }
    }

    private var fileChip: some View {
        HStack(spacing: 8) {
            if let file = uploadedFile {
                Button {
                    Task { await presenter?.open(file) }
                } label: {
                    summary
                }
                .buttonStyle(.plain)
                .accessibilityHint(L10n.string("attachment.a11y.openHint"))
                .attachmentActions(file: file)
            } else {
                summary
            }
            if let onRetry {
                Button(action: onRetry) {
                    Image(systemName: "arrow.clockwise").scaledGlyph(size: 11, weight: .semibold, side: 32)
                }
                .foregroundStyle(CoderColor.contentSecondary)
                .accessibilityLabel(L10n.format("composer.attachment.retry", attachment.name))
            }
            Button(action: onRemove) {
                Image(systemName: "xmark").scaledGlyph(size: 11, weight: .semibold, side: 32)
            }
            .foregroundStyle(CoderColor.contentSecondary)
            .accessibilityLabel(L10n.format("composer.attachment.remove", attachment.name))
        }
        .padding(.leading, 6)
        .padding(.vertical, 4)
        .background(CoderColor.surfaceTertiary)
        .overlay(alignment: .bottom) {
            if attachment.status == .uploading, let fraction = attachment.uploadedFraction {
                Rectangle()
                    .fill(CoderColor.contentSecondary)
                    .frame(height: 2)
                    .scaleEffect(x: fraction, anchor: .leading)
                    .accessibilityHidden(true)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: CoderMetrics.tileRadius))
    }

    // MARK: Text tile

    /// `hasTextAttachment` (`AttachmentPreview.tsx:134-137`): a `text/plain`
    /// file whose text is here or uploaded.
    private var isTextTile: Bool {
        attachment.mediaType == "text/plain" && !attachment.isFailed
            && (attachment.textContent != nil || uploadedFile != nil)
    }

    /// The 3-line preview that opens the text, with "Paste inline" and
    /// remove beside it (`AttachmentPreview.tsx:152-190`).
    private var textTile: some View {
        HStack(spacing: 0) {
            Button {
                Task { await viewText() }
            } label: {
                Text(verbatim: formatTextAttachmentPreview(attachment.textContent ?? ""))
                    .coderTextStyle(.code, size: 10)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .lineLimit(3)
                    .padding(8)
                    .frame(width: 112 * tileScale, height: 64 * tileScale, alignment: .topLeading)
                    .overlay {
                        if attachment.isInProgress {
                            Color.black.opacity(0.4)
                            ProgressView().controlSize(.small)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: CoderMetrics.tileSmallRadius))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.format("composer.attachment.view", attachment.name))
            .accessibilityHint(L10n.string("attachment.a11y.openHint"))
            .accessibilityShowsLargeContentViewer {
                Label(attachment.name, systemImage: "doc.text")
            }
            VStack(spacing: 0) {
                Button(action: onRemove) {
                    Image(systemName: "xmark").scaledGlyph(size: 11, weight: .semibold, side: 32)
                }
                .accessibilityLabel(L10n.format("composer.attachment.remove", attachment.name))
                Button {
                    Task { await pasteInline() }
                } label: {
                    Image(systemName: "list.clipboard").scaledGlyph(size: 12, weight: .medium, side: 32)
                }
                .accessibilityLabel(L10n.string("composer.attachment.pasteInline"))
                .disabled(onPasteInline == nil)
            }
            .foregroundStyle(CoderColor.contentSecondary)
        }
        .background(RoundedRectangle(cornerRadius: CoderMetrics.tileRadius).fill(CoderColor.surfaceTertiary))
        .quickLookPreview($textPreviewURL)
    }

    /// The local text opens from a scratch copy; an uploaded file opens
    /// like a sent one.
    private func viewText() async {
        if let content = attachment.textContent {
            textPreviewURL = writeTextPreview(content)
        } else if let file = uploadedFile {
            await presenter?.open(file)
        }
    }

    private func pasteInline() async {
        await onPasteInline? { [attachment, uploadedFile, loader] in
            if let content = attachment.textContent { return content }
            guard let file = uploadedFile, let url = await loader?.url(file),
                  let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
            return String(decoding: data, as: UTF8.self)
        }
    }

    private func writeTextPreview(_ content: String) -> URL? {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("composer-text", isDirectory: true)
            .appendingPathComponent(attachment.id.uuidString, isDirectory: true)
        let name = (attachment.name as NSString).pathExtension.isEmpty ? attachment.name + ".txt" : attachment.name
        let url = folder.appendingPathComponent(name)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(content.utf8).write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    /// An uploaded chat file opens and shares like a sent one.
    private var uploadedFile: ChatFilePart? {
        guard attachment.route == .chatFile, attachment.status == .uploaded, let fileID = attachment.fileID else { return nil }
        return ChatFilePart(mediaType: attachment.mediaType, name: attachment.name, fileID: fileID)
    }

    private var summary: some View {
        HStack(spacing: 8) {
            thumbnail
            VStack(alignment: .leading, spacing: 1) {
                DotBreakingText(attachment.name, breaks: dynamicTypeSize.isAccessibilitySize)
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentPrimary)
                    .lineLimit(1, atAccessibilitySizes: 2)
                if let status = statusLine {
                    Text(verbatim: status)
                        .coderTextStyle(.meta)
                        .foregroundStyle(showsError ? CoderColor.destructive : CoderColor.contentSecondary)
                        .lineLimit(statusWraps ? 4 : 2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if case .workspaceStopped(_, let updates) = attachment.status {
                    Button(action: onStartWorkspace) {
                        Text(verbatim: L10n.string(updates ? "composer.workspace.updateAndStart" : "composer.workspace.start"))
                            .coderTextStyle(.caption)
                            .foregroundStyle(CoderColor.contentLink)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(CoderColor.contentLink.opacity(0.16)))
                            .frame(minHeight: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isStartDisabled)
                }
            }
            .frame(width: statusWraps ? 200 * nameScale : nil, alignment: .leading)
            .frame(maxWidth: statusWraps ? nil : 160 * nameScale, alignment: .leading)
        }
        .contentShape(Rectangle())
        .accessibilityShowsLargeContentViewer {
            Label(attachment.name, systemImage: "paperclip")
        }
    }

    @ViewBuilder
    private var thumbnail: some View {
        ZStack {
            if let data = attachment.previewData, let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Text(verbatim: fileBadge)
                    .font(CoderTextStyle.meta.font(size: 9))
                    .foregroundStyle(CoderColor.contentSecondary)
            }
            if attachment.isInProgress {
                Color.black.opacity(0.4)
                ProgressView().controlSize(.small)
            }
        }
        .frame(width: 36, height: 36)
        .background(CoderColor.surfaceSecondary)
        .clipShape(RoundedRectangle(cornerRadius: CoderMetrics.tileSmallRadius))
    }

    /// At accessibility sizes three lines of the text tile's preview fit,
    /// where one fit before ("===…").
    private var tileScale: CGFloat { min(scale, 2) }
    /// The name keeps more than "image.p" at accessibility sizes.
    private var nameScale: CGFloat { min(scale, 1.75) }

    /// The sent card's badge, or "FILE".
    private var fileBadge: String {
        let badge = attachmentBadgeLabel(mediaType: attachment.mediaType, name: attachment.name)
        return badge.isEmpty ? L10n.string("composer.attachment.file") : badge
    }

    /// The row scrolls sideways, so text only wraps at a set width.
    private var statusWraps: Bool {
        attachment.isFailed || attachment.status == .waitingForWorkspace || (attachment.route == .workspace && dynamicTypeSize.isAccessibilitySize)
    }

    private var showsError: Bool {
        if case .workspaceStopped(let error, _) = attachment.status { return error != nil }
        return attachment.isFailed
    }

    private var statusLine: String? {
        switch attachment.route {
        case .chatFile:
            if let failure = attachment.failure {
                return failure.isEmpty ? L10n.string("composer.attachment.uploadFailed") : failure
            }
            return nil
        case .workspace:
            switch attachment.status {
            case .processing, .uploading:
                guard let fraction = attachment.uploadedFraction else { return L10n.string("composer.workspace.uploading") }
                return L10n.format("composer.workspace.uploadingPercent", Int((fraction * 100).rounded()))
            case .waitingForWorkspace: return L10n.string("composer.workspace.starting")
            case .workspaceStopped(let error, _): return error ?? L10n.string("composer.workspace.stopped")
            case .uploaded:
                // New chat uploads once the chat exists.
                return L10n.string(attachment.workspaceFile == nil ? "composer.workspace.waiting" : "composer.workspace.uploaded")
            case .failed(let message): return message.isEmpty ? L10n.string("composer.attachment.uploadFailed") : message
            }
        }
    }
}

// MARK: - Images

/// Image work for attachments: previews, and the shrink to a provider's
/// inline budget (`resizeImage.ts`: steps of 80 percent, quality 0.85, then
/// a 0.7 fallback). iOS has no WebP encoder, so the shrink writes JPEG.
enum ImageResizer {
    static func thumbnail(_ data: Data) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        let scale = 120 / max(image.size.width, image.size.height, 1)
        return draw(image, scale: min(scale, 1))?.jpegData(compressionQuality: 0.7)
    }

    static func jpeg(_ data: Data) -> Data? {
        UIImage(data: data)?.jpegData(compressionQuality: 0.9)
    }

    static func shrink(_ data: Data, mediaType: String, toFit maxBytes: Int) -> AttachmentBytes? {
        // GIFs are not resized (`resizeImage.ts`).
        guard mediaType != "image/gif", data.count > maxBytes, let image = UIImage(data: data) else { return nil }
        let longest = max(image.size.width * image.scale, image.size.height * image.scale)
        var scale = min(1, 8192 / max(longest, 1))
        for _ in 0..<8 {
            if let encoded = draw(image, scale: scale)?.jpegData(compressionQuality: 0.85), encoded.count <= maxBytes {
                return AttachmentBytes(data: encoded, mediaType: "image/jpeg")
            }
            scale *= 0.8
        }
        if let encoded = draw(image, scale: scale)?.jpegData(compressionQuality: 0.7), encoded.count <= maxBytes {
            return AttachmentBytes(data: encoded, mediaType: "image/jpeg")
        }
        return nil
    }

    private static func draw(_ image: UIImage, scale: CGFloat) -> UIImage? {
        let size = CGSize(width: max(1, image.size.width * image.scale * scale), height: max(1, image.size.height * image.scale * scale))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}

/// The composer's chips in one sideways-scrolling row, and wrapped onto
/// lines at accessibility sizes: there a chip or two filled the row and
/// the rest sat past its edge with nothing to show they were there.
struct ComposerChipRow<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            FlowRow(spacing: 8) { content }
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) { content }
            }
            .chipRowClip()
        }
    }
}

extension View {
    /// Clips a sideways-scrolling chip row at its leading and trailing
    /// edges, so a chip never shows past the card around it, while the
    /// chips' glass and remove buttons still draw above and below the row.
    func chipRowClip() -> some View {
        scrollClipDisabled()
            .mask { Rectangle().padding(.vertical, -24) }
    }
}
