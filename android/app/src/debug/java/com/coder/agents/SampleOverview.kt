package com.coder.agents

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import com.coder.agents.chats.ChatCost
import com.coder.agents.chats.ChatDiff
import com.coder.agents.chats.ChatStatus
import com.coder.agents.chats.ChatSummary
import com.coder.agents.chats.DiffRef
import com.coder.agents.conversation.*
import com.coder.agents.git.*
import com.coder.agents.ui.ChatAttachments
import com.coder.agents.ui.ChatOverview
import com.coder.agents.ui.ChatOverviewView
import com.coder.agents.ui.OverviewAttachments
import com.coder.agents.ui.PanelTabs
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.workspaces.BuildStatus
import java.time.Instant

// Matches the iOS OverviewHarness. The empty variant has nothing to list.
@Composable
internal fun SampleOverview(full: Boolean) {
    val (chat, workspace) = remember(full) { sampleOverview(full) }
    val overview = remember(chat) { ChatOverview(chat, WorkingTree(if (full) sampleOverviewRepos() else emptyMap(), received = full)) }
    Column(Modifier.fillMaxSize().background(CoderTheme.colors.surfacePrimary).safeDrawingPadding()) {
        PanelTabs(pane = true, tab = PanelTab.Summary, tabs = listOf(PanelTab.Summary, PanelTab.Git)) {}
        ChatAttachments(SampleFiles, emptySet()) { ChatOverviewView(overview, chat, workspace, workspace?.agents?.values?.firstOrNull(), workspaceFailed = false,
            cost = if (full) OverviewCostState.Value(ChatCost(1_284_500, 2)) else OverviewCostState.Hidden,
            attachments = OverviewAttachments(if (full) sampleOverviewAttachments() else emptyList(),
                owner = null, ownerName = null, viewer = "", complete = !full, failed = full),
            onRetry = {}, onOpenGit = {}, onOpenChat = {}, onOpenWorkspace = {},
            order = OverviewSection.entries, collapsed = remember { CollapsedSections(chat.id, { null }, { _, _ -> }) }, onOrder = {}) }
    }
}

private fun sampleOverview(full: Boolean): Pair<ChatSummary, BoundWorkspace?> {
    val now = Instant.now()
    val origin = "https://example.com/coder/coder.git"
    val diffs = if (full) listOf(
        ChatDiff(DiffRef(origin, "chore/bump-terraform"), "", null, 12, 12),
        ChatDiff(DiffRef(origin, "main"), "merged", "https://example.com/coder/coder/pull/18402", 318, 24,
            number = 18402, title = "Add workspace quota endpoint"),
        ChatDiff(DiffRef(origin, "fix/provisioner-heartbeat-race"), "open",
            "https://example.com/coder/coder/pull/18411", 42, 7, number = 18411, title = "Fix the provisioner heartbeat race",
            baseBranch = "main", commits = 3, draft = true),
    ) else emptyList()
    val statuses = listOf(ChatStatus.Running, ChatStatus.RequiresAction, ChatStatus.Error,
        ChatStatus.Waiting, ChatStatus.Paused, ChatStatus.Running, ChatStatus.Interrupting)
    val children = if (full) statuses.mapIndexed { index, status ->
        ChatSummary((10 + index).toString(), "Subagent ${index + 1}", status, now.minusSeconds((index + 1) * 60L))
    } else emptyList()
    val chat = ChatSummary("2", "Fix flaky provisioner test", ChatStatus.Running, now,
        summaryText = if (full) "Found the race: the test asserts on job status before the heartbeat goroutine has flushed.\n" +
            "Replaced the sleep with a trap on the heartbeat ticker and reran the suite 200 times." else null,
        createdAt = now.minusSeconds(7200), diffs = diffs, children = children,
        primary = diffs.lastOrNull())
    val workspace = if (full) BoundWorkspace("coder-dev-demo", status = BuildStatus.Running,
        agents = mapOf("agent" to BoundAgent("agent", "main", true, false)), healthy = true) else null
    return chat to workspace
}

private fun sampleOverviewRepos(): Map<String, LocalRepository> {
    fun diff(plus: Int, minus: Int) = buildString {
        appendLine("--- a/file.go")
        appendLine("+++ b/file.go")
        appendLine("@@ -1,$minus +1,$plus @@")
        repeat(plus) { appendLine("+    tick()") }
        repeat(minus) { appendLine("-    sleep()") }
    }
    val rows = listOf(
        LocalRepository("/home/coder/provisionerd", "fix/provisioner-heartbeat-race",
            "https://example.com/coder/coder.git", diff(42, 7)),
        LocalRepository("/home/coder/site", "main", "", ""),
        LocalRepository("/home/coder/terraform-provider-coder", "", "", ""),
        LocalRepository("/home/coder/vscode-coder", "feat/remote-auth", "", diff(3, 1)),
    )
    return rows.associateBy { it.root }
}

private fun sampleOverviewAttachments() = listOf(
    AddedFile(ChatAttachment("pipeline-notes.txt", "text/plain", null, "U3Bpa2Ugbm90ZXM="), "assistant", null),
    AddedFile(ChatAttachment("coverage.csv", "text/csv", null, "aWQsY292ZXJhZ2UK"), "assistant", null),
)
