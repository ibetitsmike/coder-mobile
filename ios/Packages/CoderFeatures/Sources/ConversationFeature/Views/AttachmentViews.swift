import CoderModels
import DesignKit
import SwiftUI
import UIKit

/// One file part as the web's `AttachmentBlock` shows it
/// (`AttachmentBlocks.tsx:622-719`): raster images inline, text types and
/// other files (SVG included) as cards. Every form opens in Quick Look and
/// carries the same context menu.
struct MessageAttachmentView: View {
    let file: ChatFilePart
    var imageMaxHeight: CGFloat = 200
    var isEvicted = false

    var body: some View {
        if isRasterImageMediaType(file.mediaType) {
            ImageAttachmentView(file: file, maxHeight: imageMaxHeight, isEvicted: isEvicted)
        } else {
            FileAttachmentCard(file: file, isEvicted: isEvicted)
        }
    }
}

/// Loading and failure in one place, with the evicted override.
private struct AttachmentStateReader<Content: View>: View {
    let file: ChatFilePart
    let isEvicted: Bool
    @ViewBuilder let content: (AttachmentLoader.State) -> Content
    @Environment(AttachmentLoader.self) private var loader: AttachmentLoader?

    var body: some View {
        let state: AttachmentLoader.State = isEvicted ? .expired : (loader?.state(file) ?? .idle)
        content(state)
    }
}

// MARK: - Images

struct ImageAttachmentView: View {
    let file: ChatFilePart
    var maxHeight: CGFloat = 200
    var isEvicted = false
    /// Fills the size its container proposes, cropped, as a grid tile. The
    /// grid draws the rounded outline.
    var fillsTile = false
    var onFailure: (() -> Void)?
    @Environment(AttachmentLoader.self) private var loader: AttachmentLoader?
    @Environment(AttachmentPresenter.self) private var presenter: AttachmentPresenter?
    @Environment(\.displayScale) private var displayScale
    @State private var thumbnail: UIImage?

    private var name: String { attachmentDisplayName(mediaType: file.mediaType, name: file.name) }

    var body: some View {
        AttachmentStateReader(file: file, isEvicted: isEvicted) { state in
            switch state {
            case .expired:
                AttachmentFailureTile(isImage: true, expired: true, detail: nil, fillsTile: fillsTile, onRetry: nil)
                    .rowStateScope(attachmentStateKey(file))
            case .failed(let detail):
                AttachmentFailureTile(isImage: true, expired: false, detail: detail, fillsTile: fillsTile) { loader?.retry(file) }
                    .rowStateScope(attachmentStateKey(file))
                    .onAppear { onFailure?() }
            case .loaded(let url):
                // A cached thumbnail draws at once, so a reused cell lays the
                // row out at its final height.
                imageButton(thumbnail ?? AttachmentThumbnails.cachedImage(at: url, maxPixelSize: thumbnailPixelSize))
                    .task(id: url) {
                        thumbnail = await AttachmentThumbnails.image(at: url, maxPixelSize: thumbnailPixelSize)
                    }
            case .idle, .loading:
                placeholder.onAppear { loader?.load(file) }
            }
        }
    }

    /// Cropping needs the short side at full size, so a portrait shot is
    /// decoded taller than the frame.
    private var thumbnailPixelSize: CGFloat { (fillsTile ? 400 : maxHeight * 2) * displayScale }

    private func imageButton(_ thumbnail: UIImage?) -> some View {
        Button {
            Task { await presenter?.open(file) }
        } label: {
            if fillsTile {
                tileImage(thumbnail)
            } else {
                Group {
                    if let thumbnail {
                        SingleImageFrame(
                            naturalSize: CGSize(
                                width: thumbnail.size.width / max(displayScale, 1),
                                height: thumbnail.size.height / max(displayScale, 1)
                            ),
                            maxHeight: maxHeight
                        ) {
                            Image(uiImage: thumbnail).resizable().scaledToFill()
                        }
                        .clipped()
                    } else {
                        placeholder
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: CoderMetrics.tileRadius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: CoderMetrics.tileRadius, style: .continuous).strokeBorder(CoderColor.border))
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.format("attachment.a11y.image", name))
        .accessibilityHint(L10n.string("attachment.a11y.openHint"))
        .attachmentActions(file: file)
    }

    private func tileImage(_ thumbnail: UIImage?) -> some View {
        Color.clear
            .overlay {
                if let thumbnail {
                    Image(uiImage: thumbnail).resizable().scaledToFill()
                } else {
                    CoderColor.surfaceSecondary
                }
            }
            .clipped()
            .contentShape(Rectangle())
    }

    @ViewBuilder
    private var placeholder: some View {
        if fillsTile {
            CoderColor.surfaceSecondary
                .overlay { ProgressView().controlSize(.small).tint(CoderColor.contentSecondary) }
                .accessibilityLabel(L10n.format("attachment.a11y.image", name))
        } else {
            RoundedRectangle(cornerRadius: CoderMetrics.tileRadius, style: .continuous)
                .fill(CoderColor.surfaceSecondary)
                .frame(width: min(maxHeight, 160), height: min(maxHeight, 120))
                .overlay { ProgressView().controlSize(.small).tint(CoderColor.contentSecondary) }
                .accessibilityLabel(L10n.format("attachment.a11y.image", name))
        }
    }
}

/// Several images as one block, the way Messages lays out a set: two side
/// by side, three as one large and two stacked, four or more as a two
/// column grid of square crops with the count of the rest on the last tile.
struct ImageAttachmentGrid: View {
    let files: [ChatFilePart]
    var evictedFileIDs: Set<String> = []
    @Environment(AttachmentLoader.self) private var loader: AttachmentLoader?

    private static let visibleCount = 4

    var body: some View {
        let shown = Array(files.prefix(Self.visibleCount))
        let hidden = files.count - shown.count
        ImageGridLayout {
                ForEach(Array(shown.enumerated()), id: \.offset) { index, file in
                    ImageAttachmentView(file: file, isEvicted: file.fileID.map(evictedFileIDs.contains) ?? false, fillsTile: true)
                        .overlay {
                            if hidden > 0, index == shown.count - 1 {
                                ZStack {
                                    Color.black.opacity(0.45)
                                    Text(verbatim: L10n.format("attachment.moreCount", hidden))
                                        .coderTextStyle(.heading)
                                        .foregroundStyle(.white)
                                }
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                            }
                        }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: CoderMetrics.tileRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: CoderMetrics.tileRadius, style: .continuous).strokeBorder(CoderColor.border))
            // The images behind the count still load, so the viewer can
            // swipe to them.
            .onAppear { for file in files.dropFirst(Self.visibleCount) { loader?.load(file) } }
    }
}

// MARK: - Files

/// The web's file card (`AttachmentBlocks.tsx:546-620`): a type tile, the
/// name and a status line. Text types show their first characters once
/// loaded (`fetchTextAttachment.ts:16-25`), other files a Quick Look
/// thumbnail. SVG keeps its type badge and is never drawn.
struct FileAttachmentCard: View {
    let file: ChatFilePart
    var isEvicted = false
    var fullWidth = false
    var showInChat: (() -> Void)?
    @Environment(AttachmentLoader.self) private var loader: AttachmentLoader?
    @Environment(AttachmentPresenter.self) private var presenter: AttachmentPresenter?
    @Environment(\.displayScale) private var displayScale
    @State private var thumbnail: UIImage?
    @State private var preview: String?
    @State private var size: Int64?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var name: String { attachmentDisplayName(mediaType: file.mediaType, name: file.name) }
    /// A full-width list keeps a failed file a row like the others.
    private var rowName: String? { fullWidth ? name : nil }
    private var badge: String { attachmentBadgeLabel(mediaType: file.mediaType, name: file.name) }
    private var isText: Bool { isTextPreviewAttachmentMediaType(file.mediaType) }
    private var drawsThumbnail: Bool { !isText && file.mediaType != "image/svg+xml" }

    var body: some View {
        AttachmentStateReader(file: file, isEvicted: isEvicted) { state in
            switch state {
            case .expired:
                AttachmentFailureTile(isImage: false, expired: true, detail: nil, rowName: rowName, onRetry: nil)
                    .rowStateScope(attachmentStateKey(file))
            case .failed(let detail):
                AttachmentFailureTile(isImage: false, expired: false, detail: detail, rowName: rowName) { loader?.retry(file) }
                    .rowStateScope(attachmentStateKey(file))
            case .idle, .loading, .loaded:
                card(state)
            }
        }
    }

    private func card(_ state: AttachmentLoader.State) -> some View {
        Button {
            Task { await presenter?.open(file) }
        } label: {
            HStack(spacing: 12) {
                tile(state)
                VStack(alignment: .leading, spacing: 2) {
                    DotBreakingText(name, breaks: dynamicTypeSize.isAccessibilitySize)
                        .coderTextStyle(.callout)
                        .foregroundStyle(CoderColor.contentPrimary)
                        .lineLimit(1, atAccessibilitySizes: 3)
                        .truncationMode(.middle)
                    if let preview {
                        Text(verbatim: preview)
                            .coderTextStyle(.code, size: 11)
                            .foregroundStyle(CoderColor.contentSecondary)
                            .lineLimit(2)
                    } else {
                        Text(verbatim: statusLine)
                            .coderTextStyle(.caption)
                            .foregroundStyle(CoderColor.contentSecondary)
                            .lineLimit(1, atAccessibilitySizes: 2)
                    }
                }
                if !fullWidth { Spacer(minLength: 0) }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: fullWidth ? .infinity : 360, minHeight: 64, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: CoderMetrics.tileRadius, style: .continuous).fill(CoderColor.surfaceSecondary))
            .overlay(RoundedRectangle(cornerRadius: CoderMetrics.tileRadius, style: .continuous).strokeBorder(CoderColor.border))
            .contentShape(RoundedRectangle(cornerRadius: CoderMetrics.tileRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        // The thumbnail, size and text preview need the bytes.
        .onAppear { loader?.load(file) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(size.map { L10n.format("attachment.a11y.fileSized", name, typeName, formattedFileSize($0)) }
            ?? L10n.format("attachment.a11y.file", name, typeName))
        .accessibilityHint(L10n.string("attachment.a11y.openHint"))
        .attachmentActions(file: file, showInChat: showInChat)
        .task(id: state) { await refresh(state) }
    }

    /// The type and, once the file is local, its size.
    private var statusLine: String {
        [typeName, size.map(formattedFileSize)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " \u{00B7} ")
    }

    private var typeName: String { badge.isEmpty ? L10n.string("attachment.file") : badge }

    private func tile(_ state: AttachmentLoader.State) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: CoderMetrics.tileSmallRadius, style: .continuous).fill(CoderColor.surfaceTertiary)
            if state == .loading {
                ProgressView().controlSize(.small).tint(CoderColor.contentSecondary)
            } else if let thumbnail {
                Image(uiImage: thumbnail).resizable().aspectRatio(contentMode: .fill)
            } else if isText {
                Image(systemName: "doc.text").font(.system(size: 16)).foregroundStyle(CoderColor.contentSecondary)
            } else if !badge.isEmpty {
                Text(verbatim: badge)
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.5)
                    .foregroundStyle(CoderColor.contentSecondary)
            } else {
                Image(systemName: "doc").font(.system(size: 16)).foregroundStyle(CoderColor.contentSecondary)
            }
        }
        .frame(width: 40, height: 40)
        .clipShape(RoundedRectangle(cornerRadius: CoderMetrics.tileSmallRadius, style: .continuous))
        .accessibilityHidden(true)
    }

    private func refresh(_ state: AttachmentLoader.State) async {
        guard case .loaded(let url) = state else { return }
        size = fileSize(at: url)
        if isText {
            if let data = try? Data(contentsOf: url, options: .mappedIfSafe) {
                preview = formatTextAttachmentPreview(String(decoding: data.prefix(600 * 4), as: UTF8.self))
            }
        } else if drawsThumbnail {
            thumbnail = await AttachmentThumbnails.document(at: url, size: CGSize(width: 40, height: 40), scale: displayScale)
        }
    }
}

/// `formatTextAttachmentPreview` (`fetchTextAttachment.ts:16-25`).
func formatTextAttachmentPreview(_ text: String, maxLength: Int = 150) -> String {
    let truncated = String(text.prefix(maxLength * 4))
    let normalized = truncated
        .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        .trimmingCharacters(in: .whitespaces)
    let preview = String(normalized.prefix(maxLength))
    return preview.isEmpty ? L10n.string("attachment.pastedText") : preview
}

// MARK: - Failure

/// `AttachmentFallbackTile` (`AttachmentBlocks.tsx:224-267`). Expired
/// explains why on tap; a failure other than expiry offers Retry.
/// Keys a file's view state in the row store.
func attachmentStateKey(_ file: ChatFilePart) -> String {
    "file-\(file.fileID ?? file.name ?? "")"
}

struct AttachmentFailureTile: View {
    let isImage: Bool
    let expired: Bool
    let detail: String?
    var fillsTile = false
    /// Draws a full-width row with this name, the label as its subtitle.
    var rowName: String?
    let onRetry: (() -> Void)?
    @RowState("detail") private var showsDetail = false
    /// At accessibility sizes the fixed tile kept "Attac…" of its label.
    @ScaledMetric(relativeTo: .caption) private var scale: CGFloat = 1
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var label: String {
        switch (isImage, expired) {
        case (true, true): L10n.string("attachment.imageExpired")
        case (true, false): L10n.string("attachment.imageFailed")
        case (false, true): L10n.string("attachment.expired")
        case (false, false): L10n.string("attachment.failed")
        }
    }

    private var explanation: String? {
        expired ? L10n.string("attachment.expiredExplanation") : detail
    }

    var body: some View {
        Button {
            if explanation != nil || onRetry != nil { showsDetail = true }
        } label: {
            if let rowName {
                row(rowName)
            } else {
                tile
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(rowName.map { "\($0), \(label)" } ?? label)
        .accessibilityHint(explanation ?? "")
        .accessibilityAction(named: L10n.string("conversation.loadRetry")) { onRetry?() }
        .popover(isPresented: $showsDetail) {
            VStack(alignment: .leading, spacing: 12) {
                if let explanation {
                    Text(verbatim: explanation)
                        .coderTextStyle(.callout)
                        .foregroundStyle(CoderColor.contentPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let onRetry {
                    Button(L10n.string("conversation.loadRetry")) {
                        showsDetail = false
                        onRetry()
                    }
                    .outlineActionStyle()
                }
            }
            .padding(16)
            .frame(maxWidth: 320)
            .presentationCompactAdaptation(.popover)
        }
    }

    /// `FileAttachmentCard`'s layout: the warning in the type tile's slot.
    private func row(_ name: String) -> some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: CoderMetrics.tileSmallRadius, style: .continuous)
                .fill(CoderColor.surfaceTertiary)
                .frame(width: 40, height: 40)
                .overlay {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 16))
                        .foregroundStyle(CoderColor.warning)
                }
            VStack(alignment: .leading, spacing: 2) {
                DotBreakingText(name, breaks: dynamicTypeSize.isAccessibilitySize)
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.contentPrimary)
                    .lineLimit(1, atAccessibilitySizes: 3)
                    .truncationMode(.middle)
                Text(verbatim: label)
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .lineLimit(1, atAccessibilitySizes: 2)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: CoderMetrics.tileRadius, style: .continuous).fill(CoderColor.surfaceSecondary))
        .overlay(RoundedRectangle(cornerRadius: CoderMetrics.tileRadius, style: .continuous).strokeBorder(CoderColor.border))
        .contentShape(RoundedRectangle(cornerRadius: CoderMetrics.tileRadius, style: .continuous))
    }

    private var tile: some View {
        VStack(spacing: 4) {
            // An image's slot keeps its size, so at accessibility sizes the
            // label takes the glyph's room and shrinks to fit its words
            // ("Image expir…").
            let squeezed = fillsTile && dynamicTypeSize.isAccessibilitySize
            if !squeezed {
                Image(systemName: "exclamationmark.triangle")
                    .scaledGlyph(size: 14)
                    .foregroundStyle(CoderColor.warning)
            }
            Text(verbatim: label)
                .coderTextStyle(.caption, size: 11)
                .foregroundStyle(CoderColor.contentSecondary)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(squeezed ? 0.5 : 1)
        }
        .padding(6)
        .frame(
            minWidth: fillsTile ? 0 : nil, maxWidth: fillsTile ? .infinity : nil,
            minHeight: fillsTile ? 0 : nil, maxHeight: fillsTile ? .infinity : nil
        )
        .frame(width: fillsTile ? nil : (isImage ? 96 : 120) * min(scale, 2), height: fillsTile ? nil : 64 * min(scale, 2))
        .background(RoundedRectangle(cornerRadius: fillsTile ? 0 : CoderMetrics.tileRadius, style: .continuous).fill(CoderColor.surfaceSecondary))
        .overlay {
            if !fillsTile {
                RoundedRectangle(cornerRadius: CoderMetrics.tileRadius, style: .continuous).strokeBorder(CoderColor.border)
            }
        }
    }
}

// MARK: - Context menu

extension View {
    /// The attachment's context menu and the same actions for assistive
    /// technologies: Quick Look, Share, Save to Files, and Copy for images
    /// and text.
    func attachmentActions(file: ChatFilePart, showInChat: (() -> Void)? = nil) -> some View {
        modifier(AttachmentActionsModifier(file: file, showInChat: showInChat))
    }
}

private struct AttachmentActionsModifier: ViewModifier {
    let file: ChatFilePart
    let showInChat: (() -> Void)?
    @Environment(AttachmentPresenter.self) private var presenter: AttachmentPresenter?

    func body(content: Content) -> some View {
        if let presenter {
            content
                .contextMenu {
                    Button(L10n.string("attachment.quickLook"), systemImage: "eye") { Task { await presenter.open(file) } }
                    Button(L10n.string("attachment.share"), systemImage: "square.and.arrow.up") { Task { await presenter.share(file) } }
                    Button(L10n.string("attachment.saveToFiles"), systemImage: "folder") { Task { await presenter.save(file) } }
                    if isCopyableAttachment(file.mediaType) {
                        Button(L10n.string("attachment.copy"), systemImage: "doc.on.doc") { Task { await presenter.copy(file) } }
                    }
                    if let showInChat {
                        Button(L10n.string("attachment.showInChat"), systemImage: "text.bubble") { showInChat() }
                    }
                }
                .accessibilityAction(named: L10n.string("attachment.share")) { Task { await presenter.share(file) } }
                .accessibilityAction(named: L10n.string("attachment.saveToFiles")) { Task { await presenter.save(file) } }
                .accessibilityAction(named: L10n.string(isCopyableAttachment(file.mediaType) ? "attachment.copy" : "attachment.quickLook")) {
                    Task {
                        if isCopyableAttachment(file.mediaType) { await presenter.copy(file) } else { await presenter.open(file) }
                    }
                }
        } else {
            content
        }
    }
}

// MARK: - Workspace files

/// `WorkspaceFileChip` (`WorkspaceFileChip.tsx`): the bytes live in the
/// workspace, so the chip shows the name and size, and a tap shows the
/// full path with Copy Path.
struct WorkspaceFileChip: View {
    let part: ChatWorkspaceFileReferencePart
    @State private var showsPath = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Button {
            showsPath = true
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "internaldrive")
                    .scaledGlyph(size: 12)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .accessibilityHidden(true)
                DotBreakingText(part.workspaceFileName, breaks: dynamicTypeSize.isAccessibilitySize)
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentPrimary)
                    .lineLimit(1, atAccessibilitySizes: 3)
                    .truncationMode(.middle)
                if part.workspaceFileSize > 0 {
                    Text(verbatim: formattedFileSize(Int64(part.workspaceFileSize)))
                        .coderTextStyle(.caption)
                        .foregroundStyle(CoderColor.contentSecondary)
                        .fixedSize()
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            // At accessibility sizes 256 points left "ru…r.go".
            .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? nil : 256, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: CoderMetrics.tileSmallRadius, style: .continuous).fill(CoderColor.surfaceSecondary))
            .overlay(RoundedRectangle(cornerRadius: CoderMetrics.tileSmallRadius, style: .continuous).strokeBorder(CoderColor.border))
        }
        .buttonStyle(.plain)
        .accessibilityShowsLargeContentViewer {
            Label(part.workspaceFileName, systemImage: "internaldrive")
        }
        .accessibilityHint(part.workspaceFilePath)
        .accessibilityAction(named: L10n.string("attachment.copyPath")) { copyPath() }
        .contextMenu {
            Button(L10n.string("attachment.copyPath"), systemImage: "doc.on.doc") { copyPath() }
        }
        .popover(isPresented: $showsPath) {
            VStack(alignment: .leading, spacing: 12) {
                Text(verbatim: part.workspaceFilePath)
                    .coderTextStyle(.code)
                    .foregroundStyle(CoderColor.contentPrimary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                Button(L10n.string("attachment.copyPath")) {
                    copyPath()
                    showsPath = false
                }
                .outlineActionStyle()
            }
            .padding(16)
            .frame(maxWidth: 320)
            .presentationCompactAdaptation(.popover)
        }
    }

    private func copyPath() {
        UIPasteboard.general.string = part.workspaceFilePath
    }
}

// MARK: - Layout

/// Wraps attachments onto as many lines as they need (`FileRow`, a
/// `flex-wrap` row with an 8 px gap).
struct AttachmentFlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil))
            let needed = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            if !current.indices.isEmpty, needed > width {
                rows.append(current)
                current = Row()
            }
            current.width = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            current.height = max(current.height, size.height)
            current.indices.append(index)
        }
        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }
}

/// One inline image: its own size up to the height cap, but never narrower
/// than 45 percent of the column, so a portrait screenshot shows as a
/// readable crop rather than a sliver.
struct SingleImageFrame: Layout {
    let naturalSize: CGSize
    let maxHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        frameSize(column: proposal.width)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for subview in subviews {
            subview.place(at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center, proposal: ProposedViewSize(bounds.size))
        }
    }

    func frameSize(column: CGFloat?) -> CGSize {
        let aspect = naturalSize.width / max(naturalSize.height, 1)
        let fitHeight = min(maxHeight, max(naturalSize.height, 48))
        var width = fitHeight * aspect
        if let column, column.isFinite {
            width = min(max(width, min(column * 0.45, naturalSize.width)), column)
        }
        return CGSize(width: width, height: min(maxHeight, width / max(aspect, 0.01)))
    }
}

/// Places up to four tiles in the column width with a 2 point gap.
struct ImageGridLayout: Layout {
    var spacing: CGFloat = 2
    /// Used when the container proposes no width.
    var fallbackWidth: CGFloat = 260

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = resolvedWidth(proposal.width)
        let frames = tileFrames(count: subviews.count, width: width)
        return CGSize(width: width, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let frames = tileFrames(count: subviews.count, width: bounds.width)
        for (subview, frame) in zip(subviews, frames) {
            subview.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                proposal: ProposedViewSize(frame.size)
            )
        }
    }

    private func resolvedWidth(_ proposed: CGFloat?) -> CGFloat {
        guard let proposed, proposed.isFinite, proposed > 0 else { return fallbackWidth }
        return proposed
    }

    func tileFrames(count: Int, width: CGFloat) -> [CGRect] {
        let half = (width - spacing) / 2
        switch count {
        case 0:
            return []
        case 1:
            return [CGRect(x: 0, y: 0, width: width, height: width * 0.75)]
        case 2:
            return [
                CGRect(x: 0, y: 0, width: half, height: half),
                CGRect(x: half + spacing, y: 0, width: half, height: half),
            ]
        case 3:
            let side = (width - spacing) / 3
            let large = width - spacing - side
            let height = side * 2 + spacing
            return [
                CGRect(x: 0, y: 0, width: large, height: height),
                CGRect(x: large + spacing, y: 0, width: side, height: side),
                CGRect(x: large + spacing, y: side + spacing, width: side, height: side),
            ]
        default:
            return (0..<min(count, 4)).map { index in
                CGRect(
                    x: CGFloat(index % 2) * (half + spacing),
                    y: CGFloat(index / 2) * (half + spacing),
                    width: half, height: half
                )
            }
        }
    }
}
