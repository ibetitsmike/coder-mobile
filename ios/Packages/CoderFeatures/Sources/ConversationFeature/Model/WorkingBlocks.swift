import CoderModels
import Foundation

// Working blocks (docs/07 section 4.4, always on: DECISIONS O15): a port of
// `AP/components/ChatConversation/workingBlockGrouping.ts`.

/// A half-open range of a row's pieces from `splitRowPieces`.
struct PieceRange: Hashable, Sendable {
    var start: Int
    var end: Int
    /// The row was split with `keepsRunningOut`, which moves the indices.
    var keepsRunningOut = false
}

/// `RowSlice`: part of a row, the pieces it renders, or the whole row when
/// `pieceRange` is nil.
struct RowSlice: Hashable, Sendable {
    var rowIndex: Int
    var pieceRange: PieceRange?
    /// The row key, plus a count of the row's block slices or output pieces
    /// before this one. A count of 0 keeps the bare key, so splitting or
    /// folding a row does not move its state.
    var key: String
}

/// `WorkingBlock` (`workingBlockGrouping.ts:30-66`).
struct WorkingBlock: Hashable, Sendable {
    /// Follows the newest row, so prepending older history never changes it.
    var key: String
    /// Unchanged across the live-to-complete handoff, so expansion recorded
    /// while live survives.
    var liveKey: String
    /// Set once its turn has ended, when the turn folds as one.
    var turnKey: String?
    /// Member rows' pieces, oldest first; every slice has a piece range.
    var slices: [RowSlice]
    /// Persisted member message IDs, oldest first.
    var memberIDs: [Int64]
    /// Durable `<messageID>:<workOrdinal>` keys of the persisted work pieces.
    var pieceKeys: [String]
    /// The work ordinal of the block's slice of the live row.
    var liveWorkOrdinal: Int?
    /// Distinct model messages, including a nonempty live step.
    var stepCount: Int
    var isLive: Bool
    /// The block is live, but a reply or a tool that needs the user already
    /// streams after it (`WorkingBlockState`, coder/coder#32550).
    var isReplying = false
    /// Unloaded older history may hold earlier rows of this block.
    var isPartial: Bool
    var startedAt: Date?
    var endedAt: Date?
}

/// `getExpansionKeys`: the newest piece wins; the live row's key spans
/// turns, so it is left out.
func expansionKeys(_ block: WorkingBlock, itemKey: String) -> [String] {
    if let turnKey = block.turnKey { return [turnKey] }
    return [itemKey] + block.pieceKeys
}

/// The timeline in render order: rows, parts of rows, and working blocks.
enum TimelineItem: Hashable, Sendable {
    case slice(RowSlice)
    case block(WorkingBlock)
}

struct WorkingBlockLayout: Hashable, Sendable {
    var blocks: [WorkingBlock]
    var items: [TimelineItem]
}

struct GroupWorkingBlocksOptions {
    var hasMoreMessages: Bool
    /// The agent still owns the turn, including while an interrupt drains it.
    var isTurnActive: Bool
    /// A turn parked on a client tool (requires_action) has not ended.
    var isTurnParked: Bool
    /// The agent is producing output, so the newest block's clock runs.
    var isWorking: Bool
    /// False while retry, reconnect, or interrupt callouts render in the row.
    var isLiveRowCollapsible: Bool
    var liveBlocks: [RenderBlock]
    var liveTools: [MergedTool]
    var streamState: StreamState?
    /// Live keys of blocks the reader toggled, kept even without steps.
    var keptBlockKeys: Set<String> = []
}

/// Tools that need the user's attention or record a transcript boundary.
/// They stay outside a block. The web keeps their whole row out; here the
/// work beside them still folds (DECISIONS O15).
private let uncollapsibleTools: Set<String> = contextBoundaryTools.union(["ask_user_question", "propose_plan", requestWorkspaceTool, "open_preview"])

/// Work (reasoning, tool calls, citations, attached files) folds into a
/// working block. Output (text) renders in the transcript, and so does a
/// tool that stays outside, which also closes an ended turn's block.
struct RowPiece: Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        case work
        case output
        case outside
    }

    var kind: Kind
    var blocks: [RenderBlock]
    /// For each block, the index of the first row block it came from.
    var sourceIndices: [Int]
}

struct RowPieces: Hashable, Sendable {
    var pieces: [RowPiece]
    /// Each block's piece, or -1 for a block that renders nothing.
    var pieceOfBlock: [Int]
    var keepsRunningOut = false
}

private struct PieceItem {
    var block: RenderBlock
    var indices: [Int]
}

private struct PieceDraft {
    var kind: RowPiece.Kind
    var items: [PieceItem]
}

private extension RenderBlock {
    var isNarration: Bool {
        if case .response(_, _, let narration) = self { return narration }
        return false
    }

    var isResponse: Bool {
        if case .response = self { return true }
        return false
    }

    var isBeforeProviderTool: Bool {
        if case .response(_, let before, _) = self { return before }
        return false
    }

    var isWork: Bool {
        switch self {
        case .sources, .thinking, .tool, .file: true
        default: false
        }
    }
}

/// `splitRowPieces` (`workingBlockGrouping.ts:159-239`): work and output
/// pieces alternate, except that labeled narration is an output piece of
/// its own, and so is a tool that stays outside. `keepsRunningOut` adds the
/// tools still running in a parked turn, which wait for a client.
func splitRowPieces(_ blocks: [RenderBlock], tools: [MergedTool], keepsRunningOut: Bool = false) -> RowPieces {
    let outsideIDs = Set(tools.filter {
        uncollapsibleTools.contains($0.name) || keepsRunningOut && $0.status == .running
    }.map(\.id))
    let visible = Set(visibleBlockIndices(blocks: blocks, tools: tools).indices)
    var pieces: [PieceDraft] = []
    func push(_ kind: RowPiece.Kind, _ item: PieceItem) {
        if let last = pieces.last, last.kind == kind,
           kind != .output || (last.items.last?.block.isNarration ?? false) == item.block.isNarration {
            pieces[pieces.count - 1].items.append(item)
        } else {
            pieces.append(PieceDraft(kind: kind, items: [item]))
        }
    }
    // The text item a block continues: the output's last text, when no
    // search followed it and only citations sit between it and the block.
    func textBefore(_ previousIndex: Int) -> PieceItem? {
        guard let piece = pieces.last, piece.kind == .output, let item = piece.items.last,
              item.block.isResponse, !item.block.isBeforeProviderTool, item.indices.last == previousIndex
        else { return nil }
        return item
    }

    // Hidden blocks still separate text, so adjacency uses every block but
    // citations.
    var previousIndex = -1
    for (index, block) in blocks.enumerated() {
        let priorText = textBefore(previousIndex)
        if !block.isSources { previousIndex = index }
        guard visible.contains(index) else { continue }

        if block.isSources, let priorText {
            // OpenAI streams citations between the deltas of one text part,
            // so they fold ahead of the text, where persisted rows store
            // them, instead of splitting it.
            pieces[pieces.count - 1].items.removeLast()
            if pieces[pieces.count - 1].items.isEmpty { pieces.removeLast() }
            push(.work, PieceItem(block: block, indices: [index]))
            push(.output, priorText)
        } else if let id = block.toolID, outsideIDs.contains(id) {
            push(.outside, PieceItem(block: block, indices: [index]))
        } else if block.isWork {
            // A file belongs to the step that attached it.
            push(.work, PieceItem(block: block, indices: [index]))
        } else if case .response(let text, let before, let narration) = block,
                  let priorText, case .response(let priorTextValue, _, let priorNarration) = priorText.block,
                  // Parsing keeps narration and answer text apart, so
                  // merging does too.
                  priorNarration == narration {
            var merged = priorText
            merged.block = .response(text: priorTextValue + text, beforeProviderTool: before, narration: narration)
            merged.indices.append(index)
            pieces[pieces.count - 1].items[pieces[pieces.count - 1].items.count - 1] = merged
        } else {
            push(.output, PieceItem(block: block, indices: [index]))
        }
    }

    var pieceOfBlock = Array(repeating: -1, count: blocks.count)
    for (pieceIndex, piece) in pieces.enumerated() {
        for item in piece.items {
            for index in item.indices { pieceOfBlock[index] = pieceIndex }
        }
    }
    return RowPieces(
        pieces: pieces.map { piece in
            RowPiece(kind: piece.kind, blocks: piece.items.map(\.block), sourceIndices: piece.items.map { $0.indices[0] })
        },
        pieceOfBlock: pieceOfBlock,
        keepsRunningOut: keepsRunningOut
    )
}

/// What a slice renders (`getSliceContent`, `workingBlockGrouping.ts:251-284`).
struct SliceContent: Hashable, Sendable {
    var blocks: [RenderBlock]
    var tools: [MergedTool]
    /// For each block, the index of the first row block it came from.
    var sourceIndices: [Int]
    var endsRow: Bool
    var coversRow: Bool
}

/// The blocks and tools a slice renders: its pieces, or the whole row.
/// Files that `hideAttachments` drops from agent rows are listed in the
/// turn's pill once their step persists.
func sliceContent(blocks: [RenderBlock], tools: [MergedTool], pieceRange: PieceRange?, hideAttachments: Bool) -> SliceContent {
    func isShown(_ block: RenderBlock) -> Bool {
        guard hideAttachments else { return true }
        if case .file = block { return false }
        return true
    }
    guard let pieceRange else {
        let indices = blocks.indices.filter { isShown(blocks[$0]) }
        return SliceContent(blocks: indices.map { blocks[$0] }, tools: tools, sourceIndices: indices, endsRow: true, coversRow: true)
    }
    let pieces = splitRowPieces(blocks, tools: tools, keepsRunningOut: pieceRange.keepsRunningOut).pieces
    var sliceBlocks: [RenderBlock] = []
    var sourceIndices: [Int] = []
    for piece in pieces[min(pieceRange.start, pieces.count)..<min(pieceRange.end, pieces.count)] {
        for (block, index) in zip(piece.blocks, piece.sourceIndices) where isShown(block) {
            sliceBlocks.append(block)
            sourceIndices.append(index)
        }
    }
    let toolIDs = Set(sliceBlocks.compactMap(\.toolID))
    return SliceContent(
        blocks: sliceBlocks,
        // The row's other tools would render again as block-less tools.
        tools: tools.filter { toolIDs.contains($0.id) },
        sourceIndices: sourceIndices,
        endsRow: pieceRange.end == pieces.count,
        coversRow: pieceRange.start == 0 && pieceRange.end == pieces.count
    )
}

/// `isAgentAttachmentOnlyRow` for a timeline row.
func isAgentAttachmentOnlyRow(_ row: TimelineRow) -> Bool {
    guard case .message(let entry, _, _) = row else { return false }
    return isAgentAttachmentOnlyRow(entry)
}

/// The persisted message IDs a row renders; the live row has none.
func rowMessageIDs(_ row: TimelineRow) -> [Int64] {
    guard case .message(let entry, _, _) = row else { return [] }
    return entry.mergedFrom ?? [entry.message.id]
}

/// `getBlockTurnAttachments`: a pill row that ends inside a working block
/// renders nothing below the block, so the block shows the row's pill.
func blockTurnAttachments(
    _ block: WorkingBlock, rows: [TimelineRow], turnAttachmentsByRow: [String: [MessageAttachment]]
) -> [MessageAttachment]? {
    for slice in block.slices {
        let row = rows[slice.rowIndex]
        guard let attachments = turnAttachmentsByRow[row.id], sliceEndsRow(row, slice) else { continue }
        return attachments
    }
    return nil
}

/// `getBlockSources`: a source pill whose host row ends inside a working
/// block belongs below it.
func blockTurnSources(
    _ block: WorkingBlock, rows: [TimelineRow], turnSourcesByRow: [String: [SourceLink]]
) -> [SourceLink] {
    block.slices.flatMap { slice -> [SourceLink] in
        let row = rows[slice.rowIndex]
        guard let sources = turnSourcesByRow[row.id], sliceEndsRow(row, slice) else { return [] }
        return sources
    }
}

/// `getBlockTurnRowKey`: the time to show under a block that the newest
/// finished turn ends in.
func blockTurnTime(_ block: WorkingBlock, rows: [TimelineRow], times: TurnTimes) -> Date? {
    for slice in block.slices {
        let row = rows[slice.rowIndex]
        if let time = times.shown(under: row.id), sliceEndsRow(row, slice) { return time }
    }
    return nil
}

/// `sliceEndsRow` (`workingBlockGrouping.ts:438-447`).
private func sliceEndsRow(_ row: TimelineRow, _ slice: RowSlice) -> Bool {
    guard case .message(let entry, _, _) = row, let pieceRange = slice.pieceRange else { return false }
    return pieceRange.end == splitRowPieces(
        entry.parsed.blocks, tools: entry.parsed.tools, keepsRunningOut: pieceRange.keepsRunningOut
    ).pieces.count
}

/// Pieces of a row that can fold, or nil for a row that never folds and
/// closes any open block. A live row that shows nothing yet has no pieces:
/// it is the turn working on its next step.
private func rowPieces(_ row: TimelineRow, options: GroupWorkingBlocksOptions) -> RowPieces? {
    let blocks: [RenderBlock]
    let tools: [MergedTool]
    switch row {
    case .live:
        guard options.isLiveRowCollapsible else { return nil }
        blocks = options.liveBlocks
        tools = options.liveTools
    case .message(let entry, _, _):
        guard entry.message.role == .assistant, entry.parsed.hookNotices.isEmpty else { return nil }
        blocks = entry.parsed.blocks
        tools = entry.parsed.tools
    }
    let visible = visibleContent(blocks: blocks, tools: tools)
    if visible.blocks.isEmpty {
        if case .live = row { return splitRowPieces(blocks, tools: tools) }
        return nil
    }
    // A tool still running while the turn is parked (requires_action) is
    // waiting on a client, so it stays visible like a question.
    let keepsRunningOut = !options.isTurnActive && visible.tools.contains { $0.status == .running }
    return splitRowPieces(blocks, tools: tools, keepsRunningOut: keepsRunningOut)
}

/// Part timestamps are the only reliable clock: message `created_at` is
/// shared across an insert batch, so it marks when a step was persisted,
/// not when its work started.
private func partTimestamps(_ part: ChatMessagePart) -> [Date] {
    switch part {
    case .reasoning(let reasoning): [reasoning.createdAt, reasoning.completedAt].compactMap { $0?.date }
    case .toolCall(let call): [call.createdAt].compactMap { $0?.date }
    case .toolResult(let result): [result.createdAt].compactMap { $0?.date }
    default: []
    }
}

/// A provider-executed call that renders no row, so only its result shows
/// that the step ran. Web searches render rows and count as tools.
private func isHiddenProviderResult(_ part: ChatMessagePart) -> Bool {
    guard case .toolResult(let result) = part else { return false }
    return isHiddenProviderExecuted(providerExecuted: result.providerExecuted, toolName: result.toolName)
}

private func toolCallID(_ part: ChatMessagePart) -> String? {
    switch part {
    case .toolCall(let call): call.toolCallID
    case .toolResult(let result): result.toolCallID
    default: nil
    }
}

private final class Draft {
    struct Slice {
        var rowIndex: Int
        var start: Int
        var end: Int
        var keyOrdinal: Int
        /// Each work piece's ordinal in its row; the empty stream takes 0.
        var workOrdinals: [Int]
    }

    enum Closer {
        case message
        case live
    }

    var slices: [Slice] = []
    var steps: Set<Int64> = []
    var hasLiveStep = false
    var hasToolCallOrSearch = false
    var times: [Date] = []
    let anchorKey: String?
    let ordinal: Int
    var containsLiveRow = false
    var containsNarration = false
    /// The row whose text, or non-folding content, closed the block.
    var closedBy: Closer?
    let isPartial: Bool

    init(anchorKey: String?, ordinal: Int, isPartial: Bool) {
        self.anchorKey = anchorKey
        self.ordinal = ordinal
        self.isPartial = isPartial
    }

    var liveKey: String { "working:live:\(anchorKey ?? "head"):\(ordinal)" }
}

/// `groupWorkingBlocks` (`workingBlockGrouping.ts:587-1028`). Text closes
/// the open block in an open turn. An ended turn folds its narration and
/// the text before its last work. Timestamps come from the raw entries, as
/// the rows dropped tool results and merged read_file runs.
func groupWorkingBlocks(_ rows: [TimelineRow], entries: [ParsedMessageEntry], options: GroupWorkingBlocksOptions) -> WorkingBlockLayout {
    let splits = rows.map { rowPieces($0, options: options) }
    var drafts: [Draft] = []
    var pieceDrafts: [[Int: Draft]] = rows.map { _ in [:] }
    var openAtStart: [Draft?] = rows.map { _ in nil }
    var openAfter: [Draft?] = rows.map { _ in nil }
    var draftOfTool: [String: Draft] = [:]
    var outsideTools: Set<String> = []
    // The latest turn stays open while the agent owns it or waits on a
    // client; every earlier turn has ended. Hook notices split a turn but do
    // not start one.
    let latestTurnStart = rows.lastIndex { row in
        if case .message(let entry, _, _) = row { return entry.message.role == .user }
        return false
    } ?? -1
    let isLatestTurnOpen = options.isTurnActive || options.isTurnParked
    func isRowEnded(_ rowIndex: Int) -> Bool { !isLatestTurnOpen || rowIndex < latestTurnStart }
    var slicesInRow = rows.map { _ in 0 }
    var open: Draft?
    // An ended turn's text waits here until later work or narration folds
    // it, or a row that never folds closes the block.
    var pendingText: [(rowIndex: Int, pieceIndex: Int)] = []
    // Until a row that never folds, or an open turn's text, loads, the
    // loaded rows may continue a block that older history opened, since an
    // ended turn's text leaves its block open.
    var mayContinueOlderBlock = options.hasMoreMessages
    var anchorKey: String?
    var ordinal = 0

    func closeAnyBlock(_ row: TimelineRow) {
        if let block = open {
            if case .live = row { block.closedBy = .live } else { block.closedBy = .message }
            open = nil
        }
        pendingText = []
        mayContinueOlderBlock = false
    }

    @discardableResult
    func joinOrOpenBlock(rowIndex: Int, pieceIndex: Int, workOrdinal: Int?, isEnded: Bool) -> Draft {
        let block: Draft
        if let open {
            block = open
        } else {
            block = Draft(anchorKey: anchorKey, ordinal: ordinal, isPartial: mayContinueOlderBlock)
            ordinal += 1
            drafts.append(block)
            open = block
        }
        let workOrdinals = workOrdinal.map { [$0] } ?? []
        // An ended turn's row folds as one slice.
        if isEnded, let last = block.slices.last, last.rowIndex == rowIndex, last.end == pieceIndex {
            block.slices[block.slices.count - 1].end += 1
            block.slices[block.slices.count - 1].workOrdinals += workOrdinals
        } else {
            block.slices.append(Draft.Slice(
                rowIndex: rowIndex, start: pieceIndex, end: pieceIndex + 1,
                keyOrdinal: slicesInRow[rowIndex], workOrdinals: workOrdinals
            ))
            slicesInRow[rowIndex] += 1
        }
        if case .live = rows[rowIndex] { block.containsLiveRow = true }
        // Attachments can be persisted as their own assistant message.
        if splits[rowIndex]?.pieces[pieceIndex].blocks.contains(where: {
            if case .file = $0 { return false }
            return true
        }) == true {
            if case .live = rows[rowIndex] { block.hasLiveStep = true }
            else { block.steps.formUnion(rowMessageIDs(rows[rowIndex])) }
        }
        pieceDrafts[rowIndex][pieceIndex] = block
        return block
    }

    for (rowIndex, row) in rows.enumerated() {
        openAtStart[rowIndex] = open
        guard let split = splits[rowIndex] else {
            closeAnyBlock(row)
            if case .message(let entry, _, _) = row, entry.message.role != .assistant {
                anchorKey = row.id
                ordinal = 0
            }
            continue
        }

        let isEnded = isRowEnded(rowIndex)
        // The empty stream before each step extends a block but never starts
        // one, so a turn's first moments keep the thinking indicator.
        if split.pieces.isEmpty, let block = open {
            block.slices.append(Draft.Slice(rowIndex: rowIndex, start: 0, end: 0, keyOrdinal: 0, workOrdinals: [0]))
            block.containsLiveRow = true
        }

        var workOrdinal = 0
        for (pieceIndex, piece) in split.pieces.enumerated() {
            if piece.kind == .outside {
                closeAnyBlock(row)
                outsideTools.formUnion(piece.blocks.compactMap(\.toolID))
                continue
            }
            let isFoldingNarration = isEnded && piece.blocks.contains(where: \.isNarration)
            if piece.kind == .output, !isFoldingNarration {
                if isEnded {
                    pendingText.append((rowIndex, pieceIndex))
                } else {
                    closeAnyBlock(row)
                }
                continue
            }

            for position in pendingText {
                joinOrOpenBlock(rowIndex: position.rowIndex, pieceIndex: position.pieceIndex, workOrdinal: nil, isEnded: isEnded)
            }
            pendingText = []
            if piece.kind == .output {
                joinOrOpenBlock(rowIndex: rowIndex, pieceIndex: pieceIndex, workOrdinal: nil, isEnded: isEnded).containsNarration = true
                continue
            }
            let draft = joinOrOpenBlock(rowIndex: rowIndex, pieceIndex: pieceIndex, workOrdinal: workOrdinal, isEnded: isEnded)
            workOrdinal += 1
            for block in piece.blocks {
                if let id = block.toolID { draftOfTool[id] = draft }
                if block.toolID != nil || block.isSources { draft.hasToolCallOrSearch = true }
            }
        }
        openAfter[rowIndex] = open
    }

    // Work that rendered nothing joins the block of the nearest visible
    // block before it in its row if that is work, else of the nearest one
    // after it. Failing both, work first in its row joins the block the row
    // continues. A nil `blockIndex` is a part past the row's blocks.
    func draftAtBlock(_ rowIndex: Int, _ blockIndex: Int?) -> Draft? {
        guard let pieceOfBlock = splits[rowIndex]?.pieceOfBlock else { return nil }
        guard let blockIndex else { return openAtStart[rowIndex] }
        func draftAt(_ index: Int) -> Draft? { pieceDrafts[rowIndex][pieceOfBlock[index]] }
        let nextBlockIndex = pieceOfBlock.indices.first { $0 > blockIndex && pieceOfBlock[$0] != -1 }
        let draftAfter = nextBlockIndex.flatMap(draftAt)
        guard let atOrBefore = pieceOfBlock.indices.last(where: { $0 <= blockIndex && pieceOfBlock[$0] != -1 }) else {
            return draftAfter ?? openAtStart[rowIndex]
        }
        return draftAt(atOrBefore) ?? draftAfter
    }

    var rowOfMessage: [Int64: Int] = [:]
    for (rowIndex, row) in rows.enumerated() {
        for id in rowMessageIDs(row) { rowOfMessage[id] = rowIndex }
    }

    var previousRowIndex: Int?
    for entry in entries {
        let parts = entry.message.content ?? []
        let draftForPart: (Int) -> Draft?
        if let rowIndex = rowOfMessage[entry.message.id] {
            previousRowIndex = rowIndex
            // A row of only work is one piece, so every part joins its
            // block. A merged read_file row relies on this: its blocks come
            // from several messages, so part positions do not apply.
            if let split = splits[rowIndex], split.pieces.allSatisfy({ $0.kind == .work }) {
                let draft = pieceDrafts[rowIndex][0]
                draftForPart = { _ in draft }
            } else {
                let indices = entry.parsed.partBlockIndices
                draftForPart = { partIndex in
                    draftAtBlock(rowIndex, partIndex < indices.count ? indices[partIndex] : nil)
                }
            }
        } else {
            // A hidden entry, like a tool result, counts toward the block
            // open after the previous row. A hidden provider call counts
            // toward the block the next row starts or continues, when there
            // is one.
            var draft = previousRowIndex.flatMap { openAfter[$0] }
            let nextRowIndex = previousRowIndex.map { $0 + 1 } ?? 0
            let nextRowDraft = nextRowIndex < rows.count ? pieceDrafts[nextRowIndex][0] : nil
            if parts.contains(where: isHiddenProviderResult), let nextRowDraft { draft = nextRowDraft }
            draftForPart = { [draft] _ in draft }
        }

        for (partIndex, part) in parts.enumerated() {
            // Waiting for an answer is not work.
            if let id = toolCallID(part), outsideTools.contains(id) { continue }
            // Results can arrive in a later row. Hidden provider parts
            // may have no visible piece to count their model step above.
            guard let draft = toolCallID(part).flatMap({ draftOfTool[$0] }) ?? draftForPart(partIndex) else { continue }
            draft.times += partTimestamps(part)
            if isHiddenProviderResult(part) { draft.hasToolCallOrSearch = true }
            if entry.message.role == .assistant {
                switch part {
                case .toolCall(let call) where call.providerExecuted == true: draft.steps.insert(entry.message.id)
                case .toolResult(let result) where result.providerExecuted == true: draft.steps.insert(entry.message.id)
                default: break
                }
            }
        }
    }

    let liveRowIndex = rows.firstIndex { if case .live = $0 { return true } else { return false } }
    if let liveRowIndex, let liveSplit = splits[liveRowIndex] {
        let liveDrafts = pieceDrafts[liveRowIndex]
        for tool in options.liveTools {
            if let draft = draftOfTool[tool.id], let startedAt = tool.startedAt { draft.times.append(startedAt.date) }
        }

        // The stream's clock starts at its first reasoning or tool call, a
        // search included, so it belongs to the first work. Before any work
        // it belongs to the block the stream extends, unless a search
        // follows text.
        let firstWorkIndex = liveSplit.pieces.firstIndex { $0.kind == .work }
        let searchLeadInIndex = options.liveBlocks.lastIndex { $0.isResponse && $0.isBeforeProviderTool } ?? -1
        var clockDraft: Draft?
        if let firstWorkIndex {
            clockDraft = liveDrafts[firstWorkIndex]
        } else if searchLeadInIndex == -1 {
            clockDraft = openAtStart[liveRowIndex]
        }
        if let clockDraft, let streamStartedAt = options.streamState?.startedAt {
            clockDraft.times.append(streamStartedAt.date)
        }

        // Until the step persists, one flag stands in for its searches. The
        // search sits with its citations, or else after the text it marked.
        if options.streamState?.providerToolRan == true {
            let citedPieceIndex = liveSplit.pieces.firstIndex { $0.kind == .work && $0.blocks.contains(where: \.isSources) }
            let searchDraft = citedPieceIndex.map { liveDrafts[$0] } ?? draftAtBlock(liveRowIndex, searchLeadInIndex)
            searchDraft?.hasToolCallOrSearch = true
            searchDraft?.hasLiveStep = true
        }
    }

    // Completed reasoning alone stays visible. The live turn folds from its
    // first reasoning, so thinking never shows and then vanishes once a
    // tool call arrives, and unfolds only when text follows it without
    // steps.
    let blockDrafts = drafts.filter { draft in
        draft.hasToolCallOrSearch
            // Otherwise a tool-less ended turn's narration reads as its answer.
            || draft.containsNarration
            || (draft.containsLiveRow && options.isTurnActive && draft.closedBy == nil)
            || options.keptBlockKeys.contains(draft.liveKey)
    }

    func sliceKey(_ rowIndex: Int, _ sliceOrdinal: Int) -> String {
        sliceOrdinal == 0 ? rows[rowIndex].id : "\(rows[rowIndex].id):\(sliceOrdinal)"
    }
    var blockOfPiece: [[Int: WorkingBlock]] = rows.map { _ in [:] }
    var rowInBlock = rows.map { _ in false }

    // A retry or reconnect also closes the block, without a reply.
    let liveRowReplies = splitRowPieces(options.liveBlocks, tools: options.liveTools).pieces.contains { $0.kind != .work }

    let blocks = blockDrafts.enumerated().map { draftIndex, draft -> WorkingBlock in
        let last = draft.slices[draft.slices.count - 1]
        let workPieces = draft.slices.flatMap { slice in slice.workOrdinals.map { (rowIndex: slice.rowIndex, workOrdinal: $0) } }
        // Keyed on the last work piece's slice key in an open turn, so an
        // ended turn's fold keeps the key of the turn's last block while it
        // ran. A block of only narration keys on its last slice, apart from
        // the work a question can separate from it in the same row.
        let throughKey = workPieces.last.map { sliceKey($0.rowIndex, $0.workOrdinal) }
            ?? "\(rows[last.rowIndex].id):narration:\(last.keyOrdinal)"
        // A persisted row closing a block completes it even while the chat
        // still runs; text still streaming does not.
        let isLive = options.isWorking && draftIndex == blockDrafts.count - 1 && draft.closedBy != .message
        let block = WorkingBlock(
            key: isLive ? draft.liveKey : "working:through:\(throughKey)",
            liveKey: draft.liveKey,
            turnKey: isRowEnded(last.rowIndex) ? "working:turn:\(throughKey)" : nil,
            slices: draft.slices.map { slice in
                RowSlice(rowIndex: slice.rowIndex, pieceRange: PieceRange(
                    start: slice.start, end: slice.end, keepsRunningOut: splits[slice.rowIndex]?.keepsRunningOut ?? false
                ), key: sliceKey(slice.rowIndex, slice.keyOrdinal))
            },
            memberIDs: draft.slices.flatMap { rowMessageIDs(rows[$0.rowIndex]) },
            pieceKeys: workPieces.flatMap { piece in rowMessageIDs(rows[piece.rowIndex]).map { "\($0):\(piece.workOrdinal)" } },
            liveWorkOrdinal: draft.slices.first { $0.rowIndex == liveRowIndex }?.workOrdinals.first,
            stepCount: draft.steps.count + (draft.hasLiveStep ? 1 : 0),
            isLive: isLive,
            isReplying: isLive && draft.closedBy == .live && liveRowReplies,
            isPartial: draft.isPartial,
            startedAt: draft.times.min(),
            endedAt: isLive ? nil : draft.times.max()
        )
        for slice in draft.slices {
            for pieceIndex in slice.start..<max(slice.start, slice.end) { blockOfPiece[slice.rowIndex][pieceIndex] = block }
            rowInBlock[slice.rowIndex] = true
        }
        return block
    }

    // A row in a block renders its other pieces around the block in order,
    // each run of them as one slice.
    var items: [TimelineItem] = []
    for (rowIndex, row) in rows.enumerated() {
        guard rowInBlock[rowIndex], let split = splits[rowIndex] else {
            items.append(.slice(RowSlice(rowIndex: rowIndex, pieceRange: nil, key: row.id)))
            continue
        }
        var runStart: Int?
        func endRun(_ end: Int) {
            guard let start = runStart else { return }
            let outputsBefore = split.pieces.prefix(start).filter { $0.kind != .work }.count
            items.append(.slice(RowSlice(rowIndex: rowIndex, pieceRange: PieceRange(start: start, end: end, keepsRunningOut: split.keepsRunningOut), key: sliceKey(rowIndex, outputsBefore))))
            runStart = nil
        }
        for pieceIndex in split.pieces.indices {
            guard let block = blockOfPiece[rowIndex][pieceIndex] else {
                if runStart == nil { runStart = pieceIndex }
                continue
            }
            endRun(pieceIndex)
            if let first = block.slices.first, first.rowIndex == rowIndex, first.pieceRange?.start == pieceIndex {
                items.append(.block(block))
            }
        }
        endRun(split.pieces.count)
    }
    return WorkingBlockLayout(blocks: blocks, items: items)
}
