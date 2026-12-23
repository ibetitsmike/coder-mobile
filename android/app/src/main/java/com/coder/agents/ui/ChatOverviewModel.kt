package com.coder.agents.ui

import com.coder.agents.R
import com.coder.agents.chats.ChatDiff
import com.coder.agents.chats.ChatStatus
import com.coder.agents.chats.ChatSummary
import com.coder.agents.chats.pullNumber
import com.coder.agents.chats.pullRepository
import com.coder.agents.conversation.BoundAgent
import com.coder.agents.conversation.BoundWorkspace
import com.coder.agents.conversation.OverviewSection
import com.coder.agents.git.WorkingTree
import com.coder.agents.git.repoLabel
import com.coder.agents.workspaces.BuildStatus
import java.net.URI
import java.net.URISyntaxException
import java.text.Collator
import java.time.Duration
import java.time.Instant

internal data class OverviewRepo(val host: String, val path: String)

internal enum class OverviewBranchState(val label: Int, val priority: Int = 2) {
    NoPr(R.string.overview_branch_no_pr),
    Detached(R.string.overview_branch_detached),
    Merged(R.string.overview_branch_merged),
    Closed(R.string.overview_branch_closed),
    Draft(R.string.overview_branch_draft),
    Changes(R.string.overview_branch_changes, 1),
    Approved(R.string.overview_branch_approved, 0),
    Review(R.string.overview_branch_review),
    Unknown(R.string.overview_branch_unknown),
}

internal data class OverviewBranch(val diff: ChatDiff, val selectable: Boolean) {
    val number = diff.pullNumber
    val name = diff.ref.branch.ifEmpty { diff.headBranch }
    val state = when {
        number == null -> if (name == null) OverviewBranchState.Detached else OverviewBranchState.NoPr
        diff.state == "merged" -> OverviewBranchState.Merged
        diff.state == "closed" -> OverviewBranchState.Closed
        diff.draft -> OverviewBranchState.Draft
        diff.changesRequested -> OverviewBranchState.Changes
        diff.approved == true -> OverviewBranchState.Approved
        diff.state == "open" -> OverviewBranchState.Review
        else -> OverviewBranchState.Unknown
    }
    val repo = diff.ref.origin.ifEmpty { null }?.let { OverviewRepo(host(it), repoLabel(it) ?: it) }
        ?: diff.pullRepository?.let { OverviewRepo(host(diff.url.orEmpty()), it) }
}

// The host with an explicit port, or the host of an scp-like origin such as git@github.com:coder/coder.
private fun host(origin: String): String {
    try {
        val url = URI(origin)
        if (url.host != null) return url.host.lowercase() + if (url.port == -1) "" else ":${url.port}"
    } catch (_: URISyntaxException) {
    }
    val host = origin.substringBefore(':', "")
    return if ('/' in host) "" else host.substringAfterLast('@').lowercase()
}

// What the chat panel's Overview lists (iOS ChatOverview.swift and
// OverviewBranches.swift, web ChatOverviewCard.tsx).
internal class ChatOverview(chat: ChatSummary, working: WorkingTree, liveStatus: Map<String, ChatStatus> = emptyMap()) {
    val repositories = working.repositories.values.sortedWith(compareBy(Collator.getInstance()) { it.root })

    // Newest first within a priority, after the chat's own branch.
    val branches = chat.diffs.asReversed().map {
        val ref = it.ref
        OverviewBranch(it, selectable = ref == chat.primary?.ref || ref.origin.isNotEmpty() || ref.branch.isNotEmpty())
    }.sortedWith(compareBy({ it.state.priority }, { it.diff.ref != chat.primary?.ref }))
    private val repos = branches.mapNotNull { it.repo }.toSet()
    val repoCount = repos.size
    val namesRepos = branches.filter { it.number != null }.mapNotNull { it.repo }.distinct().size > 1

    private val children = chat.children.map { it.copy(status = liveStatus[it.id] ?: it.status) }
    val subagentCount = children.size
    val activeSubagents = children.count { it.status != ChatStatus.Waiting }

    // The chat list shows every subagent, so Overview has no "Show more" for them.
    val subagents = children.sortedBy {
        when (it.status) {
            ChatStatus.Error, ChatStatus.RequiresAction -> 0
            ChatStatus.Waiting -> 2
            ChatStatus.Running, ChatStatus.Interrupting, ChatStatus.Paused, is ChatStatus.Unknown -> 1
        }
    }.take(5)

    fun sections(order: List<OverviewSection>?, attachments: Boolean) = (order ?: OverviewSection.entries).filter {
        when (it) {
            OverviewSection.Repositories -> repositories.isNotEmpty()
            OverviewSection.Branches -> branches.isNotEmpty()
            OverviewSection.Subagents -> subagentCount > 0
            OverviewSection.Attachments -> attachments
        }
    }

    // Two hosts can serve the same path.
    fun label(repo: OverviewRepo) =
        if (repos.any { it.path == repo.path && it.host != repo.host }) "${repo.host}/${repo.path}" else repo.path
}

internal data class OverviewStatus(val label: Int, val arg: String? = null, val warning: Boolean = false)

// iOS WorkspacePillStatus.overview.
internal fun overviewStatus(workspace: BoundWorkspace, agent: BoundAgent?, now: Instant): OverviewStatus {
    if (workspace.status == BuildStatus.Running) {
        if (agent?.lifecycle == "start_error" || agent?.lifecycle == "start_timeout") {
            return OverviewStatus(R.string.overview_startup_failed, warning = true)
        }
        val failing = workspace.failingAgents
        val waiting = failing.isNotEmpty() && failing.all { workspace.agents[it]?.status == "connecting" }
        if (!workspace.healthy && !waiting) return OverviewStatus(R.string.ws_unhealthy, warning = true)
        if (workspace.deadline != null) {
            val left = Duration.between(now, workspace.deadline)
            if (left <= Duration.ZERO) return OverviewStatus(R.string.workspace_status_stopping)
            val limit = workspace.maxDeadline?.let { Duration.between(now, it) }
            if (left < Duration.ofHours(1) || (limit != null && limit < Duration.ofHours(2))) {
                val minutes = left.plusMinutes(1).minusNanos(1).toMinutes()
                val text = listOfNotNull("${minutes / 60}h".takeIf { minutes >= 60 }, "${minutes % 60}m".takeIf { minutes % 60 > 0 })
                return OverviewStatus(R.string.overview_stops_in, text.joinToString(" "), warning = true)
            }
        }
        if (waiting || agent?.lifecycle == "created" || agent?.lifecycle == "starting") {
            return OverviewStatus(R.string.overview_preparing)
        }
    }
    if (workspace.status == BuildStatus.Pending && workspace.queueSize != 0 && workspace.queuePosition != null) {
        return OverviewStatus(R.string.overview_queue, workspace.queuePosition.toString())
    }
    return OverviewStatus(workspace.status?.label ?: R.string.overview_loading, warning = workspace.status == BuildStatus.Failed)
}
