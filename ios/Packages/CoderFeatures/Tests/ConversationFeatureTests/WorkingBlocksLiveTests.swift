import CoderModels
import Foundation
import Testing
@testable import ConversationFeature

/// `describe("live turns")` in `workingBlockGrouping.test.ts`.
@Suite("Working blocks, live turns")
struct WorkingBlocksLiveTests {
    let fx = WorkingFixture()

    @Test("keys the live block by its turn and folds a streaming tool row into it")
    func keysLiveBlockByTurn() throws {
        let prompt = fx.user("Go")
        let steps = fx.step("a", 1, 2)
        let layout = fx.groupLive([prompt] + steps, [fx.call("b", fx.at(3))])

        #expect(layout.blocks.count == 1)
        let block = try #require(layout.blocks.first)
        #expect(layout.rowIDs(block.slices) == ["\(steps[0].id)", "live"])
        #expect(block.isLive)
        #expect(block.stepCount == 2)
        #expect(block.memberIDs == [steps[0].id])
        #expect(block.startedAt == fx.time(1))
        #expect(block.endedAt == nil)
        #expect(block.key == "working:live:message:\(prompt.id):0")
    }

    @Test("keeps the block live while the final answer streams outside it")
    func keepsBlockLiveWhileAnswerStreams() throws {
        let prompt = fx.user("Go")
        let steps = fx.step("a", 1, 2)
        let layout = fx.groupLive([prompt] + steps, [fx.text("Here is what I found")])

        #expect(layout.blocks.count == 1)
        let block = try #require(layout.blocks.first)
        #expect(layout.rowIDs(block.slices) == ["\(steps[0].id)"])
        #expect(block.isLive)
    }

    @Test("keeps a live answer row with reasoning in the live block")
    func keepsLiveAnswerRowWithReasoning() throws {
        let prompt = fx.user("Go")
        let steps = fx.step("a", 1, 2)
        let live = fx.groupLive([prompt] + steps, [
            fx.reasoning("Wrap up", fx.at(3)), fx.text("Here is what I found"),
        ])

        #expect(live.layout == [
            "\(prompt.id)",
            ["\(steps[0].id)", "live[0]"],
            "live[1]",
        ])
        #expect(live.blocks.count == 1)
        #expect(live.blocks[0].isLive)
        #expect(live.blocks[0].stepCount == 2)
    }

    @Test("counts an answer's hidden call without citations toward the block it closes")
    func countsHiddenCallTowardBlockItCloses() {
        let prompt = fx.user("Go")
        let steps = fx.step("a", 1, 2)
        let parts = [
            fx.hiddenCall("s", fx.at(3)),
            fx.hiddenResult("s", fx.at(4)),
            fx.text("Nothing new."),
        ]
        let answer = fx.message(.assistant, parts)
        let live = fx.groupLive([prompt] + steps, parts)
        let persisted = fx.group([prompt] + steps + [answer])

        #expect(live.layout == [
            "\(prompt.id)",
            ["\(steps[0].id)"],
            "live",
        ])
        #expect(live.blocks.count == 1)
        #expect(live.blocks[0].stepCount == 2)
        #expect(live.blocks[0].isLive)
        #expect(persisted.layout == [
            "\(prompt.id)",
            ["\(steps[0].id)"],
            "\(answer.id)",
        ])
        #expect(persisted.blocks.count == 1)
        #expect(persisted.blocks[0].stepCount == 2)
        #expect(persisted.blocks[0].endedAt == fx.time(4))
    }

    @Test("starts no block from a hidden call without citations alone")
    func startsNoBlockFromHiddenCallAlone() {
        let prompt = fx.user("Go")
        let parts = [fx.hiddenCall("s", fx.at(1)), fx.hiddenResult("s"), fx.text("Hi.")]

        for index in parts.indices {
            let layout = fx.groupLive([prompt], Array(parts[...index]))
            #expect(layout.blocks == [])
        }
        let persisted = fx.group([prompt, fx.message(.assistant, parts)])
        #expect(persisted.blocks == [])
    }

    @Test("unfolds a tool-less live turn's reasoning once its answer starts")
    func unfoldsToollessReasoningOnceAnswerStarts() {
        let layout = fx.groupLive(
            [fx.user("Go")],
            [fx.reasoning("Planning", fx.at(1)), fx.text("Here you go")],
        )

        #expect(layout.blocks == [])
    }

    @Test("streams text between steps outside the block and opens the next below it")
    func streamsTextBetweenStepsOutsideBlock() {
        let prompt = fx.user("Go")
        let steps = fx.step("a", 1, 2)
        let parts = [fx.text("P1 trials are running."), fx.call("b", fx.at(3))]
        let answer = fx.message(.assistant, parts)
        let streaming = fx.groupLive([prompt] + steps, Array(parts[..<1]))
        let next = fx.groupLive([prompt] + steps, parts)
        let persisted = fx.groupLive(
            [prompt] + steps + [answer, fx.message(.tool, [fx.result("b", fx.at(4))])],
            [],
        )
        let first = "working:live:message:\(prompt.id):0"
        let second = "working:live:message:\(prompt.id):1"

        #expect(streaming.layout == [
            "\(prompt.id)",
            ["\(steps[0].id)"],
            "live",
        ])
        #expect(streaming.blocks.count == 1)
        #expect(streaming.blocks[0].key == first)
        #expect(streaming.blocks[0].isLive)
        #expect(next.layout == [
            "\(prompt.id)",
            ["\(steps[0].id)"],
            "live[0]",
            ["live[1]"],
        ])
        #expect(next.blocks.count == 2)
        #expect(next.blocks[0].liveKey == first)
        #expect(!next.blocks[0].isLive)
        #expect(next.blocks[0].endedAt == fx.time(2))
        #expect(next.blocks[1].key == second)
        #expect(next.blocks[1].isLive)
        #expect(next.blocks[1].liveWorkOrdinal == 0)
        #expect(next.blocks[1].pieceKeys == [])
        #expect(next.blocks[1].startedAt == fx.time(3))
        let itemKeys = next.items.map { item -> String in
            if case .slice(let slice) = item { return slice.key }
            return "block"
        }
        #expect(itemKeys == ["message:\(prompt.id)", "block", "live-assistant", "block"])
        #expect(persisted.layout == [
            "\(prompt.id)",
            ["\(steps[0].id)"],
            "\(answer.id)[0]",
            ["\(answer.id)[1]", "live"],
        ])
        #expect(persisted.blocks.count == 2)
        #expect(persisted.blocks[0].liveKey == first)
        #expect(!persisted.blocks[0].isLive)
        #expect(persisted.blocks[1].key == second)
        #expect(persisted.blocks[1].isLive)
        #expect(persisted.blocks[1].pieceKeys == ["\(answer.id):0"])
    }

    @Test("renders labeled narration as output that closes the live block")
    func rendersLabeledNarrationClosingLiveBlock() {
        let prompt = fx.user("Go")
        let parts = [
            fx.reasoning("Planning", fx.at(1)),
            fx.narration("Now I'll "),
            fx.narration("update the tests."),
            fx.call("a", fx.at(2)),
        ]
        let live = fx.groupLive([prompt], parts)

        #expect(live.layout == ["\(prompt.id)", "live[0]", ["live[2]"]])
        #expect(live.blocks.count == 1)
        #expect(live.blocks[0].key == "working:live:message:\(prompt.id):1")
        #expect(live.blocks[0].stepCount == 1)
        #expect(live.blocks[0].liveWorkOrdinal == 1)
    }

    @Test("folds a tool-less turn's labeled narration once the turn ends, not while it streams")
    func foldsToollessNarrationAfterTurnEnds() {
        let prompt = fx.user("Go")
        let parts = [fx.narration("Checking the docs."), fx.text("They cover it.")]
        let answer = fx.message(.assistant, parts)
        let live = fx.groupLive([prompt], parts)
        let persisted = fx.group([prompt, answer])

        #expect(live.blocks == [])
        #expect(persisted.layout == [
            "\(prompt.id)",
            ["\(answer.id)[0]"],
            "\(answer.id)[1]",
        ])
        #expect(persisted.blocks.count == 1)
        #expect(persisted.blocks[0].stepCount == 1)
        // The web leaves out the suffix, which can repeat another block's key.
        #expect(persisted.blocks[0].key == "working:through:message:\(answer.id):narration:0")
    }

    // OpenAI streams a search's citations inside the answer text that follows
    // it, and stores them before that text.
    private func searchBlockCase(live: [ChatMessagePart], persisted: [ChatMessagePart], stepCount: Int) throws {
        let prompt = fx.user("Go")
        let liveKey = "working:live:message:\(prompt.id):0"
        var prefixLayouts: [GroupedLayout] = []
        var firstBlockIndex: Int?
        for index in live.indices {
            let layout = fx.groupLive([prompt], Array(live[...index]))
            prefixLayouts.append(layout)
            if firstBlockIndex == nil, !layout.blocks.isEmpty { firstBlockIndex = index }
        }

        let found = try #require(firstBlockIndex)
        for layout in prefixLayouts[found...] {
            #expect(layout.blocks.count == 1)
            #expect(layout.blocks[0].key == liveKey)
            #expect(layout.blocks[0].isLive)
            #expect(layout.blocks[0].startedAt == fx.time(1))
        }
        let done = fx.group([prompt, fx.message(.assistant, persisted)])
        #expect(done.blocks.count == 1)
        #expect(done.blocks[0].liveKey == liveKey)
        #expect(done.blocks[0].stepCount == stepCount)
        #expect(!done.blocks[0].isLive)
        #expect(done.blocks[0].startedAt == fx.time(1))
    }

    @Test("keeps one search block through streaming and persistence with reasoning before the search")
    func searchBlockReasoningBeforeSearch() throws {
        try searchBlockCase(
            live: [
                fx.reasoning("Look it up", fx.at(1)),
                fx.searchCall("a"),
                fx.searchResult("a"),
                fx.text("Go 1.27"),
                fx.citation,
                fx.text(" is out."),
            ],
            persisted: [
                fx.reasoning("Look it up", fx.at(1), fx.at(2)),
                fx.searchCall("a"),
                fx.searchResult("a"),
                fx.citation,
                fx.text("Go 1.27 is out."),
            ],
            stepCount: 1,
        )
    }

    @Test("keeps one search block through streaming and persistence with the search before its reasoning")
    func searchBlockSearchBeforeReasoning() throws {
        try searchBlockCase(
            live: [
                fx.searchCall("a", fx.at(1)),
                fx.searchResult("a"),
                fx.reasoning("Compare", fx.at(2)),
                fx.text("Go 1.27"),
                fx.citation,
                fx.text(" is out."),
            ],
            persisted: [
                fx.searchCall("a", fx.at(1)),
                fx.searchResult("a"),
                fx.reasoning("Compare", fx.at(2), fx.at(3)),
                fx.citation,
                fx.text("Go 1.27 is out."),
            ],
            stepCount: 1,
        )
    }

    @Test("keeps one search block through streaming and persistence with text before the search")
    func searchBlockTextBeforeSearch() throws {
        try searchBlockCase(
            live: [
                fx.text("Searching."),
                fx.searchCall("a", fx.at(1)),
                fx.searchResult("a"),
                fx.text("Go 1.27"),
                fx.citation,
                fx.text(" is out."),
            ],
            persisted: [
                fx.text("Searching."),
                fx.searchCall("a", fx.at(1)),
                fx.searchResult("a"),
                fx.citation,
                fx.text("Go 1.27 is out."),
            ],
            stepCount: 1,
        )
    }

    @Test("keeps one search block through streaming and persistence with two searches")
    func searchBlockTwoSearches() throws {
        try searchBlockCase(
            live: [
                fx.reasoning("Look it up", fx.at(1)),
                fx.searchCall("a"),
                fx.searchResult("a"),
                fx.searchCall("b"),
                fx.searchResult("b"),
                fx.text("Go 1.27"),
                fx.citation,
                fx.text(" is out."),
            ],
            persisted: [
                fx.reasoning("Look it up", fx.at(1), fx.at(2)),
                fx.searchCall("a"),
                fx.searchResult("a"),
                fx.searchCall("b"),
                fx.searchResult("b"),
                fx.citation,
                fx.text("Go 1.27 is out."),
            ],
            stepCount: 1,
        )
    }

    @Test("keeps one search block through streaming and persistence with a search without citations")
    func searchBlockWithoutCitations() throws {
        try searchBlockCase(
            live: [
                fx.reasoning("Look it up", fx.at(1)),
                fx.searchCall("a"),
                fx.searchResult("a"),
                fx.text("Nothing new."),
            ],
            persisted: [
                fx.reasoning("Look it up", fx.at(1), fx.at(2)),
                fx.searchCall("a"),
                fx.searchResult("a"),
                fx.text("Nothing new."),
            ],
            stepCount: 1,
        )
    }

    @Test("completes a block once its answer row persists while the chat still runs")
    func completesBlockWhenAnswerPersists() {
        let prompt = fx.user("Go")
        let steps = fx.step("a", 1, 2)
        let answer = fx.message(
            .assistant,
            [fx.reasoning("Wrap up", fx.at(3), fx.at(4)), fx.text("Done.")],
            fx.at(5),
        )
        let layout = fx.group([prompt] + steps + [answer]) {
            $0.isTurnActive = true
            $0.isWorking = true
        }

        #expect(layout.blocks.count == 1)
        #expect(!layout.blocks[0].isLive)
        #expect(layout.blocks[0].endedAt == fx.time(4))
    }

    @Test("folds an idle live row into the block it follows")
    func foldsIdleLiveRowIntoBlock() throws {
        let prompt = fx.user("Go")
        let steps = fx.step("a", 1, 2)
        let layout = fx.groupLive([prompt] + steps, [])

        #expect(layout.blocks.count == 1)
        let block = try #require(layout.blocks.first)
        #expect(layout.rowIDs(block.slices) == ["\(steps[0].id)", "live"])
        #expect(block.isLive)
        #expect(block.stepCount == 1)
    }

    @Test("does not start a block from an idle live row")
    func doesNotStartBlockFromIdleLiveRow() {
        let layout = fx.groupLive([fx.user("Go")], [])

        #expect(layout.blocks == [])
    }

    @Test("folds the live turn's reasoning before its first tool call")
    func foldsLiveReasoningBeforeFirstToolCall() throws {
        let prompt = fx.user("Go")
        let layout = fx.groupLive([prompt], [fx.reasoning("Planning", fx.at(1))])

        #expect(layout.blocks.count == 1)
        let block = try #require(layout.blocks.first)
        #expect(layout.rowIDs(block.slices) == ["live"])
        #expect(block.isLive)
        #expect(block.stepCount == 1)
        #expect(block.startedAt == fx.time(1))
        #expect(block.key == "working:live:message:\(prompt.id):0")
    }

    @Test("keeps the live row outside the block when its callouts must stay visible")
    func keepsLiveRowOutsideBlockWhenCalloutsVisible() throws {
        let prompt = fx.user("Go")
        let steps = fx.step("a", 1, 2)
        let layout = fx.groupLive([prompt] + steps, [fx.call("b", fx.at(3))]) {
            $0.isLiveRowCollapsible = false
        }

        #expect(layout.blocks.count == 1)
        #expect(layout.rowIDs(layout.blocks[0].slices) == ["\(steps[0].id)"])
        #expect(layout.blocks[0].isLive)
    }

    @Test("hands the live block off to a completed block that shares its liveKey")
    func handsLiveBlockOffToCompletedBlock() {
        let prompt = fx.user("Go")
        let steps = fx.step("a", 1, 2)
        let running = fx.groupLive([prompt] + steps, [fx.call("b", fx.at(3))])
        let persisted = steps + fx.step("b", 3, 4)
        let answer = fx.message(.assistant, [fx.text("Done.")], fx.at(5))
        let done = fx.group([prompt] + persisted + [answer])

        #expect(done.blocks.count == 1)
        #expect(done.blocks[0].liveKey == running.blocks[0].liveKey)
        #expect(done.blocks[0].key != running.blocks[0].key)
        #expect(!done.blocks[0].isLive)
        #expect(done.blocks[0].startedAt == fx.time(1))
        #expect(done.blocks[0].endedAt == fx.time(4))
    }

    @Test("stays live between persisted steps when no stream row exists")
    func staysLiveBetweenPersistedSteps() {
        let prompt = fx.user("Go")
        let steps = fx.step("a", 1, 2)
        let pending = fx.message(.assistant, [fx.call("b", fx.at(3))], fx.at(3))
        let entries = parseMessagesWithMergedTools(
            [prompt] + steps + [pending],
            options: MergeToolsOptions(pendingToolCallIDs: ["b"]),
        )
        let rows = assignTimelineRows(buildDisplayMessages(entries), hasLiveAssistant: false)
        var options = WorkingFixture.defaultOptions
        options.isTurnActive = true
        options.isWorking = true
        let layout = groupWorkingBlocks(rows, entries: entries, options: options)

        #expect(layout.blocks.count == 1)
        #expect(layout.blocks[0].isLive)
        #expect(layout.blocks[0].stepCount == 2)
        #expect(layout.blocks[0].startedAt == fx.time(1))
        #expect(layout.blocks[0].endedAt == nil)
    }

    @Test("stays live while only files attached after its last step follow it")
    func staysLiveWithOnlyAttachedFilesAfterLastStep() {
        let entries = parseMessagesWithMergedTools(
            [fx.user("Go")] + fx.attachStep("a", 1, 2),
        )
        let rows = assignTimelineRows(buildDisplayMessages(entries), hasLiveAssistant: false)
        var options = WorkingFixture.defaultOptions
        options.isTurnActive = true
        options.isWorking = true
        let layout = groupWorkingBlocks(rows, entries: entries, options: options)

        #expect(layout.blocks.count == 1)
        #expect(layout.blocks[0].isLive)
        #expect(layout.blocks[0].endedAt == nil)
    }

    @Test("stops the block's clock while an interrupt drains the turn")
    func stopsBlockClockWhileInterruptDrains() {
        let prompt = fx.user("Go")
        let steps = fx.step("a", 1, 2)
        let pending = fx.message(.assistant, [fx.call("b", fx.at(3))], fx.at(3))
        let entries = parseMessagesWithMergedTools(
            [prompt] + steps + [pending],
            options: MergeToolsOptions(pendingToolCallIDs: ["b"]),
        )
        let rows = assignTimelineRows(buildDisplayMessages(entries), hasLiveAssistant: false)
        var options = WorkingFixture.defaultOptions
        options.isTurnActive = true
        let layout = groupWorkingBlocks(rows, entries: entries, options: options)

        #expect(layout.blocks.count == 1)
        #expect(!layout.blocks[0].isLive)
        #expect(layout.blocks[0].stepCount == 2)
        #expect(layout.blocks[0].endedAt == fx.time(3))
    }

    @Test("keeps a tool awaiting a client out of the fold while the turn is parked")
    func keepsAwaitingToolOutOfFoldWhileParked() throws {
        let prompt = fx.user("Go")
        let steps = fx.step("a", 1, 2)
        let parked = fx.message(
            .assistant,
            [fx.call("b", fx.at(3), name: "open_editor")],
            fx.at(3),
        )
        let entries = parseMessagesWithMergedTools(
            [prompt] + steps + [parked],
            options: MergeToolsOptions(pendingToolCallIDs: ["b"]),
        )
        let rows = assignTimelineRows(buildDisplayMessages(entries), hasLiveAssistant: false)
        var options = WorkingFixture.defaultOptions
        options.isTurnParked = true
        let layout = groupWorkingBlocks(rows, entries: entries, options: options)
        let grouped = GroupedLayout(rows: rows, blocks: layout.blocks, items: layout.items)

        #expect(layout.blocks.count == 1)
        #expect(grouped.rowIDs(layout.blocks[0].slices) == ["\(steps[0].id)"])
        #expect(!layout.blocks[0].isLive)
        #expect(layout.blocks[0].stepCount == 1)
        #expect(layout.blocks[0].endedAt == fx.time(2))
    }

    @Test("folds the work beside a tool awaiting a client")
    func foldsWorkBesideAwaitingTool() throws {
        let prompt = fx.user("Go")
        let mixed = fx.message(.assistant, [fx.call("a", fx.at(1)), fx.call("b", fx.at(1), name: "open_editor")])
        let entries = parseMessagesWithMergedTools(
            [prompt, mixed, fx.message(.tool, [fx.result("a", fx.at(2))])],
            options: MergeToolsOptions(pendingToolCallIDs: ["b"])
        )
        let rows = assignTimelineRows(buildDisplayMessages(entries), hasLiveAssistant: false)
        var options = WorkingFixture.defaultOptions
        options.isTurnParked = true
        let layout = groupWorkingBlocks(rows, entries: entries, options: options)
        #expect(GroupedLayout(rows: rows, blocks: layout.blocks, items: layout.items).layout == [
            "\(prompt.id)", ["\(mixed.id)[0]"], "\(mixed.id)[1]",
        ])
        guard case .slice(let waiting)? = layout.items.last, case .message(let entry, _, _) = rows[1] else {
            Issue.record("expected the tool outside")
            return
        }
        let content = sliceContent(blocks: entry.parsed.blocks, tools: entry.parsed.tools, pieceRange: waiting.pieceRange, hideAttachments: true)
        #expect(content.tools.map(\.id) == ["b"])
        #expect(content.endsRow)
    }

    @Test("keeps the work folded when a question streams beside it")
    func foldsWorkBesideStreamingQuestion() throws {
        let prompt = fx.user("Go")
        let live = fx.groupLive([prompt] + fx.step("a", 1, 2), [
            fx.reasoning("Think", fx.at(3), fx.at(4)), fx.call("run", fx.at(4)), fx.call("q", fx.at(4), name: "ask_user_question"),
        ])
        #expect(live.layout == ["\(prompt.id)", ["2", "live[0]"], "live[1]"])
        let block = try #require(live.blocks.first)
        #expect(block.isLive && block.isReplying)
        #expect(block.stepCount == 2)
    }

    @Test("gives a prompt-less live block a stable head liveKey")
    func givesPromptlessLiveBlockStableHeadLiveKey() {
        let steps = fx.step("a", 1, 2) + fx.step("b", 3, 4)
        let running = fx.groupLive(steps, [fx.call("c", fx.at(5))]) {
            $0.hasMoreMessages = true
        }

        #expect(running.blocks.count == 1)
        #expect(running.blocks[0].isLive)
        #expect(running.blocks[0].isPartial)
        #expect(running.blocks[0].key == "working:live:head:0")
        #expect(running.blocks[0].liveKey == "working:live:head:0")

        let done = fx.group(steps + fx.step("c", 5, 6)) {
            $0.hasMoreMessages = true
        }

        #expect(done.blocks.count == 1)
        #expect(done.blocks[0].liveKey == "working:live:head:0")
        #expect(done.blocks[0].isPartial)
    }

    @Test("folds only earlier turns' text between steps, not the running turn's around a hook notice")
    func foldsOnlyEarlierTurnsTextBetweenSteps() {
        let first = fx.user("One")
        let firstSteps = fx.step("a", 1, 2)
        let note = fx.message(.assistant, [fx.text("Halfway there.")])
        let moreSteps = fx.step("b", 3, 4)
        let firstAnswer = fx.message(.assistant, [fx.text("Done one.")])
        let second = fx.user("Two")
        let secondSteps = fx.step("c", 5, 6)
        let secondNote = fx.message(.assistant, [fx.text("Still going.")])
        let lastSteps = fx.step("d", 7, 8)
        let hook = fx.message(.system, [.hookNotice(ChatHookNoticePart(text: "Formatter ran."))])
        let layout = fx.groupLive(
            [
                first,
            ] + firstSteps + [note] + moreSteps + [firstAnswer, second] + secondSteps + [secondNote] + lastSteps + [hook],
            [fx.call("e", fx.at(9))],
        )

        #expect(layout.layout == [
            "\(first.id)",
            ["\(firstSteps[0].id)", "\(note.id)", "\(moreSteps[0].id)"],
            "\(firstAnswer.id)",
            "\(second.id)",
            ["\(secondSteps[0].id)"],
            "\(secondNote.id)",
            ["\(lastSteps[0].id)"],
            "\(hook.id)",
            ["live"],
        ])
    }

    @Test("does not treat a completed earlier turn as live")
    func doesNotTreatCompletedEarlierTurnAsLive() {
        let first = fx.user("One")
        let firstSteps = fx.step("a", 1, 2)
        let firstAnswer = fx.message(.assistant, [fx.text("Done one.")], fx.at(3))
        let second = fx.user("Two")
        let layout = fx.groupLive(
            [first] + firstSteps + [firstAnswer, second],
            [fx.call("b", fx.at(5))],
        )

        #expect(layout.blocks.count == 2)
        #expect(!layout.blocks[0].isLive)
        #expect(layout.blocks[1].isLive)
    }
}