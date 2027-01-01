import CoderModels
import DesignKit
import DiffKit
import MarkdownKit
import SwiftUI
import UIKit

/// `ToolResultImage`: the image at its own size, at most `max-h-96` tall
/// and never wider than the card, drawn from a thumbnail decoded off the
/// main thread at the size it shows. A tap opens the original in Quick
/// Look, the app's counterpart of the web's lightbox.
private struct ToolImageView: View {
    let image: ToolImage
    @Environment(AttachmentPresenter.self) private var presenter: AttachmentPresenter?
    @Environment(\.displayScale) private var displayScale
    @State private var drawnSize = CGSize.zero
    @State private var loaded: LoadedThumbnail?
    /// The image whose bytes did not decode, though its header did. Its
    /// card shows no image, as one `UIImage(data:)` could not read did.
    @State private var failedKey: String?

    private struct LoadedThumbnail {
        var key: ThumbnailKey
        var image: UIImage
    }

    private struct ThumbnailKey: Hashable {
        var cacheKey: String
        var maxPixelSize: Int
    }

    var body: some View {
#if DEBUG
        let _ = StreamPerfSpans.count("body.ToolImage")
#endif
        if let pixelSize = image.pixelSize, failedKey != image.cacheKey {
            let key = thumbnailKey(pixelSize)
            ToolImageFrame(pixelSize: pixelSize) {
                Button {
                    guard let presenter else { return }
                    Task { await presenter.open(image.file) }
                } label: {
                    thumbnail(key)
                        .onGeometryChange(for: CGSize.self, of: \.size) { drawnSize = $0 }
                }
                .buttonStyle(.plain)
                .disabled(presenter == nil)
                .accessibilityLabel(image.label)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .task(id: key) { await load(key) }
        }
    }

    @ViewBuilder
    private func thumbnail(_ key: ThumbnailKey?) -> some View {
        if let shown = shownImage(key) {
            Image(uiImage: shown).resizable()
        } else {
            CoderColor.surfaceSecondary
        }
    }

    /// The thumbnail for this size, or one of another size until this one
    /// is drawn, as after a rotation.
    private func shownImage(_ key: ThumbnailKey?) -> UIImage? {
        if let loaded, loaded.key == key { return loaded.image }
        if let cached = ToolImageThumbnails.shared.entry(for: image.cacheKey) { return cached.image }
        return loaded?.key.cacheKey == image.cacheKey ? loaded?.image : nil
    }

    /// The thumbnail for the size drawn, in pixels on the long side, in
    /// steps of 8 so a fraction of a point does not decode again, and no
    /// larger than the image. Nil before the first layout.
    private func thumbnailKey(_ pixelSize: CGSize) -> ThumbnailKey? {
        let longSide = max(drawnSize.width, drawnSize.height) * displayScale
        guard longSide > 0 else { return nil }
        let stepped = (Int(longSide.rounded(.up)) + 7) / 8 * 8
        return ThumbnailKey(cacheKey: image.cacheKey, maxPixelSize: min(stepped, Int(max(pixelSize.width, pixelSize.height))))
    }

    private func load(_ key: ThumbnailKey?) async {
        guard let key, loaded?.key != key else { return }
        let thumbnails = ToolImageThumbnails.shared
        if let cached = thumbnails.entry(for: key.cacheKey), cached.maxPixelSize == key.maxPixelSize {
            loaded = LoadedThumbnail(key: key, image: cached.image)
            return
        }
        let decoded = await ToolImageThumbnails.decode(base64: image.base64, maxPixelSize: key.maxPixelSize)
        guard !Task.isCancelled else { return }
        guard let decoded else {
            failedKey = key.cacheKey
            return
        }
        thumbnails.insert(decoded, for: key.cacheKey, maxPixelSize: key.maxPixelSize)
        loaded = LoadedThumbnail(key: key, image: decoded)
    }
}

/// `max-h-96 w-auto object-contain` under the web's `max-width: 100%`: a
/// pixel is a point, as a CSS pixel is, the height stops at 384 points and
/// the width at the column, with the aspect kept and no upscaling.
struct ToolImageFrame: Layout {
    static let maxHeight: CGFloat = 384
    let pixelSize: CGSize

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        frameSize(column: proposal.width)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for subview in subviews {
            subview.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size))
        }
    }

    func frameSize(column: CGFloat?) -> CGSize {
        let aspect = pixelSize.width / pixelSize.height
        var width = min(pixelSize.width, Self.maxHeight * aspect)
        if let column, column.isFinite { width = min(width, max(column, 0)) }
        return CGSize(width: width, height: width / aspect)
    }
}

/// The content under the header (`k-tool-body`).
struct ToolBodyView: View {
    let body_: ToolBody
    let isCapped: Bool
    @Environment(\.openToolLink) private var openToolLink
    /// The row arrow grows with the row's callout text, up to 1.5x, as the
    /// header icons do.
    @ScaledMetric(relativeTo: .subheadline) private var linkIconSize: CGFloat = 13

    init(body: ToolBody, isCapped: Bool) {
        self.body_ = body
        self.isCapped = isCapped
    }

    /// `max-h-64` (16 rem).
    private static let previewHeight: CGFloat = 256

    var body: some View {
        content(body_)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(maxHeight: isCapped ? Self.previewHeight : nil, alignment: .top)
            // The frame would grow to the cap with any spare room, which the
            // rows after it in an open block then lack.
            .fixedSize(horizontal: false, vertical: true)
            .clipped()
    }

    @ViewBuilder
    private func content(_ body: ToolBody) -> some View {
        switch body {
        case .terminal(let command, let blocks, let runningSince):
            TerminalBody(command: command, blocks: blocks, runningSince: runningSince, showsCommand: !isCapped)
        case .file(let path, let content):
            // The web hides the viewer's file header (`ReadFileTool.tsx`);
            // here it keeps the full path the header label shortens.
            VStack(alignment: .leading, spacing: 0) {
                ToolFileHeader(path: path, diff: nil)
                CodeBox(text: HiddenCharacters.shown(content))
            }
        case .diffs(let files):
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(files.enumerated()), id: \.offset) { index, file in
                    if index > 0 { Rectangle().fill(CoderColor.border).frame(height: 1) }
                    DiffBox(file: file)
                }
            }
        case .markdown(let text):
            MessageMarkdown(text: text, style: .secondary)
                .padding(.horizontal, CoderMetrics.space12)
                .padding(.vertical, 10)
        case .streamingMarkdown(let text):
            SmoothStreamingText(text: text, isStreaming: true) { visible in
                MessageMarkdown(text: visible, style: .secondary, isStreaming: true)
            }
            .padding(.horizontal, CoderMetrics.space12)
            .padding(.vertical, 10)
        case .inputOutput(let input, let output):
            VStack(alignment: .leading, spacing: 0) {
                if let input {
                    LabeledBox(label: L10n.string("tool.generic.input"), text: input)
                }
                if let output {
                    if input != nil { Rectangle().fill(CoderColor.border).frame(height: 1) }
                    LabeledBox(label: input == nil ? nil : L10n.string("tool.generic.output"), text: output)
                }
            }
        case .text(let text, let isError):
            let long = LongText(text, limit: .code)
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: long.shown)
                    .coderTextStyle(.callout)
                    .foregroundStyle(isError ? CoderColor.destructive : CoderColor.contentSecondary)
                    .padding(.horizontal, CoderMetrics.space12)
                    .padding(.vertical, 10)
                    .textSelection(.enabled)
                if long.isCut { ToolRestTooLong() }
            }
        case .rows(let rows):
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    switch row.link {
                    case .page(let url)?:
                        Link(destination: url) { linkedRow(row) }
                            .buttonStyle(.plain)
                    case .app(let link)? where openToolLink != nil:
                        Button { openToolLink?.open(link) } label: { linkedRow(row) }
                            .buttonStyle(.plain)
                    case nil where row.toolIcon != nil:
                        FoundToolRow(row: row).rowStateScope("tool-\(index)")
                    default:
                        rowText(row)
                            .textSelection(.enabled)
                    }
                }
            }
            .padding(.horizontal, CoderMetrics.space12)
            .padding(.vertical, 10)
        case .buildLog(let log):
            VStack(alignment: .leading, spacing: 0) {
                WorkspaceBuildLogView(log: log)
                if log.showsAgentLogs {
                    WorkspaceAgentLogView(log: log)
                }
            }
        case .image(let image):
            ToolImageView(image: image)
                .padding(.horizontal, CoderMetrics.space12)
                .padding(.vertical, 10)
        case .cards(let cards):
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(cards.enumerated()), id: \.offset) { index, card in
                    ToolCardView(presentation: card)
                        .policyBadge(card.hookRewritten)
                        .rowStateScope("card-\(index)")
                }
            }
            .padding(8)
        case .stack(let parts):
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                    if index > 0 { Rectangle().fill(CoderColor.border).frame(height: 1) }
                    ToolBodyView(body: part, isCapped: false)
                }
            }
        }
    }

    private func linkedRow(_ row: ToolRow) -> some View {
        HStack(alignment: .top, spacing: 8) {
            rowText(row)
                .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "arrow.up.right.square")
                .font(.system(size: min(linkIconSize, 13 * 1.5)))
                .foregroundStyle(CoderColor.contentSecondary)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
    }

    private func rowText(_ row: ToolRow) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: row.title)
                .coderTextStyle(row.isMonospaced ? .codeBlock : .callout)
                .foregroundStyle(CoderColor.contentPrimary)
            if let detail = row.detail, !detail.isEmpty {
                Text(verbatim: detail)
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
            }
        }
    }
}

/// A tool `find_tools` matched (`FindToolsTool.tsx`): its server's icon,
/// name and description. A description past three lines opens on a tap.
private struct FoundToolRow: View {
    let row: ToolRow
    @RowState("description") private var isExpanded = false
    @State private var isLong = false
    @Environment(\.transcriptLayoutIntent) private var layoutIntent
    @ScaledMetric(relativeTo: .subheadline) private var iconSize: CGFloat = 16

    var body: some View {
        if isLong || isExpanded {
            Button {
                layoutIntent?()
                isExpanded.toggle()
            } label: {
                content.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(L10n.string(isExpanded ? "tool.findTools.less" : "tool.findTools.more"))
        } else {
            content.textSelection(.enabled)
        }
    }

    private var content: some View {
        HStack(alignment: .top, spacing: 8) {
            let size = min(iconSize, 24)
            MCPToolIcon(icon: row.toolIcon?.mcpIcon, size: size) {
                Image(systemName: row.toolIcon?.symbol ?? "wrench")
                    .font(.system(size: size * 0.85))
                    .foregroundStyle(CoderColor.contentSecondary)
            }
            .frame(width: size)
            .padding(.top, 2)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: row.title)
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.contentPrimary)
                if let detail = row.detail { description(detail) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func description(_ detail: String) -> some View {
        if isExpanded {
            text(detail)
        } else {
            // Without its paragraph breaks the preview shows more of it.
            let preview = detail.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            text(preview)
                .lineLimit(3)
                .background {
                    // The whole text fits the preview's height, or it is cut.
                    ViewThatFits(in: .vertical) {
                        text(preview).hidden().onAppear { isLong = false }
                        Color.clear.onAppear { isLong = true }
                    }
                    .accessibilityHidden(true)
                }
        }
    }

    private func text(_ value: String) -> some View {
        Text(verbatim: value)
            .coderTextStyle(.caption)
            .foregroundStyle(CoderColor.contentSecondary)
            .multilineTextAlignment(.leading)
    }
}

/// Monospaced preformatted text that scrolls sideways (`white-space: pre`).
struct CodeBox: View {
    let text: String
    var color: Color = CoderColor.contentSecondary

    var body: some View {
        let long = LongText(text, limit: .code)
        VStack(alignment: .leading, spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                Text(verbatim: long.shown)
                    .coderTextStyle(.codeBlock)
                    .foregroundStyle(color)
                    .fixedSize(horizontal: true, vertical: false)
                    .textSelection(.enabled)
                    .padding(.horizontal, CoderMetrics.space12)
                    .padding(.vertical, 10)
            }
            if long.isCut { ToolRestTooLong() }
        }
    }
}

private struct ToolRestTooLong: View {
    var body: some View {
        RestTooLong(copiesAll: false)
            .padding(.horizontal, CoderMetrics.space12)
            .padding(.bottom, 10)
    }
}

private struct LabeledBox: View {
    let label: String?
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let label {
                Text(label)
                    .coderTextStyle(.label)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .padding(.horizontal, CoderMetrics.space12)
                    .padding(.top, 10)
            }
            CodeBox(text: text)
        }
    }
}

/// `ShellTranscriptBody` (`ExecuteTool.tsx:175-232`): the command when
/// expanded, the output, the error in red, and a live elapsed time.
private struct TerminalBody: View {
    @Environment(\.insideReceipt) private var insideReceipt
    let command: String
    let blocks: [ExecuteRenderData.Block]
    let runningSince: Timestamp?
    let showsCommand: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showsCommand, !command.isEmpty {
                CodeBox(text: "$ " + command, color: CoderColor.contentPrimary)
            }
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                CodeBox(text: block.text, color: block.kind == .error ? CoderColor.destructive : CoderColor.contentSecondary)
            }
            if let runningSince {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(verbatim: formatElapsed(context.date.timeIntervalSince(runningSince.date)))
                        .coderTextStyle(.meta)
                        .foregroundStyle(CoderColor.contentSecondary)
                        .monospacedDigit()
                        .padding(.horizontal, CoderMetrics.space12)
                        .padding(.vertical, 8)
                }
            }
        }
        .background(CoderColor.surfacePrimary.opacity(0.4))
    }

    private func formatElapsed(_ seconds: TimeInterval) -> String {
        insideReceipt ? receiptDuration(seconds) ?? "" : formatShellDuration(milliseconds: max(0, seconds) * 1000)
    }
}

/// The full path above a file's content or diff (`DiffFileHeader.tsx`).
struct ToolFileHeader: View {
    let path: String
    let diff: FileDiff?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if diff != nil {
                // Tool diffs always parse as a "change", so the web's
                // letter (`DiffFileHeader.tsx`) is always "M" and says
                // nothing VoiceOver needs.
                Text(verbatim: "M")
                    .font(.custom(CoderFonts.Face.uiSemibold.name, size: 11, relativeTo: .caption2))
                    .foregroundStyle(CoderColor.gitModified)
                    .accessibilityHidden(true)
            }
            Text(verbatim: HiddenCharacters.shown(path, isFile: false))
                .coderTextStyle(.code)
                .foregroundStyle(CoderColor.contentPrimary)
                .lineLimit(1)
                .truncationMode(.head)
            Spacer(minLength: 8)
            if let diff {
                DiffStatText(additions: diff.additions, deletions: diff.deletions)
            }
        }
        .padding(.horizontal, CoderMetrics.space12)
        .padding(.vertical, 8)
    }
}

/// One file's unified diff (`k-tool-body` with diff line colors), under
/// its path as on the web (`WriteFileTool.tsx`, `EditFilesTool.tsx`).
struct DiffBox: View {
    let file: ToolFileDiff

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ToolFileHeader(path: file.path, diff: file.diff)
            if let diff = file.diff {
                DiffEmphasisReader(DiffEmphasisKey(name: diff.newPath == "/dev/null" ? diff.oldPath : diff.newPath, hunks: diff.hunks)) { emphasis in
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(diff.hunks.enumerated()), id: \.offset) { _, hunk in
                            Text(verbatim: "@@ -\(hunk.oldStart),\(hunk.oldLines) +\(hunk.newStart),\(hunk.newLines) @@")
                                .coderTextStyle(.codeBlock)
                                .foregroundStyle(CoderColor.contentSecondary)
                                .padding(.horizontal, CoderMetrics.space12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(CoderColor.surfaceTertiary)
                            // The web's tool diffs wrap (`getDiffViewerOptions`,
                            // `overflow: "wrap"`) and order and number lines as
                            // the Git panel's unified diff does.
                            ForEach(Array(hunk.unifiedLines.enumerated()), id: \.offset) { _, line in
                                DiffLineView(line: line, number: line.newNumber ?? line.oldNumber, numberDigits: diff.hunks.lineNumberDigits, isSelected: false, wraps: true, emphasis: emphasis.ranges(for: line))
                            }
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
        }
    }
}
