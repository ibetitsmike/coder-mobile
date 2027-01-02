import AgentsFeature
import CoderModels
import DesignKit
import Foundation
import Testing

@Suite("Chat row content (docs/06 sections 3.2 to 3.5)")
struct ChatRowContentTests {
    let updated = "2026-06-15T11:00:00Z"

    /// One `diff_statuses` entry with only the fields the row rules read.
    private func pr(
        state: String? = "open",
        draft: Bool = false,
        url: String? = "https://example.com/pr/1",
        additions: Int = 0,
        deletions: Int = 0,
        changedFiles: Int = 0
    ) -> [String: Any] {
        var object: [String: Any] = [
            "chat_id": "",
            "pull_request_title": "",
            "pull_request_draft": draft,
            "changes_requested": false,
            "additions": additions,
            "deletions": deletions,
            "changed_files": changedFiles,
        ]
        if let state { object["pull_request_state"] = state }
        if let url { object["url"] = url }
        return object
    }

    // MARK: The flat row (DECISIONS O19)

    @Test("An unread chat's dot takes the place of the check mark and the figure, and the corner of any other symbol")
    func whereTheUnreadDotGoes() {
        func dot(_ status: String, unread: Bool = true) -> ChatRowContent.UnreadDot? {
            let chat = makeChat(id: "c1", status: status, updatedAt: updated, extra: ["has_unread": unread])
            return ChatRowContent(chat: chat, isActive: false, displayedTurnSummary: nil, modelName: nil).unreadDot
        }
        #expect(dot("waiting") == .replacesSymbol)
        #expect(dot("requires_action") == .replacesSymbol)
        for status in ["running", "error", "paused"] { #expect(dot(status) == .corner) }
        #expect(dot("waiting", unread: false) == nil)
    }

    @Test("\"Needs you\" starts the line unless the text is the question")
    func whenTheLineSaysNeedsYou() {
        func says(_ summary: String?, status: String = "requires_action") -> Bool {
            let chat = makeChat(id: "c1", status: status, updatedAt: updated)
            return ChatRowContent(chat: chat, isActive: false, displayedTurnSummary: summary, modelName: nil).saysNeedsYou
        }
        #expect(says("Wrote the plan"))
        #expect(says(nil))
        #expect(!says("Asked: Frankfurt or Dublin?"))
        #expect(!says("Wrote the plan", status: "waiting"))
    }

    // MARK: Subtitle precedence (docs/06 section 3.4)

    @Test("An error message beats the summary and the model name")
    func errorSubtitleWins() {
        let chat = makeChat(id: "c1", status: "error", updatedAt: updated, extra: [
            "last_error": ["message": "Workspace startup failed", "retryable": false],
            "last_turn_summary": "Opened PR #18 with tests",
        ])
        let row = ChatRowContent(chat: chat, isActive: false, displayedTurnSummary: chat.lastTurnSummary, modelName: "Sonnet")
        #expect(row.subtitle == "Workspace startup failed")
        #expect(row.subtitleIsError)
    }

    @Test("A running chat streams its model name over the summary")
    func runningSubtitle() {
        let chat = makeChat(id: "c1", status: "running", updatedAt: updated)
        let row = ChatRowContent(chat: chat, isActive: false, displayedTurnSummary: "Halfway through", modelName: "Sonnet")
        #expect(row.subtitle == "Sonnet streaming…")
        #expect(!row.subtitleIsError)
    }

    @Test("A running chat without a model name falls back to the summary")
    func runningWithoutModelShowsSummary() {
        let chat = makeChat(id: "c1", status: "running", updatedAt: updated, extra: ["last_turn_summary": "Halfway through"])
        let row = ChatRowContent(chat: chat, isActive: false, displayedTurnSummary: "Halfway through", modelName: nil)
        #expect(row.subtitle == "Halfway through")
    }

    @Test("The turn summary comes next, then the model name")
    func summaryThenModelName() {
        let withSummary = makeChat(id: "c1", updatedAt: updated, extra: ["last_turn_summary": "Opened PR #18"])
        let summaryRow = ChatRowContent(chat: withSummary, isActive: false, displayedTurnSummary: "Opened PR #18", modelName: "Sonnet")
        #expect(summaryRow.subtitle == "Opened PR #18")

        let withoutSummary = makeChat(id: "c2", updatedAt: updated)
        let modelRow = ChatRowContent(chat: withoutSummary, isActive: false, displayedTurnSummary: nil, modelName: "Sonnet")
        #expect(modelRow.subtitle == "Sonnet")
        #expect(!modelRow.subtitleIsError)
    }

    // MARK: Model name (docs/06 section 3.4 rule 4)

    @Test("An empty or nil UUID model config id reads Default model")
    func defaultModelNames() {
        #expect(ChatModelNames(models: [], isLoading: false).name(for: "") == "Default model")
        #expect(ChatModelNames(models: [], isLoading: false).name(for: "00000000-0000-0000-0000-000000000000") == "Default model")
        #expect(ChatModelNames(models: [], isLoading: false).name(for: "   ") == "Default model")
    }

    @Test("A known model shows its display name, else its model slug")
    func knownModelNames() {
        let model = makeModel(id: "m1", displayName: "Sonnet", model: "claude-sonnet")
        #expect(ChatModelNames(models: [model], isLoading: false).name(for: "m1") == "Sonnet")

        let blankDisplayName = makeModel(id: "m2", displayName: "", model: "claude-sonnet")
        #expect(ChatModelNames(models: [blankDisplayName], isLoading: false).name(for: "m2") == "claude-sonnet")
    }

    @Test("An unknown model id is hidden while models load, then Unavailable")
    func unknownModelName() {
        #expect(ChatModelNames(models: [], isLoading: true).name(for: "missing") == nil)
        #expect(ChatModelNames(models: [], isLoading: false).name(for: "missing") == "Unavailable model")
    }

    // MARK: PR indicator and diff stat (docs/06 sections 3.2 and 3.3)

    @Test("No PR entries show no indicator")
    func noPullRequests() {
        let chat = makeChat(id: "c1", updatedAt: updated)
        let row = ChatRowContent(chat: chat, isActive: false, displayedTurnSummary: nil, modelName: nil)
        #expect(row.pullRequest == nil)
        #expect(row.diffStat == nil)
    }

    @Test("More than one entry shows the count")
    func multiplePullRequestsShowCount() {
        let chat = makeChat(id: "c1", updatedAt: updated, extra: [
            "diff_statuses": [pr(state: "merged"), pr(state: "open")],
        ])
        let row = ChatRowContent(chat: chat, isActive: false, displayedTurnSummary: nil, modelName: nil)
        #expect(row.pullRequest == .count(2))
        #expect(row.diffStat == nil)
    }

    @Test("A single entry maps merged, closed, draft then open")
    func singleEntryPrecedence() {
        func rowFor(_ entry: [String: Any]) -> ChatRowContent {
            let chat = makeChat(id: "c1", updatedAt: updated, extra: ["diff_statuses": [entry]])
            return ChatRowContent(chat: chat, isActive: false, displayedTurnSummary: nil, modelName: nil)
        }
        #expect(rowFor(pr(state: "merged")).pullRequest == .merged)
        #expect(rowFor(pr(state: "closed")).pullRequest == .closed)
        #expect(rowFor(pr(state: "open", draft: true)).pullRequest == .draft)
        #expect(rowFor(pr(state: "open")).pullRequest == .open)
    }

    @Test("Entries without a pull request state are ignored")
    func entriesWithoutStateIgnored() {
        let chat = makeChat(id: "c1", updatedAt: updated, extra: [
            "diff_statuses": [pr(state: nil), pr(state: "")],
        ])
        let row = ChatRowContent(chat: chat, isActive: false, displayedTurnSummary: nil, modelName: nil)
        #expect(row.pullRequest == nil)
        #expect(row.diffStat == nil)
    }

    @Test("The diff stat shows only the sole PR entry with a url and a non-zero count")
    func diffStatRules() {
        let counted = makeChat(id: "c1", updatedAt: updated, extra: [
            "diff_statuses": [pr(additions: 42, deletions: 7, changedFiles: 3)],
        ])
        let countedRow = ChatRowContent(chat: counted, isActive: false, displayedTurnSummary: nil, modelName: nil)
        #expect(countedRow.diffStat?.additions == 42)
        #expect(countedRow.diffStat?.deletions == 7)
        #expect(countedRow.diffStat?.changedFiles == 3)

        let additionsOnly = makeChat(id: "c2", updatedAt: updated, extra: [
            "diff_statuses": [pr(additions: 1, deletions: 0, changedFiles: 0)],
        ])
        let additionsRow = ChatRowContent(chat: additionsOnly, isActive: false, displayedTurnSummary: nil, modelName: nil)
        #expect(additionsRow.diffStat?.additions == 1)
        #expect(additionsRow.diffStat?.deletions == 0)
        #expect(additionsRow.diffStat?.changedFiles == 0)

        let noURL = makeChat(id: "c3", updatedAt: updated, extra: [
            "diff_statuses": [pr(url: "")],
        ])
        #expect(ChatRowContent(chat: noURL, isActive: false, displayedTurnSummary: nil, modelName: nil).diffStat == nil)

        let zeroCounts = makeChat(id: "c4", updatedAt: updated, extra: [
            "diff_statuses": [pr()],
        ])
        #expect(ChatRowContent(chat: zeroCounts, isActive: false, displayedTurnSummary: nil, modelName: nil).diffStat == nil)

        let twoEntries = makeChat(id: "c5", updatedAt: updated, extra: [
            "diff_statuses": [pr(additions: 42, deletions: 7, changedFiles: 3), pr(state: "merged")],
        ])
        #expect(ChatRowContent(chat: twoEntries, isActive: false, displayedTurnSummary: nil, modelName: nil).diffStat == nil)
    }

    // MARK: Unread dot (docs/06 section 3.5)

    @Test("The unread dot hides for the active chat")
    func unreadDot() {
        let unread = makeChat(id: "c1", updatedAt: updated, extra: ["has_unread": true])
        #expect(ChatRowContent(chat: unread, isActive: false, displayedTurnSummary: nil, modelName: nil).showsUnreadDot)
        #expect(!ChatRowContent(chat: unread, isActive: true, displayedTurnSummary: nil, modelName: nil).showsUnreadDot)

        let read = makeChat(id: "c2", updatedAt: updated)
        #expect(!ChatRowContent(chat: read, isActive: false, displayedTurnSummary: nil, modelName: nil).showsUnreadDot)
    }

    // MARK: Stale turn summary (docs/06 section 3.4 rule 3)

    @Test("A summary seen while running stays hidden after the run ends")
    func staleSummaryHidden() {
        var gate = TurnSummaryGate(isStreaming: true, summary: "Deploy in progress")
        gate.update(isStreaming: false, summary: "Deploy in progress")
        #expect(gate.isStale(isStreaming: false, summary: "Deploy in progress"))
        #expect(gate.displayed(isStreaming: false, summary: "Deploy in progress") == nil)
    }

    @Test("A different summary after the run ends shows at once")
    func differentSummaryShows() {
        var gate = TurnSummaryGate(isStreaming: true, summary: "Deploy in progress")
        gate.update(isStreaming: false, summary: "Deploy finished")
        #expect(!gate.isStale(isStreaming: false, summary: "Deploy finished"))
        #expect(gate.displayed(isStreaming: false, summary: "Deploy finished") == "Deploy finished")
    }

    @Test("The stale hold releases when the release interval passes")
    func expireReleasesSummary() {
        var gate = TurnSummaryGate(isStreaming: true, summary: "Deploy in progress")
        gate.update(isStreaming: false, summary: "Deploy in progress")
        gate.expire()
        #expect(!gate.isStale(isStreaming: false, summary: "Deploy in progress"))
        #expect(gate.displayed(isStreaming: false, summary: "Deploy in progress") == "Deploy in progress")
    }

    @Test("A summary never seen while running is not stale")
    func freshSummaryShows() {
        var gate = TurnSummaryGate(isStreaming: false, summary: nil)
        gate.update(isStreaming: false, summary: "Fresh summary")
        #expect(!gate.isStale(isStreaming: false, summary: "Fresh summary"))
        #expect(gate.displayed(isStreaming: false, summary: "Fresh summary") == "Fresh summary")
    }

    @Test("A stale running chat is waiting and was working")
    func staleRunningChat() {
        let chat = makeChat(id: "c1", status: "running", updatedAt: updated, extra: ["last_turn_summary": "Halfway through"])
        let row = ChatRowContent(
            chat: chat, isActive: false, displayedTurnSummary: "Halfway through", modelName: "Sonnet", isStale: true
        )
        #expect(row.status == .waiting)
        #expect(row.subtitle == "Was working")
        #expect(!row.subtitleIsError)
    }

    @Test("A working chat with an open question shows it only when fresh")
    func openQuestionWhileWorking() {
        let chat = makeChat(id: "c1", status: "running", updatedAt: updated, extra: [
            "fork_activity": ["waits_for_answer": true],
        ])
        func row(_ chat: Chat, isStale: Bool = false) -> ChatRowContent {
            ChatRowContent(chat: chat, isActive: false, displayedTurnSummary: nil, modelName: nil, isStale: isStale)
        }
        let running = row(chat)
        #expect(running.status == .running)
        #expect(running.showsQuestion)
        #expect(!row(chat, isStale: true).showsQuestion)
        let idle = makeChat(id: "c2", status: "waiting", updatedAt: updated, extra: [
            "fork_activity": ["waits_for_answer": true],
        ])
        #expect(!row(idle).showsQuestion)
    }

    @Test("A stale waiting chat keeps its summary")
    func staleWaitingChat() {
        let chat = makeChat(id: "c1", status: "waiting", updatedAt: updated, extra: ["last_turn_summary": "Opened PR #18"])
        let row = ChatRowContent(
            chat: chat, isActive: false, displayedTurnSummary: "Opened PR #18", modelName: "Sonnet", isStale: true
        )
        #expect(row.status == .waiting)
        #expect(row.subtitle == "Opened PR #18")
    }

    @Test("An idle chat waiting for an answer needs the user without changing its subtitle")
    func waitingForAnswerNeedsUser() {
        let summary = "Answer my question"
        let plain = makeChat(id: "plain", status: "waiting", updatedAt: updated, extra: ["last_turn_summary": summary])
        let waiting = makeChat(id: "waiting", status: "waiting", updatedAt: updated, extra: [
            "last_turn_summary": summary, "fork_activity": ["waits_for_answer": true],
        ])
        func row(_ chat: Chat, isStale: Bool) -> ChatRowContent {
            ChatRowContent(chat: chat, isActive: false, displayedTurnSummary: summary, modelName: nil, isStale: isStale)
        }
        for isStale in [false, true] {
            #expect(row(waiting, isStale: isStale).status == .requiresAction)
            #expect(row(waiting, isStale: isStale).subtitle == row(plain, isStale: isStale).subtitle)
        }
    }

    @Test("A stale error chat keeps its message")
    func staleErrorChat() {
        let chat = makeChat(id: "c1", status: "error", updatedAt: updated, extra: [
            "last_error": ["message": "Workspace startup failed", "retryable": false],
        ])
        let row = ChatRowContent(
            chat: chat, isActive: false, displayedTurnSummary: nil, modelName: "Sonnet", isStale: true
        )
        #expect(row.status == .error)
        #expect(row.subtitle == "Workspace startup failed")
        #expect(row.subtitleIsError)
    }

    @Test("Missing text wins over an error and over was working")
    func missingTextWins() {
        let errorChat = makeChat(id: "c1", status: "error", updatedAt: updated, extra: [
            "last_error": ["message": "Workspace startup failed", "retryable": false],
        ])
        let errorRow = ChatRowContent(
            chat: errorChat, isActive: false, displayedTurnSummary: nil, modelName: "Sonnet",
            missingText: "Not saved on this phone"
        )
        #expect(errorRow.subtitle == "Not saved on this phone")
        #expect(!errorRow.subtitleIsError)

        let runningChat = makeChat(id: "c2", status: "running", updatedAt: updated)
        let runningRow = ChatRowContent(
            chat: runningChat, isActive: false, displayedTurnSummary: nil, modelName: "Sonnet",
            isStale: true, missingText: "Not saved on this phone"
        )
        #expect(runningRow.subtitle == "Not saved on this phone")
        #expect(!runningRow.subtitleIsError)
    }

    @Test("Without the new parameters a running chat stays running")
    func runningChatStaysRunningByDefault() {
        let chat = makeChat(id: "c1", status: "running", updatedAt: updated)
        let row = ChatRowContent(chat: chat, isActive: false, displayedTurnSummary: nil, modelName: "Sonnet")
        #expect(row.status == .running)
    }
}

