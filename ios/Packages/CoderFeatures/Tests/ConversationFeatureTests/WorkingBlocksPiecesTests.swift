import CoderModels
import Foundation
import Testing
@testable import ConversationFeature

/// `describe("splitRowPieces")`, `describe("getSliceContent")`,
/// `describe("isAgentAttachmentOnlyRow")` and
/// `describe("getTurnPillsByRow attachments")` in
/// `workingBlockGrouping.test.ts`.
@Suite("Working block pieces")
struct WorkingBlocksPiecesTests {
    let fx = WorkingFixture()

    /// `cited`: a citation block for the Go release.
    private var cited: RenderBlock {
        .sources([SourceLink(url: "https://go.example.com", title: "Go")])
    }

    private func said(_ value: String) -> RenderBlock { .response(text: value) }
    private func thought(_ value: String) -> RenderBlock { .thinking(text: value) }

    private func file(_ fileID: String) -> ChatMessagePart {
        .file(ChatFilePart(mediaType: "text/csv", name: "report.csv", fileID: fileID))
    }

    /// `emptyExecuteCall`: a hidden tool call with no visible command.
    private func emptyExecuteCall(_ id: String) -> ChatMessagePart {
        .toolCall(ChatToolCallPart(
            toolCallID: id, toolName: "execute", args: .object(["command": .string("")])
        ))
    }

    private func piecesOf(_ content: [ChatMessagePart]) -> [RowPiece] {
        let parsed = parseMessagesWithMergedTools([fx.message(.assistant, content)])[0].parsed
        return splitRowPieces(parsed.blocks, tools: parsed.tools).pieces
    }

    private func livePieces(_ parts: [ChatMessagePart]) throws -> [RowPiece] {
        let state = parts.reduce(StreamState?.none) { applyMessagePart($0, $1) }
        let streamState = try #require(state, "The live parts built no stream state.")
        return splitRowPieces(streamState.blocks, tools: buildStreamTools(state)).pieces
    }

    /// `toEqual` over `[{ kind, blocks }, ...]`: one expectation per field,
    /// ignoring `sourceIndices` like the web's partial object literals.
    private func expectPieces(
        _ actual: [RowPiece], _ expected: [(RowPiece.Kind, [RenderBlock])],
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        #expect(actual.map(\.kind) == expected.map(\.0), sourceLocation: sourceLocation)
        #expect(actual.map(\.blocks) == expected.map(\.1), sourceLocation: sourceLocation)
    }

    private func splitSameLiveAndPersisted(
        persisted: [ChatMessagePart], live: [ChatMessagePart],
        expected: [(RowPiece.Kind, [RenderBlock])], sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        expectPieces(piecesOf(persisted), expected, sourceLocation: sourceLocation)
        expectPieces(try livePieces(live), expected, sourceLocation: sourceLocation)
    }

    @Test("alternates work and output, folding a citation ahead of its text")
    func alternatesWorkAndOutput() {
        let pieces = piecesOf([
            fx.reasoning("Plan"),
            fx.text("Looking it up."),
            fx.citation,
            fx.reasoning("Compare"),
            fx.text("Done."),
        ])

        expectPieces(pieces, [
            (.work, [thought("Plan"), cited]),
            (.output, [said("Looking it up.")]),
            (.work, [thought("Compare")]),
            (.output, [said("Done.")]),
        ])
    }

    // Persisted rows store text at its end, after the citations streamed in it.
    @Test("splits text before hidden call results the same live and persisted")
    func splitsTextBeforeHiddenCallResults() throws {
        let parts = [
            fx.text("Searching."),
            fx.hiddenCall("a"),
            fx.citation,
            fx.hiddenResult("a"),
            fx.text("Go 1.27 is out."),
        ]
        try splitSameLiveAndPersisted(
            persisted: parts, live: parts,
            expected: [
                (.output, [.response(text: "Searching.", beforeProviderTool: true)]),
                (.work, [cited]),
                (.output, [said("Go 1.27 is out.")]),
            ],
        )
    }

    @Test("splits text before a hidden call and cited text the same live and persisted")
    func splitsTextBeforeHiddenCallAndCitedText() throws {
        try splitSameLiveAndPersisted(
            persisted: [
                fx.text("Searching."),
                fx.hiddenCall("a"),
                fx.hiddenResult("a"),
                fx.citation,
                fx.text("Go 1.27 is out. Rust 1.98 is out."),
            ],
            live: [
                fx.text("Searching."),
                fx.hiddenCall("a"),
                fx.hiddenResult("a"),
                fx.text("Go 1.27 is out."),
                fx.citation,
                fx.text(" Rust 1.98 is out."),
            ],
            expected: [
                (.output, [.response(text: "Searching.", beforeProviderTool: true)]),
                (.work, [cited]),
                (.output, [said("Go 1.27 is out. Rust 1.98 is out.")]),
            ],
        )
    }

    @Test("splits cited text without a search call the same live and persisted")
    func splitsCitedTextWithoutSearchCall() throws {
        try splitSameLiveAndPersisted(
            persisted: [fx.citation, fx.text("Go 1.27 is out. Rust 1.98 is out.")],
            live: [fx.text("Go 1.27 is out."), fx.citation, fx.text(" Rust 1.98 is out.")],
            expected: [
                (.work, [cited]),
                (.output, [said("Go 1.27 is out. Rust 1.98 is out.")]),
            ],
        )
    }

    @Test("splits labeled narration before the answer the same live and persisted")
    func splitsLabeledNarrationBeforeAnswer() throws {
        try splitSameLiveAndPersisted(
            persisted: [fx.narration("Checking the docs."), fx.text("They cover it.")],
            live: [fx.narration("Checking "), fx.narration("the docs."), fx.text("They cover it.")],
            expected: [
                (.output, [.response(text: "Checking the docs.", narration: true)]),
                (.output, [said("They cover it.")]),
            ],
        )
    }

    @Test("leaves hidden tools out of the pieces")
    func leavesHiddenToolsOutOfPieces() {
        let pieces = piecesOf([
            fx.reasoning("Plan"),
            emptyExecuteCall("before"),
            fx.text("Done."),
            emptyExecuteCall("after"),
        ])

        expectPieces(pieces, [
            (.work, [thought("Plan")]),
            (.output, [said("Done.")]),
        ])
    }

    @Test("keeps text on either side of a hidden tool apart")
    func keepsTextOnEitherSideOfHiddenToolApart() {
        let pieces = piecesOf([
            fx.reasoning("Plan"),
            fx.text("Checked the logs."),
            emptyExecuteCall("between"),
            fx.text("The fix is in."),
        ])

        expectPieces(pieces, [
            (.work, [thought("Plan")]),
            (.output, [said("Checked the logs."), said("The fix is in.")]),
        ])
    }

    private func blockTypeName(_ block: RenderBlock) -> String {
        switch block {
        case .response: "response"
        case .thinking: "thinking"
        case .tool: "tool"
        case .file: "file"
        case .fileReference: "fileReference"
        case .workspaceFileReference: "workspaceFileReference"
        case .skillInvocation: "skillInvocation"
        case .sources: "sources"
        }
    }

    @Test("drops a whole row's files only when attachments are hidden")
    func dropsWholeRowFilesOnlyWhenHidden() {
        let parsed = parseMessagesWithMergedTools([
            fx.message(.assistant, [fx.text("Report:"), fx.mockAttachment]),
        ])[0].parsed
        func blockTypes(_ hideAttachments: Bool) -> [String] {
            sliceContent(
                blocks: parsed.blocks, tools: parsed.tools, pieceRange: nil, hideAttachments: hideAttachments
            ).blocks.map(blockTypeName)
        }

        #expect(blockTypes(false) == ["response", "file"])
        #expect(blockTypes(true) == ["response"])
    }

    @Test("drops a slice's files only when attachments are hidden")
    func dropsSliceFilesOnlyWhenHidden() {
        let parsed = parseMessagesWithMergedTools([
            fx.message(.assistant, [fx.text("Report:"), fx.mockAttachment]),
        ])[0].parsed
        func blockTypes(_ hideAttachments: Bool) -> [String] {
            sliceContent(
                blocks: parsed.blocks, tools: parsed.tools,
                pieceRange: PieceRange(start: 0, end: 2), hideAttachments: hideAttachments
            ).blocks.map(blockTypeName)
        }

        #expect(blockTypes(false) == ["response", "file"])
        #expect(blockTypes(true) == ["response"])
    }

    @Test("flags only assistant rows that show nothing but attachments")
    func flagsOnlyAssistantAttachmentOnlyRows() {
        let upload = fx.message(.user, [fx.mockAttachment])
        let attachmentOnly = fx.message(.assistant, [fx.mockAttachment])
        let answerWithFile = fx.message(.assistant, [fx.text("Report:"), fx.mockAttachment])
        let withHookNotice = fx.message(.assistant, [
            fx.mockAttachment,
            .hookNotice(ChatHookNoticePart(text: "Scanned by policy.")),
        ])
        let rows = fx.group([upload, attachmentOnly, answerWithFile, withHookNotice]).rows

        #expect(rows.map { isAgentAttachmentOnlyRow($0) } == [false, true, false, false])
    }

    /// `pills`: the turn attachments keyed by row id, as file IDs.
    private func pills(
        _ rows: [TimelineRow], _ configure: (inout TurnPillOptions) -> Void = { _ in }
    ) -> [String: [String?]] {
        var options = TurnPillOptions()
        configure(&options)
        return turnAttachmentsByRow(rows, options: options).mapValues { $0.map(\.file.fileID) }
    }

    private func attachSteps(_ fileID: String) -> [ChatMessage] {
        [
            fx.message(.assistant, [fx.call("attach", nil, name: "attach_file")]),
            fx.message(.assistant, [file(fileID)]),
            fx.message(.tool, [fx.result("attach", nil, name: "attach_file")]),
        ]
    }

    @Test("lists each turn's agent files newest first on its last assistant row")
    func listsEachTurnsAgentFilesOnLastAssistantRow() {
        let messages = [
            fx.user("Build the first report"),
            fx.message(.assistant, [fx.text("Here:"), file("old")]),
            fx.message(.user, [fx.text("Build the reports"), file("upload")]),
            fx.message(.assistant, [fx.text("First:"), file("a")]),
            fx.message(.assistant, [file("b"), fx.text("Then the second.")]),
            fx.message(.assistant, [fx.text("Both reports are ready.")]),
        ]
        let rows = fx.group(messages).rows

        #expect(pills(rows) == [
            "message:\(messages[1].id)": ["old"],
            "message:\(messages[5].id)": ["b", "a"],
        ])
    }

    @Test("keeps the pill of an earlier turn that stopped before answering")
    func keepsPillOfEarlierTurnStoppedBeforeAnswering() {
        let messages = [fx.user("Attach the report")] + attachSteps("a") + [
            fx.user("Continue"),
            fx.message(.assistant, [fx.text("The report shows no errors.")]),
        ]
        let rows = fx.group(messages).rows
        let expected = ["message:\(messages[1].id)": ["a"]]

        for isChatActive in [true, false] {
            let values = pills(rows) {
                $0.isChatActive = isChatActive
            }
            #expect(values == expected)
        }
    }

    /// The attachments each block shows, as file IDs, or nil.
    private func blockPills(
        _ layout: GroupedLayout, _ configure: (inout TurnPillOptions) -> Void = { _ in }
    ) -> [[String?]?] {
        var options = TurnPillOptions()
        configure(&options)
        let byRow = turnAttachmentsByRow(layout.rows, options: options)
        return layout.blocks.map { block in
            blockTurnAttachments(block, rows: layout.rows, turnAttachmentsByRow: byRow)?
                .map(\.file.fileID)
        }
    }

    @Test("uses an attachment-only row only when no other pill host is loaded")
    func usesAttachmentOnlyRowAsLastResort() {
        let messages = [
            fx.user("Build the report"), fx.message(.assistant, [fx.text("Report attached.")]), fx.message(.assistant, [file("a")]),
        ]
        let rows = fx.group(messages).rows
        #expect(pills(rows) == ["message:\(messages[1].id)": ["a"]])
        #expect(pills(Array(rows.suffix(1))) == ["message:\(messages[2].id)": ["a"]])
    }

    @Test("shows files inline while their turn may still add some")
    func inlineAttachmentRows() {
        let messages = [fx.user("Attach the report")] + attachSteps("a")
        let rows = fx.group(messages).rows
        #expect(inlineAttachmentRowKeys(rows, options: TurnPillOptions(isChatActive: true)) == ["message:\(messages[2].id)"])
        #expect(inlineAttachmentRowKeys(rows, options: TurnPillOptions()).isEmpty)
    }

    @Test("gives a block the pill only when its turn ends without an answer")
    func givesBlockPillOnlyWhenTurnEndsWithoutAnswer() throws {
        let stopped = fx.group([fx.user("Attach the report")] + attachSteps("a"))
        let expected: [[String?]?] = [["a"]]
        #expect(blockPills(stopped) == expected)

        let answered = fx.group([
            fx.user("Attach the report"),
        ] + attachSteps("b") + [
            fx.message(.assistant, [fx.call("check", nil, name: "execute"), fx.text("Done.")]),
            fx.message(.tool, [fx.result("check")]),
        ])
        let none: [[String?]?] = [nil]
        #expect(blockPills(answered) == none)

        let state = [fx.reasoning("Thinking"), fx.text("Sure")]
            .reduce(StreamState?.none) { applyMessagePart($0, $1) }
        let running = fx.group([fx.user("Attach the report")] + attachSteps("c")) {
            $0.isTurnActive = true
            $0.isWorking = true
            $0.isLiveRowCollapsible = true
            $0.streamState = state
            $0.liveBlocks = state?.blocks ?? []
            $0.liveTools = buildStreamTools(state)
        }
        let live: [[String?]?] = [["c"]]
        #expect(blockPills(running) == live)
    }

    @Test("keeps the pill off a later chat_cleared row")
    func keepsPillOffLaterChatClearedRow() {
        let messages = [
            fx.user("Build the report"),
            fx.message(.assistant, [fx.text("Here:"), file("a")]),
            fx.message(.assistant, [fx.call("boundary", nil, name: "chat_cleared")]),
            fx.message(.tool, [fx.result("boundary", nil, name: "chat_cleared")]),
        ]
        let rows = fx.group(messages).rows

        #expect(pills(rows) == ["message:\(messages[1].id)": ["a"]])
    }

    @Test("keeps the pill off a later chat_summarized row")
    func keepsPillOffLaterChatSummarizedRow() {
        let messages = [
            fx.user("Build the report"),
            fx.message(.assistant, [fx.text("Here:"), file("a")]),
            fx.message(.assistant, [fx.call("boundary", nil, name: "chat_summarized")]),
            fx.message(.tool, [fx.result("boundary", nil, name: "chat_summarized")]),
        ]
        let rows = fx.group(messages).rows

        #expect(pills(rows) == ["message:\(messages[1].id)": ["a"]])
    }

    @Test("keeps the pill on the answer when a hook notice follows it")
    func keepsPillOnAnswerWhenHookNoticeFollows() {
        let messages = [
            fx.user("Build the report"),
            fx.message(.assistant, [fx.text("Here:"), file("a")]),
            fx.message(.system, [.hookNotice(ChatHookNoticePart(text: "Formatter ran."))]),
        ]
        let rows = fx.group(messages).rows

        #expect(pills(rows) == ["message:\(messages[1].id)": ["a"]])
    }

    @Test("shows no pill for the newest turn while it runs")
    func showsNoPillForNewestTurnWhileItRuns() {
        let messages = [
            fx.user("Build the report"),
            fx.message(.assistant, [fx.text("Done:"), file("a")]),
            fx.user("Another one"),
            fx.message(.assistant, [
                fx.text("Working on it:"),
                fx.call("attach", nil, name: "attach_file"),
            ]),
            fx.message(.assistant, [file("b")]),
        ]
        let rows = fx.group(messages) { $0.isTurnActive = true }.rows

        let values = pills(rows) {
            $0.isChatActive = true
        }
        #expect(values == ["message:\(messages[1].id)": ["a"]])
    }

    @Test("leaves an answered turn out while the chat keeps running it, unless it compacts")
    func leavesAnsweredTurnOutWhileChatRunningUnlessCompacting() {
        // A stop hook can nudge the agent past its answer within the turn.
        let messages = [
            fx.user("Build the report"),
            fx.message(.assistant, [fx.text("Here:"), file("a")]),
        ]
        let rows = fx.group(messages).rows

        #expect(pills(rows) { $0.isChatActive = true } == [:])
        let compacting = pills(rows) {
            $0.isChatActive = true
            $0.isCompacting = true
        }
        #expect(compacting == ["message:\(messages[1].id)": ["a"]])
    }

    @Test("keeps an answered turn's pill after a compaction until the agent answers again")
    func keepsAnsweredTurnPillAfterCompactionUntilAgentAnswersAgain() {
        let compactedTurn = [
            fx.user("Build the report"),
            fx.message(.assistant, [fx.text("Here:"), file("a")]),
            fx.message(.assistant, [fx.call("compact", nil, name: "chat_summarized")]),
            fx.message(.tool, [fx.result("compact", nil, name: "chat_summarized")]),
        ]

        #expect(
            pills(fx.group(compactedTurn).rows) { $0.isChatActive = true }
                == ["message:\(compactedTurn[1].id)": ["a"]],
        )
        #expect(
            pills(fx.group(compactedTurn + [fx.message(.assistant, [fx.text("Rechecked: all good.")])]).rows) {
                $0.isChatActive = true
            } == [:],
        )
    }

    @Test("leaves an unanswered turn open while it compacts")
    func leavesUnansweredTurnOpenWhileCompacting() {
        let rows = fx.group([
            fx.user("Build the report"),
            fx.message(.assistant, [
                fx.text("Working on it:"),
                fx.call("attach", nil, name: "attach_file"),
            ]),
            fx.message(.assistant, [file("a")]),
        ]).rows

        let values = pills(rows) {
            $0.isChatActive = true
            $0.isCompacting = true
        }
        #expect(values == [:])
    }
}