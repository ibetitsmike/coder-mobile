import CoderModels
import Foundation
import Testing
@testable import ConversationFeature

/// `describe("groupWorkingBlocks")` in `workingBlockGrouping.test.ts`, for
/// turns that have ended or are parked.
@Suite("Working blocks")
struct WorkingBlocksTests {
    let fx = WorkingFixture()

    @Test("folds a turn's tool steps and leaves the answer and prompt visible")
    func foldsToolSteps() throws {
        let prompt = fx.user("Inspect")
        let steps = fx.step("a", 1, 4) + fx.step("b", 5, 13)
        let answer = fx.message(.assistant, [fx.text("Done.")], fx.at(14))
        let layout = fx.group([prompt] + steps + [answer])

        #expect(layout.layout == ["\(prompt.id)", ["\(steps[0].id)", "\(steps[2].id)"], "\(answer.id)"])
        let block = try #require(layout.blocks.first)
        #expect(layout.rowIDs(block.slices) == ["\(steps[0].id)", "\(steps[2].id)"])
        #expect(block.stepCount == 2)
        #expect(!block.isLive)
        #expect(!block.isPartial)
        #expect(block.startedAt == fx.time(1))
        #expect(block.endedAt == fx.time(13))
        #expect(block.key == "working:through:message:\(steps[2].id)")
        #expect(block.liveKey == "working:live:message:\(prompt.id):0")
    }

    private func textBetweenSteps() -> (prompt: ChatMessage, steps: [ChatMessage], answer: ChatMessage, messages: [ChatMessage]) {
        let prompt = fx.user("Go")
        let steps = fx.step("a", 1, 2, leading: [fx.reasoning("Plan", fx.at(0.5), fx.at(1))])
            + fx.step("b", 3, 4, leading: [fx.text("Let me check the tests.")])
        let answer = fx.message(.assistant, [fx.reasoning("Wrap up", fx.at(5), fx.at(6)), fx.text("Done.")])
        return (prompt, steps, answer, [prompt] + steps + [answer])
    }

    @Test("closes the block at text before a tool call while the turn is parked")
    func closesAtTextWhileParked() {
        let (prompt, steps, answer, messages) = textBetweenSteps()
        let layout = fx.group(messages) { $0.isTurnParked = true }
        let (firstStepID, secondStepID) = (steps[0].id, steps[2].id)

        #expect(layout.layout == [
            "\(prompt.id)",
            ["\(firstStepID)"],
            "\(secondStepID)[0]",
            ["\(secondStepID)[1]", "\(answer.id)[0]"],
            "\(answer.id)[1]",
        ])
        // Reasoning start counts toward the wall-clock span of its block.
        #expect(layout.blocks.count == 2)
        #expect(layout.blocks.map(\.stepCount) == [1, 2])
        #expect(layout.blocks.map(\.startedAt) == [fx.time(0.5), fx.time(3)])
        #expect(layout.blocks.map(\.endedAt) == [fx.time(2), fx.time(6)])
        #expect(layout.blocks.map(\.key) == [
            "working:through:message:\(firstStepID)", "working:through:message:\(answer.id)",
        ])
        #expect(layout.blocks.map(\.liveKey) == [
            "working:live:message:\(prompt.id):0", "working:live:message:\(prompt.id):1",
        ])
    }

    @Test("folds an ended turn's text between steps into one block and leaves only the final answer outside")
    func foldsEndedTurnText() {
        let (prompt, steps, answer, messages) = textBetweenSteps()
        let layout = fx.group(messages)

        #expect(layout.layout == [
            "\(prompt.id)",
            ["\(steps[0].id)", "\(steps[2].id)", "\(answer.id)[0]"],
            "\(answer.id)[1]",
        ])
        #expect(layout.blocks.count == 1)
        let block = layout.blocks[0]
        #expect(block.stepCount == 3)
        #expect(block.startedAt == fx.time(0.5))
        #expect(block.endedAt == fx.time(6))
        #expect(block.key == "working:through:message:\(answer.id)")
        #expect(block.liveKey == "working:live:message:\(prompt.id):0")
    }

    private func callsAroundTextTurn() -> (prompt: ChatMessage, callsAroundText: ChatMessage, messages: [ChatMessage]) {
        let prompt = fx.user("Go")
        let callsAroundText = fx.message(.assistant, [
            fx.call("a", fx.at(1)),
            fx.text("Now the tests."),
            fx.call("b", fx.at(2)),
        ])
        let results = fx.message(.tool, [fx.result("a", fx.at(3)), fx.result("b", fx.at(4))])
        return (prompt, callsAroundText, [prompt, callsAroundText, results])
    }

    @Test("keys the blocks on either side of text inside one step apart")
    func keysBlocksEitherSideOfText() {
        let (prompt, callsAroundText, messages) = callsAroundTextTurn()
        let layout = fx.group(messages) { $0.isTurnParked = true }

        #expect(layout.layout == [
            "\(prompt.id)",
            ["\(callsAroundText.id)[0]"],
            "\(callsAroundText.id)[1]",
            ["\(callsAroundText.id)[2]"],
        ])
        #expect(layout.blocks.count == 2)
        #expect(layout.blocks[0].key == "working:through:message:\(callsAroundText.id)")
        #expect(layout.blocks[0].pieceKeys == ["\(callsAroundText.id):0"])
        #expect(layout.blocks[0].startedAt == fx.time(1))
        #expect(layout.blocks[0].endedAt == fx.time(3))
        #expect(layout.blocks[1].key == "working:through:message:\(callsAroundText.id):1")
        #expect(layout.blocks[1].pieceKeys == ["\(callsAroundText.id):1"])
        #expect(layout.blocks[1].startedAt == fx.time(2))
        #expect(layout.blocks[1].endedAt == fx.time(4))
    }

    @Test("keeps the running turn's last block key and piece keys once the turn ends and folds")
    func keepsLastBlockKeyAcrossTurnEnd() throws {
        let (_, callsAroundText, messages) = callsAroundTextTurn()
        let running = fx.group(messages) { $0.isTurnActive = true }
        let ended = fx.group(messages)

        #expect(running.blocks.count == 2)
        #expect(running.blocks.map(\.turnKey) == [nil, nil])
        #expect(ended.blocks.count == 1)
        let block = try #require(ended.blocks.first)
        let runningBlock = try #require(running.blocks.last)
        #expect(block.key == runningBlock.key)
        #expect(block.turnKey == "working:turn:message:\(callsAroundText.id):1")
        #expect(block.pieceKeys == ["\(callsAroundText.id):0", "\(callsAroundText.id):1"])
        #expect(block.slices.map(\.key) == ["message:\(callsAroundText.id)"])
    }

    @Test("keeps an answer's key once its turn ends and folds the text before it in its row")
    func keepsAnswerKeyAcrossTurnEnd() {
        let prompt = fx.user("Go")
        let answer = fx.message(.assistant, [
            fx.text("Looking it up."),
            fx.searchCall("s", fx.at(1)),
            fx.searchResult("s", fx.at(2)),
            fx.source("https://example.com/a", "A"),
            fx.text("Found it."),
        ])
        let parked = fx.group([prompt, answer]) { $0.isTurnParked = true }
        let ended = fx.group([prompt, answer])

        #expect(parked.layout == [
            "\(prompt.id)",
            "\(answer.id)[0]",
            ["\(answer.id)[1]"],
            "\(answer.id)[2]",
        ])
        #expect(ended.layout == [
            "\(prompt.id)",
            ["\(answer.id)[0]"],
            "\(answer.id)[2]",
        ])
        #expect(ended.items.last == parked.items.last)
    }

    @Test("folds the final answer's reasoning and web search into the block it ends")
    func foldsAnswerReasoningAndSearch() {
        let prompt = fx.user("Go")
        let steps = fx.step("a", 1, 2) + fx.step("b", 3, 4)
        let answer = fx.message(
            .assistant,
            [
                fx.reasoning("Check the docs", fx.at(5), fx.at(9)),
                fx.source("https://example.com/a", "A"),
                fx.source("https://example.com/b", "B"),
                fx.text("Done."),
            ],
            fx.at(10)
        )
        let layout = fx.group([prompt] + steps + [answer])

        #expect(layout.blocks.count == 1)
        #expect(layout.rowIDs(layout.blocks[0].slices) == ["\(steps[0].id)", "\(steps[2].id)", "\(answer.id)"])
        #expect(layout.blocks[0].stepCount == 3)
        #expect(layout.blocks[0].endedAt == fx.time(9))
        #expect(layout.blocks[0].key == "working:through:message:\(answer.id)")
    }

    @Test("keeps a step's attachment inside the block instead of ending it there")
    func keepsAttachmentInsideBlock() {
        let prompt = fx.user("Go")
        // chatd persists a tool's attachments as their own assistant message.
        let steps = fx.step("a", 1, 2)
            + [fx.message(.assistant, [fx.call("b", fx.at(3), name: "attach_file")], fx.at(3))]
            + [fx.message(.assistant, [fx.mockAttachment], fx.at(3))]
            + [fx.message(.tool, [fx.result("b", fx.at(4), name: "attach_file")], fx.at(4))]
            + fx.step("c", 5, 6)
        let answer = fx.message(.assistant, [fx.text("Done.")], fx.at(7))
        let layout = fx.group([prompt] + steps + [answer])

        #expect(layout.layout == [
            "\(prompt.id)",
            ["\(steps[0].id)", "\(steps[2].id)", "\(steps[3].id)", "\(steps[5].id)"],
            "\(answer.id)",
        ])
    }

    @Test("treats an answer whose citations trail its text as the block's answer")
    func citationsTrailTextAnswer() {
        let prompt = fx.user("Go")
        let steps = fx.step("a", 1, 2)
        let answer = fx.message(.assistant, [
            fx.text("Done."),
            fx.source("https://example.com", "Example"),
        ])
        let layout = fx.group([prompt] + steps + [answer])

        #expect(layout.blocks[0].stepCount == 2)
    }

    @Test("starts a one-step block from an answer that searched in a turn without tools")
    func oneStepBlockFromSearchingAnswer() {
        let prompt = fx.user("Go")
        let answer = fx.message(.assistant, [
            fx.reasoning("Look it up"),
            fx.source("https://example.com", "Example"),
            fx.text("Found it."),
        ])
        let layout = fx.group([prompt, answer])

        #expect(layout.blocks.count == 1)
        #expect(layout.rowIDs(layout.blocks[0].slices) == ["\(answer.id)"])
        #expect(layout.blocks[0].stepCount == 1)
    }

    @Test("counts a reissued hidden call once, ignoring its unanswered first call")
    func countsReissuedHiddenCallOnce() {
        let prompt = fx.user("Go")
        let steps = fx.step("a", 1, 2, leading: [fx.hiddenCall("unanswered")])
        let answer = fx.message(.assistant, [
            fx.hiddenCall("search"),
            fx.citation,
            fx.hiddenResult("search"),
            fx.text("Go 1.27 is out."),
        ])
        let layout = fx.group([prompt] + steps + [answer])

        #expect(layout.blocks[0].stepCount == 2)
    }

    // chatd commits the call and result as separate messages that render
    // no row.
    @Test("keeps the step of a search an interrupt committed apart from its row with no answer")
    func interruptSearchNoAnswer() {
        let prompt = fx.user("Go")
        let steps = fx.step("a", 1, 2)
        let search = [
            fx.message(.assistant, [fx.searchCall("s", fx.at(3))]),
            fx.message(.tool, [fx.searchResult("s", fx.at(4))]),
        ]
        let layout = fx.group([prompt] + steps + search)

        #expect(layout.blocks[0].stepCount == 2)
    }

    @Test("keeps the step of a search an interrupt committed apart from its row with a cited answer")
    func interruptSearchCitedAnswer() {
        let prompt = fx.user("Go")
        let steps = fx.step("a", 1, 2)
        let search = [
            fx.message(.assistant, [fx.searchCall("s", fx.at(3))]),
            fx.message(.tool, [fx.searchResult("s", fx.at(4))]),
        ]
        let after = [fx.message(.assistant, [
            fx.text("Go 1.27"), fx.citation, fx.text(" is out."), fx.citation,
        ])]
        let layout = fx.group([prompt] + steps + search + after)

        #expect(layout.blocks[0].stepCount == 3)
    }

    @Test("counts a hidden call that rendered no row before the block's first step")
    func countsHiddenCallBeforeFirstStep() {
        let prompt = fx.user("Go")
        // The answer's own call stays out of the block that follows it.
        let answer = fx.message(.assistant, [
            fx.hiddenCall("first", fx.at(1)),
            fx.hiddenResult("first", fx.at(2)),
            fx.text("Nothing found."),
        ])
        let search = fx.message(.assistant, [
            fx.hiddenCall("second", fx.at(3)),
            fx.hiddenResult("second", fx.at(4)),
        ])
        let steps = fx.step("a", 5, 6)
        let layout = fx.group([prompt, answer, search] + steps) { $0.isTurnParked = true }

        #expect(layout.blocks[0].stepCount == 2)
        #expect(layout.blocks[0].startedAt == fx.time(3))
    }

    @Test("counts a search that rendered no row toward the ended turn's block that the next row's text starts")
    func countsRowlessSearchTowardEndedBlock() {
        let prompt = fx.user("Go")
        let search = fx.message(.assistant, [
            fx.searchCall("s", fx.at(1)),
            fx.searchResult("s", fx.at(2)),
        ])
        let steps = fx.step("a", 3, 4, leading: [fx.text("Found it, checking.")])
        let answer = fx.message(.assistant, [fx.text("Done.")])
        let layout = fx.group([prompt, search] + steps + [answer])

        #expect(layout.blocks[0].stepCount == 2)
        #expect(layout.blocks[0].startedAt == fx.time(1))
    }

    @Test("leaves an answer's reasoning unfolded in a turn without steps")
    func leavesAnswerReasoningUnfolded() {
        let prompt = fx.user("Go")
        let answer = fx.message(.assistant, [fx.reasoning("Easy"), fx.text("Done.")])
        let layout = fx.group([prompt, answer])

        #expect(layout.blocks == [])
    }

    @Test("leaves a standalone reasoning-only row unfolded")
    func leavesStandaloneReasoningUnfolded() {
        let prompt = fx.user("Go")
        let thinking = fx.message(.assistant, [fx.reasoning("Just thinking", fx.at(1))])
        let answer = fx.message(.assistant, [fx.text("Done.")], fx.at(2))
        let layout = fx.group([prompt, thinking, answer])

        #expect(layout.blocks == [])
    }

    @Test("folds a reasoning-only row that sits between tool steps")
    func foldsReasoningBetweenSteps() {
        let prompt = fx.user("Go")
        let first = fx.step("a", 1, 2)
        let thinking = fx.message(.assistant, [fx.reasoning("Hmm", fx.at(3), fx.at(4))])
        let second = fx.step("b", 5, 6)
        let layout = fx.group([prompt] + first + [thinking] + second)

        #expect(layout.blocks.count == 1)
        #expect(layout.rowIDs(layout.blocks[0].slices) == ["\(first[0].id)", "\(thinking.id)", "\(second[0].id)"])
        #expect(layout.blocks[0].stepCount == 3)
    }

    @Test("folds a web search row that sits between tool steps")
    func foldsSearchBetweenSteps() {
        let prompt = fx.user("Go")
        let first = fx.step("a", 1, 2)
        let search = fx.message(.assistant, [
            fx.reasoning("Search"),
            fx.source("https://example.com", "Example"),
        ])
        let second = fx.step("b", 5, 6)
        let layout = fx.group([prompt] + first + [search] + second)

        #expect(layout.blocks.count == 1)
        #expect(layout.rowIDs(layout.blocks[0].slices) == ["\(first[0].id)", "\(search.id)", "\(second[0].id)"])
        #expect(layout.blocks[0].stepCount == 3)
    }

    @Test("starts a new block after an answer row closes one")
    func startsNewBlockAfterAnswer() {
        let prompt = fx.user("Go")
        let first = fx.step("a", 1, 2)
        let interlude = fx.message(.assistant, [
            fx.reasoning("Halfway"),
            fx.text("Halfway there."),
        ])
        let second = fx.step("b", 4, 5)
        let layout = fx.group([prompt] + first + [interlude] + second) { $0.isTurnParked = true }

        #expect(layout.layout == [
            "\(prompt.id)",
            ["\(first[0].id)", "\(interlude.id)[0]"],
            "\(interlude.id)[1]",
            ["\(second[0].id)"],
        ])
    }

    @Test("counts a search between two blocks once")
    func countsSearchBetweenBlocksOnce() {
        let prompt = fx.user("Go")
        let first = fx.step("a", 1, 2)
        let interlude = fx.message(.assistant, [
            fx.reasoning("Halfway"),
            fx.text("Halfway there."),
        ])
        let search = [
            fx.message(.assistant, [fx.searchCall("s", fx.at(3))]),
            fx.message(.tool, [fx.searchResult("s", fx.at(4))]),
        ]
        let second = fx.step("b", 5, 6)
        let layout = fx.group([prompt] + first + [interlude] + search + second) { $0.isTurnParked = true }

        #expect(layout.blocks.count == 2)
        #expect(layout.blocks.reduce(0) { $0 + $1.stepCount } == 4)
    }

    @Test("never folds a row containing $name", arguments: ["ask_user_question", "propose_plan", "chat_summarized", "chat_cleared", "open_preview"])
    func neverFoldsSpecialRow(name: String) {
        let prompt = fx.user("Go")
        let before = fx.step("a", 1, 2)
        let special = [
            fx.message(.assistant, [fx.call("q", fx.at(3), name: name)]),
            fx.message(.tool, [fx.result("q", fx.at(4), name: name)]),
        ]
        let after = fx.step("b", 5, 6)
        let layout = fx.group([prompt] + before + special + after)

        #expect(layout.blocks.count == 2)
        #expect(layout.blocks.flatMap { layout.rowIDs($0.slices) } == ["\(before[0].id)", "\(after[0].id)"])
    }

    @Test("folds the work around $name in the same row", arguments: ["ask_user_question", "propose_plan", "chat_summarized", "chat_cleared", "open_preview"])
    func foldsWorkBesideSpecialTool(name: String) throws {
        let prompt = fx.user("Go")
        let before = fx.step("a", 1, 2)
        let mixed = fx.message(.assistant, [
            fx.reasoning("Think", fx.at(3), fx.at(4)), fx.call("run", fx.at(4)), fx.call("q", fx.at(4), name: name), fx.call("later", fx.at(5)),
            fx.call("q2", fx.at(5), name: name),
        ])
        let results = fx.message(.tool, [
            fx.result("run", fx.at(6)), fx.result("later", fx.at(7)), fx.result("q", fx.at(90), name: name), fx.result("q2", fx.at(90), name: name),
        ])
        let after = fx.step("b", 100, 101)
        for isParked in [false, true] {
            let layout = fx.group([prompt] + before + [mixed, results] + after) { $0.isTurnParked = isParked }
            #expect(layout.layout == [
                "\(prompt.id)", ["\(before[0].id)", "\(mixed.id)[0]"], "\(mixed.id)[1]", ["\(mixed.id)[2]"], "\(mixed.id)[3]", ["\(after[0].id)"],
            ])
            // Waiting for the answer is not work.
            #expect(layout.blocks.map(\.endedAt) == [fx.time(6), fx.time(7), fx.time(101)])
            let keys = layout.items.map { item in
                switch item {
                case .block(let block): block.key
                case .slice(let slice): slice.key
                }
            }
            #expect(Set(keys).count == keys.count)
        }
        guard case .message(let entry, _, _) = fx.group([mixed]).rows[0] else { Issue.record("expected a row"); return }
        func content(_ index: Int) -> [String] {
            sliceContent(blocks: entry.parsed.blocks, tools: entry.parsed.tools, pieceRange: PieceRange(start: index, end: index + 1),
                         hideAttachments: true).tools.map(\.id)
        }
        #expect((0..<4).map(content) == [["run"], ["q"], ["later"], ["q2"]])
    }

    @Test("leaves thinking beside a question when nothing else ran")
    func leavesLoneThinkingBesideQuestion() {
        let prompt = fx.user("Go")
        let asked = fx.message(.assistant, [fx.reasoning("Think"), fx.call("q", fx.at(3), name: "ask_user_question")])
        #expect(fx.group([prompt, asked]).layout == ["\(prompt.id)", "\(asked.id)"])
    }

    @Test("folds failed steps like any other step")
    func foldsFailedSteps() {
        let prompt = fx.user("Go")
        let steps = fx.step("a", 1, 2, isError: true) + fx.step("b", 3, 4)
        let layout = fx.group([prompt] + steps)

        #expect(layout.blocks.count == 1)
        #expect(layout.blocks[0].stepCount == 2)
    }

    @Test("uses the wall-clock span of parallel tools rather than their sum")
    func usesParallelWallClockSpan() {
        let prompt = fx.user("Go")
        let parallel = fx.message(.assistant, [fx.call("a", fx.at(1)), fx.call("b", fx.at(1))], fx.at(1))
        let results = fx.message(.tool, [fx.result("a", fx.at(11)), fx.result("b", fx.at(11))], fx.at(11))
        let layout = fx.group([prompt, parallel, results])

        #expect(layout.blocks[0].stepCount == 1)
        #expect(layout.blocks[0].startedAt == fx.time(1))
        #expect(layout.blocks[0].endedAt == fx.time(11))
    }

    @Test("spans merged read_file rows as one block")
    func spansMergedReadFileRows() {
        let prompt = fx.user("Go")
        let reads = [
            fx.message(.assistant, [fx.call("r1", fx.at(1), name: "read_file")], fx.at(1)),
            fx.message(.tool, [fx.result("r1", fx.at(2), name: "read_file")], fx.at(2)),
            fx.message(.assistant, [fx.call("r2", fx.at(3), name: "read_file")], fx.at(3)),
            fx.message(.tool, [fx.result("r2", fx.at(4), name: "read_file")], fx.at(4)),
        ]
        let layout = fx.group([prompt] + reads)

        // The merged read_file group is one timeline row.
        #expect(layout.rows.count == 2)
        #expect(layout.blocks.count == 1)
        #expect(layout.blocks[0].stepCount == 2)
        #expect(layout.blocks[0].memberIDs == [reads[0].id, reads[2].id])
        #expect(layout.blocks[0].startedAt == fx.time(1))
        #expect(layout.blocks[0].endedAt == fx.time(4))
    }

    @Test("keeps a context-only user message inside the turn")
    func keepsContextOnlyUserMessage() {
        let prompt = fx.user("Build it")
        let createWorkspace = [
            fx.message(.assistant, [fx.call("w", fx.at(1), name: "create_workspace")], fx.at(1)),
            fx.message(.tool, [fx.result("w", fx.at(2), name: "create_workspace")], fx.at(2)),
        ]
        let contextFiles = fx.message(.user, [.contextFile(ChatContextFilePart(contextFilePath: "/AGENTS.md"))], fx.at(2))
        let steps = fx.step("a", 3, 4) + fx.step("b", 5, 6)
        let answer = fx.message(.assistant, [fx.text("Done.")], fx.at(7))
        let layout = fx.group([prompt] + createWorkspace + [contextFiles] + steps + [answer])

        #expect(layout.blocks.count == 1)
        #expect(layout.rowIDs(layout.blocks[0].slices) == [
            "\(createWorkspace[0].id)", "\(steps[0].id)", "\(steps[2].id)",
        ])
        #expect(layout.blocks[0].stepCount == 3)
        #expect(layout.blocks[0].startedAt == fx.time(1))
        #expect(layout.blocks[0].endedAt == fx.time(6))
    }

    @Test("reports no duration when parts carry no timestamps")
    func reportsNoDurationWithoutTimestamps() {
        let prompt = fx.user("Go")
        let steps = fx.step("a") + fx.step("b")
        let layout = fx.group([prompt] + steps)

        #expect(layout.blocks[0].startedAt == nil)
        #expect(layout.blocks[0].endedAt == nil)
        #expect(layout.blocks[0].stepCount == 2)
    }

    @Test("marks the oldest loaded block partial while older history exists and keeps its key across a prepend")
    func keepsOldestBlockPartialAcrossPrepend() {
        let prompt = fx.user("Go")
        let steps = fx.step("a", 1, 2) + fx.step("b", 3, 4) + fx.step("c", 5, 6)
        let answer = fx.message(.assistant, [fx.text("Done.")], fx.at(7))
        let all = [prompt] + steps + [answer]

        let newest = fx.group(Array(all[4...])) { $0.hasMoreMessages = true }
        #expect(newest.blocks.count == 1)
        #expect(newest.blocks[0].isPartial)
        #expect(newest.blocks[0].stepCount == 1)
        #expect(newest.blocks[0].startedAt == fx.time(5))
        #expect(newest.blocks[0].endedAt == fx.time(6))
        #expect(newest.blocks[0].liveKey == "working:live:head:0")

        let complete = fx.group(all)
        #expect(!complete.blocks[0].isPartial)
        #expect(complete.blocks[0].stepCount == 3)
        #expect(complete.blocks[0].startedAt == fx.time(1))
        #expect(complete.blocks[0].endedAt == fx.time(6))
        #expect(complete.blocks[0].liveKey == "working:live:message:\(prompt.id):0")
        #expect(complete.blocks[0].key == newest.blocks[0].key)
    }

    @Test("opens a partial block at the attached files that start the loaded history")
    func opensPartialBlockAtAttachedFiles() {
        let prompt = fx.user("Report")
        let attached = fx.attachStep("a", 1, 2)
        let (attachCall, files, attachResult) = (attached[0], attached[1], attached[2])
        let steps = fx.step("b", 3, 4)
        let answer = fx.message(.assistant, [fx.text("Done.")], fx.at(5))
        let all = [prompt, attachCall, files, attachResult] + steps + [answer]

        let newest = fx.group(Array(all[2...])) { $0.hasMoreMessages = true }
        #expect(newest.layout == [
            ["\(files.id)", "\(steps[0].id)"],
            "\(answer.id)",
        ])
        #expect(newest.blocks[0].isPartial)
        #expect(newest.blocks[0].stepCount == 1)

        #expect(fx.group(all).layout == [
            "\(prompt.id)",
            ["\(attachCall.id)", "\(files.id)", "\(steps[0].id)"],
            "\(answer.id)",
        ])
    }

    @Test("does not mark a block partial when the loaded history starts at its prompt")
    func noPartialAtPrompt() {
        let prompt = fx.user("Go")
        let layout = fx.group([prompt] + fx.step("a", 1, 2)) { $0.hasMoreMessages = true }

        #expect(!layout.blocks[0].isPartial)
    }

    @Test("does not mark a block partial when the loaded history starts at an assistant text row of a parked turn")
    func noPartialAtAssistantTextOfParkedTurn() {
        let opening = fx.message(.assistant, [fx.text("Next, the tests.")])
        let layout = fx.group([opening] + fx.step("a", 1, 2)) {
            $0.hasMoreMessages = true
            $0.isTurnParked = true
        }

        #expect(!layout.blocks[0].isPartial)
    }

    @Test("keeps a block partial through the text that starts an ended turn's loaded history")
    func keepsPartialThroughOpeningText() {
        let note = fx.message(.assistant, [fx.text("Next, the tests.")])
        let steps = fx.step("a", 1, 2)
        let layout = fx.group([note] + steps) { $0.hasMoreMessages = true }

        #expect(layout.layout == [["\(note.id)", "\(steps[0].id)"]])
        #expect(layout.blocks[0].isPartial)
    }

    @Test("keeps an ended turn's text before a question visible and splits the turn there")
    func keepsTextBeforeQuestionVisible() {
        let prompt = fx.user("Go")
        let before = fx.step("a", 1, 2)
        let note = fx.message(.assistant, [fx.text("I need your input.")])
        let question = [
            fx.message(.assistant, [fx.call("q", fx.at(3), name: "ask_user_question")]),
            fx.message(.tool, [fx.result("q", fx.at(4), name: "ask_user_question")]),
        ]
        let after = fx.step("b", 5, 6)
        let answer = fx.message(.assistant, [fx.text("Done.")])
        let layout = fx.group([prompt] + before + [note] + question + after + [answer])

        #expect(layout.layout == [
            "\(prompt.id)",
            ["\(before[0].id)"],
            "\(note.id)",
            "\(question[0].id)",
            ["\(after[0].id)"],
            "\(answer.id)",
        ])
    }
}
