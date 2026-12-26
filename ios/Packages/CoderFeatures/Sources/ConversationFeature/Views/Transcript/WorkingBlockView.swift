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
    @RowState("announcedTools") private var announced: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    layoutIntent?(revealEnd: !item.isExpanded)
                    onSetExpanded(!item.isExpanded)
                } label: {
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
                if item.isExpanded { steps }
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

    private func label(now: Date) -> some View {
        ReceiptLabel(header: item.block.receiptHeader(now: now), receipt: receipt, now: now,
                     live: item.block.isLive, expanded: item.isExpanded)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(receipt.spoken(header: item.block.receiptHeader(now: now, spoken: true), expanded: item.isExpanded))
            .accessibilityValue(L10n.string(item.isExpanded ? "receipt.expanded" : "receipt.collapsed"))
            .accessibilityHint(L10n.string(item.isExpanded ? "workingBlock.collapse" : "workingBlock.expand"))
    }

    private var steps: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(item.slices, id: \.slice.key) { member in
                TimelineRowView(row: member.row, pieceRange: member.slice.pieceRange, inWorkingBlock: true,
                                transcript: transcript, context: context)
                    .environment(\.rowStateScope, scope.map { RowStateScope(store: $0.store, path: member.slice.key) })
            }
        }
        .environment(\.insideReceipt, true)
        .padding(.leading, CoderMetrics.space12)
        .overlay(alignment: .leading) { Rectangle().fill(CoderColor.borderSecondary).frame(width: 1) }
        .padding(.leading, 20)
        .padding([.bottom, .trailing], 12)
    }
}

private struct ReceiptLabel: View {
    let header: ReceiptHeader
    let receipt: ReceiptSummary
    let now: Date
    let live: Bool
    let expanded: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .footnote) private var labelSize = 13.5
    @ScaledMetric(relativeTo: .caption) private var metaSize = 12.5
    @ScaledMetric(relativeTo: .footnote) private var scaledIcon = 15.0
    private var iconSize: CGFloat { min(22, scaledIcon) }
    @ScaledMetric(relativeTo: .footnote) private var lineHeight = 32.0

    var body: some View {
        Group {
            if expanded || receipt.shape == .header {
                heading(inline: false)
            } else if receipt.shape == .line, let line = receipt.lines.first {
                row(line, single: true)
            } else if receipt.tally.isEmpty {
                card(inline: false)
            } else {
                ViewThatFits(in: .horizontal) {
                    card(inline: true).frame(minWidth: 560 - 24)
                    card(inline: false)
                }
            }
        }
        .font(.system(size: labelSize))
        .monospacedDigit()
        .foregroundStyle(CoderColor.contentSecondary)
        .frame(maxWidth: .infinity, minHeight: CoderMetrics.touchTarget, alignment: .leading)
        .padding(.horizontal, 12)
        .contentShape(.rect(cornerRadius: 12))
    }

    private func card(inline: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            heading(inline: inline)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(receipt.lines, id: \.id) { line in
                    row(line, single: false).overlay(alignment: .top) { rule }
                        .transition(.asymmetric(
                            insertion: .move(edge: .bottom).combined(with: .opacity),
                            removal: .move(edge: .top).combined(with: .opacity)
                        ))
                }
            }
            // Hides a step while it slides in or out. A wide symbol, such as
            // the workspace's, reaches past its column into the card's padding.
            .padding(.horizontal, 12)
            .clipped()
            .padding(.horizontal, -12)
            // Steps slide only once the card has its full height: the cell
            // takes a new height at once.
            .animation(
                live && !reduceMotion && receipt.lines.count == ReceiptSummary.newestStepCount ? .snappy(duration: 0.3) : nil,
                value: receipt.lines.map(\.id)
            )
            if !inline, !receipt.tally.isEmpty {
                tally
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity, minHeight: lineHeight * 30 / 32, alignment: .leading)
                    .overlay(alignment: .top) { rule }
            }
        }
    }

    private var rule: some View { Rectangle().fill(CoderColor.borderSecondary.opacity(0.6)).frame(height: 1) }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: iconSize * 0.72, weight: .semibold))
            .frame(width: iconSize)
            .disclosureRotation(isExpanded: expanded)
    }

    private func heading(inline: Bool) -> some View {
        HStack(spacing: 8) {
            if live {
                WorkingSpinner(size: iconSize)
            } else {
                Image(systemName: "list.bullet").font(.system(size: iconSize)).frame(width: iconSize)
            }
            let title = Text(verbatim: header.title).fontWeight(.medium)
                .foregroundStyle(CoderColor.contentPrimary.opacity(live ? 1 : 0.8))
            let steps = Text(verbatim: header.steps.map { " · \($0)" } ?? "")
            Text("\(title)\(steps)")
                .fixedSize(horizontal: inline, vertical: true)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if inline { tally.fixedSize() }
            chevron
        }
        .padding(.vertical, 5)
        .frame(minHeight: lineHeight * 38 / 32)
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
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ line: ReceiptLine, single: Bool) -> some View {
        let stacked = typeSize.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
        return HStack(spacing: 8) {
            MCPToolIcon(icon: line.warning ? nil : line.mcpIcon, size: iconSize) {
                Image(systemName: line.warning ? "exclamationmark.triangle" : line.icon)
                    .font(.system(size: iconSize))
                    .foregroundStyle(line.warning ? CoderColor.destructive : line.running ? CoderColor.contentLink : CoderColor.contentSecondary)
            }
                .frame(width: iconSize)
            layout {
                Text(verbatim: line.label)
                    .lineLimit(1)
                    .shimmer(line.running)
                    .frame(maxWidth: .infinity, alignment: .leading)
                facts(line).layoutPriority(1)
            }
            if single { chevron }
        }
        .padding(.vertical, stacked ? 8 : 3)
        .frame(minHeight: single ? max(44, lineHeight) : lineHeight)
    }

    private func facts(_ line: ReceiptLine) -> some View {
        HStack(spacing: 6) {
            if line.added > 0 { Text(verbatim: "+\(line.added)").foregroundStyle(CoderColor.gitAddedBright) }
            if line.removed > 0 { Text(verbatim: "−\(line.removed)").foregroundStyle(CoderColor.gitDeletedBright) }
            if let code = line.exitCode {
                Text(L10n.format("tool.exitCode", code))
                    .foregroundStyle(CoderColor.gitDeleted)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(CoderColor.destructive.opacity(0.16), in: .rect(cornerRadius: 5))
            }
            if let signal = line.signalText {
                Image(systemName: "stop.circle")
                Text(signal).font(.system(size: metaSize))
            }
            if line.policy { Image(systemName: "shield") }
            if let count = line.count { Text(count).font(.system(size: metaSize)) }
            if let time = line.time(now: now) { Text(verbatim: time) }
        }
        .font(.system(size: metaSize, design: .monospaced))
        .lineLimit(1)
        .minimumScaleFactor(0.75)
    }
}
