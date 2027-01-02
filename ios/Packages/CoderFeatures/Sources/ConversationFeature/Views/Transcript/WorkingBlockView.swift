import DesignKit
import SwiftUI

struct WorkingBlockView: View {
    let item: TranscriptBlock
    let receipt: ReceiptSummary
    let transcript: TranscriptRef
    let context: ToolPresentationContext
    let onSetExpanded: (Bool) -> Void
    @Environment(\.rowStateScope) private var scope
    @Environment(\.transcriptLayoutIntent) private var layoutIntent
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The tap that opened the card. A card that scrolls back into view does not move.
    @State private var openedByTap = false
    @RowState("announcedTools") private var announced: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                if item.isExpanded {
                    ReceiptLabel(
                        block: item.block,
                        receipt: receipt,
                        now: .now,
                        expanded: true,
                        content: steps,
                        onToggle: toggle
                    )
                } else {
                    Button(action: toggle) {
                        if item.block.isLive {
                            TimelineView(.periodic(from: .now, by: 1)) { clock in
                                label(now: clock.date)
                            }
                        } else {
                            label(now: .now)
                        }
                    }
                    .buttonStyle(.plain)
                    .contentShape(.hoverEffect, .rect(cornerRadius: 12))
                    .hoverEffect(.highlight)
                }
            }
            .background(CoderColor.surfaceSecondary, in: .rect(cornerRadius: 12))
            .overlay {
                if item.block.isLive || contrast == .increased {
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(item.block.isLive ? CoderColor.contentLink.opacity(0.55) : CoderColor.contentSecondary)
                        .allowsHitTesting(false)
                }
            }
            .onChange(of: receipt.lines.map(\.id), initial: true) {
                guard voiceOver, item.block.isLive else { return }
                // Thoughts share one key, so only a block's first is spoken.
                for line in receipt.lines where line.running && announced.insert(line.icon == "lightbulb" ? "thinking" : line.id).inserted {
                    AccessibilityNotification.Announcement(line.spoken).post()
                }
            }
            .onChange(of: item.block.isLive) {
                guard voiceOver, !item.block.isLive else { return }
                let header = item.block.receiptHeader(now: .now, spoken: true)
                AccessibilityNotification.Announcement(receipt.spoken(header: header, expanded: true)).post()
            }
            if item.attachments != nil || !item.sources.isEmpty || item.completedAt != nil {
                TurnPills(attachments: item.attachments, sources: item.sources, completedAt: item.completedAt,
                          evictedFileIDs: transcript.evictedFileIDs)
                    .padding(.top, 12)
            }
        }
    }

    private func toggle() {
        openedByTap = !item.isExpanded
        layoutIntent?(revealEnd: !item.isExpanded)
        onSetExpanded(!item.isExpanded)
    }

    private func label(now: Date) -> some View {
        ReceiptLabel(
            block: item.block,
            receipt: receipt,
            now: now,
            expanded: false,
            content: EmptyView(),
            onToggle: toggle
        )
        .contentShape(.rect(cornerRadius: 12))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(receipt.spoken(header: item.block.receiptHeader(now: now, spoken: true), expanded: false))
        .accessibilityValue(L10n.string("receipt.collapsed"))
        .accessibilityHint(L10n.string("workingBlock.expand"))
    }

    private var steps: some View {
        StepsList(previewIDs: Set(receipt.lines.map(\.id)), opensWithMotion: openedByTap && !reduceMotion) {
            ForEach(item.slices, id: \.slice.key) { member in
                TimelineRowView(row: member.row, pieceRange: member.slice.pieceRange, inWorkingBlock: true,
                                transcript: transcript, context: context)
                    .environment(\.rowStateScope, scope.map { RowStateScope(store: $0.store, path: member.slice.key) })
            }
        }
        .environment(\.insideReceipt, true)
        .padding(.horizontal, StepRowMetrics.padding)
    }
}

private struct ReceiptLabel<Content: View>: View {
    let block: WorkingBlock
    let receipt: ReceiptSummary
    let now: Date
    let expanded: Bool
    let content: Content
    let onToggle: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .footnote) private var labelSize = 13.5
    @ScaledMetric(relativeTo: .caption) private var metaSize = 12.5
    @ScaledMetric(relativeTo: .footnote) private var scaledIcon = StepRowMetrics.symbol
    private var iconSize: CGFloat { min(22, scaledIcon) }
    private var scale: CGFloat { iconSize / StepRowMetrics.symbol }
    @ScaledMetric(relativeTo: .footnote) private var scaledHeaderHeight = StepRowMetrics.headerHeight
    @ScaledMetric(relativeTo: .footnote) private var scaledFooterHeight = StepRowMetrics.footerHeight

    var body: some View {
        Group {
            if expanded {
                card
            } else if receipt.shape == .header {
                heading(now: now, inline: false)
            } else if receipt.shape == .line, let line = receipt.lines.first {
                row(line, single: true)
            } else {
                card
            }
        }
        // The open card's title stays where the closed card has it; the steps follow it at once.
        .frame(maxWidth: .infinity, minHeight: expanded && receipt.shape != .header ? 0 : CoderMetrics.touchTarget, alignment: .leading)
        // Cards pad their slots; other closed labels pad as a whole.
        .padding(.horizontal, expanded || receipt.shape == .card ? 0 : StepRowMetrics.padding)
    }

    @ViewBuilder
    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group {
                if receipt.tally.isEmpty || dynamicTypeSize.isAccessibilitySize {
                    header(inline: false)
                } else {
                    ViewThatFits(in: .horizontal) {
                        header(inline: true)
                            .frame(minWidth: 560 - 2 * StepRowMetrics.padding)
                        header(inline: false)
                    }
                }
            }
            .padding(.horizontal, StepRowMetrics.padding)
            // The list passes under the header while the card opens.
            .background(expanded ? CoderColor.surfaceSecondary : .clear, in: .rect(topLeadingRadius: 12, topTrailingRadius: 12))
            .zIndex(1)
            if expanded {
                content
            } else {
                previewRows
            }
            if !receipt.tally.isEmpty {
                Group {
                    if dynamicTypeSize.isAccessibilitySize {
                        footer
                    } else {
                        ViewThatFits(in: .horizontal) {
                            // The hidden header asks what the header above asked, so exactly one of them shows the tally.
                            header(inline: true)
                                .frame(minWidth: 560 - 2 * StepRowMetrics.padding)
                                .frame(height: 0)
                                .hidden()
                                .accessibilityHidden(true)
                            footer
                        }
                    }
                }
                .padding(.horizontal, StepRowMetrics.padding)
            }
        }
    }

    @ViewBuilder
    private var previewRows: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(receipt.lines.enumerated()), id: \.element.id) { index, line in
                row(line, single: false)
                    .overlay(alignment: .top) {
                        if index > 0 { rule }
                    }
                    .transition(.asymmetric(
                        insertion: .move(edge: .bottom).combined(with: .opacity),
                        removal: .move(edge: .top).combined(with: .opacity)
                    ))
            }
        }
        // Hides a step while it slides in or out. Clip at the padded edge so a
        // wide symbol, such as the workspace's, does not cross the row's column.
        .padding(.horizontal, StepRowMetrics.padding)
        .clipped()
        // Steps slide only once the card has its full height: the cell
        // takes a new height at once.
        .animation(
            block.isLive && !reduceMotion && receipt.lines.count == ReceiptSummary.newestStepCount ? .snappy(duration: 0.3) : nil,
            value: receipt.lines.map(\.id)
        )
    }

    @ViewBuilder
    private var footer: some View {
        let footer = tally
            .frame(maxWidth: .infinity, minHeight: scaledFooterHeight, alignment: .leading)
            .overlay(alignment: .top) { rule }
        if expanded {
            footer
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(receipt.tally.joined(separator: ", "))
        } else {
            footer
        }
    }

    private var rule: some View { Rectangle().fill(CoderColor.borderSecondary.opacity(0.6)).frame(height: 1) }

    private func heading(now: Date, inline: Bool) -> some View {
        let header = block.receiptHeader(now: now)
        return HStack(alignment: dynamicTypeSize.isAccessibilitySize ? .toolHeaderFirstLine : .center, spacing: StepRowMetrics.iconSpacing) {
            Group {
                if block.isLive {
                    WorkingSpinner(size: iconSize)
                } else {
                    Image(systemName: "list.bullet").font(.system(size: iconSize))
                }
            }
            .frame(width: StepRowMetrics.iconWidth * scale)
            let title = Text(verbatim: header.title).fontWeight(.medium)
                .foregroundStyle(CoderColor.contentPrimary.opacity(block.isLive ? 1 : 0.8))
            let steps = Text(verbatim: header.steps.map { " · \($0)" } ?? "")
            Text("\(title)\(steps)")
                .fixedSize(horizontal: inline, vertical: true)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .alignmentGuide(.toolHeaderFirstLine) { [capMiddle = labelSize * 0.36] in
                    $0[.firstTextBaseline] - capMiddle
                }
            if inline { tally.fixedSize() }
            StepSlotChevron(isExpanded: expanded, size: iconSize)
                .frame(width: StepRowMetrics.trailingSlot * scale)
        }
        .font(.system(size: labelSize))
        .monospacedDigit()
        .foregroundStyle(CoderColor.contentSecondary)
        .padding(.vertical, StepRowMetrics.verticalPadding)
        .frame(minHeight: scaledHeaderHeight, alignment: .center)
        .overlay(alignment: .bottom) {
            if expanded || !receipt.lines.isEmpty { rule }
        }
    }

    @ViewBuilder
    private func header(inline: Bool) -> some View {
        if expanded {
            if block.isLive {
                TimelineView(.periodic(from: .now, by: 1)) { clock in
                    headerButton(inline: inline, now: clock.date)
                }
            } else {
                headerButton(inline: inline, now: .now)
            }
        } else {
            heading(now: now, inline: inline)
        }
    }

    private func headerButton(inline: Bool, now: Date) -> some View {
        Button(action: onToggle) {
            heading(now: now, inline: inline)
                .contentShape(.rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .contentShape(.hoverEffect, .rect(cornerRadius: 12))
        .hoverEffect(.highlight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(receipt.spoken(header: block.receiptHeader(now: now, spoken: true), expanded: true))
        .accessibilityValue(L10n.string("receipt.expanded"))
        .accessibilityHint(L10n.string("workingBlock.collapse"))
    }

    private var tally: some View {
        let counts = receipt.tally.dropLast(receipt.failures > 0 ? 1 : 0)
        let text = counts.joined(separator: "  ·  ")
        return Group {
            if receipt.failures > 0, let failed = receipt.tally.last {
                Text("\(text)  ·  \(Image(systemName: "exclamationmark.triangle")) \(failed)")
            } else {
                Text(verbatim: text)
            }
        }
        .font(.system(size: metaSize))
        .monospacedDigit()
        .foregroundStyle(CoderColor.contentSecondary)
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ line: ReceiptLine, single: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            stepRow(line, single: single)
            if line.waitsForClient { ClientWaitNote().environment(\.insideReceipt, true) }
        }
    }

    private func stepRow(_ line: ReceiptLine, single: Bool) -> some View {
        StepRow(
            facts: StepFacts(
                added: line.added,
                removed: line.removed,
                badge: line.exitCode.map { L10n.format("tool.exitCode", $0) },
                signal: line.signalText,
                policy: line.policy,
                count: line.count,
                time: line.time(now: now)
            ),
            minHeight: single ? StepRowMetrics.headerHeight : StepRowMetrics.minHeight,
            icon: { size in
                MCPToolIcon(icon: line.failed ? nil : line.mcpIcon, size: size) {
                    Image(systemName: line.failed ? "exclamationmark.triangle" : line.icon)
                        .font(.system(size: size))
                        .foregroundStyle(line.failed ? CoderColor.destructive : line.running ? CoderColor.contentLink : CoderColor.contentSecondary)
                }
            },
            label: {
                Text(verbatim: line.label)
                    .shimmer(line.running)
            },
            slot: { size in
                if single {
                    StepSlotChevron(isExpanded: expanded, size: size)
                } else {
                    EmptyView()
                }
            }
        )
        .monospacedDigit()
    }
}
