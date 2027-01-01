import CoderModels
import DesignKit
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
                if let origin = presentation.origin {
                    Text(verbatim: origin)
                        .coderTextStyle(.caption)
                        .foregroundStyle(CoderColor.contentSecondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, CoderMetrics.space12)
                        .padding(.vertical, 10)
                    Rectangle().fill(CoderColor.border).frame(height: 1)
                }
                ToolBodyView(body: body, isCapped: current == .preview)
                if let host = presentation.innerCalls { InnerToolCards(host: host) }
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
