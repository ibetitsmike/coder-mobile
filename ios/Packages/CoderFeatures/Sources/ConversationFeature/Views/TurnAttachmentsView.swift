import CoderModels
import DesignKit
import SwiftUI
import UIKit

/// The turn's files under its answer. The web shows a pill that opens a list
/// (`TurnAttachments.tsx`); here the previews are in the chat (DECISIONS P60):
/// pictures as in a message, other files as tiles with their first page or
/// lines. The list opens for the files that do not fit.
struct TurnAttachmentsView: View {
    static let maxTiles = 4
    /// A phone's column; a wider one would blow the pictures up.
    static let maxWidth: CGFloat = 420

    let attachments: [MessageAttachment]
    var evictedFileIDs: Set<String> = []
    @Environment(AttachmentPresenter.self) private var presenter: AttachmentPresenter?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var showsList = false

    var body: some View {
        let images = attachments.filter { isRasterImageMediaType($0.file.mediaType) }
        let files = attachments.filter { !isRasterImageMediaType($0.file.mediaType) }
        VStack(alignment: .leading, spacing: 8) {
            // Older history can put files before these, so every preview
            // follows its file and not its place.
            Group {
                if images.count == 1, let image = images.first?.file {
                    ImageAttachmentView(file: image, isEvicted: isEvicted(image))
                } else if images.count > 1 {
                    ImageAttachmentGrid(files: images.map(\.file), evictedFileIDs: evictedFileIDs)
                }
            }
            .id(images.map(\.id))
            if !files.isEmpty { tiles(Array(files.prefix(Self.maxTiles))) }
            if files.count > Self.maxTiles || images.count > ImageAttachmentGrid.visibleCount {
                Button(L10n.format("attachment.showAll", attachments.count)) { showsList = true }
                    .buttonStyle(.plain)
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.contentLink)
                    .frame(minHeight: CoderMetrics.touchTarget)
                    .contentShape(Rectangle())
            }
        }
        .frame(maxWidth: Self.maxWidth, alignment: .leading)
        .padding(.vertical, 4)
        .sheet(isPresented: $showsList) { list }
    }

    private func tiles(_ files: [MessageAttachment]) -> some View {
        let columns = files.count == 1 || dynamicTypeSize.isAccessibilitySize ? 1 : 2
        return Grid(horizontalSpacing: 8, verticalSpacing: 8) {
            ForEach(Array(stride(from: 0, to: files.count, by: columns)), id: \.self) { start in
                GridRow(alignment: .top) {
                    ForEach(start..<start + columns, id: \.self) { index in
                        if files.indices.contains(index) {
                            FilePreviewTile(file: files[index].file, isEvicted: isEvicted(files[index].file))
                                .id(files[index].id)
                        } else {
                            Color.clear.gridCellUnsizedAxes(.vertical)
                        }
                    }
                }
            }
        }
    }

    private var list: some View {
        NavigationStack {
            ScrollView {
                AttachmentList(attachments: attachments, evictedFileIDs: evictedFileIDs)
                    .padding(CoderMetrics.space16)
            }
            .background(CoderColor.surfacePrimary.ignoresSafeArea())
            .navigationTitle(L10n.string("attachment.turnPill"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.string("attachment.done")) { showsList = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .attachmentPresentation(presenter.map(sheetPresenter))
    }

    private func isEvicted(_ file: ChatFilePart) -> Bool {
        file.fileID.map(evictedFileIDs.contains) ?? false
    }

    /// The sheet presents its own Quick Look over the turn's images.
    private func sheetPresenter(_ presenter: AttachmentPresenter) -> AttachmentPresenter {
        let sheet = AttachmentPresenter(loader: presenter.loader)
        sheet.chatImages = attachments.map(\.file).filter { isRasterImageMediaType($0.mediaType) }.reversed()
        return sheet
    }
}

/// A file as a tile: a PDF's first page, a text's first lines or the type,
/// then its name. Other files, which can be large, load when opened.
struct FilePreviewTile: View {
    private static let previewHeight: CGFloat = 96

    let file: ChatFilePart
    var isEvicted = false
    @Environment(AttachmentLoader.self) private var loader: AttachmentLoader?
    @Environment(AttachmentPresenter.self) private var presenter: AttachmentPresenter?
    @Environment(\.displayScale) private var displayScale
    @State private var page: UIImage?
    @State private var text: String?
    @State private var size: Int64?

    private var name: String { attachmentDisplayName(mediaType: file.mediaType, name: file.name) }
    private var badge: String { attachmentBadgeLabel(mediaType: file.mediaType, name: file.name) }
    private var typeName: String { badge.isEmpty ? L10n.string("attachment.file") : badge }
    private var isText: Bool { isTextPreviewAttachmentMediaType(file.mediaType) }
    private var isPDF: Bool { file.mediaType == "application/pdf" }

    var body: some View {
        let state: AttachmentLoader.State = isEvicted ? .expired : (loader?.state(file) ?? .idle)
        switch state {
        case .expired:
            AttachmentFailureTile(isImage: false, expired: true, detail: nil, rowName: name, onRetry: nil)
                .rowStateScope(attachmentStateKey(file))
        case .failed(let detail):
            AttachmentFailureTile(isImage: false, expired: false, detail: detail, rowName: name) { loader?.retry(file) }
                .rowStateScope(attachmentStateKey(file))
        case .idle, .loading, .loaded:
            tile(state)
        }
    }

    private func tile(_ state: AttachmentLoader.State) -> some View {
        let shape = RoundedRectangle(cornerRadius: CoderMetrics.tileRadius, style: .continuous)
        return Button {
            Task { await presenter?.open(file) }
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                preview(state)
                    .frame(maxWidth: .infinity)
                    .frame(height: Self.previewHeight)
                    .background(CoderColor.surfaceTertiary)
                    .clipped()
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: name)
                        .coderTextStyle(.callout)
                        .foregroundStyle(CoderColor.contentPrimary)
                        .lineLimit(1, atAccessibilitySizes: 3)
                        .truncationMode(.middle)
                    Text(verbatim: [typeName, size.map(formattedFileSize)].compactMap { $0 }.joined(separator: " \u{00B7} "))
                        .coderTextStyle(.caption)
                        .foregroundStyle(CoderColor.contentSecondary)
                        .lineLimit(1, atAccessibilitySizes: 2)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(CoderColor.surfaceSecondary)
            .clipShape(shape)
            .overlay(shape.strokeBorder(CoderColor.border))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onAppear { if isText || isPDF { loader?.load(file) } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(size.map { L10n.format("attachment.a11y.fileSized", name, typeName, formattedFileSize($0)) }
            ?? L10n.format("attachment.a11y.file", name, typeName))
        .accessibilityHint(L10n.string("attachment.a11y.openHint"))
        .attachmentActions(file: file)
        .task(id: state) { await refresh(state) }
    }

    @ViewBuilder
    private func preview(_ state: AttachmentLoader.State) -> some View {
        if let page {
            Color.clear.overlay(alignment: .top) {
                Image(uiImage: page).resizable().scaledToFill()
            }
        } else if let text {
            // Fixed, as a page's picture is: the tile keeps its height.
            Color.clear.overlay(alignment: .topLeading) {
                Text(verbatim: text)
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(CoderColor.contentSecondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(8)
            }
        } else if state == .loading {
            ProgressView().controlSize(.small).tint(CoderColor.contentSecondary)
        } else {
            Image(systemName: isText ? "doc.text" : file.mediaType.hasPrefix("video/") ? "play.rectangle" : "doc")
                .font(.system(size: 28))
                .foregroundStyle(CoderColor.contentSecondary)
        }
    }

    private func refresh(_ state: AttachmentLoader.State) async {
        guard case .loaded(let url) = state else { return }
        size = fileSize(at: url)
        if isText {
            text = await Task.detached { textFilePreview(at: url) }.value
        } else if isPDF {
            page = await AttachmentThumbnails.document(
                at: url, size: CGSize(width: TurnAttachmentsView.maxWidth, height: TurnAttachmentsView.maxWidth * 1.5), scale: displayScale
            )
        }
    }
}

/// The first lines of a text file, or nil when it has no text.
func textFilePreview(at url: URL, maxLines: Int = 8) -> String? {
    guard let handle = try? FileHandle(forReadingFrom: url), let data = try? handle.read(upToCount: 2048) else { return nil }
    let lines = String(decoding: data, as: UTF8.self)
        .split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        .drop { $0.allSatisfy(\.isWhitespace) }
        .prefix(maxLines)
        .map { $0.prefix(80) }
    return lines.isEmpty ? nil : lines.joined(separator: "\n")
}
