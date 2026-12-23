package com.coder.agents.ui

import com.coder.agents.R
import com.coder.agents.chats.ChatDiff
import com.coder.agents.chats.ChatStatus
import com.coder.agents.chats.ChatSummary
import com.coder.agents.chats.DiffRef
import com.coder.agents.conversation.BoundAgent
import com.coder.agents.conversation.BoundWorkspace
import com.coder.agents.git.LocalRepository
import com.coder.agents.git.WorkingTree
import com.coder.agents.workspaces.BuildStatus
import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ChatOverviewTest {
    private val now = Instant.parse("2026-02-03T10:00:00Z")
    private val chat = ChatSummary("id", "Chat", ChatStatus.Waiting, Instant.EPOCH)
    private val pr = ChatDiff(DiffRef("https://github.com/coder/coder.git", "dev"), "open", null, 0, 0, number = 1)

    private fun branches(vararg diffs: ChatDiff, primary: ChatDiff? = null) =
        ChatOverview(chat.copy(diffs = diffs.toList(), primary = primary), WorkingTree())

    @Test fun `repositories are sorted by path`() {
        val repos = listOf("/work/site", "/work/api").map { LocalRepository(it, "main", null, "") }
        assertEquals(listOf("api", "site"), ChatOverview(chat, WorkingTree(repos.associateBy { it.root })).repositories.map { it.name })
    }

    @Test fun `approved comes first, then requested changes, then the newest`() {
        val rows = branches(
            pr.copy(number = 1, approved = true), pr.copy(number = 2, state = "stale"), pr.copy(number = 3, state = "closed"),
            pr.copy(number = 4, changesRequested = true), pr.copy(number = 5, draft = true), pr.copy(number = 6, state = "merged"),
            pr.copy(number = 7),
        ).branches
        assertEquals(listOf(
            OverviewBranchState.Approved, OverviewBranchState.Changes, OverviewBranchState.Review, OverviewBranchState.Merged,
            OverviewBranchState.Draft, OverviewBranchState.Closed, OverviewBranchState.Unknown,
        ), rows.map { it.state })
    }

    @Test fun `the chat's own branch leads its priority`() {
        val own = pr.copy(ref = DiffRef("o", "own"), number = 1)
        val rows = branches(own, pr.copy(number = 2), pr.copy(number = 3, approved = true), primary = own).branches
        assertEquals(listOf("3", "1", "2"), rows.map { it.number })
    }

    @Test fun `a branch without a pull request falls back to its head branch`() {
        val branch = ChatDiff(DiffRef("", ""), "", null, 0, 0)
        val rows = branches(branch.copy(ref = DiffRef("o", "main")), branch.copy(headBranch = "legacy"), branch).branches
        assertEquals(listOf(null, "legacy", "main"), rows.map { it.name })
        assertEquals(listOf(OverviewBranchState.Detached, OverviewBranchState.NoPr, OverviewBranchState.NoPr), rows.map { it.state })
        assertEquals(listOf(false, false, true), rows.map { it.selectable })
        // Without a remote, only the chat's own branch has a Git view.
        assertTrue(branches(branch, primary = branch).branches.single().selectable)
    }

    @Test fun `repositories come from the origin or the pull request`() {
        val scp = pr.copy(ref = DiffRef("git@github.com:coder/coder.git", "dev"))
        val link = pr.copy(ref = DiffRef("", ""), url = "https://github.com/coder/vscode-coder/pull/9/files", number = 9)
        val overview = branches(scp, link)
        assertEquals(listOf(OverviewRepo("github.com", "coder/vscode-coder"), OverviewRepo("github.com", "coder/coder")),
            overview.branches.map { it.repo })
        assertTrue(overview.namesRepos)
        assertEquals(2, overview.repoCount)
        assertEquals("coder/coder", overview.label(OverviewRepo("github.com", "coder/coder")))
        assertFalse(branches(scp).namesRepos)
    }

    @Test fun `the same path on two hosts names the host`() {
        val overview = branches(pr, pr.copy(ref = DiffRef("https://git.example.com:8443/coder/coder", "dev")))
        assertEquals(listOf("git.example.com:8443/coder/coder", "github.com/coder/coder"),
            overview.branches.map { overview.label(requireNotNull(it.repo)) })
    }

    @Test fun `subagents that need the user come first and idle ones last`() {
        val children = listOf(ChatStatus.Waiting, ChatStatus.Running, ChatStatus.Error, ChatStatus.Waiting,
            ChatStatus.RequiresAction, ChatStatus.Running, ChatStatus.Paused)
            .mapIndexed { index, status -> ChatSummary("$index", "Child", status, Instant.EPOCH) }
        val overview = ChatOverview(chat.copy(children = children), WorkingTree(), mapOf("0" to ChatStatus.Running))
        assertEquals(listOf("2", "4", "0", "1", "5"), overview.subagents.map { it.id })
        assertEquals(ChatStatus.Running, overview.subagents[2].status)
        assertEquals(7, overview.subagentCount)
        assertEquals(6, overview.activeSubagents)
    }

    private val running = BoundWorkspace("ws", status = BuildStatus.Running)
    private val agent = BoundAgent("a", "main", true, false, status = "connected", lifecycle = "ready")
    private fun status(workspace: BoundWorkspace, agent: BoundAgent? = this.agent) = overviewStatus(workspace, agent, now)

    @Test fun `the workspace row shows the build status`() {
        assertEquals(OverviewStatus(R.string.conversation_running), status(running))
        assertEquals(OverviewStatus(R.string.workspace_status_stopped), status(running.copy(status = BuildStatus.Stopped)))
        assertEquals(OverviewStatus(R.string.workspace_status_failed, warning = true), status(running.copy(status = BuildStatus.Failed)))
        assertEquals(OverviewStatus(R.string.overview_loading), status(running.copy(status = null)))
        val pending = running.copy(status = BuildStatus.Pending, queuePosition = 2, queueSize = 5)
        assertEquals(OverviewStatus(R.string.overview_queue, "2"), status(pending))
        assertEquals(OverviewStatus(R.string.workspace_status_pending), status(pending.copy(queueSize = 0)))
    }

    @Test fun `a running workspace warns about its agents`() {
        assertEquals(OverviewStatus(R.string.overview_startup_failed, warning = true), status(running, agent.copy(lifecycle = "start_error")))
        val unhealthy = running.copy(healthy = false, failingAgents = listOf("a"), agents = mapOf("a" to agent))
        assertEquals(OverviewStatus(R.string.ws_unhealthy, warning = true), status(unhealthy))
        assertEquals(OverviewStatus(R.string.overview_preparing),
            status(unhealthy.copy(agents = mapOf("a" to agent.copy(status = "connecting")))))
        assertEquals(OverviewStatus(R.string.overview_preparing), status(running, agent.copy(lifecycle = "starting")))
    }

    @Test fun `a running workspace warns before it stops`() {
        fun stops(seconds: Long, max: Long? = null) =
            status(running.copy(deadline = now.plusSeconds(seconds), maxDeadline = max?.let(now::plusSeconds)))
        assertEquals(OverviewStatus(R.string.workspace_status_stopping), stops(0))
        assertEquals(OverviewStatus(R.string.overview_stops_in, "1m", warning = true), stops(1))
        assertEquals(OverviewStatus(R.string.overview_stops_in, "50m", warning = true), stops(2_941))
        assertEquals(OverviewStatus(R.string.overview_stops_in, "1h 5m", warning = true), stops(3_900, max = 7_000))
        assertEquals(OverviewStatus(R.string.overview_stops_in, "1h", warning = true), stops(3_600, max = 7_000))
        assertEquals(OverviewStatus(R.string.conversation_running), stops(3_600, max = 7_200))
    }
}
