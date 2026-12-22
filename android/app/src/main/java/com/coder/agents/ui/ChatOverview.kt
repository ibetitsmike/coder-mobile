package com.coder.agents.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.chats.ChatDiff
import com.coder.agents.chats.ChatSummary
import com.coder.agents.chats.DiffRef
import com.coder.agents.chats.pullNumber
import com.coder.agents.conversation.BoundAgent
import com.coder.agents.conversation.BoundWorkspace
import com.coder.agents.conversation.ChatAttachment
import com.coder.agents.conversation.OverviewAttachmentRow
import com.coder.agents.conversation.OverviewCost
import com.coder.agents.conversation.formatCostMicros
import com.coder.agents.conversation.humanDurationShort
import com.coder.agents.git.GitView
import com.coder.agents.git.LocalRepository
import com.coder.agents.git.WorkingTree
import com.coder.agents.ui.theme.CoderTheme
import java.net.URI
import java.net.URISyntaxException
import java.text.Collator
import java.time.Duration
import java.time.Instant
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import kotlinx.coroutines.delay
import kotlin.math.ceil

// The chat panel's overview (PanelFeature ChatOverview.swift, OverviewBranches.swift
// and WorkspacePill.swift), which ports the web's ChatOverviewCard.tsx.

// Added and deleted lines of one diff (gitViews.ts DiffStats).
internal data class OverviewStats(val additions: Int = 0, val deletions: Int = 0) {
    val hasChanges get() = additions > 0 || deletions > 0
}

// One repository with local changes (ChatOverview.Repo). The root is the
// row key, so names may repeat.
internal data class OverviewRepo(
    val root: String,
    val name: String,
    val branch: String,
    val stats: OverviewStats,
)

// The repository a branch row belongs to (OverviewBranches.Repo).
internal data class OverviewRepoRef(val host: String, val path: String)

internal enum class OverviewBranchState {
    NoPR, Detached, Merged, Closed, Draft, Changes, Approved, Review, Unknown;

    // approved first, then changes requested, then everything else
    // (OverviewBranches.State.priority).
    val priority: Int get() = when (this) {
        Approved -> 0
        Changes -> 1
        else -> 2
    }

    val isPullRequest get() = this != NoPR && this != Detached
}

// One tracked ref of the chat (OverviewBranches.Row).
internal data class OverviewBranchRow(
    val ref: DiffRef,
    val number: String?,
    val title: String?,
    val branch: String?,
    val state: OverviewBranchState,
    val isSelectable: Boolean,
    val repo: OverviewRepoRef?,
    val additions: Int,
    val deletions: Int,
) {
    // Rows without origin and branch share the empty key (viewIdFor).
    val id = "remote:${ref.origin}:${ref.branch}"
}

// The branch heading's counts (OverviewBranches.summary).
internal sealed interface OverviewBranchSummary {
    data class Approved(val count: Int) : OverviewBranchSummary
    data class Review(val count: Int) : OverviewBranchSummary
    data object Draft : OverviewBranchSummary
    data class Drafts(val count: Int) : OverviewBranchSummary
    data object Unknown : OverviewBranchSummary
    data object None : OverviewBranchSummary
}

// The chat's tracked refs, newest first, ordered by state (OverviewBranches).
internal class OverviewBranches(chat: ChatSummary?) {
    private val primary: String = chat?.primary?.ref?.let { "remote:${it.origin}:${it.branch}" } ?: "remote"
    val rows: List<OverviewBranchRow>
    private val repos: Set<OverviewRepoRef>
    val showRepoNames: Boolean

    init {
        val refs = chat?.diffs?.asReversed() ?: emptyList()
        rows = refs.map { row(it) }.sortedWith(
            compareBy<OverviewBranchRow> { it.state.priority }.thenByDescending { it.id == primary }
        )
        repos = rows.mapNotNull { it.repo }.toSet()
        showRepoNames = rows.filter { it.state.isPullRequest }.mapNotNull { it.repo }.distinct().size > 1
    }

    // "host/path" only when another repository shares the path with a
    // different host (OverviewBranches.label(for:)). A null row shows
    // the unknown repository string.
    fun repoLabel(repo: OverviewRepoRef?): String? {
        if (repo == null) return null
        return if (repos.any { it.path == repo.path && it.host != repo.host }) "${repo.host}/${repo.path}" else repo.path
    }

    fun repoCount() = repos.size

    private fun row(diff: ChatDiff): OverviewBranchRow {
        val ref = diff.ref
        val selectable = "remote:${'$'}{ref.origin}:${'$'}{ref.branch}" == primary ||
            ref.origin.isNotEmpty() || ref.branch.isNotEmpty()
        val repo = repoOf(ref.origin, diff.url)
        val number = diff.pullNumber
        return if (number != null) {
            val state = when {
                diff.state == "merged" -> OverviewBranchState.Merged
                diff.state == "closed" -> OverviewBranchState.Closed
                diff.draft -> OverviewBranchState.Draft
                diff.changesRequested -> OverviewBranchState.Changes
                diff.approved == true -> OverviewBranchState.Approved
                else -> if (diff.state == "open") OverviewBranchState.Review else OverviewBranchState.Unknown
            }
            OverviewBranchRow(ref, number, diff.title?.trim()?.ifEmpty { null }, null, state, selectable, repo,
                diff.additions, diff.deletions)
        } else {
            val branch = sequenceOf(ref.branch, diff.headBranch).firstOrNull { !it.isNullOrEmpty() }
            OverviewBranchRow(
                ref, null, null, branch,
                if (branch == null) OverviewBranchState.Detached else OverviewBranchState.NoPR,
                selectable, repo, diff.additions, diff.deletions,
            )
        }
    }

    private fun repoOf(origin: String, url: String?): OverviewRepoRef? = when {
        origin.isNotEmpty() -> OverviewRepoRef(host(origin), originRepoLabel(origin))
        url != null -> pullRequestUrlRepo(url)?.let { OverviewRepoRef(host(url), it) }
        else -> null
    }

    // The URL host lowercased, with an explicit port (OverviewBranches.Repo.host).
    private fun host(origin: String): String {
        val url = uri(origin)
        if (url != null) {
            val host = url.host?.lowercase()
            if (host != null) return host + (url.port.takeIf { it != -1 }?.let { ":$it" } ?: "")
        }
        val colon = origin.indexOf(':')
        if (colon < 0 || origin.substring(0, colon).contains('/')) return ""
        return origin.substring(0, colon).substringAfterLast('@').lowercase()
    }
}

// The repository path an origin names (site/src/utils/originRepoLabel.ts).
internal fun originRepoLabel(origin: String): String {
    val path = if ("://" in origin) {
        uri(origin)?.path ?: ""
    } else {
        origin.substringAfter(':')
    }
    val repoPath = path.split('/').filter(String::isNotEmpty).joinToString("/").removeSuffix(".git")
    return repoPath.ifEmpty { origin }
}

private fun uri(value: String): URI? = try {
    URI(value)
} catch (_: URISyntaxException) {
    null
}

private fun pullRequestUrlRepo(url: String): String? = pullRequestUrlOwnerRepo(url)?.let { (owner, repo) -> "$owner/$repo" }

// parsePullRequestUrl (site/src/pages/AgentsPage/utils/pullRequest.ts):
// the repository around a numeric pull route.
private fun pullRequestUrlOwnerRepo(url: String): Pair<String, String>? {
    val uri = uri(url) ?: return null
    if (uri.scheme?.lowercase() !in listOf("http", "https") || uri.host.isNullOrEmpty()) return null
    val segments = (uri.path ?: "").split('/').filter(String::isNotEmpty)
    if (segments.size < 4) return null
    for (index in 2 until segments.size) {
        if (segments[index] != "pull") continue
        val number = segments.getOrNull(index + 1)
        if (number == null || !number.all { it in '0'..'9' }) continue
        val leadingPath = "/" + segments.take(index).joinToString("/") + "/"
        if (repoRoutes.any { "/$it/" in leadingPath }) continue
        val owner = segments.getOrNull(index - 2) ?: return null
        val repo = segments.getOrNull(index - 1) ?: return null
        return owner to repo
    }
    return null
}

private val repoRoutes = setOf("tree", "blob", "compare", "commit", "commits", "branches", "releases", "tags", "wiki")

// One subagent of the chat (ChatOverview.Subagent).
internal data class OverviewSubagent(val id: String, val title: String, val status: String) {
    val isIdle get() = status == "waiting"
    val needsUser get() = status == "error" || status == "requires_action"
}

private val collator = Collator.getInstance()

// The panel's overview data (ChatOverview).
internal class ChatOverview(
    chat: ChatSummary?,
    working: WorkingTree,
    statusOverrides: Map<String, String> = emptyMap(),
) {
    val repos: List<OverviewRepo> = working.repositories.values
        .map { OverviewRepo(it.root, it.name, it.branch.trim(), repoStats(it)) }
        .sortedWith(compareBy(collator) { it.root })
    val branches = OverviewBranches(chat)
    val subagents: List<OverviewSubagent> = (chat?.children ?: emptyList()).map { child ->
        OverviewSubagent(child.id, child.title, statusOverrides[child.id] ?: child.status)
    }
    val visibleSubagents: List<OverviewSubagent> =
        (subagents.filter { it.needsUser } + subagents.filter { !it.needsUser && !it.isIdle } +
            subagents.filter { it.isIdle }).take(maxSubagentRows)

    // The heading counts every subagent, so an all-idle chat still shows
    // the count (ChatOverview.subagentsTitle).
    fun subagentsNonIdle() = subagents.count { !it.isIdle }
    fun branchesSummary(): OverviewBranchSummary {
        val rows = branches.rows
        val approved = rows.count { it.state == OverviewBranchState.Approved }
        if (approved > 0) return OverviewBranchSummary.Approved(approved)
        val review = rows.count { it.state == OverviewBranchState.Review || it.state == OverviewBranchState.Changes }
        if (review > 0) return OverviewBranchSummary.Review(review)
        val drafts = rows.count { it.state == OverviewBranchState.Draft }
        if (drafts == 1) return OverviewBranchSummary.Draft
        if (drafts > 1) return OverviewBranchSummary.Drafts(drafts)
        return if (rows.any { it.state == OverviewBranchState.Unknown }) OverviewBranchSummary.Unknown
        else OverviewBranchSummary.None
    }

    companion object {
        // The sidebar already lists all the children, so Overview has no
        // "Show more" for them (ChatOverview.maxSubagentRows).
        const val maxSubagentRows = 5
        const val maxListRows = 3

        private fun repoStats(repo: LocalRepository): OverviewStats = OverviewStats(
            repo.files.sumOf { it.additions }, repo.files.sumOf { it.deletions },
        )
    }
}

// The first rows and their toggle (ChatOverviewList).
internal class OverviewList<Item>(items: List<Item>, isExpanded: Boolean) {
    val rows: List<Item> = if (isExpanded) items else items.take(ChatOverview.maxListRows)
    val hidden: Int = (items.size - ChatOverview.maxListRows).coerceAtLeast(0)
    val expanded: Boolean = isExpanded
    val toggle: Boolean get() = hidden > 0
}

// The workspace row's status (WorkspacePillStatus.overview).
internal enum class OverviewStatusKind { Success, Active, Inactive, Danger, Error, Warning }

internal data class OverviewWorkspaceStatus(
    val kind: OverviewStatusKind,
    val text: OverviewStatusText,
    val arg: String? = null,
)

internal enum class OverviewStatusText {
    Running, Starting, Stopping, Stopped, Deleting, Deleted, Canceling, Canceled, Failed,
    Pending, Queue, Loading, StartupFailed, Unhealthy, StopsIn, Preparing,
}

internal fun overviewWorkspaceStatus(workspace: BoundWorkspace, agent: BoundAgent?, now: Instant): OverviewWorkspaceStatus {
    val status = workspace.status
    if (status != "running") return display(status, workspace)
    if (agent?.lifecycle == "start_error" || agent?.lifecycle == "start_timeout") {
        return OverviewWorkspaceStatus(OverviewStatusKind.Warning, OverviewStatusText.StartupFailed)
    }
    val failing = workspace.failingAgents
    val waiting = failing.isNotEmpty() && failing.all { workspace.agents[it]?.status == "connecting" }
    if (!workspace.healthy && !waiting) {
        return OverviewWorkspaceStatus(OverviewStatusKind.Warning, OverviewStatusText.Unhealthy)
    }
    val deadline = workspace.deadline
    if (deadline != null) {
        val remaining = Duration.between(now, deadline)
        if (remaining.isZero || remaining.isNegative) {
            return OverviewWorkspaceStatus(OverviewStatusKind.Active, OverviewStatusText.Stopping)
        }
        val seconds = remaining.seconds
        val maxLeft = workspace.maxDeadline?.let { Duration.between(now, it).seconds } ?: Long.MAX_VALUE
        if (seconds < 3600 || maxLeft < 7200) {
            val duration = humanDurationShort((ceil(seconds / 60.0) * 60).toLong())
            return OverviewWorkspaceStatus(OverviewStatusKind.Warning, OverviewStatusText.StopsIn, duration)
        }
    }
    if (waiting || agent?.lifecycle == "created" || agent?.lifecycle == "starting") {
        return OverviewWorkspaceStatus(OverviewStatusKind.Active, OverviewStatusText.Preparing)
    }
    return display(status, workspace)
}

// getWorkspaceStatus's build labels (WorkspacePillStatus.display). Unknown
// values read as the loading state.
private fun display(status: String?, workspace: BoundWorkspace): OverviewWorkspaceStatus = when (status) {
    "running" -> OverviewWorkspaceStatus(OverviewStatusKind.Success, OverviewStatusText.Running)
    "starting" -> OverviewWorkspaceStatus(OverviewStatusKind.Active, OverviewStatusText.Starting)
    "stopping" -> OverviewWorkspaceStatus(OverviewStatusKind.Inactive, OverviewStatusText.Stopping)
    "stopped" -> OverviewWorkspaceStatus(OverviewStatusKind.Inactive, OverviewStatusText.Stopped)
    "deleting" -> OverviewWorkspaceStatus(OverviewStatusKind.Danger, OverviewStatusText.Deleting)
    "deleted" -> OverviewWorkspaceStatus(OverviewStatusKind.Danger, OverviewStatusText.Deleted)
    "canceling" -> OverviewWorkspaceStatus(OverviewStatusKind.Inactive, OverviewStatusText.Canceling)
    "canceled" -> OverviewWorkspaceStatus(OverviewStatusKind.Inactive, OverviewStatusText.Canceled)
    "failed" -> OverviewWorkspaceStatus(OverviewStatusKind.Error, OverviewStatusText.Failed)
    // getPendingStatusLabel (site/src/utils/provisionerJob.ts:3-10).
    "pending" -> if (workspace.queueSize == 0) OverviewWorkspaceStatus(OverviewStatusKind.Active, OverviewStatusText.Pending)
    else OverviewWorkspaceStatus(OverviewStatusKind.Active, OverviewStatusText.Queue, workspace.queuePosition?.toString())
    else -> OverviewWorkspaceStatus(OverviewStatusKind.Active, OverviewStatusText.Loading)
}

// UI. The panel's overview tab (iOS ChatSummaryView with the inspector's
// ChatOverviewCard), composed from plain data so the design harness renders
// it without a feed.

// The summary tab's cost row (ChatSummaryModel.cost).
internal sealed interface OverviewCostState {
    data object Hidden : OverviewCostState
    data object Loading : OverviewCostState
    data object Unavailable : OverviewCostState
    data object None : OverviewCostState
    data class Value(val text: String, val unpricedRequestCount: Long) : OverviewCostState
}

internal fun overviewCostState(cost: OverviewCost): OverviewCostState = when {
    cost.visible != true -> OverviewCostState.Hidden
    cost.failed -> OverviewCostState.Unavailable
    cost.cost != null -> OverviewCostState.Value(
        formatCostMicros(cost.cost!!.totalCostMicros), cost.cost!!.unpricedRequestCount)
    cost.loading -> OverviewCostState.Loading
    else -> OverviewCostState.None
}

// The tab strip (ChatPanelModel tabs): Overview and Git on a pane, Summary
// and Git in the sheet.
@Composable
internal fun PanelTabs(pane: Boolean, overview: Boolean, onOverview: () -> Unit, onGit: () -> Unit) {
    val labels = listOf(
        stringResource(if (pane) R.string.overview_title else R.string.panel_tab_summary),
        stringResource(R.string.git_title),
    )
    SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth().padding(horizontal = 16.dp)) {
        labels.forEachIndexed { index, label ->
            SegmentedButton(
                selected = (index == 0) == overview,
                onClick = if (index == 0) onOverview else onGit,
                shape = SegmentedButtonDefaults.itemShape(index = index, count = labels.size),
                label = { Text(label, style = CoderTheme.type.listTitle, maxLines = 1, overflow = TextOverflow.Ellipsis) },
                modifier = Modifier.heightIn(min = 48.dp),
            )
        }
    }
}

// One overview row (web ChatOverviewCard.tsx OverviewRow): interactive rows
// truncate, plain rows wrap. Icons are 16dp and decorative.
@Composable
internal fun OverviewRow(
    icon: @Composable () -> Unit,
    label: String,
    subtitle: String? = null,
    detail: (@Composable () -> Unit)? = null,
    action: (() -> Unit)? = null,
) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val lines = if (action != null) 1 else 2
    val overflow = if (action != null) TextOverflow.Ellipsis else TextOverflow.Clip
    Row(Modifier.fillMaxWidth()
        .then(if (action != null) Modifier.clickable(role = Role.Button, onClick = action) else Modifier)
        .heightIn(min = 48.dp).padding(vertical = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(16.dp), contentAlignment = Alignment.Center) { icon() }
        Column(Modifier.weight(1f)) {
            Text(label, style = type.listTitle, color = colors.contentPrimary, maxLines = lines, overflow = overflow)
            if (subtitle != null) Text(subtitle, style = type.listSupporting, color = colors.contentSecondary,
                maxLines = lines, overflow = overflow)
        }
        detail?.invoke()
    }
}

@Composable
private fun OverviewDivider() = HorizontalDivider(color = CoderTheme.colors.borderDefault)

// The workspace row's icon: a warning triangle for warning and error states,
// the monitor otherwise (WorkspacePill icon).
@Composable
private fun OverviewStatusIcon(kind: OverviewStatusKind) {
    val colors = CoderTheme.colors
    val tint = when (kind) {
        OverviewStatusKind.Warning -> colors.contentWarning
        OverviewStatusKind.Error -> colors.contentDestructive
        else -> colors.contentSecondary
    }
    val id = if (kind == OverviewStatusKind.Warning || kind == OverviewStatusKind.Error) {
        R.drawable.ic_error
    } else {
        R.drawable.ic_receipt_monitor
    }
    Icon(painterResource(id), null, Modifier.size(16.dp), tint = tint)
}

// The build status labels (WorkspacePillStatus.display); queue and stopping
// reuse the pending label when the position is missing.
@Composable
private fun overviewStatusText(status: OverviewWorkspaceStatus): String = when (status.text) {
    OverviewStatusText.Running -> stringResource(R.string.conversation_running)
    OverviewStatusText.Starting -> stringResource(R.string.workspace_status_starting)
    OverviewStatusText.Stopping -> stringResource(R.string.workspace_status_stopping)
    OverviewStatusText.Stopped -> stringResource(R.string.workspace_status_stopped)
    OverviewStatusText.Deleting -> stringResource(R.string.workspace_status_deleting)
    OverviewStatusText.Deleted -> stringResource(R.string.workspace_status_deleted)
    OverviewStatusText.Canceling -> stringResource(R.string.workspace_status_canceling)
    OverviewStatusText.Canceled -> stringResource(R.string.workspace_status_canceled)
    OverviewStatusText.Failed -> stringResource(R.string.workspace_status_failed)
    OverviewStatusText.Pending -> stringResource(R.string.workspace_status_pending)
    OverviewStatusText.Queue -> status.arg?.let { stringResource(R.string.overview_queue, it) }
        ?: stringResource(R.string.workspace_status_pending)
    OverviewStatusText.Loading -> stringResource(R.string.overview_loading)
    OverviewStatusText.StartupFailed -> stringResource(R.string.overview_startup_failed)
    OverviewStatusText.Unhealthy -> stringResource(R.string.overview_unhealthy)
    OverviewStatusText.StopsIn -> stringResource(R.string.overview_stops_in, status.arg.orEmpty())
    OverviewStatusText.Preparing -> stringResource(R.string.overview_preparing)
}

@Composable
private fun WorkspaceCard(workspace: BoundWorkspace, agent: BoundAgent?, onOpen: (() -> Unit)?) {
    // "Stops in" counts a fresh minute every 60s (WorkspacePill 60s clock).
    var now by remember { mutableStateOf(Instant.now()) }
    LaunchedEffect(Unit) {
        while (true) {
            delay(60_000)
            now = Instant.now()
        }
    }
    val status = remember(workspace, agent, now) { overviewWorkspaceStatus(workspace, agent, now) }
    val subtitle = overviewStatusText(status)
    SettingsGroup {
        OverviewRow(icon = { OverviewStatusIcon(status.kind) }, label = workspace.name, subtitle = subtitle,
            action = onOpen)
    }
}

@Composable
private fun FailedWorkspaceCard() {
    SettingsGroup {
        OverviewRow(icon = {
            Icon(painterResource(R.drawable.ic_receipt_monitor), null, Modifier.size(16.dp),
                tint = CoderTheme.colors.contentSecondary)
        }, label = stringResource(R.string.overview_workspace),
            subtitle = stringResource(R.string.summary_cost_unavailable))
    }
}

@Composable
private fun SummaryCard(chat: ChatSummary?, cost: OverviewCostState) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val subagent = chat?.parentId != null
    val text = chat?.summaryText?.trim()?.ifEmpty { null }
        ?: stringResource(if (subagent) R.string.summary_empty_pending else R.string.summary_empty)
    // Deviation from the web: the summary renders as plain text, links untouched.
    SettingsGroup {
        Column(Modifier.fillMaxWidth().padding(vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(text, style = type.body, color = colors.contentPrimary)
            val locale = LocalConfiguration.current.locales[0]
            val medium = remember(locale) { DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM).withLocale(locale) }
            SummaryValue(stringResource(R.string.summary_created), chat?.createdAt?.let { medium.format(it) })
            SummaryValue(stringResource(R.string.summary_updated), chat?.updatedAt?.let { medium.format(it) })
            if (cost != OverviewCostState.Hidden) {
                SummaryValue(stringResource(R.string.summary_cost), null) {
                    when (cost) {
                        OverviewCostState.Hidden -> {}
                        OverviewCostState.Loading -> Row(verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            CoderSpinner()
                            Text(stringResource(R.string.summary_cost_loading), style = type.bodySmall,
                                color = colors.contentSecondary)
                        }
                        OverviewCostState.Unavailable -> Text(stringResource(R.string.summary_cost_unavailable),
                            style = type.bodySmall, color = colors.contentSecondary)
                        OverviewCostState.None -> Text(stringResource(R.string.summary_cost_none), style = type.bodySmall,
                            color = colors.contentSecondary)
                        is OverviewCostState.Value -> Text(cost.text, style = type.mono, color = colors.contentPrimary)
                    }
                }
                if (subagent && cost is OverviewCostState.Value) {
                    Text(stringResource(R.string.summary_subagent_cost_note), style = type.caption,
                        color = colors.contentSecondary, fontStyle = FontStyle.Italic)
                }
            }
        }
    }
}

@Composable
private fun SummaryValue(label: String, value: String?, content: (@Composable () -> Unit)? = null) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(label, style = type.bodySmall, color = colors.contentSecondary)
        if (value != null) Text(value, style = type.bodySmall, color = colors.contentPrimary)
        content?.invoke()
    }
}

// The list window's toggle row (ChatOverviewList).
@Composable
private fun ColumnScope.OverviewToggle(list: OverviewList<*>, onToggle: () -> Unit) {
    if (!list.toggle) return
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable(role = Role.Button, onClick = onToggle)
        .padding(vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(
            if (list.expanded) stringResource(R.string.overview_show_fewer)
            else stringResource(R.string.overview_show_more, list.hidden),
            style = type.bodySmall, color = colors.contentLink,
        )
    }
}

@Composable
private fun RepositoriesSection(overview: ChatOverview, onOpenGit: (GitView) -> Unit) {
    var expanded by rememberSaveable { mutableStateOf(false) }
    val list = OverviewList(overview.repos, expanded)
    DetailSection(stringResource(R.string.overview_repositories)) {
        list.rows.forEachIndexed { index, repo ->
            if (index > 0) OverviewDivider()
            OverviewRow(
                icon = { Icon(painterResource(R.drawable.ic_folder), null, Modifier.size(16.dp),
                    tint = CoderTheme.colors.contentSecondary) },
                label = repo.name,
                subtitle = repo.branch.ifEmpty { stringResource(R.string.overview_no_branch) },
                detail = {
                    if (repo.stats.hasChanges) {
                        LineCounts(repo.stats.additions, repo.stats.deletions)
                    } else {
                        Text("+0 \u2212 0", style = CoderTheme.type.mono, color = CoderTheme.colors.contentSecondary)
                    }
                },
                action = if (repo.stats.hasChanges) ({ onOpenGit(GitView.Working(repo.root)) }) else null,
            )
        }
        OverviewToggle(list) { expanded = !expanded }
    }
}

@Composable
private fun BranchesSection(overview: ChatOverview, onOpenGit: (GitView) -> Unit) {
    val branches = overview.branches
    val count = branches.rows.size
    val countText = if (count == 1) stringResource(R.string.overview_branch_one)
        else stringResource(R.string.overview_branch_many, count)
    val title = if (branches.repoCount() > 1) stringResource(R.string.overview_branch_repos, countText, branches.repoCount())
        else countText
    val summary = when (val state = overview.branchesSummary()) {
        is OverviewBranchSummary.Approved -> stringResource(R.string.overview_summary_approved, state.count)
        is OverviewBranchSummary.Review -> stringResource(R.string.overview_summary_review, state.count)
        OverviewBranchSummary.Draft -> stringResource(R.string.overview_summary_draft)
        is OverviewBranchSummary.Drafts -> stringResource(R.string.overview_summary_drafts, state.count)
        OverviewBranchSummary.Unknown -> stringResource(R.string.overview_summary_unknown)
        OverviewBranchSummary.None -> stringResource(R.string.overview_summary_none)
    }
    var expanded by rememberSaveable { mutableStateOf(false) }
    val list = OverviewList(branches.rows, expanded)
    DetailSection("$title \u00B7 $summary") {
        list.rows.groupBy { it.repo }.forEach { (repo, rows) ->
            if (branches.showRepoNames) {
                Row(Modifier.fillMaxWidth().padding(vertical = 4.dp),
                    horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                    Icon(painterResource(R.drawable.ic_folder), null, Modifier.size(16.dp),
                        tint = CoderTheme.colors.contentSecondary)
                    Text(branches.repoLabel(repo) ?: stringResource(R.string.overview_branch_unknown_repo),
                        style = CoderTheme.type.caption, color = CoderTheme.colors.contentSecondary,
                        maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
            }
            rows.forEachIndexed { index, row ->
                if (index > 0 || branches.showRepoNames) OverviewDivider()
                OverviewRow(
                    icon = {
                        Icon(painterResource(if (row.state.isPullRequest) R.drawable.ic_pull_request
                            else R.drawable.ic_action_copy_branch), null, Modifier.size(16.dp),
                            tint = CoderTheme.colors.contentSecondary)
                    },
                    label = row.number?.let { number ->
                        "#$number ${row.title ?: stringResource(R.string.overview_pull_request)}"
                    } ?: (row.branch ?: stringResource(R.string.overview_no_branch)),
                    subtitle = stringResource(when (row.state) {
                        OverviewBranchState.Merged -> R.string.overview_state_merged
                        OverviewBranchState.Closed -> R.string.overview_state_closed
                        OverviewBranchState.Draft -> R.string.overview_state_draft
                        OverviewBranchState.NoPR -> R.string.overview_branch_no_pr
                        OverviewBranchState.Detached -> R.string.overview_branch_detached
                        OverviewBranchState.Changes -> R.string.overview_branch_changes
                        OverviewBranchState.Approved -> R.string.overview_branch_approved
                        OverviewBranchState.Review -> R.string.overview_branch_review
                        OverviewBranchState.Unknown -> R.string.overview_branch_unknown
                    }),
                    detail = if (row.state.isPullRequest && (row.additions != 0 || row.deletions != 0)) {
                        { LineCounts(row.additions, row.deletions) }
                    } else null,
                    action = if (row.isSelectable) ({ onOpenGit(GitView.Remote(row.ref)) }) else null,
                )
            }
        }
        OverviewToggle(list) { expanded = !expanded }
    }
}

@Composable
private fun SubagentsSection(overview: ChatOverview, onOpenChat: ((String) -> Unit)?) {
    val count = overview.subagents.size
    val nonIdle = overview.subagentsNonIdle()
    val title = when {
        nonIdle == 0 && count == 1 -> stringResource(R.string.overview_subagents_idle)
        nonIdle == 0 -> stringResource(R.string.overview_subagents_all_idle, count)
        else -> stringResource(R.string.overview_subagents_title, nonIdle, count)
    }
    DetailSection(title) {
        overview.visibleSubagents.forEachIndexed { index, subagent ->
            if (index > 0) OverviewDivider()
            OverviewRow(
                icon = { ChatStatusSlot(subagent.status) },
                label = subagent.title.ifBlank { stringResource(R.string.overview_untitled_subagent) },
                action = onOpenChat?.let { open -> ({ open(subagent.id) }) },
            )
        }
    }
}

@Composable
private fun AttachmentsSection(rows: List<OverviewAttachmentRow>, complete: Boolean, failed: Boolean,
    loading: Boolean, onRetry: (() -> Unit)?, onOpen: ((ChatAttachment) -> Unit)?) {
    val count = rows.size
    val title = when {
        !complete -> stringResource(R.string.overview_attachments)
        count == 1 -> stringResource(R.string.overview_attachment_one)
        else -> stringResource(R.string.overview_attachment_many, count)
    }
    var expanded by rememberSaveable { mutableStateOf(false) }
    val list = OverviewList(rows, expanded)
    DetailSection(title) {
        list.rows.forEachIndexed { index, row ->
            if (index > 0) OverviewDivider()
            OverviewRow(
                icon = { Icon(painterResource(R.drawable.ic_receipt_file_text), null, Modifier.size(16.dp),
                    tint = CoderTheme.colors.contentSecondary) },
                label = row.file.displayName(),
                action = onOpen?.let { open -> ({ open(row.file) }) },
            )
        }
        if (failed) {
            OverviewDivider()
            Column(Modifier.fillMaxWidth().padding(vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(stringResource(R.string.overview_attachments_load_failed), style = CoderTheme.type.bodySmall,
                    color = CoderTheme.colors.contentSecondary)
                if (onRetry != null) TextButton(onClick = onRetry, enabled = !loading) {
                    Text(stringResource(R.string.chat_retry))
                }
            }
        }
        OverviewToggle(list) { expanded = !expanded }
    }
}

// The full overview tab: the summary card, then the workspace, then the
// sections (iOS ChatSummaryView, then InspectorOverview). Sections hide when
// empty; collapse and reorder stay iOS-only.
@Composable
internal fun ChatOverviewView(
    overview: ChatOverview,
    chat: ChatSummary?,
    workspace: BoundWorkspace?,
    agent: BoundAgent?,
    workspaceFailed: Boolean,
    cost: OverviewCostState,
    attachments: List<OverviewAttachmentRow>,
    attachmentsComplete: Boolean,
    attachmentsFailed: Boolean,
    attachmentsLoading: Boolean,
    onRetryAttachments: (() -> Unit)? = null,
    onOpenGit: (GitView) -> Unit = {},
    onOpenChat: ((String) -> Unit)? = null,
    onOpenWorkspace: (() -> Unit)? = null,
    onOpenAttachment: ((ChatAttachment) -> Unit)? = null,
) {
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(vertical = 12.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)) {
        SummaryCard(chat, cost)
        if (workspace != null) WorkspaceCard(workspace, agent, onOpenWorkspace)
        if (workspaceFailed) FailedWorkspaceCard()
        if (overview.repos.isNotEmpty()) RepositoriesSection(overview, onOpenGit)
        if (overview.branches.rows.isNotEmpty()) BranchesSection(overview, onOpenGit)
        if (overview.subagents.isNotEmpty()) SubagentsSection(overview, onOpenChat)
        if (attachments.isNotEmpty() || attachmentsFailed) {
            AttachmentsSection(attachments, attachmentsComplete, attachmentsFailed, attachmentsLoading,
                onRetryAttachments, onOpenAttachment)
        }
    }
}
