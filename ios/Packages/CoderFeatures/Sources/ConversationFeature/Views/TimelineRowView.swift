import CoderModels
import DesignKit
import MarkdownKit
import SwiftUI

/// One timeline row, or the part of one a working block splits off: a user
/// bubble, an assistant message, a system notice, or the live assistant row.
struct TimelineRowView: View {
    let row: TimelineRow
    /// The row's pieces this view renders, or nil for the whole row.
    var pieceRange: PieceRange?
    var inWorkingBlock = false
    let transcript: TranscriptRef
    let context: ToolPresentationContext
    @Environment(\.insideReceipt) private var insideReceipt

    var body: some View {
        Group {
            switch row {
            case .message(let entry, _, _):
                switch entry.message.role {
                case .user:
                    UserBubble(entry: entry, neighbors: transcript.userNeighbors[row.id], turnEndedAt: transcript.turnTimes.byPrompt[row.id])
                case .system:
                    SystemNotice(title: nil, text: entry.parsed.markdown)
                default:
                    assistant(entry)
                }
            case .live:
                LiveAssistantRow(pieceRange: pieceRange, transcript: transcript, context: context)
            }
        }
        .environment(\.markdownImageScope, imageScope)
    }

    /// The streaming row has no message ID yet, so a Load there does not
    /// carry over to the message it becomes.
    private var imageScope: String {
        if case .message(let entry, _, _) = row { return String(entry.message.id) }
        return "live"
    }

    @ViewBuilder
    private func assistant(_ entry: ParsedMessageEntry) -> some View {
        let content = sliceContent(
            blocks: entry.parsed.blocks, tools: entry.parsed.tools, pieceRange: pieceRange,
            hideAttachments: !inWorkingBlock && !transcript.inlineAttachmentRows.contains(row.id)
        )
        let items = Group {
            BlockList(
                blocks: content.blocks,
                tools: content.tools,
                context: context,
                sourceIndices: content.sourceIndices,
                thinkingDurations: thinkingDurations(entry),
                turnEndedAt: transcript.turnTimes.byRow[row.id],
                hasCopyButton: content.endsRow && !inWorkingBlock && answerCopyText(entry.parsed) != nil
            )
            // The pill and notices follow the whole message, so only the
            // slice that ends the row shows them.
            if content.endsRow {
                ForEach(entry.parsed.hookNotices, id: \.self) { notice in
                    SystemNotice(title: L10n.string("system.hookNotice"), text: notice)
                        .containerValue(\.stepKind, .text)
                }
                if !inWorkingBlock {
                    TurnPills(
                        copyText: answerCopyText(entry.parsed),
                        attachments: transcript.turnAttachments[row.id],
                        sources: transcript.turnSources[row.id] ?? [],
                        completedAt: transcript.turnTimes.shown(under: row.id),
                        evictedFileIDs: transcript.evictedFileIDs
                    )
                }
            }
        }
        if insideReceipt {
            items
        } else {
            VStack(alignment: .leading, spacing: 12) {
                items
            }
        }
    }

    /// Reasoning parts record when they started and finished; a thinking
    /// block lasts from its first part's start to its last part's end.
    private func thinkingDurations(_ entry: ParsedMessageEntry) -> [Int: TimeInterval] {
        guard let parts = entry.message.content else { return [:] }
        var spans: [Int: (start: Date, end: Date)] = [:]
        for (index, part) in parts.enumerated() {
            guard case .reasoning(let reasoning) = part,
                  index < entry.parsed.partBlockIndices.count,
                  let start = reasoning.createdAt?.date,
                  let end = reasoning.completedAt?.date
            else { continue }
            let block = entry.parsed.partBlockIndices[index]
            let current = spans[block]
            spans[block] = (min(current?.start ?? start, start), max(current?.end ?? end, end))
        }
        return spans.mapValues { $0.end.timeIntervalSince($0.start) }
    }
}

/// The live assistant row (`AssistantOutput.tsx`): stream blocks, the
/// retry or reconnect callout, and the generic activity indicator.
struct LiveAssistantRow: View {
    var pieceRange: PieceRange?
    let transcript: TranscriptRef
    let context: ToolPresentationContext
    @Environment(\.insideReceipt) private var insideReceipt

    var body: some View {
        let content = sliceContent(
            blocks: transcript.liveBlocks, tools: transcript.liveTools, pieceRange: pieceRange,
            hideAttachments: false
        )
        let blocks = content.blocks
        let tools = content.tools
        let items = Group {
            if !blocks.isEmpty {
                BlockList(
                    blocks: blocks,
                    tools: tools,
                    context: context,
                    isLive: true,
                    sourceIndices: content.sourceIndices,
                    workingCommandToolID: workingCommandToolID(blocks: blocks, tools: tools)
                )
            }
            // The live status trails the stream, so only the slice that
            // ends the row shows it.
            if content.endsRow {
                switch transcript.liveStatus.phase {
                case .retrying(let retry):
                    StatusCallout(content: .retry(retry))
                        .containerValue(\.stepKind, .text)
                case .reconnecting(let schedule):
                    StatusCallout(content: .reconnect(schedule))
                        .containerValue(\.stepKind, .text)
                default:
                    EmptyView()
                }
                if transcript.liveStatus.phase == .interrupting || showsGenericThinking(phase: transcript.liveStatus.phase, blocks: blocks, tools: tools) {
                    LiveActivitySlot(interrupting: transcript.liveStatus.phase == .interrupting)
                }
            }
        }
        if insideReceipt {
            items
        } else {
            VStack(alignment: .leading, spacing: 12) {
                items
            }
            .frame(minHeight: 24, alignment: .top)
        }
    }

    /// A running foreground command at the end of the stream renders as the
    /// working row (design screen 10).
    private func workingCommandToolID(blocks: [RenderBlock], tools: [MergedTool]) -> String? {
        guard let id = blocks.last?.toolID,
              let tool = tools.first(where: { $0.id == id }),
              tool.isShellCall, tool.status == .running
        else { return nil }
        let data = ExecuteRenderData(tool)
        guard !data.isBackgrounded, data.blocks.isEmpty, !data.command.isEmpty else { return nil }
        return id
    }
}
