package com.coder.agents.ui

import com.coder.agents.chats.ChatDiff
import com.coder.agents.chats.ChatSummary
import com.coder.agents.chats.DiffRef
import com.coder.agents.conversation.BoundAgent
import com.coder.agents.conversation.humanDurationShort
import com.coder.agents.conversation.BoundWorkspace
import com.coder.agents.git.LocalRepository
import com.coder.agents.git.WorkingTree
import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ChatOverviewTest {
    private val patch = """
        diff --git a/app/main.go b/app/main.go
        --- a/app/main.go
        +++ b/app/main.go
        @@ -1,3 +1,4 @@
         context
        +added
        -removed
        diff --git a/readme.md b/readme.md
        --- a/readme.md
        +++ b/readme.md
        @@ -1,2 +1,2 @@
        -old text
        +new text
    """.trimIndent()
    private val repo = LocalRepository("/work/api", " dev ", "https://github.com/coder/coder.git", patch)
    private val clean = LocalRepository("/work/site", "", null, "")
    private val working = WorkingTree(mapOf(repo.root to repo, clean.root to clean))
    private val chat = ChatSummary("id", "Chat", "waiting", Instant.EPOCH)

    private fun diff(
        origin: String = "",
        branch: String = "",
        state: String = "",
        url: String? = null,
        number: Int? = null,
        title: String? = null,
        draft: Boolean = false,
        changesRequested: Boolean = false,
        approved: Boolean? = null,
        headBranch: String? = null,
    ) = ChatDiff(DiffRef(origin, branch), state, url, 0, 0, number, title, headBranch = headBranch,
        draft = draft, changesRequested = changesRequested, approved = approved)

    @Test fun `repositories are sorted with trimmed branches and counted diffs`() {
        val overview = ChatOverview(chat, working)
        assertEquals(listOf("/work/api", "/work/site"), overview.repos.map { it.root })
        assertEquals(listOf("api", "site"), overview.repos.map { it.name })
        assertEquals("dev", overview.repos[0].branch)
        assertEquals("", overview.repos[1].branch)

        assertEquals(2, overview.repos[0].stats.additions)
        assertEquals(2, overview.repos[0].stats.deletions)
        assertTrue(overview.repos[0].stats.hasChanges)
        assertFalse(overview.repos[1].stats.hasChanges)
    }

    @Test fun `pull request rows read their state and title`() {
        val pr = diff(origin = "https://github.com/coder/coder.git", branch = "dev", state = "open",
            url = "https://github.com/coder/coder/pull/18411", number = 18411, title = "  Fix the race  ")
        val merged = pr.copy(state = "merged", number = 18402)
        val draftPr = pr.copy(state = "open", draft = true, number = 3)
        val closed = pr.copy(state = "closed", number = 4)
        val changes = pr.copy(state = "open", changesRequested = true, number = 5)
        val approved = pr.copy(state = "open", approved = true, number = 6)
        val stale = pr.copy(state = "stale", number = 7)
        val overview = ChatOverview(
            chat.copy(diffs = listOf(approved, stale, closed, changes, draftPr, merged, pr)),
            WorkingTree(),
        )
        assertEquals(
            listOf(
                OverviewBranchState.Approved, OverviewBranchState.Changes, OverviewBranchState.Review,
                OverviewBranchState.Merged, OverviewBranchState.Draft, OverviewBranchState.Closed,
                OverviewBranchState.Unknown,
            ),
            overview.branches.rows.map { it.state },
        )
        val review = overview.branches.rows.first { it.state == OverviewBranchState.Review }
        assertEquals("18411", review.number)
        assertEquals("Fix the race", review.title)
        assertTrue(overview.branches.rows.all { it.isSelectable })
    }

    @Test fun `pull request rows carry the diff line counts`() {
        val row = ChatOverview(chat.copy(diffs = listOf(diff(state = "open", number = 1).copy(additions = 42, deletions = 7))),
            WorkingTree()).branches.rows.single()
        assertEquals(42, row.additions)
        assertEquals(7, row.deletions)
    }

    @Test fun `branch rows without a pull request use the branch or head branch`() {
        val named = diff(origin = "origin", branch = "main")
        val headOnly = diff(headBranch = "legacy")
        val detached = diff(origin = "origin")
        val keyless = diff()
        val overview = ChatOverview(chat.copy(diffs = listOf(named, headOnly, detached, keyless)), WorkingTree())
        // Newest first, so the keyless and detached rows lead the list.
        assertEquals(
            listOf(OverviewBranchState.Detached, OverviewBranchState.Detached, OverviewBranchState.NoPR, OverviewBranchState.NoPR),
            overview.branches.rows.map { it.state },
        )
        assertEquals(listOf(null, null, "legacy", "main"), overview.branches.rows.map { it.branch })
        assertEquals(listOf(false, true, false, true), overview.branches.rows.map { it.isSelectable })
    }

    @Test fun `rows order newest first, by priority, with the primary first`() {
        val primary = diff(origin = "o", branch = "main", state = "open", number = 1)
        val approved = primary.copy(number = 2, approved = true)
        val changes = primary.copy(number = 3, changesRequested = true)
        val plain = diff(origin = "o", branch = "dev")
        val overview = ChatOverview(chat.copy(diffs = listOf(primary, approved, changes, plain), primary = primary),
            WorkingTree())
        // Newest (last) first; approved and changes requested before the
        // rest; the primary open row precedes the equal priority plain row.
        assertEquals(listOf("2", "3", "1", null), overview.branches.rows.map { it.number })
    }

    @Test fun `repositories come from the origin or the pull request url`() {
        val originRow = diff(origin = "git@github.com:coder/coder.git", branch = "dev")
        val urlRow = diff(url = "https://github.com/coder/terraform-provider-coder/pull/100", number = 100)
        val bare = diff()
        val overview = ChatOverview(chat.copy(diffs = listOf(originRow, urlRow, bare)), WorkingTree())
        // Newest first: the bare, url and origin rows, in that order.
        val repos = overview.branches.rows.map { it.repo }
        assertNull(repos[0])
        assertEquals(OverviewRepoRef("github.com", "coder/terraform-provider-coder"), repos[1])
        assertEquals(OverviewRepoRef("github.com", "coder/coder"), repos[2])
        assertEquals(2, overview.branches.repoCount())
        assertEquals("coder/coder", overview.branches.repoLabel(repos[2]))
        assertNull(overview.branches.repoLabel(null))

        // The same path on two hosts repeats the host in the label.
        val fork = diff(url = "https://git.example.com/coder/coder/pull/9", number = 9)
        val forked = ChatOverview(chat.copy(diffs = listOf(originRow.copy(state = "open", number = 1), fork)), WorkingTree())
        assertEquals(
            listOf("git.example.com/coder/coder", "github.com/coder/coder"),
            forked.branches.rows.map { forked.branches.repoLabel(it.repo) },
        )
        assertTrue(forked.branches.showRepoNames)
        assertFalse(overview.branches.showRepoNames)
    }

    @Test fun `branch and summary counts follow the rows`() {
        fun summary(rows: List<ChatDiff>) = ChatOverview(chat.copy(diffs = rows), WorkingTree()).branchesSummary()
        val pr = diff(state = "open", number = 1)
        assertEquals(OverviewBranchSummary.Approved(2),
            summary(listOf(pr.copy(approved = true, number = 2), pr.copy(approved = true, number = 3))))
        assertEquals(OverviewBranchSummary.Review(2), summary(listOf(pr, pr.copy(changesRequested = true, number = 2))))
        assertEquals(OverviewBranchSummary.Draft, summary(listOf(pr.copy(draft = true))))
        assertEquals(OverviewBranchSummary.Drafts(2), summary(listOf(pr.copy(draft = true), pr.copy(draft = true, number = 2))))
        assertEquals(OverviewBranchSummary.Unknown, summary(listOf(pr.copy(state = "stale"))))
        assertEquals(OverviewBranchSummary.None, summary(listOf(diff(origin = "o", branch = "dev"))))
        assertEquals(OverviewBranchSummary.None, summary(emptyList()))
    }

    @Test fun `subagents run urgent, then active, then idle, five at most`() {
        fun child(id: String, status: String) = ChatSummary(id, "Child $id", status, Instant.EPOCH)
        val children = listOf(
            child("a", "waiting"), child("b", "running"), child("c", "error"),
            child("d", "waiting"), child("e", "requires_action"), child("f", "running"),
            child("g", "paused"), child("h", "waiting"),
        )
        val overview = ChatOverview(chat.copy(children = children), WorkingTree(),
            statusOverrides = mapOf("b" to "interrupting"))
        assertEquals(listOf("c", "e", "b", "f", "g"), overview.visibleSubagents.map { it.id })
        assertEquals(2, overview.visibleSubagents.count { it.needsUser })
        assertEquals(listOf("a", "d", "h"), overview.subagents.filter { it.isIdle }.map { it.id })
        assertEquals(5, overview.subagentsNonIdle())
        // A live status replaces the child's own status.
        val overridden = ChatOverview(chat.copy(children = listOf(child("a", "waiting"))), WorkingTree(),
            statusOverrides = mapOf("a" to "running"))
        assertEquals("running", overridden.visibleSubagents.single().status)
        // An all idle chat still counts every subagent.
        assertEquals(0, ChatOverview(chat.copy(children = listOf(child("a", "waiting"))), WorkingTree()).subagentsNonIdle())
    }

    @Test fun `the list window shows three rows with a toggle for the hidden ones`() {
        val items = listOf(1, 2, 3, 4, 5)
        val collapsed = OverviewList(items, isExpanded = false)
        assertEquals(listOf(1, 2, 3), collapsed.rows)
        assertTrue(collapsed.toggle)
        assertEquals(2, collapsed.hidden)
        assertFalse(collapsed.expanded)
        val expanded = OverviewList(items, isExpanded = true)
        assertEquals(items, expanded.rows)
        assertTrue(expanded.toggle)
        val fitting = OverviewList(listOf(1, 2), isExpanded = false)
        assertFalse(fitting.toggle)
        assertEquals(0, fitting.hidden)
    }

    private fun workspace(
        status: String?,
        agents: Map<String, BoundAgent> = emptyMap(),
        healthy: Boolean = true,
        failingAgents: List<String> = emptyList(),
        deadline: Instant? = null,
        maxDeadline: Instant? = null,
        queuePosition: Int? = null,
        queueSize: Int? = null,
    ) = BoundWorkspace("ws", status = status, agents = agents, healthy = healthy,
        failingAgents = failingAgents, deadline = deadline, maxDeadline = maxDeadline,
        queuePosition = queuePosition, queueSize = queueSize)

    private val now = Instant.parse("2026-02-03T10:00:00Z")

    @Test fun `the workspace row mirrors the build statuses`() {
        fun text(status: String?) = overviewWorkspaceStatus(workspace(status), null, now)
        assertEquals(OverviewStatusKind.Success to OverviewStatusText.Running, text("running").let { it.kind to it.text })
        assertEquals(OverviewStatusKind.Active to OverviewStatusText.Starting, text("starting").let { it.kind to it.text })
        assertEquals(OverviewStatusKind.Inactive to OverviewStatusText.Stopping, text("stopping").let { it.kind to it.text })
        assertEquals(OverviewStatusText.Stopped, text("stopped").text)
        assertEquals(OverviewStatusKind.Danger to OverviewStatusText.Deleting, text("deleting").let { it.kind to it.text })
        assertEquals(OverviewStatusText.Deleted, text("deleted").text)
        assertEquals(OverviewStatusText.Canceling, text("canceling").text)
        assertEquals(OverviewStatusText.Canceled, text("canceled").text)
        assertEquals(OverviewStatusKind.Error to OverviewStatusText.Failed, text("failed").let { it.kind to it.text })
        assertEquals(OverviewStatusKind.Active to OverviewStatusText.Pending,
            overviewWorkspaceStatus(workspace("pending", queueSize = 0), null, now).let { it.kind to it.text })
        assertEquals(OverviewStatusKind.Active to OverviewStatusText.Queue,
            overviewWorkspaceStatus(workspace("pending", queuePosition = 2, queueSize = 5), null, now).let { it.kind to it.text })
        assertEquals("2", overviewWorkspaceStatus(workspace("pending", queuePosition = 2, queueSize = 5), null, now).arg)
        assertEquals(OverviewStatusKind.Active to OverviewStatusText.Loading, text("weird").let { it.kind to it.text })
        assertEquals(OverviewStatusKind.Active to OverviewStatusText.Loading, text(null).let { it.kind to it.text })
    }

    @Test fun `a running workspace fails, waits or prepares like the web pill`() {
        val connecting = BoundAgent("a", "agent", false, false, status = "connecting")
        val connected = BoundAgent("a", "agent", true, false, status = "connected")
        fun status(ws: BoundWorkspace, agent: BoundAgent? = null) =
            overviewWorkspaceStatus(ws, agent, now)

        assertEquals(OverviewStatusKind.Warning to OverviewStatusText.StartupFailed,
            status(workspace("running"), BoundAgent("a", "agent", false, false, lifecycle = "start_error"))
                .let { it.kind to it.text })
        assertEquals(OverviewStatusKind.Warning to OverviewStatusText.Unhealthy,
            status(workspace("running", healthy = false, failingAgents = listOf("a"), agents = mapOf("a" to connected)))
                .let { it.kind to it.text })
        // Every failing agent still connecting reads as preparing.
        assertEquals(OverviewStatusText.Preparing,
            status(workspace("running", healthy = false, failingAgents = listOf("a"), agents = mapOf("a" to connecting))).text)
        assertEquals(OverviewStatusText.Preparing,
            status(workspace("running"), BoundAgent("a", "agent", false, false, lifecycle = "starting")).text)
        assertEquals(OverviewStatusText.Running, status(workspace("running"), connected).text)
    }

    @Test fun `deadlines stop or warn before they pass`() {
        val agent = BoundAgent("a", "agent", true, false, status = "connected")
        fun status(ws: BoundWorkspace) = overviewWorkspaceStatus(ws, agent, now)

        val passed = workspace("running", deadline = now.minusSeconds(1))
        assertEquals(OverviewStatusKind.Active to OverviewStatusText.Stopping, status(passed).let { it.kind to it.text })

        val soon = workspace("running", deadline = now.plusSeconds(3000))
        assertEquals(OverviewStatusKind.Warning to OverviewStatusText.StopsIn, status(soon).let { it.kind to it.text })
        assertEquals("50m", status(soon).arg)

        val maxNear = workspace("running", deadline = now.plusSeconds(90000), maxDeadline = now.plusSeconds(7000))
        assertEquals(OverviewStatusText.StopsIn, status(maxNear).text)
        assertEquals("25h", status(maxNear).arg)

        val far = workspace("running", deadline = now.plusSeconds(90000), maxDeadline = now.plusSeconds(80000))
        assertEquals(OverviewStatusText.Running, status(far).text)
    }

    @Test fun `durations read like humanDurationShort`() {
        assertEquals("45s", humanDurationShort(45))
        assertEquals("1m 5s", humanDurationShort(65))
        assertEquals("2h 7m", humanDurationShort(7600))
        assertEquals("1h", humanDurationShort(3600))
        assertEquals("0s", humanDurationShort(0))
    }
}
