package com.coder.agents.ui

import com.coder.agents.chats.ChatDiff
import com.coder.agents.chats.ChatSummary
import com.coder.agents.chats.DiffRef
import com.coder.agents.chats.pullNumber
import com.coder.agents.conversation.BoundAgent
import com.coder.agents.conversation.BoundWorkspace
import com.coder.agents.conversation.humanDurationShort
import com.coder.agents.git.LocalRepository
import com.coder.agents.git.WorkingTree
import java.net.URI
import java.net.URISyntaxException
import java.text.Collator
import java.time.Duration
import java.time.Instant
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
            OverviewBranchRow(ref, number, diff.title?.trim()?.ifEmpty { null }, null, state, selectable, repo)
        } else {
            val branch = sequenceOf(ref.branch, diff.headBranch).firstOrNull { !it.isNullOrEmpty() }
            OverviewBranchRow(
                ref, null, null, branch,
                if (branch == null) OverviewBranchState.Detached else OverviewBranchState.NoPR,
                selectable, repo,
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
