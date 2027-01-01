import CoderModels
import Foundation

/// Everything the transcript renders, derived from one store snapshot and the
/// chat record (`AP/components/ChatPageContent.tsx:160-205`).
public struct ConversationTranscript: Sendable {
    /// The stream's status if one has arrived, otherwise the record's.
    public var chatStatus: ChatStatus?
    public var parsedMessages: [ParsedMessageEntry]
    var nestedInputCalls: [NestedInputCall]
    public var rows: [TimelineRow]
    /// The stream state without tool output whose call is already durable.
    public var liveStream: StreamState?
    public var streamTools: [MergedTool]
    public var liveStatus: LiveStatus
    /// The failure row is the stopped stream's and offers Retry.
    public var isStreamStopped: Bool
    public var isAwaitingFirstStreamChunk: Bool
    public var subagentTitles: [String: String]
    public var subagentVariants: [String: SubagentVariant]
    /// ACP session labels over persisted and live tools
    /// (`ChatPageContent.tsx:203-206`).
    public var acpSessions: [ACPSessionKey: ACPSessionDescriptor]
    public var subagentStatusOverrides: [String: ChatStatus]
    public var hasMoreMessages: Bool
    public var askUserQuestions: AskUserQuestionTimeline
    var pendingQuestion: ToolPresentation?
    /// The call that waits for the user to allow a workspace.
    var askedForWorkspace: String?
    /// Each finished turn's files, keyed by the row that shows the pill.
    public var turnAttachments: [String: [MessageAttachment]]
    /// Rows of only files in a turn that may still add some. They show their
    /// files until the turn's pill lists them.
    var inlineAttachmentRows: Set<String>
    /// Each finished turn's citations, keyed by the row that shows the pill.
    public var turnSources: [String: [SourceLink]]
    var turnTimes: TurnTimes
    /// Files the chat record no longer lists (`deriveEvictedFileIds`).
    public var evictedFileIDs: Set<String>
    /// The chat's raster images, oldest first, so the viewer swipes between them.
    public var chatImages: [ChatFilePart]
    /// The reader's display modes for thinking, shell and diff cards, applied
    /// to the presentation context; nil keeps its defaults.
    public var displayPreferences: UserPreferenceSettings?
    /// The fetched model configs spawn rows name, keyed by model ID.
    public var spawnModels: [String: ChatModel] = [:]
    /// The stream's blocks and tools, once its output shows
    /// (`ConversationTimeline.tsx:451-456`).
    public var liveBlocks: [RenderBlock]
    public var liveTools: [MergedTool]
    /// Keyed by user row.
    var userNeighbors: [String: UserMessageNeighbors]
    /// Rows, parts of rows and working blocks, in render order.
    var layout: WorkingBlockLayout
    /// The cells the transcript renders, from `layout`.
    var items: [TranscriptItem] = []

    public init(
        state: ChatStoreState, view: ChatView, chat: Chat?, cachedErrorReason: ChatDetailError?,
        keptBlockKeys: Set<String> = []
    ) {
        self.init(
            state: state, view: view, chat: chat, cachedErrorReason: cachedErrorReason,
            keptBlockKeys: keptBlockKeys,
            durable: DurableTranscriptParse(DurableTranscriptParse.Key(state: state, view: view, chat: chat))
        )
    }

    /// `durable` must be built from this state, view and chat.
    init(
        state: ChatStoreState, view: ChatView, chat: Chat?, cachedErrorReason: ChatDetailError?,
        keptBlockKeys: Set<String>, durable: DurableTranscriptParse, isStale: Bool = false
    ) {
        let chatStatus = state.chatStatus ?? chat?.status
        self.chatStatus = chatStatus
        let awaiting = state.isAwaitingFirstStreamChunk(in: view)
        isAwaitingFirstStreamChunk = awaiting

        let live = view.streamState.flatMap { excludeDurableCallResults($0, durableCallIDs: durable.durableCallIDs) }
        liveStream = live
        liveStatus = deriveLiveStatus(
            streamState: live,
            retryState: state.retryState,
            reconnectState: state.reconnectState,
            streamError: state.shownError,
            persistedError: persistedDetailError(chatStatus: chatStatus, chat: chat, cachedError: cachedErrorReason),
            isAwaitingFirstStreamChunk: awaiting,
            chatStatus: chatStatus,
            isStale: isStale
        )
        isStreamStopped = state.streamFailure != nil
        streamTools = buildStreamTools(live)
        if isStale {
            for index in streamTools.indices where streamTools[index].status == .running {
                streamTools[index].status = .completed
            }
        }
        let showsStreamOutput = liveStatus.phase == .streaming || liveStatus.hasAccumulatedOutput
        liveBlocks = showsStreamOutput ? live?.blocks ?? [] : []
        liveTools = showsStreamOutput ? streamTools : []

        let parsed = durable.parsed
        parsedMessages = parsed
        nestedInputCalls = durable.nestedInputCalls
        (subagentTitles, subagentVariants) = (durable.subagentTitles, durable.subagentVariants)
        acpSessions = buildACPSessionDescriptors(durable.persistedTools + streamTools)
        askUserQuestions = durable.askUserQuestions
        pendingQuestion = durable.pendingQuestion
        askedForWorkspace = durable.askedForWorkspace
        subagentStatusOverrides = state.subagentStatusOverrides
        hasMoreMessages = state.hasMoreMessages
        rows = assignTimelineRows(durable.displayMessages, hasLiveAssistant: liveStatus.rendersLiveAssistant)
        userNeighbors = userMessageNeighbors(rows)
        // `ConversationTimeline.tsx:461-472`.
        let pillOptions = TurnPillOptions(
            isChatActive: isActiveChatStatus(chatStatus) || liveStatus.rendersLiveAssistant,
            isCompacting: liveTools.contains { $0.name == "chat_summarized" }
        )
        turnAttachments = turnAttachmentsByRow(rows, options: pillOptions)
        turnSources = turnSourcesByRow(rows, options: pillOptions)
        turnTimes = ConversationFeature.turnTimes(rows, options: pillOptions)
        inlineAttachmentRows = inlineAttachmentRowKeys(rows, options: pillOptions)
        layout = groupWorkingBlocks(rows, entries: parsed, options: GroupWorkingBlocksOptions(
            hasMoreMessages: state.hasMoreMessages,
            // requires_action is the agent waiting on the user, not working.
            isTurnActive: chatStatus == .running || chatStatus == .interrupting,
            isTurnParked: chatStatus == .requiresAction,
            isWorking: chatStatus == .running,
            isLiveRowCollapsible: liveStatus.phase == .streaming || liveStatus.phase == .starting,
            liveBlocks: liveBlocks,
            liveTools: liveTools,
            streamState: live,
            keptBlockKeys: keptBlockKeys
        ))
        evictedFileIDs = durable.evictedFileIDs
        chatImages = durable.chatImages
        resolveItems(liveBlockKeys: LiveBlockKeys(), expandedBlocks: [:])
    }

    /// Gives each block its item key and expansion
    /// (`ConversationTimeline.tsx:491-500`, `:665-748`). Agent rows
    /// that only attach files are hidden once the turn's pill lists them.
    mutating func resolveItems(liveBlockKeys: LiveBlockKeys, expandedBlocks: [String: Bool], expandsByDefault: Bool = false) {
        let rows = rows
        items = layout.items.compactMap { item in
            switch item {
            case .slice(let slice):
                let row = rows[slice.rowIndex]
                if isAgentAttachmentOnlyRow(row), !inlineAttachmentRows.contains(row.id), turnAttachments[row.id] == nil { return nil }
                return .slice(TranscriptSlice(slice: slice, row: row))
            case .block(let block):
                let id = liveBlockKeys.itemKey(for: block)
                let keys = expansionKeys(block, itemKey: id)
                // The turn key takes precedence once toggled. Until then,
                // carry the reader's live disclosure into the ended turn.
                let expandedKey = keys.last { expandedBlocks[$0] != nil } ?? id
                return .block(TranscriptBlock(
                    id: id,
                    block: block,
                    slices: block.slices.map { TranscriptSlice(slice: $0, row: rows[$0.rowIndex]) },
                    expansionKeys: keys,
                    isExpanded: expandedBlocks[expandedKey] ?? expandsByDefault,
                    attachments: blockTurnAttachments(block, rows: rows, turnAttachmentsByRow: turnAttachments),
                    sources: blockTurnSources(block, rows: rows, turnSourcesByRow: turnSources),
                    completedAt: blockTurnTime(block, rows: rows, times: turnTimes)
                ))
            }
        }
    }

    /// The item that shows a row: the row itself, its first part, or the
    /// block its first piece folds into.
    func itemID(forRow rowID: String) -> String? {
        guard let rowIndex = rows.firstIndex(where: { $0.id == rowID }) else { return nil }
        return items.first { item in
            switch item {
            case .slice(let slice): slice.slice.rowIndex == rowIndex
            case .block(let block): block.slices.contains { $0.slice.rowIndex == rowIndex }
            }
        }?.id
    }
}

/// The part of the transcript that depends only on `Key`, which a
/// streaming flush leaves alone, so the model reuses it across flushes.
struct DurableTranscriptParse {
    struct Key: Equatable {
        /// Equal storage compares in constant time, and a batch that does
        /// not touch the messages keeps it.
        var messagesByID: [Int64: ChatMessage]
        var orderedMessageIDs: [Int64]
        var chatStatus: ChatStatus?
        var liveToolResults: OrderedRecord<StreamToolResult>?
        var chatFiles: [ChatFileMetadata]?
        var nestedCalls: [ChatNestedCall]

        init(state: ChatStoreState, view: ChatView, chat: Chat?, nestedCalls: [ChatNestedCall] = []) {
            messagesByID = view.messagesByID
            orderedMessageIDs = view.orderedMessageIDs
            chatStatus = state.chatStatus ?? chat?.status
            // Empty and absent results parse alike, so a stream starting
            // keeps the parse.
            liveToolResults = view.streamState?.toolResults.nonEmpty
            chatFiles = chat?.files
            self.nestedCalls = nestedCalls
        }
    }

    var parsed: [ParsedMessageEntry]
    var nestedInputCalls: [NestedInputCall]
    var displayMessages: [ParsedMessageEntry]
    var subagentTitles: [String: String]
    var subagentVariants: [String: SubagentVariant]
    var persistedTools: [MergedTool]
    var askUserQuestions: AskUserQuestionTimeline
    var pendingQuestion: ToolPresentation?
    var askedForWorkspace: String?
    var evictedFileIDs: Set<String>
    var chatImages: [ChatFilePart]
    var durableCallIDs: Set<String>

    init(_ key: Key) {
        let messages = key.orderedMessageIDs.compactMap { key.messagesByID[$0] }
        parsed = parseMessagesWithMergedTools(messages, options: MergeToolsOptions(
            pendingToolCallIDs: pendingToolCallIDs(messages, chatStatus: key.chatStatus),
            liveToolResults: key.liveToolResults
        ), nestedCalls: key.nestedCalls)
        nestedInputCalls = ConversationFeature.nestedInputCalls(parsed)
        displayMessages = buildDisplayMessages(parsed)
        (subagentTitles, subagentVariants) = buildSubagentMaps(parsed)
        persistedTools = parsed.flatMap(\.parsed.tools)
        let timeline = buildAskUserQuestionTimeline(parsed)
        askUserQuestions = timeline
        pendingQuestion = openQuestions(parsed, timeline: timeline)?.presentation
        askedForWorkspace = ConversationFeature.askedForWorkspace(parsed)
        evictedFileIDs = deriveEvictedFileIDs(entries: parsed, chatFiles: key.chatFiles)
        chatImages = messageAttachments(messages).reversed()
            .map(\.file)
            .filter { isRasterImageMediaType($0.mediaType) }
        durableCallIDs = durableToolCallIDs(key.messagesByID.values)
    }
}

private extension OrderedRecord {
    var nonEmpty: Self? { isEmpty ? nil : self }
}

/// A row, or part of one, as the transcript renders it.
struct TranscriptSlice: Hashable, Sendable {
    var slice: RowSlice
    var row: TimelineRow
}

/// A working block as the transcript renders it.
struct TranscriptBlock: Hashable, Sendable {
    /// Stable across the live-to-complete handoff (`LiveBlockKeys`).
    var id: String
    var block: WorkingBlock
    var slices: [TranscriptSlice]
    var expansionKeys: [String]
    var isExpanded: Bool
    /// The turn's pills and time when its host row ends inside the block.
    var attachments: [MessageAttachment]?
    var sources: [SourceLink]
    var completedAt: Date?
}

enum TranscriptItem: Hashable, Sendable, Identifiable {
    case slice(TranscriptSlice)
    case block(TranscriptBlock)

    var id: String {
        switch self {
        case .slice(let slice): slice.slice.key
        case .block(let block): block.id
        }
    }
}

/// `buildSubagentMaps` (`messageParsing.ts:502-548`).
func buildSubagentMaps(_ entries: [ParsedMessageEntry]) -> ([String: String], [String: SubagentVariant]) {
    var titles: [String: String] = [:]
    var variants: [String: SubagentVariant] = [:]
    for entry in entries {
        for tool in entry.parsed.tools where isSubagentToolName(tool.name) {
            let chatID = subagentChatID(args: tool.args, result: tool.result)
            guard !chatID.isEmpty,
                  let descriptor = subagentDescriptor(
                      name: tool.name, args: tool.args, result: tool.result, inferredVariant: variants[chatID]
                  )
            else { continue }
            variants[chatID] = descriptor.variant
            if let title = nonEmpty(providedSubagentTitle(args: tool.args, result: tool.result)) {
                titles[chatID] = title
            }
        }
    }
    return (titles, variants)
}

extension Chat {
    /// A bare PR number or hash has no reliable destination in a multi-repo chat.
    public var transcriptRepository: URL? {
        let statuses = diffStatuses ?? [diffStatus].compactMap { $0 }
        var repository: URL?
        for status in statuses where status.url != nil || status.remoteOrigin != nil {
            guard let url = status.repositoryURL, repository == nil || repository == url else { return nil }
            repository = url
        }
        return repository
    }
}

private extension ChatDiffStatus {
    var repositoryURL: URL? {
        if let url, var components = URLComponents(string: url), components.scheme == "https",
           components.host != nil, components.user == nil, components.password == nil {
            let path = components.path.split(separator: "/")
            if path.count >= 2, components.host == "github.com" || PullRequestURL(url) != nil {
                components.path = "/" + path.prefix(2).joined(separator: "/")
                components.query = nil
                components.fragment = nil
                return components.url
            }
        }
        guard let remoteOrigin,
              remoteOrigin.hasPrefix("git@github.com:") || URL(string: remoteOrigin)?.host() == "github.com" else { return nil }
        let path = originRepoLabel(remoteOrigin)
        guard path.split(separator: "/").count == 2 else { return nil }
        return URL(string: "https://github.com")?.appending(path: path)
    }
}
