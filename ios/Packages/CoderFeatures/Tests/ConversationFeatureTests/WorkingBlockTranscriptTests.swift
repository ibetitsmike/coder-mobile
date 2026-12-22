import CoderModels
import Foundation
import Testing
@testable import ConversationFeature

/// The working block label (`WorkingBlockDisclosure.tsx`) and the
/// transcript items collapsed steps render (`ConversationTimeline.tsx`).
@MainActor
@Suite("Working block transcript")
struct WorkingBlockTranscriptTests {
    let fx = WorkingFixture()

    private func workingBlockLabel(_ block: WorkingBlock, now: Date) -> String {
        let header = block.receiptHeader(now: now)
        return [header.title, header.steps].compactMap { $0 }.joined(separator: " · ")
    }

    private func block(
        isLive: Bool = false, isPartial: Bool = false, stepCount: Int = 0, startedAt: Double? = nil, endedAt: Double? = nil
    ) -> WorkingBlock {
        WorkingBlock(
            key: "k", liveKey: "l", turnKey: nil, slices: [], memberIDs: [], pieceKeys: [], liveWorkOrdinal: nil,
            stepCount: stepCount, isLive: isLive, isPartial: isPartial,
            startedAt: startedAt.map(fx.time), endedAt: endedAt.map(fx.time)
        )
    }

    @Test("A live block reads Working, with its clock once it has one")
    func liveLabels() {
        let now = fx.time(13)
        #expect(workingBlockLabel(block(isLive: true), now: now) == "Working")
        #expect(workingBlockLabel(block(isLive: true, startedAt: 1), now: now) == "Working for 12s")
        #expect(workingBlockLabel(block(isLive: true, isPartial: true, startedAt: 1), now: now) == "Working for at least 12s")
        #expect(workingBlockLabel(block(isLive: true, startedAt: 0), now: fx.time(1145)) == "Working for 19m 05s")
    }

    @Test("A completed block reads its duration and step count")
    func completedLabels() {
        let now = fx.time(100)
        #expect(workingBlockLabel(block(stepCount: 1, startedAt: 0, endedAt: 13), now: now) == "Worked for 13s · 1 step")
        #expect(workingBlockLabel(block(startedAt: 0, endedAt: 65), now: now) == "Worked for 1m 05s")
        #expect(
            workingBlockLabel(block(isPartial: true, stepCount: 2, startedAt: 0, endedAt: 13), now: now)
                == "Worked for at least 13s · 2 steps or more"
        )
        #expect(workingBlockLabel(block(stepCount: 2), now: now) == "Completed 2 steps")
        #expect(workingBlockLabel(block(), now: now) == "Completed")
    }

    // MARK: Transcript items

    private func transcript(_ messages: [ChatMessage], collapsesSteps: Bool) throws -> ConversationTranscript {
        let json = #"{"messages": [], "queued_messages": [], "has_more": false}"#
        var page = try WireJSON.decoder.decode(ChatMessagesResponse.self, from: Data(json.utf8))
        page.messages = messages.reversed()
        let store = ChatStore(chatID: "c")
        store.batch { $0.seed(page) }
        return ConversationTranscript(
            state: store.state, view: store.view, chat: nil, cachedErrorReason: nil, collapsesSteps: collapsesSteps
        )
    }

    private func turn() -> (prompt: ChatMessage, steps: [ChatMessage], answer: ChatMessage, messages: [ChatMessage]) {
        let prompt = fx.user("Report")
        let steps = fx.step("a", 1, 2) + fx.attachStep("b", 3, 4)
        let answer = fx.message(.assistant, [fx.text("Here it is.")], fx.at(5))
        return (prompt, steps, answer, [prompt] + steps + [answer])
    }

    @Test("With the preference off every row renders whole")
    func preferenceOff() throws {
        let transcript = try transcript(turn().messages, collapsesSteps: false)
        #expect(transcript.items.map(\.id) == transcript.rows.map(\.id))
    }

    @Test("Collapsed steps fold into one block between the prompt and the answer, and the answer hosts the files")
    func collapsedItems() throws {
        let (prompt, steps, answer, messages) = turn()
        let transcript = try transcript(messages, collapsesSteps: true)
        #expect(transcript.items.count == 3)
        guard case .block(let block) = transcript.items[1] else {
            Issue.record("expected a block")
            return
        }
        #expect(transcript.items.first?.id == "message:\(prompt.id)")
        #expect(transcript.items.last?.id == "message:\(answer.id)")
        #expect(block.block.stepCount == 2)
        #expect(!block.isExpanded)
        // The turn has ended, so the fold expands by its turn key only.
        #expect(block.expansionKeys == [try #require(block.block.turnKey)])
        #expect(block.attachments == nil)
        #expect(transcript.turnAttachments["message:\(answer.id)"]?.map(\.file.fileID) == ["file-b"])
        #expect(transcript.itemID(forRow: "message:\(steps[0].id)") == block.id)
        #expect(transcript.itemID(forRow: "message:\(answer.id)") == "message:\(answer.id)")
    }

    @Test("An agent row of only files is hidden outside a block while steps collapse")
    func hidesAttachmentRows() throws {
        let prompt = fx.user("Report")
        let files = fx.message(.assistant, [fx.mockAttachment])
        let answer = fx.message(.assistant, [fx.text("Attached.")])
        let messages = [prompt, files, answer]
        #expect(try transcript(messages, collapsesSteps: false).items.map(\.id).contains("message:\(files.id)"))
        let collapsed = try transcript(messages, collapsesSteps: true)
        #expect(collapsed.items.map(\.id) == ["message:\(prompt.id)", "message:\(answer.id)"])
        #expect(collapsed.turnAttachments["message:\(answer.id)"]?.map(\.file.fileID) == ["report-file"])
    }

    @Test("The newest expansion key the reader set decides whether a block is open")
    func expansion() throws {
        var transcript = try transcript(turn().messages, collapsesSteps: true)
        guard case .block(let block) = transcript.items[1] else {
            Issue.record("expected a block")
            return
        }
        transcript.resolveItems(liveBlockKeys: LiveBlockKeys(), expandedBlocks: [block.expansionKeys[0]: true])
        guard case .block(let expanded) = transcript.items[1] else {
            Issue.record("expected a block")
            return
        }
        #expect(expanded.isExpanded)
        #expect(expanded.slices.count == 3)
    }
}

extension WorkingBlockTranscriptTests {
    @Test func openLiveReceiptSurvivesCompletionAndCanBeClosed() throws {
        let user = fx.user("Go")
        let live = fx.groupLive([user], [fx.call("tool", fx.at(1))])
        let keys = LiveBlockKeys().settled(with: live.blocks, streamStartedAt: fx.at(1))
        let id = keys.itemKey(for: try #require(live.blocks.first))
        var finished = try transcript([user] + fx.step("tool", 1, 3), collapsesSteps: true)
        let settled = keys.settled(with: finished.layout.blocks, streamStartedAt: nil)
        finished.resolveItems(liveBlockKeys: settled, expandedBlocks: [id: true])
        guard case .block(let item) = finished.items[1] else { Issue.record("expected a receipt"); return }
        #expect(item.id == id)
        #expect(item.isExpanded)
        let turn = try #require(item.block.turnKey)
        finished.resolveItems(liveBlockKeys: settled, expandedBlocks: [id: true, turn: false])
        guard case .block(let closed) = finished.items[1] else { Issue.record("expected a receipt"); return }
        #expect(!closed.isExpanded)
        #expect(closed.receipt(transcript: finished, context: .init()).shape == .line)
    }

    @Test func countsCallsNotStepsInTheTally() throws {
        let user = fx.user("Go")
        let calls = fx.message(.assistant, [fx.call("a", fx.at(1)), fx.call("b", fx.at(1))])
        let results = fx.message(.tool, [fx.result("a", fx.at(2)), fx.result("b", fx.at(2))])
        let value = try transcript([user, calls, results], collapsesSteps: true)
        guard case .block(let item) = value.items[1] else { Issue.record("expected a receipt"); return }
        #expect(item.block.stepCount == 1)
        let receipt = item.receipt(transcript: value, context: .init())
        #expect(receipt.tally == ["2 commands"])
        #expect(receipt.lines.map(\.id) == ["b"])
    }
}

extension WorkingBlockTranscriptTests {
    private func liveBlock(_ parts: [ChatMessagePart]) throws -> WorkingBlock {
        try #require(fx.groupLive([fx.user("Go")] + fx.step("a", 1, 2), parts).blocks.last)
    }

    @Test("A live block stops previewing steps once a reply or a question streams, not on a retry")
    func replying() throws {
        #expect(try !liveBlock([]).isReplying)
        #expect(try !liveBlock([fx.call("b", fx.at(3))]).isReplying)
        #expect(try liveBlock([fx.text("Done.")]).isReplying)
        #expect(try liveBlock([fx.call("q", fx.at(3), name: "ask_user_question")]).isReplying)
        let retrying = fx.groupLive([fx.user("Go")] + fx.step("a", 1, 2), []) { $0.isLiveRowCollapsible = false }
        let block = try #require(retrying.blocks.last)
        #expect(block.isLive && !block.isReplying)
    }
}
