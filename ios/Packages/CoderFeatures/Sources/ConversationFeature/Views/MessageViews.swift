import CoderModels
import DesignKit
import MarkdownKit
import SwiftUI
import UIKit

/// Markdown for a message body (docs/07 section 4.7).
struct MessageMarkdown: View {
    let text: String
    var style: MarkdownStyle = .assistant
    var preservesSoftBreaks = false
    /// Text of the live row, still arriving.
    var isStreaming = false
    /// The copy button below copies the whole message.
    var copiesAll = false

    var body: some View {
        MarkdownView(text, style: style, preservesSoftBreaks: preservesSoftBreaks, isStreaming: isStreaming, copiesAll: copiesAll)
    }
}

private struct MessageActions: View {
    let text: String
    @Environment(ComposerModel.self) private var composer: ComposerModel?
    @Environment(\.shellLayout) private var layout

    var body: some View {
        Button(L10n.string("message.copy"), systemImage: "doc.on.doc") {
            UIPasteboard.general.string = text
        }
        if layout == .regular, let composer, composer.canSubmitChatTurn {
            Button(L10n.string("message.quote"), systemImage: "text.quote") {
                let prefix = composer.text.isEmpty || composer.text.hasSuffix("\n") ? "" : "\n"
                let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
                composer.insertText(prefix + lines.map { "> \($0)" }.joined(separator: "\n") + "\n\n")
                composer.requestFocus()
            }
        }
    }
}

/// The full time a turn ended, in a menu that is about the turn. The web
/// shows an earlier turn's time on hover.
private struct TurnTimeMenuRow: View {
    let date: Date

    var body: some View {
        Section {
            Button {} label: { Text(verbatim: L10n.format("message.finished", turnTimeDetail(date))) }
                .disabled(true)
        }
    }
}

/// Measure the bubble at its ideal width first: the Markdown stack fills
/// any finite width, even when the entire prompt is a single word.
private struct PromptLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let bubble = subviews.first else { return .zero }
        let ideal = bubble.sizeThatFits(.unspecified)
        guard let width = proposal.width, ideal.width > width * 0.75 else { return ideal }
        return bubble.sizeThatFits(ProposedViewSize(width: width * 0.75, height: nil))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

struct UserBubble: View {
    let entry: ParsedMessageEntry
    var neighbors: UserMessageNeighbors?
    /// When the turn this message started ended.
    var turnEndedAt: Date?
    @Environment(ComposerModel.self) private var composer: ComposerModel?
    @Environment(\.userMessageJump) private var jump
    @Environment(\.shellLayout) private var layout

    var body: some View {
        let segments = userInlineSegments(entry.parsed.blocks)
        let hasChips = segments.contains { if case .chips = $0 { true } else { false } }
        let answer = hasChips ? nil : parseAsyncAnswer(entry.parsed.markdown)
        let text = hasChips ? userInlineCopyText(segments) : answer?.body ?? entry.parsed.markdown
        let bubble = content(text: answer?.body ?? entry.parsed.markdown, segments: hasChips ? segments : nil)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Self.shape.fill(CoderColor.surfaceTertiary))
            // The lifted preview is the bubble itself, not the row.
            .contentShape(.contextMenuPreview, Self.shape)
            .contextMenu {
                if !isBlank(text) { MessageActions(text: text) }
                if let composer, composer.canEditHistoryMessage(entry.message.id) {
                    Button(L10n.string("message.edit"), systemImage: "pencil") {
                        composer.editHistoryMessage(entry.message.id)
                    }
                }
                if let jump, let neighbors, neighbors.canJump {
                    // `MessageActions.tsx:101-124`.
                    jumpButton("message.jumpPrevious", systemImage: "chevron.up", to: neighbors.previous, jump)
                    jumpButton("message.jumpNext", systemImage: "chevron.down", to: neighbors.next, jump)
                }
                if let turnEndedAt { TurnTimeMenuRow(date: turnEndedAt) }
            }
        if layout == .regular {
            PromptLayout { bubble }
                .frame(maxWidth: .infinity, alignment: .trailing)
        } else {
            HStack {
                Spacer(minLength: 0)
                bubble
                    .containerRelativeFrame(.horizontal, alignment: .trailing) { width, _ in
                        (width - 2 * CoderMetrics.space16) * 0.84
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }

    private func jumpButton(_ key: String, systemImage: String, to rowID: String?, _ jump: UserMessageJump) -> some View {
        Button(L10n.string(key), systemImage: systemImage) {
            if let rowID { jump(rowID) }
        }
        .disabled(rowID == nil)
    }

    private static let shape = UnevenRoundedRectangle(
        topLeadingRadius: 16, bottomLeadingRadius: 16,
        bottomTrailingRadius: 4, topTrailingRadius: 16,
        style: .continuous
    )

    /// The text with its skill and file reference chips in order, then the
    /// attached files, then workspace file chips
    /// (`UserMessageContent.tsx:122-158`).
    private func content(text: String, segments: [UserInlineSegment]?) -> some View {
        let files = entry.parsed.blocks.compactMap { block -> ChatFilePart? in
            if case .file(let file) = block { return file }
            return nil
        }
        let images = files.filter { isRasterImageMediaType($0.mediaType) }
        let otherFiles = files.filter { !isRasterImageMediaType($0.mediaType) }
        let workspaceFiles = entry.parsed.blocks.compactMap { block -> ChatWorkspaceFileReferencePart? in
            if case .workspaceFileReference(let part) = block { return part }
            return nil
        }
        return VStack(alignment: .leading, spacing: 8) {
            if let segments {
                ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                    switch segment {
                    case .text(let text):
                        MessageMarkdown(text: text, style: .user, preservesSoftBreaks: true)
                            .fixedSize(horizontal: false, vertical: true)
                    case .chips(let chips):
                        AttachmentFlowLayout(spacing: 6) {
                            ForEach(Array(chips.enumerated()), id: \.offset) { _, chip in
                                switch chip {
                                case .skill(let part): SkillChip(source: part.skillSource, name: part.skillName)
                                case .fileReference(let part): FileReferenceChip(part: part)
                                }
                            }
                        }
                    }
                }
            } else if !isBlank(text) {
                MessageMarkdown(text: text, style: .user, preservesSoftBreaks: true)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if images.count == 1, let image = images.first {
                ImageAttachmentView(file: image, maxHeight: 120)
            } else if images.count > 1 {
                ImageAttachmentGrid(files: images)
            }
            if !otherFiles.isEmpty {
                AttachmentFlowLayout {
                    ForEach(Array(otherFiles.enumerated()), id: \.offset) { _, file in
                        MessageAttachmentView(file: file)
                    }
                }
            }
            if !workspaceFiles.isEmpty {
                AttachmentFlowLayout {
                    ForEach(Array(workspaceFiles.enumerated()), id: \.offset) { _, part in
                        WorkspaceFileChip(part: part)
                    }
                }
            }
        }
    }
}

/// The blocks of an assistant message or of the live stream, in order:
/// text, thinking, tool cards, files (`ConversationTimeline.tsx:313-343`).
struct BlockList: View {
    let blocks: [RenderBlock]
    let tools: [MergedTool]
    let context: ToolPresentationContext
    /// Set for the live row: its last block, thinking or answer, is streaming.
    var isLive = false
    /// For each block, its index in the whole row, when a slice renders
    /// part of one; durations and thinking state key by it.
    var sourceIndices: [Int]?
    var thinkingDurations: [Int: TimeInterval] = [:]
    /// When the turn that ends with this message ended.
    var turnEndedAt: Date?
    /// The message's copy button, which copies all of its text, is below.
    var hasCopyButton = false
    /// The live row draws a running foreground command as the working row.
    var workingCommandToolID: String?
    @Environment(\.shellLayout) private var layout
    @Environment(\.insideReceipt) private var insideReceipt

    var body: some View {
        let toolsByID = Dictionary(tools.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        let grouped = groupSequentialReadFileBlocks(blocks, tools: tools)
        let items = ForEach(Array(grouped.enumerated()), id: \.offset) { index, group in
            switch group {
            case .block(let block):
                blockView(block, index: index, isLast: index == grouped.count - 1, toolsByID: toolsByID)
            case .toolGroup(let ids):
                let members = ids.compactMap { toolsByID[$0] }
                if let presentation = presentReadFileGroup(members), let first = ids.first {
                    ToolCardSlot(presentation: presentation)
                        .rowStateScope(toolCallID: "group:\(first)")
                        .containerValue(\.stepToolIDs, ids)
                }
            }
        }
        if insideReceipt {
            Group { items }
        } else {
            VStack(alignment: .leading, spacing: 12) {
                items
            }
        }
    }

    @ViewBuilder
    private func blockView(_ block: RenderBlock, index: Int, isLast: Bool, toolsByID: [String: MergedTool]) -> some View {
        switch block {
        case .response(let text, _, _):
            if !isBlank(text) {
                // Every answer block of the live row smooths and streams, as
                // the web's do (`MessageBlocks.tsx:143-149`,
                // `MessageText.tsx:142`).
                let response = SmoothStreamingText(text: text, isStreaming: isLive) { visible in
                    MessageMarkdown(text: visible, style: insideReceipt ? .step : .assistant, isStreaming: isLive, copiesAll: hasCopyButton)
                }
                if layout == .regular {
                    response.contextMenu {
                        MessageActions(text: text)
                        if let turnEndedAt { TurnTimeMenuRow(date: turnEndedAt) }
                    }
                    .containerValue(\.stepKind, .text)
                } else {
                    response
                        .containerValue(\.stepKind, .text)
                }
            }
        case .thinking(let text):
            ThinkingDisclosure(
                text: text,
                isStreaming: isLive && isLast,
                duration: thinkingDurations[rowBlockIndex(of: index)],
                mode: context.thinkingDisplayMode
            )
            .rowStateScope("block-\(rowBlockIndex(of: index))")
        case .tool(let id):
            if id == workingCommandToolID, let tool = toolsByID[id] {
                let description = insideReceipt
                    ? (presentTool(tool, context: context)?.label ?? tool.name)
                    : tool.shellDescription
                VStack(alignment: .leading, spacing: 4) {
                    WorkingRow(
                        description: description,
                        command: ExecuteRenderData(tool).command,
                        startedAt: tool.startedAt?.date
                    )
                    if tool.waitsForClient(context) { ClientWaitNote() }
                }
            } else if let tool = toolsByID[id] {
                if let presentation = presentTool(tool, context: context) {
                    ToolCardSlot(presentation: presentation)
                        .rowStateScope(toolCallID: id)
                        .environment(\.toolPresentationContext, context)
                        .containerValue(\.stepToolIDs, [id])
                }
            } else if isLive {
                // A streaming placeholder for a call that has not resolved yet
                // (`MessageBlocks.tsx:194-216`).
                ToolCardView(presentation: ToolPresentation(
                    icon: "wrench",
                    label: "Tool",
                    errorMessage: "",
                    status: .running,
                    isError: false
                ))
            }
        case .file(let file):
            MessageAttachmentView(file: file)
                .containerValue(\.stepKind, .text)
        case .fileReference(let reference):
            Text(verbatim: fileReferenceLabel(reference))
                .coderTextStyle(.code)
                .foregroundStyle(CoderColor.contentSecondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 6).fill(CoderColor.surfaceSecondary))
                .containerValue(\.stepKind, .text)
        // Citations collect into the turn's pill (`MessageBlocks.tsx:273-274`).
        case .workspaceFileReference, .skillInvocation, .sources:
            EmptyView()
        }
    }

    /// The index of a group's first block in the whole row.
    private func rowBlockIndex(of groupIndex: Int) -> Int {
        let index = blockIndex(of: groupIndex)
        guard let sourceIndices, index < sourceIndices.count else { return index }
        return sourceIndices[index]
    }

    /// Grouping folds read_file runs, so map the group index back to the
    /// block index.
    private func blockIndex(of groupIndex: Int) -> Int {
        let grouped = groupSequentialReadFileBlocks(blocks, tools: tools)
        var index = 0
        for group in grouped.prefix(groupIndex) {
            switch group {
            case .block: index += 1
            case .toolGroup(let ids): index += ids.count
            }
        }
        return index
    }
}

/// `file-reference` in an assistant block list: "{name}:{start}" or
/// "{name}:{start}-{end}" (`MessageBlocks.tsx:166-179`).
private func fileReferenceLabel(_ reference: ChatFileReferencePart) -> String {
    let start = reference.startLine
    let end = reference.endLine
    if end > start { return "\(reference.fileName):\(start)\u{2013}\(end)" }
    return "\(reference.fileName):\(start)"
}

/// The "Thinking" disclosure (docs/07 section 4.3), opened by the reader's
/// `thinking_display_mode` (`MessageText.tsx:23-56`). A manual toggle wins;
/// in `auto` and `preview` it lasts until streaming starts or stops.
struct ThinkingDisclosure: View {
    let text: String
    let isStreaming: Bool
    let duration: TimeInterval?
    var mode: ThinkingDisclosureMode = .auto
    @RowState("open") private var override: Bool? = nil
    @Environment(\.transcriptLayoutIntent) private var layoutIntent
    @Environment(\.transcriptResizeIntent) private var resizeIntent
    @Environment(\.insideReceipt) private var insideReceipt
    @ScaledMetric(relativeTo: .footnote) private var scaledSymbol: CGFloat = StepRowMetrics.symbol
    private var symbol: CGFloat { min(22, scaledSymbol) }
    private var scale: CGFloat { symbol / StepRowMetrics.symbol }

    private var isOpen: Bool { override ?? thinkingOpensByDefault(mode, isStreaming: isStreaming) }

    var body: some View {
        // The title and body come from the revealed text
        // (`MessageText.tsx:59-71`).
        SmoothStreamingText(text: text, isStreaming: isStreaming) { visible in
            disclosure(visible)
        }
        .onChange(of: isStreaming) {
            guard thinkingTogglesResetOnStreamingChange(mode) else { return }
            // Opens or closes with the stream, at once like a toggle.
            resizeIntent?()
            withoutDisclosureAnimation { override = nil }
        }
    }

    private func disclosure(_ text: String) -> some View {
        let defaultTitle = L10n.string("live.thinking")
        let display = thinkingDisclosureDisplay(text, isStreaming: isStreaming, defaultTitle: defaultTitle)
        return VStack(alignment: .leading, spacing: insideReceipt ? 2 : 8) {
            Button {
                layoutIntent?()
                withoutDisclosureAnimation { override = !isOpen }
            } label: {
                if insideReceipt {
                    stepHeader(display.title)
                } else {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .disclosureRotation(isExpanded: isOpen)
                            .accessibilityHidden(true)
                        Text(verbatim: display.title)
                            .lineLimit(1, atAccessibilitySizes: 3)
                        if let durationText {
                            Text(verbatim: "\u{00B7} \(durationText)")
                                .fixedSize()
                        }
                    }
                    // The design's button inherits the thread's body text
                    // (`.k-screen button` overrides `.k-xs` in ios.css).
                    .coderTextStyle(.body)
                    .foregroundStyle(CoderColor.contentPrimary)
                    .frame(minHeight: 28)
                    .contentShape(Rectangle())
                }
            }
            .buttonStyle(.plain)
            // `ariaLabel` (`thinkingTitle.ts:322-326`): a preview title is
            // announced after the default title. A disclosure group stands in
            // so VoiceOver reads the expanded state.
            .accessibilityRepresentation {
                DisclosureGroup(isExpanded: Binding(get: { isOpen }, set: { override = $0 })) {
                    EmptyView()
                } label: {
                    Text(verbatim: display.title == defaultTitle ? display.title : "\(defaultTitle): \(display.title)")
                }
                .accessibilityValue(durationText ?? "")
            }
            if isOpen, !isBlank(display.body) {
                Group {
                    if isCapped {
                        ThinkingPreviewBox(text: display.body, isStreaming: isStreaming)
                    } else {
                        // `MessageText.tsx:113-116`.
                        MessageMarkdown(text: display.body, style: .secondary, isStreaming: isStreaming)
                    }
                }
                .padding(.leading, insideReceipt ? StepRowMetrics.iconWidth * scale + StepRowMetrics.iconSpacing : 18)
                .padding(.bottom, insideReceipt ? CoderMetrics.space8 : 0)
            }
        }
    }

    /// A thought among the steps, on the tool rows' columns.
    private func stepHeader(_ title: String) -> some View {
        StepRow(
            facts: StepFacts(time: durationText),
            icon: { size in
                Image(systemName: "lightbulb")
                    .font(.system(size: size))
            },
            label: {
                Text(verbatim: title)
            },
            slot: { size in
                StepSlotChevron(isExpanded: isOpen, size: size)
            }
        )
        .contentShape(Rectangle())
    }

    private var isCapped: Bool { thinkingPreviewIsCapped(mode, isStreaming: isStreaming, override: override) }

    private var durationText: String? {
        guard let duration, !isStreaming else { return nil }
        return receiptDuration(duration)
    }
}

/// Whether a thinking block starts open (`MessageText.tsx:37-52`).
func thinkingOpensByDefault(_ mode: ThinkingDisclosureMode, isStreaming: Bool) -> Bool {
    switch mode {
    case .alwaysExpanded: true
    case .alwaysCollapsed: false
    case .auto, .preview: isStreaming
    }
}

/// Whether streaming starting or stopping drops the reader's toggle
/// (`MessageText.tsx:25-35`).
func thinkingTogglesResetOnStreamingChange(_ mode: ThinkingDisclosureMode) -> Bool {
    mode == .auto || mode == .preview
}

/// `preview` caps the streaming text until the reader toggles it
/// (`MessageText.tsx:56`).
func thinkingPreviewIsCapped(_ mode: ThinkingDisclosureMode, isStreaming: Bool, override: Bool?) -> Bool {
    mode == .preview && isStreaming && override == nil
}

/// The `preview` mode's streaming box: at most 6 rem tall and showing the
/// end of the text as it grows (`MessageText.tsx:56-91`, `max-h-24`). It
/// clips rather than scrolls, so VoiceOver reads the whole text as one
/// element and swipes past it; a tap on the header shows it all.
private struct ThinkingPreviewBox: View {
    let text: String
    let isStreaming: Bool
    /// 6 rem, scaled with the text as rem scales with the root font size.
    @ScaledMetric(relativeTo: .body) private var maxHeight: CGFloat = 96
    @State private var contentHeight: CGFloat = 0

    var body: some View {
        MessageMarkdown(text: text, style: .secondary, isStreaming: isStreaming)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
            .frame(height: min(contentHeight, maxHeight), alignment: .bottom)
            .clipped()
    }
}

/// The working row for a running foreground command (design screen 10).
struct WorkingRow: View {
    /// The row label. Outside a receipt, a bash description replaces "Running".
    var description = ""
    let command: String
    var startedAt: Date? = nil
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.insideReceipt) private var insideReceipt

    var body: some View {
        if insideReceipt {
            if startedAt != nil {
                TimelineView(.periodic(from: .now, by: 1)) { clock in
                    stepRow(now: clock.date)
                }
            } else {
                stepRow(now: .now)
            }
        } else {
            // At accessibility sizes the command goes under "Running", with
            // the row's width for up to three lines.
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                : AnyLayout(HStackLayout(spacing: 10))
            layout {
                HStack(spacing: 10) {
                    WorkingSpinner(color: CoderColor.contentLink, size: 16)
                    Text(description.isEmpty ? L10n.string("live.running") : description)
                        .coderTextStyle(.callout)
                        .shimmer(false)
                        .foregroundStyle(CoderColor.contentSecondary)
                        .lineLimit(1, atAccessibilitySizes: 3)
                        .layoutPriority(1)
                }
                BreakingText(command, at: .pathSeparators, breaks: dynamicTypeSize.isAccessibilitySize)
                    .coderTextStyle(.code)
                    .foregroundStyle(CoderColor.contentPrimary)
                    .lineLimit(1, atAccessibilitySizes: 3)
            }
            .frame(minHeight: nil)
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder
    private func stepRow(now: Date) -> some View {
        StepRow(
            facts: StepFacts(time: receiptDuration(startedAt.map { now.timeIntervalSince($0) })),
            icon: { size in
                Image(systemName: "apple.terminal")
                    .font(.system(size: size))
                    .foregroundStyle(CoderColor.contentLink)
            },
            label: {
                Text(description.isEmpty ? L10n.string("live.running") : description)
                    .shimmer(true)
            },
            slot: { _ in EmptyView() }
        )
        .accessibilityElement(children: .combine)
    }
}

/// The generic live indicator: "Thinking" or, while interrupting, a pause
/// glyph and "Interrupting" (`AssistantOutput.tsx:10-26`).
struct LiveActivitySlot: View {
    let interrupting: Bool
    /// Grows with the text, up to 1.5x, as the tool card icons do.
    @ScaledMetric(relativeTo: .subheadline) private var iconSize: CGFloat = 14
    @Environment(\.insideReceipt) private var insideReceipt

    var body: some View {
        if insideReceipt {
            StepRow(
                facts: StepFacts(),
                icon: { size in
                    Image(systemName: interrupting ? "pause" : "lightbulb")
                        .font(.system(size: size))
                        .accessibilityHidden(true)
                },
                label: {
                    Text(L10n.string(interrupting ? "live.interrupting" : "live.thinking"))
                        .shimmer(true)
                },
                slot: { _ in EmptyView() }
            )
        } else {
            HStack(spacing: 8) {
                Image(systemName: interrupting ? "pause" : "lightbulb")
                    .font(.system(size: min(iconSize, 14 * 1.5)))
                    .accessibilityHidden(true)
                // The web shimmers this label (`AssistantOutput.tsx:22-24`).
                Text(L10n.string(interrupting ? "live.interrupting" : "live.thinking"))
                    .coderTextStyle(.callout)
                    .shimmer(true)
            }
            .foregroundStyle(CoderColor.contentSecondary)
            .frame(minHeight: 24)
        }
    }
}

/// A system message: an info notice box (`ConversationTimeline.tsx:85-110`).
struct SystemNotice: View {
    let title: String?
    let text: String

    var body: some View {
        CardIconStack(spacing: 10) {
            Image(systemName: "info.circle")
                .foregroundStyle(CoderColor.contentSecondary)
                .accessibilityHidden(true)
        } content: {
            VStack(alignment: .leading, spacing: 4) {
                if let title {
                    Text(title).coderTextStyle(.rowTitle).foregroundStyle(CoderColor.contentPrimary)
                }
                MessageMarkdown(text: text, style: .secondary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(CoderColor.surfaceSecondary))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(CoderColor.border))
    }
}
