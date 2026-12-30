import CoderModels
import CoderTestSupport
import Foundation
@testable import CoderModels
@testable import QueryCache
import Testing

@Suite("mergeWatchedChatSummary (queries/chats.ts:774-938)")
struct MergeWatchedChatTests {
    let t0 = Timestamp(rfc3339: "2026-01-01T00:00:00.000000000Z")!
    let t1 = Timestamp(rfc3339: "2026-01-01T00:00:00.000000001Z")!

    /// A cached row: running, unread-free, queued, never titled by an event.
    func cached(_ overrides: (inout Chat) -> Void = { _ in }) throws -> Chat {
        try Fixture.chat { chat in
            chat.status = .running
            chat.hasUnread = false
            chat.queuedForCapacity = true
            chat.title = "cached title"
            chat.titleSource = .fallback
            chat.titleUpdatedAt = t0
            chat.updatedAt = t0
            overrides(&chat)
        }
    }

    func watched(_ overrides: (inout Chat) -> Void = { _ in }) throws -> Chat {
        try Fixture.chat(overrides)
    }

    // MARK: status_change

    @Test("A fresh status_change adopts the status, updated_at and has_unread")
    func freshStatusChange() throws {
        let cachedChat = try cached()
        let watchedChat = try watched {
            $0.status = .waiting
            $0.updatedAt = t1
        }
        let next = mergeWatchedChatSummary(
            cached: cachedChat,
            watched: watchedChat,
            options: ChatWatchMergeOptions(eventKind: .statusChange)
        )
        #expect(next.status == .waiting)
        #expect(next.updatedAt == t1)
        #expect(next.hasUnread)
        #expect(next.queuedForCapacity == false)
    }

    @Test("A fresh record takes fork activity")
    func forkActivity() throws {
        let cachedChat = try cached { $0.forkActivity = Chat.ForkChatActivity(waitsForAnswer: false) }
        let watchedChat = try watched {
            $0.forkActivity = Chat.ForkChatActivity(waitsForAnswer: true)
            $0.updatedAt = t1
        }
        let next = mergeWatchedChatSummary(
            cached: cachedChat,
            watched: watchedChat,
            options: ChatWatchMergeOptions(eventKind: .statusChange)
        )
        #expect(next.forkActivity?.waitsForAnswer == true)
    }

    @Test("A watch event without fork activity keeps the cached value")
    func forkActivityAbsentKeepsCachedValue() throws {
        let cachedChat = try cached { $0.forkActivity = Chat.ForkChatActivity(waitsForAnswer: true) }
        let watchedChat = try watched {
            $0.forkActivity = nil
            $0.updatedAt = t1
        }
        let next = mergeWatchedChatSummary(
            cached: cachedChat,
            watched: watchedChat,
            options: ChatWatchMergeOptions(eventKind: .statusChange)
        )
        #expect(next.forkActivity?.waitsForAnswer == true)
    }

    @Test("A status_change for the active chat keeps has_unread false")
    func activeChatStaysRead() throws {
        let cachedChat = try cached()
        let watchedChat = try watched {
            $0.status = .waiting
            $0.updatedAt = t1
        }
        let next = mergeWatchedChatSummary(
            cached: cachedChat,
            watched: watchedChat,
            options: ChatWatchMergeOptions(eventKind: .statusChange, activeChatID: watchedChat.id)
        )
        #expect(next.status == .waiting)
        #expect(!next.hasUnread)
    }

    @Test("A status_change older by one nanosecond changes nothing")
    func staleStatusChange() throws {
        let cachedChat = try cached()
        let watchedChat = try watched {
            $0.status = .paused
            $0.updatedAt = Timestamp(rfc3339: "2025-12-31T23:59:59.999999999Z")!
        }
        let next = mergeWatchedChatSummary(
            cached: cachedChat,
            watched: watchedChat,
            options: ChatWatchMergeOptions(eventKind: .statusChange)
        )
        #expect(next == cachedChat)
    }

    @Test("queued_for_capacity clears on a status_change away from running")
    func queuedForCapacity() throws {
        let running = try cached()
        let toRunning = try watched { $0.status = .running }
        let kept = mergeWatchedChatSummary(
            cached: running,
            watched: toRunning,
            options: ChatWatchMergeOptions(eventKind: .statusChange)
        )
        #expect(kept.queuedForCapacity == true)

        let toWaiting = try watched { $0.status = .waiting }
        let cleared = mergeWatchedChatSummary(
            cached: running,
            watched: toWaiting,
            options: ChatWatchMergeOptions(eventKind: .statusChange)
        )
        #expect(cleared.queuedForCapacity == false)
    }

    // MARK: title_change

    @Test("title_change applies title fields by title_updated_at and never the status")
    func titleChange() throws {
        let cachedChat = try cached()
        let watchedChat = try watched {
            $0.title = "new title"
            $0.titleSource = .user
            $0.titleUpdatedAt = t1
            $0.status = .paused
            $0.updatedAt = t1
        }
        let next = mergeWatchedChatSummary(
            cached: cachedChat,
            watched: watchedChat,
            options: ChatWatchMergeOptions(eventKind: .titleChange)
        )
        #expect(next.title == "new title")
        #expect(next.titleSource == .user)
        #expect(next.titleUpdatedAt == t1)
        #expect(next.status == .running)
        #expect(next.updatedAt == t0)
        #expect(!next.hasUnread)
        #expect(next.lastModelConfigID == cachedChat.lastModelConfigID)
    }

    @Test("An older title_change changes nothing")
    func staleTitleChange() throws {
        let cachedChat = try cached { $0.titleUpdatedAt = t1 }
        let watchedChat = try watched {
            $0.title = "new title"
            $0.titleUpdatedAt = t0
        }
        let next = mergeWatchedChatSummary(
            cached: cachedChat,
            watched: watchedChat,
            options: ChatWatchMergeOptions(eventKind: .titleChange)
        )
        #expect(next == cachedChat)
    }

    // MARK: summaries

    @Test("summary_change takes only last_turn_summary and chat_summary_change only summary")
    func summaries() throws {
        let cachedChat = try cached {
            $0.lastTurnSummary = "cached turn"
            $0.summary = "cached summary"
        }
        let watchedChat = try watched {
            $0.lastTurnSummary = "event turn"
            $0.summary = "event summary"
            $0.updatedAt = Timestamp(rfc3339: "2025-12-31T23:59:59.999999999Z")!
        }
        let turn = mergeWatchedChatSummary(
            cached: cachedChat,
            watched: watchedChat,
            options: ChatWatchMergeOptions(eventKind: .summaryChange)
        )
        #expect(turn.lastTurnSummary == "event turn")
        #expect(turn.summary == "cached summary")
        #expect(turn.updatedAt == t0)

        let whole = mergeWatchedChatSummary(
            cached: cachedChat,
            watched: watchedChat,
            options: ChatWatchMergeOptions(eventKind: .chatSummaryChange)
        )
        #expect(whole.summary == "event summary")
        #expect(whole.lastTurnSummary == "cached turn")
    }

    // MARK: build and agent ids

    @Test("build_id is adopted only when agent_id matches; agent_id never is")
    func buildAndAgentIDs() throws {
        let cachedChat = try cached {
            $0.agentID = "agent-1"
            $0.buildID = "build-old"
        }
        let matching = try watched {
            $0.agentID = "agent-1"
            $0.buildID = "build-new"
        }
        let adopted = mergeWatchedChatSummary(
            cached: cachedChat,
            watched: matching,
            options: ChatWatchMergeOptions(eventKind: .summaryChange)
        )
        #expect(adopted.buildID == "build-new")
        #expect(adopted.agentID == "agent-1")

        let mismatched = try watched {
            $0.agentID = "agent-2"
            $0.buildID = "build-new"
        }
        let kept = mergeWatchedChatSummary(
            cached: cachedChat,
            watched: mismatched,
            options: ChatWatchMergeOptions(eventKind: .summaryChange)
        )
        #expect(kept.buildID == "build-old")
        #expect(kept.agentID == "agent-1")
    }

    // MARK: diff statuses

    /// A non-tombstone row for `branch` of the one tracked remote.
    func row(_ branch: String, url: String) throws -> ChatDiffStatus {
        try Fixture.diffStatus("""
        {"chat_id":"chat-1","remote_origin":"https://example.com/repo.git","git_branch":"\(branch)",\
        "url":"\(url)","pull_request_title":"PR for \(branch)","pull_request_draft":false,\
        "changes_requested":false,"additions":1,"deletions":2,"changed_files":3,"pr_number":7}
        """)
    }

    func tombstone() throws -> ChatDiffStatus {
        try Fixture.diffStatus("""
        {"chat_id":"chat-1","pull_request_title":"","pull_request_draft":false,\
        "changes_requested":false,"additions":0,"deletions":0,"changed_files":0}
        """)
    }

    func ref(_ branch: String) -> DiffStatusRef {
        DiffStatusRef(remoteOrigin: "https://example.com/repo.git", gitBranch: branch)
    }

    @Test("A changed diff status row replaces its ref key in place")
    func diffRowReplaced() throws {
        let main = try row("main", url: "https://example.com/pull/1")
        let fix = try row("jordan/fix", url: "https://example.com/pull/2")
        let cachedChat = try cached {
            $0.diffStatuses = [main, fix]
            $0.diffStatus = main
        }
        let newFix = try row("jordan/fix", url: "https://example.com/pull/3")
        let watchedChat = try watched { $0.diffStatus = newFix }
        let next = mergeWatchedChatSummary(
            cached: cachedChat,
            watched: watchedChat,
            options: ChatWatchMergeOptions(
                eventKind: .diffStatusChange,
                changedDiffStatus: ChangedDiffStatus(ref: ref("jordan/fix"), status: newFix)
            )
        )
        let statuses = try #require(next.diffStatuses)
        #expect(statuses.map(\.gitBranch) == ["main", "jordan/fix"])
        #expect(statuses[1].url == "https://example.com/pull/3")
        #expect(next.diffStatus == statuses[1])
    }

    @Test("A tombstone removes the ref named by changed_diff_status")
    func tombstoneRemovesRef() throws {
        let main = try row("main", url: "https://example.com/pull/1")
        let fix = try row("jordan/fix", url: "https://example.com/pull/2")
        let cachedChat = try cached {
            $0.diffStatuses = [main, fix]
            $0.diffStatus = main
        }
        let watchedChat = try watched { $0.diffStatus = main }
        let next = mergeWatchedChatSummary(
            cached: cachedChat,
            watched: watchedChat,
            options: ChatWatchMergeOptions(
                eventKind: .diffStatusChange,
                changedDiffStatus: ChangedDiffStatus(ref: ref("jordan/fix"), status: try tombstone())
            )
        )
        #expect(next.diffStatuses == [main])
        #expect(next.diffStatus == main)
    }

    @Test("Removing the last diff status row clears both fields")
    func lastRowRemoved() throws {
        let fix = try row("jordan/fix", url: "https://example.com/pull/2")
        let cachedChat = try cached {
            $0.diffStatuses = [fix]
            $0.diffStatus = fix
        }
        let watchedChat = try watched { $0.diffStatus = fix }
        let next = mergeWatchedChatSummary(
            cached: cachedChat,
            watched: watchedChat,
            options: ChatWatchMergeOptions(
                eventKind: .diffStatusChange,
                changedDiffStatus: ChangedDiffStatus(ref: ref("jordan/fix"), status: try tombstone())
            )
        )
        #expect(next.diffStatuses == nil)
        #expect(next.diffStatus == nil)
    }

    @Test("diff_status follows the watched primary ref")
    func primaryRefFollowed() throws {
        let fix = try row("jordan/fix", url: "https://example.com/pull/2")
        let cachedChat = try cached {
            $0.diffStatuses = [fix]
            $0.diffStatus = fix
        }
        let main = try row("main", url: "https://example.com/pull/1")
        let watchedChat = try watched { $0.diffStatus = main }
        let next = mergeWatchedChatSummary(
            cached: cachedChat,
            watched: watchedChat,
            options: ChatWatchMergeOptions(
                eventKind: .diffStatusChange,
                changedDiffStatus: ChangedDiffStatus(ref: ref("main"), status: main)
            )
        )
        #expect(next.diffStatuses?.map(\.gitBranch) == ["jordan/fix", "main"])
        #expect(next.diffStatus == main)
    }

    // MARK: project_id

    @Test("project_change takes project_id, even to clear it; other kinds never do")
    func projectID() throws {
        let cachedChat = try cached { $0.projectID = "project-1" }
        let moved = try watched {
            $0.projectID = "project-2"
            $0.updatedAt = Timestamp(rfc3339: "2025-12-31T23:59:59.999999999Z")! // older
        }
        let adopted = mergeWatchedChatSummary(
            cached: cachedChat,
            watched: moved,
            options: ChatWatchMergeOptions(eventKind: .projectChange)
        )
        #expect(adopted.projectID == "project-2")
        #expect(adopted.updatedAt == t0)

        let cleared = try watched { $0.projectID = nil }
        let withoutProject = mergeWatchedChatSummary(
            cached: cachedChat,
            watched: cleared,
            options: ChatWatchMergeOptions(eventKind: .projectChange)
        )
        #expect(withoutProject.projectID == nil)

        let carryingProject = try watched {
            $0.projectID = "project-2"
            $0.updatedAt = t1
        }
        for kind in [ChatWatchEventKind.statusChange, .summaryChange, .titleChange, .chatSummaryChange] {
            let next = mergeWatchedChatSummary(
                cached: cachedChat,
                watched: carryingProject,
                options: ChatWatchMergeOptions(eventKind: kind)
            )
            #expect(next.projectID == "project-1")
        }
    }
}