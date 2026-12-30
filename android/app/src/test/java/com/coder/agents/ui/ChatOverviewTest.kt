package com.coder.agents.ui

import com.coder.agents.R
import com.coder.agents.automations.Automation
import com.coder.agents.automations.AutomationKind
import com.coder.agents.chats.ChatDiff
import com.coder.agents.chats.ChatStatus
import com.coder.agents.chats.ChatSummary
import com.coder.agents.chats.DiffRef
import com.coder.agents.chats.toDiff
import com.coder.agents.conversation.AddedFile
import com.coder.agents.conversation.BoundAgent
import com.coder.agents.conversation.BoundWorkspace
import com.coder.agents.conversation.ChatAttachment
import com.coder.agents.conversation.OverviewSection
import com.coder.agents.git.LocalRepository
import com.coder.agents.git.WorkingTree
import com.coder.agents.workspaces.BuildStatus
import java.time.Instant
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ChatOverviewTest {
    private val contract = JSONObject(javaClass.getResourceAsStream("/contracts/overview-current-work.json")!!.reader().readText())
    private fun cases(key: String) = contract.getJSONArray(key).let { rows -> List(rows.length()) { rows.getJSONObject(it) } }

    private val now = Instant.parse("2026-02-03T10:00:00Z")
    private val chat = ChatSummary("id", "Chat", ChatStatus.Waiting, Instant.EPOCH)
    private val pr = ChatDiff(DiffRef("https://github.com/coder/coder.git", "dev"), "open", null, 0, 0, number = 1)

    private fun branches(vararg diffs: ChatDiff, primary: ChatDiff? = null) =
        ChatOverview(chat.copy(diffs = diffs.toList(), primary = primary), WorkingTree())

    @Test fun `branches follow the shared cases`() {
        for (case in cases("branches")) {
            val statuses = case.getJSONArray("statuses")
            val diffs = List(statuses.length()) { statuses.getJSONObject(it).toDiff() }
            val order = case.getJSONArray("order")
            val expected = List(order.length()) { diffs[order.getInt(it)] }
            val overview = branches(*diffs.toTypedArray(), primary = diffs[case.getInt("primary")])
            assertEquals(case.getString("name"), expected, overview.branches.map { it.diff })
        }
    }

    @Test fun `subagents follow the shared cases`() {
        for (case in cases("subagents")) {
            val statuses = case.getJSONArray("statuses")
            val children = List(statuses.length()) { index ->
                ChatSummary("$index", "Child", ChatStatus.of(statuses.getString(index)), Instant.EPOCH)
            }
            val overview = ChatOverview(chat.copy(children = children), WorkingTree())
            val shown = case.getJSONArray("shown")
            val expected = List(shown.length()) { shown.getInt(it).toString() }
            assertEquals(case.getString("name"), expected, overview.subagents.map { it.id })
            assertEquals(case.getString("name"), case.getInt("active"), overview.activeSubagents)
            val idle = (0 until statuses.length()).all { statuses.getString(it) == "waiting" }
            assertEquals(case.getString("name"), idle, overview.idleSubagents)
        }
    }

    @Test fun `repositories are sorted by path`() {
        val repos = listOf("/work/site", "/work/api").map { LocalRepository(it, "main", null, "") }
        assertEquals(listOf("api", "site"), ChatOverview(chat, WorkingTree(repos.associateBy { it.root })).repositories.map { it.name })
    }

    @Test fun `an agent that is away leaves only the names of its repositories`() {
        val away = ChatOverview(chat, WorkingTree(previousRoots = setOf("/work/site", "/work/api")))
        assertEquals(listOf("api", "site"), away.repositories.map { it.name })
        assertTrue(away.lastKnownRepositories)
        assertTrue(away.repositories.all { it.branch.isEmpty() })
        assertTrue(OverviewSection.Repositories in away.sections(null, attachments = false))
        val current = ChatOverview(chat, WorkingTree(mapOf("/work/api" to LocalRepository("/work/api", "main", null, "")), received = true))
        assertFalse(current.lastKnownRepositories)
        assertEquals("main", current.repositories.single().branch)
    }

    @Test fun `the newest open one leads, then the review state decides`() {
        val rows = branches(
            pr.copy(number = 1, approved = true), pr.copy(number = 2, state = "stale"), pr.copy(number = 3, state = "closed"),
            pr.copy(number = 4, changesRequested = true), pr.copy(number = 5, draft = true), pr.copy(number = 6, state = "merged"),
            pr.copy(number = 7),
        ).branches
        assertEquals(listOf(
            OverviewBranchState.Review, OverviewBranchState.Approved, OverviewBranchState.Changes, OverviewBranchState.Draft,
            OverviewBranchState.Unknown, OverviewBranchState.Merged, OverviewBranchState.Closed,
        ), rows.map { it.state })
    }

    @Test fun `the chat's own open pull request leads`() {
        val own = pr.copy(ref = DiffRef("o", "own"), number = 1)
        val rows = branches(own, pr.copy(number = 2), pr.copy(number = 3, approved = true), primary = own).branches
        assertEquals(listOf("1", "3", "2"), rows.map { it.number })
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
        assertEquals(listOf("4", "0", "1", "5", "6"), overview.subagents.map { it.id })
        assertEquals(ChatStatus.Running, overview.subagents[1].status)
        assertEquals(7, overview.subagentCount)
        assertEquals(5, overview.activeSubagents)
    }

    private fun automation(id: String, kind: AutomationKind = AutomationKind.Schedule, enabled: Boolean = true) =
        Automation(id, "org", "owner", null, null, null, id, "", kind, enabled)

    @Test fun `linked automation rows describe their kind, creator and paused state`() {
        val creatorChat = chat.copy(automationId = "creator")
        val scheduled = overviewAutomationRow(automation("creator"), creatorChat)
        assertEquals(R.drawable.ic_clock, scheduled.icon)
        assertEquals(R.string.overview_automation_scheduled, scheduled.kindLabel)
        assertTrue(scheduled.created)
        assertFalse(scheduled.paused)

        val event = overviewAutomationRow(automation("event", AutomationKind.Event, enabled = false), creatorChat)
        assertEquals(R.drawable.ic_notice_bolt, event.icon)
        assertEquals(R.string.automations_event, event.kindLabel)
        assertFalse(event.created)
        assertTrue(event.paused)

        val unknown = overviewAutomationRow(automation("unknown", AutomationKind.Unknown), creatorChat)
        assertEquals(R.drawable.ic_notice_bolt, unknown.icon)
        assertEquals(R.string.automations_event, unknown.kindLabel)
        assertFalse(unknown.created)
        assertFalse(unknown.paused)

        val pausedCreator = overviewAutomationRow(
            automation("creator", enabled = false), creatorChat)
        assertTrue(pausedCreator.created)
        assertTrue(pausedCreator.paused)
    }

    @Test fun `the linked automation section needs rows or a failure`() {
        assertFalse(linkedAutomationsVisible(null, failed = false))
        assertFalse(linkedAutomationsVisible(emptyList(), failed = false))
        assertTrue(linkedAutomationsVisible(null, failed = true))
        assertTrue(linkedAutomationsVisible(emptyList(), failed = true))
        assertTrue(linkedAutomationsVisible(listOf(automation("one")), failed = false))
        assertTrue(linkedAutomationsVisible(listOf(automation("one")), failed = true))
    }

    private fun file(role: String, createdBy: String?) =
        AddedFile(ChatAttachment("file", "text/plain", null), role, createdBy)

    @Test fun `files name their source only when there are several`() {
        val files = listOf(file("assistant", null), file("user", "me"), file("user", "mate"), file("user", null))
        val overview = OverviewAttachments(files, "owner", null, "me", complete = true)
        assertEquals(listOf(FileSource.Agent, FileSource.You, FileSource.Team, FileSource.Team), overview.sources)
        assertFalse(overview.byOwner(2))
        assertTrue(overview.byOwner(3))
        assertNull(OverviewAttachments(listOf(file("user", "me"), file("user", "me")),
            "owner", null, "me", complete = true).sources)
        assertEquals(listOf(FileSource.You, FileSource.Agent), OverviewAttachments(
            listOf(file("user", null), file("assistant", null)), "owner", null, "owner", complete = true).sources)
    }

    @Test fun `the attachment filter lists the sources in order`() {
        val files = listOf(file("assistant", null), file("user", "me"), file("user", "mate"), file("user", null))
        val overview = OverviewAttachments(files, "owner", null, "me", complete = true)
        assertEquals(listOf(null, FileSource.You, FileSource.Team, FileSource.Agent), overview.choices)
        assertEquals(listOf(0, 1, 2, 3), overview.listed(null))
        assertEquals(listOf(1), overview.listed(FileSource.You))
        assertEquals(listOf(2, 3), overview.listed(FileSource.Team))
        assertEquals(listOf(0), overview.listed(FileSource.Agent))

        val partial = OverviewAttachments(
            listOf(file("assistant", null), file("user", "me")), "owner", null, "me", complete = true)
        assertEquals(listOf(null, FileSource.You, FileSource.Agent), partial.choices)
    }

    @Test fun `the attachment filter goes back to all files`() {
        val overview = OverviewAttachments(
            listOf(file("assistant", null), file("user", "me")), "owner", null, "me", complete = true)
        assertEquals(FileSource.You, overview.active(FileSource.You))
        assertNull(overview.active(FileSource.Team))
        assertNull(overview.active(null))

        val single = OverviewAttachments(listOf(file("user", "me")), "owner", null, "me", complete = true)
        assertTrue(single.choices.isEmpty())
        assertNull(single.active(FileSource.You))
        assertEquals(listOf(0), single.listed(null))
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
