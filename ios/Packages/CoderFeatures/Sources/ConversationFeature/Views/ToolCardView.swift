import CoderModels
import DesignKit
import DiffKit
import MarkdownKit
import SwiftUI
import UIKit

/// Opens a tool card link. The app injects it because the target screens
/// live in other modules.
public struct OpenToolLinkAction: Sendable {
    let open: @MainActor @Sendable (ToolLink) -> Void

    public init(_ open: @escaping @MainActor @Sendable (ToolLink) -> Void) {
        self.open = open
    }
}

/// Opens an `open_preview` card's preview. The app injects it because the
/// preview screen lives in another module.
public struct OpenToolPreviewAction: Sendable {
    let open: @MainActor @Sendable (AppPreviewTarget) -> Void

    public init(_ open: @escaping @MainActor @Sendable (AppPreviewTarget) -> Void) {
        self.open = open
    }
}

extension EnvironmentValues {
    @Entry var insideReceipt = false
    @Entry public var openToolLink: OpenToolLinkAction?
    @Entry public var openToolPreview: OpenToolPreviewAction?
}

/// One tool card (`k-tool`; `tools/ToolCall.tsx`). The header toggles
/// between collapsed and expanded; preview shows the body height-capped.
struct ToolCardView: View {
    let presentation: ToolPresentation
    /// A static chevron for a card whose tap opens another screen.
    var showsDisclosure = false
    @Environment(\.insideReceipt) private var insideReceipt
    @RowState("card") private var state: ToolCardState? = nil
    @Environment(\.transcriptLayoutIntent) private var layoutIntent
    @Environment(\.openToolLink) private var openToolLink
    @Environment(\.openToolPreview) private var openToolPreview
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// The header label's base size, used to scale the icons.
    @ScaledMetric(relativeTo: .subheadline) private var labelSize: CGFloat = 14
    @ScaledMetric(relativeTo: .footnote) private var scaledStepSymbol: CGFloat = StepRowMetrics.symbol
    private var stepSymbol: CGFloat { min(22, scaledStepSymbol) }

    /// The header icons grow with the label, up to 1.5 times their size: at
    /// 2x the wider icon column broke "(SIGKILL)" in the killed badge at AX5.
    private var iconScale: CGFloat { min(labelSize / 14, 1.5) }

    private var current: ToolCardState { state ?? presentation.defaultState }

    /// The web shows a failure's reason in a hover tooltip on the error
    /// icon. Touch has no hover, so a failed card without content expands to
    /// show the reason instead.
    private var cardBody: ToolBody? {
        if let body = presentation.body { return body }
        return presentation.isFailed ? .text(presentation.errorMessage, isError: true) : nil
    }

    private var hasContent: Bool { cardBody != nil }
    private var rowHeight: CGFloat { insideReceipt ? StepRowMetrics.minHeight : CoderMetrics.touchTarget }

    var body: some View {
        if insideReceipt {
            VStack(alignment: .leading, spacing: 0) {
                header
                cardContents
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: CoderMetrics.cardRadius, style: .continuous).fill(CoderColor.surfaceSecondary))
                    .clipShape(RoundedRectangle(cornerRadius: CoderMetrics.cardRadius, style: .continuous))
            }
            .modifier(ToolCopyMenu(copy: presentation.copy))
            .padding(.bottom, cardBody != nil && current != .collapsed ? CoderMetrics.space8 : 0)
            .environment(\.markdownPortForward, nil)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                header
                cardContents
            }
            .background(RoundedRectangle(cornerRadius: CoderMetrics.cardRadius, style: .continuous).fill(CoderColor.surfaceSecondary))
            .overlay(
                RoundedRectangle(cornerRadius: CoderMetrics.cardRadius, style: .continuous)
                    .strokeBorder(CoderColor.border, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: CoderMetrics.cardRadius, style: .continuous))
            .modifier(ToolCopyMenu(copy: presentation.copy))
            .environment(\.markdownPortForward, nil)
        }
    }

    @ViewBuilder
    private var cardContents: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let recording = presentation.recording {
                RecordingPreviewView(recording: recording)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)
            }
            if let body = cardBody, current != .collapsed {
                Rectangle().fill(CoderColor.border).frame(height: 1)
                ToolBodyView(body: body, isCapped: current == .preview)
            }
        }
    }

    @ViewBuilder
    private var header: some View {
        if insideReceipt {
            if shownLink != nil || showsPreviewAction {
                if stacksPreviewAction {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 0) {
                            stepToggle(reservesSlot: false)
                            linkButton
                            stepSlotToggle
                        }
                        previewAction
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.bottom, CoderMetrics.space8)
                    }
                } else {
                    HStack(spacing: 0) {
                        stepToggle(reservesSlot: false)
                        previewAction
                        linkButton
                        stepSlotToggle
                    }
                }
            } else {
                stepToggle()
            }
        } else if stacksPreviewAction {
            // Beside the title at accessibility sizes, the button wraps into
            // a circle and the reason into a narrow column.
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    toggle
                    linkButton
                }
                previewAction
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, CoderMetrics.space8)
            }
        } else {
            HStack(spacing: 0) {
                toggle
                previewAction
                linkButton
            }
        }
    }

    private var stacksPreviewAction: Bool {
        dynamicTypeSize.isAccessibilitySize && showsPreviewAction
    }

    @ViewBuilder
    private var linkButton: some View {
        if let link = shownLink {
            Button {
                openToolLink?.open(link)
            } label: {
                Image(systemName: "arrow.up.right.square")
                    .font(.system(size: 14 * iconScale))
                    .foregroundStyle(CoderColor.contentSecondary)
                    .frame(width: 36, height: rowHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(linkLabel(link))
        }
    }

    private var shownLink: ToolLink? {
        openToolLink == nil ? nil : presentation.link
    }

    /// `OpenPreviewTool.tsx:87-108`: an `xs` outline button, or the reason in
    /// right-aligned secondary text.
    @ViewBuilder
    private var previewAction: some View {
        switch presentation.preview {
        case .open(let target)? where openToolPreview != nil:
            Button {
                openToolPreview?.open(target)
            } label: {
                Text(L10n.string("tool.openPreview.open"))
                    .coderTextStyle(.meta)
                    .foregroundStyle(CoderColor.contentPrimary)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 28)
                    .overlay(Capsule().strokeBorder(CoderColor.borderSecondary))
                    .frame(minHeight: rowHeight)
                    .padding(.leading, stacksPreviewAction ? CoderMetrics.space12 : CoderMetrics.space8)
                    .padding(.trailing, CoderMetrics.space12)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        case .unavailable(let reason)?:
            Text(reason)
                .coderTextStyle(.meta)
                .foregroundStyle(CoderColor.contentSecondary)
                .multilineTextAlignment(stacksPreviewAction ? .leading : .trailing)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 6)
                .padding(.leading, stacksPreviewAction ? CoderMetrics.space12 : CoderMetrics.space8)
                .padding(.trailing, CoderMetrics.space12)
        default:
            EmptyView()
        }
    }

    private var showsPreviewAction: Bool {
        switch presentation.preview {
        case .open?: openToolPreview != nil
        case .unavailable?: true
        case nil: false
        }
    }

    private func linkLabel(_ link: ToolLink) -> String {
        switch link {
        case .chat: L10n.string("tool.link.viewAgent")
        case .workspace: L10n.string("tool.link.viewWorkspace")
        case .template(let name): name
        }
    }

    @ViewBuilder
    private var toggle: some View {
        if hasContent {
            Button {
                layoutIntent?()
                withoutDisclosureAnimation { state = current == .collapsed ? .expanded : .collapsed }
            } label: {
                headerRow
            }
            .buttonStyle(.plain)
        } else {
            headerRow
        }
    }

    @ViewBuilder
    private func stepToggle(reservesSlot: Bool = true) -> some View {
        if hasContent {
            Button {
                layoutIntent?()
                withoutDisclosureAnimation { state = current == .collapsed ? .expanded : .collapsed }
            } label: {
                stepHeader(reservesSlot: reservesSlot)
            }
            .buttonStyle(.plain)
        } else {
            stepHeader(reservesSlot: reservesSlot)
        }
    }

    @ViewBuilder
    private func stepHeader(reservesSlot: Bool = true) -> some View {
        if insideReceipt, presentation.isRunning, presentation.startedAt != nil {
            TimelineView(.periodic(from: .now, by: 1)) { clock in
                stepRow(reservesSlot: reservesSlot, now: clock.date)
            }
        } else {
            stepRow(reservesSlot: reservesSlot, now: .now)
        }
    }

    @ViewBuilder
    private func stepRow(reservesSlot: Bool, now: Date) -> some View {
        StepRow(
            facts: stepFacts(now: now),
            reservesSlot: reservesSlot,
            icon: { size in
                if presentation.isFailed || hasErrorBadge {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: size))
                        .foregroundStyle(CoderColor.destructive)
                } else if let asset = presentation.harnessIcon {
                    // The web's `size-4`. Monochrome logos are template assets
                    // because the web's theme filter gives them one color.
                    Image(asset, bundle: .module)
                        .resizable()
                        .scaledToFit()
                        .frame(width: size, height: size)
                        .foregroundStyle(CoderColor.contentPrimary)
                } else {
                    MCPToolIcon(icon: presentation.mcpIcon, size: size) {
                        Image(systemName: presentation.icon)
                            .font(.system(size: size))
                            .foregroundStyle(presentation.isRunning ? CoderColor.contentLink : CoderColor.contentSecondary)
                    }
                }
            },
            label: {
                if isAccessibilitySize {
                    Text(verbatim: presentation.label.breakingAfterPathSeparators)
                        .shimmer(presentation.isRunning)
                } else {
                    Text(presentation.label)
                        .shimmer(presentation.isRunning)
                }
            },
            slot: { size in
                stepSlot(size: size)
            }
        )
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(presentation.spokenLabel)
        .accessibilityActions {
            if let copy = presentation.copy {
                Button(copy.label) { UIPasteboard.general.string = copy.text }
            }
        }
    }

    private func stepFacts(now: Date) -> StepFacts {
        var facts = StepFacts()
        facts.policy = presentation.hookRewritten
        facts.time = receiptDuration(
            presentation.isRunning
                ? presentation.startedAt.map { now.timeIntervalSince($0) }
                : presentation.receiptTime
        )
        switch presentation.trailing {
        case .diffStat(let additions, let deletions)?:
            facts.added = additions
            facts.removed = deletions
        case .badge(let text, .error)?:
            facts.badge = text
        case .badge(let text, .neutral)?:
            facts.signal = text
        case .meta(let text)?:
            facts.count = text
        case nil:
            break
        }
        return facts
    }

    private var hasErrorBadge: Bool {
        switch presentation.trailing {
        case .badge(_, .error)?: return true
        default: return false
        }
    }

    @ViewBuilder
    private func stepSlot(size: CGFloat) -> some View {
        if hasContent || showsDisclosure {
            StepSlotChevron(isExpanded: current != .collapsed, size: size)
        } else {
            EmptyView()
        }
    }

    @ViewBuilder
    private var stepSlotToggle: some View {
        if hasContent {
            Button {
                layoutIntent?()
                withoutDisclosureAnimation { state = current == .collapsed ? .expanded : .collapsed }
            } label: {
                stepSlot(size: stepSymbol)
                    .frame(width: StepRowMetrics.trailingSlot * stepSymbol / StepRowMetrics.symbol)
                    .frame(minHeight: rowHeight)
            }
            .buttonStyle(.plain)
            .padding(.leading, StepRowMetrics.iconSpacing)
            .contentShape(Rectangle())
            .accessibilityHidden(true)
        } else {
            stepSlot(size: stepSymbol)
                .frame(width: StepRowMetrics.trailingSlot * stepSymbol / StepRowMetrics.symbol)
                .frame(minHeight: rowHeight)
                .padding(.leading, StepRowMetrics.iconSpacing)
                .accessibilityHidden(true)
        }
    }

    private var isAccessibilitySize: Bool { dynamicTypeSize.isAccessibilitySize }

    /// The label truncates and its suffix stays whole. At accessibility
    /// sizes the label takes up to four lines, and the suffix, the status
    /// and the trailing facts the line under it, so the label has the full
    /// width. Two lines left commands that share a start alike. A command
    /// or path breaks after its slashes and colons there, not inside a name
    /// ("$HO" over "ME/tools").
    @ViewBuilder
    private var headerLabel: some View {
        if isAccessibilitySize {
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: presentation.label.breakingAfterPathSeparators)
                    .shimmer(presentation.isRunning)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
                if hasHeaderFacts {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: CoderMetrics.space8) {
                            suffixText
                            statusSlot
                            trailingView
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            suffixText
                            HStack(spacing: CoderMetrics.space8) {
                                statusSlot
                                trailingView
                            }
                        }
                    }
                }
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(presentation.label)
                    .shimmer(presentation.isRunning)
                    .lineLimit(1)
                if let suffix = presentation.labelSuffix {
                    Text(suffix)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
        }
    }

    @ViewBuilder
    private var suffixText: some View {
        if let suffix = presentation.labelSuffix {
            Text(suffix.trimmingCharacters(in: .whitespaces))
                .lineLimit(1)
                .fixedSize()
        }
    }

    private var hasHeaderFacts: Bool {
        presentation.labelSuffix != nil
            || presentation.trailing != nil || presentation.isRunning || presentation.isFailed
    }

    private var headerRow: some View {
        // At accessibility sizes only the icon and the chevron sit beside the
        // label, centered on its first line, not on the block.
        HStack(alignment: isAccessibilitySize ? .toolHeaderFirstLine : .center, spacing: 10) {
            headerIcon
                .frame(width: 18 * iconScale)
                .accessibilityHidden(true)
            headerLabel
                .coderTextStyle(.callout)
                .foregroundStyle(CoderColor.contentSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                // The middle of the first line's capitals.
                .alignmentGuide(.toolHeaderFirstLine) { [capMiddle = labelSize * 0.36] in $0[.firstTextBaseline] - capMiddle }
            if !isAccessibilitySize {
                statusSlot
                trailingView
            }
            if showsDisclosure {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(CoderColor.contentSecondary)
                    .accessibilityHidden(true)
            } else if hasContent, showsChevron || isAccessibilitySize {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(CoderColor.contentSecondary)
                    .disclosureRotation(isExpanded: current != .collapsed)
                    .accessibilityHidden(true)
            }
        }
        .padding(.leading, CoderMetrics.space12)
        .padding(.trailing, shownLink == nil && (stacksPreviewAction || !showsPreviewAction) ? CoderMetrics.space12 : 0)
        .frame(minHeight: rowHeight)
        // A row sized under a short height proposal squeezes its most
        // flexible part; that is the preview body, never the label.
        .fixedSize(horizontal: false, vertical: true)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(presentation.spokenLabel)
        .accessibilityActions {
            if let copy = presentation.copy {
                Button(copy.label) { UIPasteboard.general.string = copy.text }
            }
        }
    }

    @ViewBuilder
    private var headerIcon: some View {
        if let asset = presentation.harnessIcon {
            // The web's `size-4`. Monochrome logos are template assets
            // because the web's theme filter gives them one color.
            Image(asset, bundle: .module)
                .resizable()
                .scaledToFit()
                .frame(width: 16 * iconScale, height: 16 * iconScale)
                .foregroundStyle(CoderColor.contentPrimary)
        } else {
            MCPToolIcon(icon: presentation.mcpIcon, size: 16 * iconScale) {
                Image(systemName: presentation.icon)
                    .font(.system(size: 15 * iconScale))
                    .foregroundStyle(CoderColor.contentSecondary)
            }
        }
    }

    /// Outside a receipt, a badge already ends the row in the design, so it replaces the chevron.
    private var showsChevron: Bool {
        if case .badge = presentation.trailing { return false }
        return true
    }

    @ViewBuilder
    private var statusSlot: some View {
        if presentation.isRunning {
            WorkingSpinner(color: CoderColor.contentLink, size: 16 * iconScale)
        } else if presentation.isFailed, presentation.trailing == nil {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 14 * iconScale))
                .foregroundStyle(CoderColor.destructive)
        }
    }

    @ViewBuilder
    private var trailingView: some View {
        switch presentation.trailing {
        case .badge(let text, let tone)?:
            ToolBadge(text: text, tone: tone)
        case .diffStat(let additions, let deletions)?:
            DiffStatText(additions: additions, deletions: deletions)
        case .meta(let text)?:
            Text(verbatim: text)
                .coderTextStyle(.meta)
                .foregroundStyle(CoderColor.contentSecondary)
        case nil:
            EmptyView()
        }
    }
}

extension VerticalAlignment {
    private enum ToolHeaderFirstLine: AlignmentID {
        static func defaultValue(in context: ViewDimensions) -> CGFloat { context[VerticalAlignment.center] }
    }

    /// The center of a tool card header label's first line.
    static let toolHeaderFirstLine = VerticalAlignment(ToolHeaderFirstLine.self)
}

/// The web's hover-only copy button, as a long-press menu item. The header
/// carries the matching VoiceOver action.
private struct ToolCopyMenu: ViewModifier {
    let copy: ToolCopy?

    func body(content: Content) -> some View {
        if let copy {
            content
                .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: CoderMetrics.cardRadius, style: .continuous))
                .contextMenu {
                    Button(copy.label, systemImage: "doc.on.doc") {
                        UIPasteboard.general.string = copy.text
                    }
                }
        } else {
            content
        }
    }
}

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

/// `k-badge` with the `err` tone.
struct ToolBadge: View {
    let text: String
    let tone: ToolBadgeTone
    // 22 pt tall with 8 pt sides at the default size, growing with the
    // text so the shape always holds it. At accessibility sizes a badge
    // wider than the header ("Killed (SIGKILL)" at AX5) wraps, in a rounded
    // rectangle with the capsule's corner radius.
    @ScaledMetric(relativeTo: .caption) private var height: CGFloat = 22
    @ScaledMetric(relativeTo: .caption) private var inset: CGFloat = 8
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Text(verbatim: text)
            .font(CoderTextStyle.meta.font(size: 11))
            .tracking(0.2)
            .foregroundStyle(tone == .error ? CoderColor.destructive : CoderColor.contentSecondary)
            .fixedSize(horizontal: !dynamicTypeSize.isAccessibilitySize, vertical: true)
            .padding(.horizontal, inset)
            .padding(.vertical, 3)
            .frame(minHeight: height)
            .background {
                if dynamicTypeSize.isAccessibilitySize {
                    RoundedRectangle(cornerRadius: height / 2, style: .continuous).fill(fill)
                } else {
                    Capsule().fill(fill)
                }
            }
    }

    private var fill: Color {
        tone == .error ? CoderColor.destructive.opacity(0.14) : CoderColor.surfaceTertiary
    }
}

struct StepErrorBadge: View {
    let text: String

    @ScaledMetric(relativeTo: .caption) private var metaSize: CGFloat = 12.5

    var body: some View {
        Text(verbatim: text)
            .font(.system(size: metaSize, design: .monospaced))
            .lineLimit(1)
            .foregroundStyle(CoderColor.gitDeleted)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(CoderColor.destructive.opacity(0.16), in: .rect(cornerRadius: 5))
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
                CodeBox(text: content)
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
            Text(verbatim: text)
                .coderTextStyle(.callout)
                .foregroundStyle(isError ? CoderColor.destructive : CoderColor.contentSecondary)
                .padding(.horizontal, CoderMetrics.space12)
                .padding(.vertical, 10)
                .textSelection(.enabled)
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

extension ToolPresentation {
    /// The header's VoiceOver label.
    var spokenLabel: String {
        var parts = [label + (labelSuffix ?? "")]
        if isRunning { parts.append(L10n.string("tool.card.running")) }
        if isFailed { parts.append(errorMessage) }
        if case .badge(let text, _)? = trailing { parts.append(text) }
        if case .diffStat(let additions, let deletions)? = trailing {
            parts.append("+\(additions) \u{2212}\(deletions)")
        }
        if hookRewritten { parts.append(L10n.string("tool.policy.modifiedSpoken")) }
        return parts.joined(separator: ", ")
    }
}

/// "Modified by policy" above a card a lifecycle hook rewrote
/// (`ToolCall.tsx:58-83`). It sits outside the header so cards without one
/// keep it.
struct PolicyBadge: View {
    var body: some View {
        Label {
            Text(L10n.string("tool.policy.modified"))
        } icon: {
            Image(systemName: "shield")
        }
        .labelStyle(PolicyBadgeLabelStyle())
        .font(CoderTextStyle.body.font(size: 11))
        .foregroundStyle(CoderColor.contentSecondary)
        .padding(.horizontal, 4)
        .overlay(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .strokeBorder(CoderColor.border, lineWidth: 1)
        )
    }
}

private struct PolicyBadgeLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.accessibilityHidden(true)
            configuration.title
        }
    }
}

extension View {
    /// The badge above the card. Where the card's header speaks the phrase,
    /// VoiceOver skips the badge; headerless cards keep it as an element.
    func policyBadge(_ isRewritten: Bool, isSpokenByCard: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if isRewritten {
                PolicyBadge().accessibilityHidden(isSpokenByCard)
            }
            self
        }
    }
}

/// Monospaced preformatted text that scrolls sideways (`white-space: pre`).
struct CodeBox: View {
    let text: String
    var color: Color = CoderColor.contentSecondary

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Text(verbatim: text)
                .coderTextStyle(.codeBlock)
                .foregroundStyle(color)
                .fixedSize(horizontal: true, vertical: false)
                .textSelection(.enabled)
                .padding(.horizontal, CoderMetrics.space12)
                .padding(.vertical, 10)
        }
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
            Text(verbatim: path)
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
