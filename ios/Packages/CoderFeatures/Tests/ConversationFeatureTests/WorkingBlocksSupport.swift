import CoderModels
import Foundation
@testable import ConversationFeature

/// Builders mirroring the helpers at the top of
/// `workingBlockGrouping.test.ts`. A suite holds one `WorkingFixture` per
/// test, so message IDs start at 1 in every test, like the web's
/// `beforeEach(() => { nextId = 1; })`.
final class WorkingFixture {
    /// `WORKING_FIXTURE_START`: 13 seconds before `FIXTURE_NOW`
    /// (2026-03-10T00:00:00Z).
    static let start = Date(timeIntervalSince1970: 1_773_100_800 - 13)

    private var nextID: Int64 = 1

    /// `workingFixtureTime`.
    func at(_ seconds: Double) -> Timestamp {
        Timestamp(date: Self.start.addingTimeInterval(seconds))
    }

    /// `WORKING_FIXTURE_START + seconds * 1000`, as a date.
    func time(_ seconds: Double) -> Date {
        Self.start.addingTimeInterval(seconds)
    }

    func message(_ role: ChatMessageRole, _ content: [ChatMessagePart], _ createdAt: Timestamp? = nil) -> ChatMessage {
        let json = #"{"id": 0, "chat_id": "c", "created_at": "2026-01-01T00:00:00Z", "role": "user"}"#
        // swiftlint:disable:next force_try
        var message = try! WireJSON.decoder.decode(ChatMessage.self, from: Data(json.utf8))
        message.id = nextID
        nextID += 1
        message.role = role
        message.createdAt = createdAt ?? at(0)
        message.content = content
        return message
    }

    func user(_ value: String) -> ChatMessage { message(.user, [text(value)]) }

    func text(_ value: String) -> ChatMessagePart { .text(ChatTextPart(text: value)) }

    func narration(_ value: String) -> ChatMessagePart { .text(ChatTextPart(text: value, narration: true)) }

    func reasoning(_ value: String, _ createdAt: Timestamp? = nil, _ completedAt: Timestamp? = nil) -> ChatMessagePart {
        .reasoning(ChatReasoningPart(text: value, createdAt: createdAt, completedAt: completedAt))
    }

    func source(_ url: String, _ title: String) -> ChatMessagePart {
        .source(ChatSourcePart(url: url, title: title))
    }

    var citation: ChatMessagePart { source("https://go.example.com", "Go") }

    func searchCall(_ id: String, _ createdAt: Timestamp? = nil) -> ChatMessagePart {
        .toolCall(ChatToolCallPart(toolCallID: id, toolName: "web_search", providerExecuted: true, createdAt: createdAt))
    }

    func searchResult(_ id: String, _ createdAt: Timestamp? = nil) -> ChatMessagePart {
        .toolResult(ChatToolResultPart(toolCallID: id, toolName: "web_search", providerExecuted: true, createdAt: createdAt))
    }

    /// A provider-executed call that, unlike web_search, renders no row.
    func hiddenCall(_ id: String, _ createdAt: Timestamp? = nil) -> ChatMessagePart {
        .toolCall(ChatToolCallPart(toolCallID: id, toolName: "code_execution", providerExecuted: true, createdAt: createdAt))
    }

    func hiddenResult(_ id: String, _ createdAt: Timestamp? = nil) -> ChatMessagePart {
        .toolResult(ChatToolResultPart(toolCallID: id, toolName: "code_execution", providerExecuted: true, createdAt: createdAt))
    }

    func call(
        _ id: String, _ createdAt: Timestamp? = nil, name: String = "execute", args: [String: String]? = nil
    ) -> ChatMessagePart {
        let args = args ?? ["command": "echo \(id)"]
        return .toolCall(ChatToolCallPart(
            toolCallID: id, toolName: name, args: .object(args.mapValues { .string($0) }), createdAt: createdAt
        ))
    }

    func result(_ id: String, _ createdAt: Timestamp? = nil, isError: Bool? = nil, name: String = "execute") -> ChatMessagePart {
        .toolResult(ChatToolResultPart(
            toolCallID: id, toolName: name, result: .object(["output": .string(id)]), isError: isError, createdAt: createdAt
        ))
    }

    var mockAttachment: ChatMessagePart {
        .file(ChatFilePart(mediaType: "text/csv", name: "report.csv", fileID: "report-file"))
    }

    /// One persisted step: an assistant tool call followed by its hidden result.
    func step(
        _ id: String, _ callAt: Double? = nil, _ resultAt: Double? = nil,
        isError: Bool? = nil, leading: [ChatMessagePart] = []
    ) -> [ChatMessage] {
        [
            message(.assistant, leading + [call(id, callAt.map(at))], at(callAt ?? 0)),
            message(.tool, [result(id, resultAt.map(at), isError: isError)], at(resultAt ?? 0)),
        ]
    }

    func attachStep(_ id: String, _ callAt: Double, _ resultAt: Double) -> [ChatMessage] {
        [
            message(.assistant, [call(id, at(callAt), name: "attach_file", args: ["path": "/home/coder/report.md"])]),
            message(.assistant, [.file(ChatFilePart(mediaType: "text/markdown", name: "report.md", fileID: "file-\(id)"))]),
            message(.tool, [result(id, at(resultAt), name: "attach_file")]),
        ]
    }

    static let defaultOptions = GroupWorkingBlocksOptions(
        hasMoreMessages: false, isTurnActive: false, isTurnParked: false, isWorking: false,
        isLiveRowCollapsible: false, liveBlocks: [], liveTools: [], streamState: nil
    )

    /// `group`: parses, builds rows (with a live row while the turn is
    /// active) and groups them.
    func group(_ messages: [ChatMessage], _ configure: (inout GroupWorkingBlocksOptions) -> Void = { _ in }) -> GroupedLayout {
        var options = Self.defaultOptions
        configure(&options)
        let entries = parseMessagesWithMergedTools(messages)
        let rows = assignTimelineRows(buildDisplayMessages(entries), hasLiveAssistant: options.isTurnActive)
        let layout = groupWorkingBlocks(rows, entries: entries, options: options)
        return GroupedLayout(rows: rows, blocks: layout.blocks, items: layout.items)
    }

    /// `groupLive`: a running turn whose stream holds `parts`.
    func groupLive(
        _ messages: [ChatMessage], _ parts: [ChatMessagePart],
        _ configure: (inout GroupWorkingBlocksOptions) -> Void = { _ in }
    ) -> GroupedLayout {
        let streamState = parts.reduce(StreamState?.none) { applyMessagePart($0, $1) }
        return group(messages) { options in
            options.isTurnActive = true
            options.isWorking = true
            options.isLiveRowCollapsible = true
            options.liveBlocks = streamState?.blocks ?? []
            options.liveTools = buildStreamTools(streamState)
            options.streamState = streamState
            configure(&options)
        }
    }
}

struct GroupedLayout {
    var rows: [TimelineRow]
    var blocks: [WorkingBlock]
    var items: [TimelineItem]

    /// `rowId`: the message ID, or "live".
    func rowID(_ rowIndex: Int) -> String {
        guard case .message(let entry, _, _) = rows[rowIndex] else { return "live" }
        return "\(entry.message.id)"
    }

    /// `rowIds`.
    func rowIDs(_ slices: [RowSlice]) -> [String] { slices.map { rowID($0.rowIndex) } }

    /// `layoutOf`: the rendered order, as message IDs, with the first piece
    /// of each part of a split row, and each block as a nested list.
    var layout: [LayoutItem] {
        let splitRows = Set(items.compactMap { item -> Int? in
            if case .slice(let slice) = item, slice.pieceRange != nil { return slice.rowIndex }
            return nil
        })
        func format(_ slice: RowSlice) -> String {
            let id = rowID(slice.rowIndex)
            guard splitRows.contains(slice.rowIndex), let range = slice.pieceRange else { return id }
            return "\(id)[\(range.start)]"
        }
        return items.map { item in
            switch item {
            case .block(let block): .block(block.slices.map(format))
            case .slice(let slice): .row(format(slice))
            }
        }
    }
}

/// One entry of `layoutOf`: a row (or part of one) or a block's slices.
/// Literals mirror the web's mixed arrays: `["1", ["2", "4"], "5"]`.
enum LayoutItem: Equatable, CustomStringConvertible, ExpressibleByStringInterpolation, ExpressibleByArrayLiteral {
    case row(String)
    case block([String])

    init(stringLiteral value: String) { self = .row(value) }
    init(arrayLiteral elements: String...) { self = .block(elements) }

    var description: String {
        switch self {
        case .row(let id): id
        case .block(let ids): "\(ids)"
        }
    }
}
