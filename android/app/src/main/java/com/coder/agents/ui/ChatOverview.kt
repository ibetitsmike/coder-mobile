package com.coder.agents.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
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
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.coder.agents.R
import com.coder.agents.chats.ChatSummary
import com.coder.agents.conversation.BoundAgent
import com.coder.agents.conversation.BoundWorkspace
import com.coder.agents.conversation.ChatAttachment
import com.coder.agents.conversation.ConversationFeed
import com.coder.agents.conversation.ConversationView
import com.coder.agents.conversation.OverviewCostState
import com.coder.agents.conversation.PanelTab
import com.coder.agents.conversation.formatCostMicros
import com.coder.agents.conversation.loadedAttachments
import com.coder.agents.git.GitView
import com.coder.agents.git.WorkingTree
import com.coder.agents.ui.theme.CoderTheme
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import kotlinx.coroutines.delay

private const val collapsedRows = 3

@Composable
internal fun PanelTabs(pane: Boolean, tab: PanelTab, terminal: Boolean = false,
    modifier: Modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp).padding(top = if (pane) 12.dp else 0.dp),
    onSelect: (PanelTab) -> Unit) {
    val labels = buildList {
        add(if (pane) R.string.overview_title else R.string.overview_summary)
        add(R.string.git_title)
        if (terminal) add(R.string.panel_tab_terminal)
    }
    SingleChoiceSegmentedButtonRow(modifier) {
        labels.forEachIndexed { index, label ->
            val value = when (index) {
                0 -> PanelTab.Summary
                1 -> PanelTab.Git
                else -> PanelTab.Terminal
            }
            SegmentedButton(selected = tab == value, onClick = { onSelect(value) },
                shape = SegmentedButtonDefaults.itemShape(index, labels.size), modifier = Modifier.heightIn(min = 48.dp)) {
                Text(stringResource(label), style = CoderTheme.type.listTitle, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
    }
}

internal class OverviewAttachments(
    val files: List<ChatAttachment>,
    val complete: Boolean,
    val failed: Boolean = false,
    val loading: Boolean = false,
)

@Composable
internal fun ChatOverviewTab(feed: ConversationFeed, view: ConversationView, chat: ChatSummary, working: WorkingTree,
    onExpired: () -> Unit, onOpenWorkspace: (String) -> Unit, onOpenGit: (GitView) -> Unit) {
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val history = view.history
    val oldest = if (history?.hasMore == true) history.messages.firstOrNull()?.id else null
    var attempt by remember { mutableIntStateOf(0) }
    LaunchedEffect(lifecycle, oldest, attempt) { lifecycle.repeatOnStart(onExpired) { feed.earlierAttachments.load(oldest) } }
    val idleSince = chat.updatedAt.takeUnless { chat.status == "running" || chat.status == "interrupting" }
    LaunchedEffect(lifecycle, chat.costTreeId, idleSince) {
        lifecycle.repeatOnStart(onExpired) { feed.cost.load(chat.costTreeId, idleSince) }
    }
    val loaded = remember(history?.messages) { loadedAttachments(history?.messages.orEmpty()) }
    val earlier = feed.earlierAttachments
    val openChat = LocalOpenChat.current
    ChatOverviewView(
        remember(chat, working, history?.subagentStatus) { ChatOverview(chat, working, history?.subagentStatus.orEmpty()) },
        chat, view.workspace, view.workspace?.agents?.get(view.record?.agent),
        workspaceFailed = view.workspaceFailed && view.record?.workspaceId != null,
        cost = feed.cost.state(chat.costTreeId),
        attachments = OverviewAttachments(loaded + earlier.files.orEmpty(),
            complete = history != null && (oldest == null || earlier.files != null), earlier.failed, earlier.loading),
        onRetry = { attempt++ },
        onOpenGit = onOpenGit,
        onOpenChat = {
            feed.git.panel.value = null
            openChat?.invoke(it)
        },
        onOpenWorkspace = {
            view.record?.workspaceId?.let {
                feed.git.panel.value = null
                onOpenWorkspace(it)
            }
        },
        onOpenAttachment = attachmentOpener(),
    )
}

@Composable
internal fun ChatOverviewView(
    overview: ChatOverview,
    chat: ChatSummary,
    workspace: BoundWorkspace?,
    agent: BoundAgent?,
    workspaceFailed: Boolean,
    cost: OverviewCostState,
    attachments: OverviewAttachments,
    onRetry: () -> Unit,
    onOpenGit: (GitView) -> Unit,
    onOpenChat: (String) -> Unit,
    onOpenWorkspace: () -> Unit,
    onOpenAttachment: (ChatAttachment) -> Unit,
) {
    Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 16.dp, vertical = 12.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Summary(chat, cost)
        if (workspace != null) SettingsGroup { BoundWorkspaceRow(workspace, agent, onOpenWorkspace) }
        else if (workspaceFailed) SettingsGroup {
            OverviewRow(R.drawable.ic_receipt_monitor, stringResource(R.string.overview_workspace),
                stringResource(R.string.overview_unavailable))
        }
        if (overview.repositories.isNotEmpty()) Repositories(overview, onOpenGit)
        if (overview.branches.isNotEmpty()) Branches(overview, onOpenGit)
        if (overview.subagentCount > 0) Subagents(overview, onOpenChat)
        if (attachments.files.isNotEmpty() || attachments.failed) Attachments(attachments, onRetry, onOpenAttachment)
    }
}

@Composable
private fun Summary(chat: ChatSummary, cost: OverviewCostState) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val subagent = chat.parentId != null
    SettingsGroup {
        Box(Modifier.fillMaxWidth().padding(vertical = 8.dp)) {
            if (chat.summaryText != null) MessageMarkdown(chat.summaryText.trim(), style = type.prose.merge(type.bodySmall))
            else Text(stringResource(if (subagent) R.string.overview_summary_pending else R.string.overview_summary_empty),
                style = type.bodySmall, color = colors.contentSecondary)
        }
    }
    val locale = LocalConfiguration.current.locales[0]
    val date = remember(locale) {
        DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM).withLocale(locale).withZone(ZoneId.systemDefault())
    }
    SettingsGroup {
        if (chat.createdAt != null) {
            Detail(R.string.overview_created) { Text(date.format(chat.createdAt), style = type.bodySmall) }
            HorizontalDivider(color = colors.borderDefault)
        }
        Detail(R.string.overview_updated) { Text(date.format(chat.updatedAt), style = type.bodySmall) }
        if (cost != OverviewCostState.Hidden) {
            HorizontalDivider(color = colors.borderDefault)
            val loading = stringResource(R.string.overview_cost_loading)
            Detail(R.string.overview_cost) {
                when (cost) {
                    OverviewCostState.Hidden -> Unit
                    OverviewCostState.Loading -> Box(Modifier.clearAndSetSemantics { contentDescription = loading }) { CoderSpinner() }
                    OverviewCostState.Unavailable -> Text(stringResource(R.string.overview_unavailable), style = type.bodySmall,
                        color = colors.contentSecondary)
                    OverviewCostState.None -> Text("-", style = type.bodySmall)
                    is OverviewCostState.Value -> Text(formatCostMicros(cost.cost.totalCostMicros), style = type.bodySmall)
                }
            }
            val notes = listOfNotNull(
                (cost as? OverviewCostState.Value)?.let { unpricedNote(it.cost) },
                if (subagent && cost is OverviewCostState.Value) stringResource(R.string.overview_cost_subagent) else null,
            )
            for (note in notes) Text(note, Modifier.padding(bottom = 8.dp), style = type.caption, color = colors.contentSecondary)
        }
    }
}

@Composable
private fun Detail(label: Int, value: @Composable () -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 40.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Text(stringResource(label), Modifier.weight(1f), style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentSecondary)
        value()
    }
}

@Composable
private fun BoundWorkspaceRow(workspace: BoundWorkspace, agent: BoundAgent?, onOpen: () -> Unit) {
    var now by remember { mutableStateOf(Instant.now()) }
    LaunchedEffect(Unit) {
        while (true) {
            delay(60_000)
            now = Instant.now()
        }
    }
    // A new deadline can arrive between two ticks.
    val status = remember(workspace, agent, now) { overviewStatus(workspace, agent, Instant.now()) }
    OverviewRow(if (status.warning) R.drawable.ic_error else R.drawable.ic_receipt_monitor, workspace.name,
        status.arg?.let { stringResource(status.label, it) } ?: stringResource(status.label), onClick = onOpen)
}

@Composable
private fun Repositories(overview: ChatOverview, onOpenGit: (GitView) -> Unit) {
    DetailSection(stringResource(R.string.overview_repositories)) {
        OverviewRows(overview.repositories) { repo, _ ->
            val added = repo.files.sumOf { it.additions }
            val deleted = repo.files.sumOf { it.deletions }
            val changed = added > 0 || deleted > 0
            OverviewRow(R.drawable.ic_folder, repo.name, repo.branch.trim().ifEmpty { stringResource(R.string.overview_no_branch) },
                detail = {
                    if (changed) LineCounts(added, deleted)
                    else Text("+0 \u22120", style = CoderTheme.type.mono, color = CoderTheme.colors.contentSecondary)
                },
                onClick = if (changed) ({ onOpenGit(GitView.Working(repo.root)) }) else null)
        }
    }
}

@Composable
private fun Branches(overview: ChatOverview, onOpenGit: (GitView) -> Unit) {
    val colors = CoderTheme.colors
    val count = overview.branches.size
    val counted = if (count == 1) stringResource(R.string.overview_branch_one) else stringResource(R.string.overview_branch_many, count)
    val title = if (overview.repoCount > 1) stringResource(R.string.overview_branch_repos, counted, overview.repoCount) else counted
    DetailSection("$title · ${branchSummary(overview.branches.map { it.state })}") {
        OverviewRows(overview.branches, arrange = { rows ->
            if (overview.namesRepos) rows.groupBy { it.repo }.values.flatten() else rows
        }) { branch, previous ->
            if (overview.namesRepos && (previous == null || previous.repo != branch.repo)) {
                Text(branch.repo?.let(overview::label) ?: stringResource(R.string.overview_unknown_repo),
                    Modifier.padding(top = 8.dp), style = CoderTheme.type.caption, color = colors.contentSecondary)
            }
            val title = branch.number?.let { "#$it ${branch.diff.title?.trim() ?: stringResource(R.string.overview_pull_request)}" }
            OverviewRow(
                when {
                    branch.number == null -> R.drawable.ic_action_copy_branch
                    branch.state == OverviewBranchState.Merged -> R.drawable.ic_git_merge
                    else -> R.drawable.ic_pull_request
                },
                title ?: branch.name ?: stringResource(R.string.overview_no_branch),
                stringResource(branch.state.label),
                tint = when (branch.state) {
                    OverviewBranchState.Merged -> colors.gitMerged
                    OverviewBranchState.Closed -> colors.gitDeleted
                    OverviewBranchState.Changes, OverviewBranchState.Approved, OverviewBranchState.Review -> colors.contentSuccess
                    else -> colors.contentSecondary
                },
                detail = if (branch.number == null || branch.diff.additions + branch.diff.deletions == 0) null
                    else ({ LineCounts(branch.diff.additions, branch.diff.deletions) }),
                onClick = if (branch.selectable) ({ onOpenGit(GitView.Remote(branch.diff.ref)) }) else null)
        }
    }
}

@Composable
private fun branchSummary(states: List<OverviewBranchState>): String {
    val approved = states.count { it == OverviewBranchState.Approved }
    val review = states.count { it == OverviewBranchState.Review || it == OverviewBranchState.Changes }
    val drafts = states.count { it == OverviewBranchState.Draft }
    return when {
        approved > 0 -> stringResource(R.string.overview_branches_approved, approved)
        review > 0 -> stringResource(R.string.overview_branches_review, review)
        drafts == 1 -> stringResource(R.string.overview_branches_draft)
        drafts > 1 -> stringResource(R.string.overview_branches_drafts, drafts)
        OverviewBranchState.Unknown in states -> stringResource(R.string.overview_branches_unknown)
        else -> stringResource(R.string.overview_branches_none)
    }
}

@Composable
private fun Subagents(overview: ChatOverview, onOpen: (String) -> Unit) {
    val count = overview.subagentCount
    DetailSection(when {
        overview.activeSubagents > 0 -> stringResource(R.string.overview_subagents, overview.activeSubagents, count)
        count == 1 -> stringResource(R.string.overview_subagent_idle)
        else -> stringResource(R.string.overview_subagents_idle, count)
    }) {
        overview.subagents.forEachIndexed { index, child ->
            if (index > 0) HorizontalDivider(color = CoderTheme.colors.borderDefault)
            val status = chatStatus(child.status)
            Row(Modifier.fillMaxWidth().clickable(role = Role.Button) { onOpen(child.id) }.heightIn(min = 48.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.size(20.dp).clearAndSetSemantics { if (status != null) contentDescription = status },
                    contentAlignment = Alignment.Center) { ChatStatusSlot(child.status) }
                Text(child.title.ifBlank { stringResource(R.string.overview_untitled_subagent) }, Modifier.weight(1f),
                    style = CoderTheme.type.listTitle, maxLines = 2, overflow = TextOverflow.Ellipsis)
            }
        }
    }
}

@Composable
private fun Attachments(attachments: OverviewAttachments, onRetry: () -> Unit, onOpen: (ChatAttachment) -> Unit) {
    val count = attachments.files.size
    DetailSection(when {
        !attachments.complete -> stringResource(R.string.overview_attachments)
        count == 1 -> stringResource(R.string.overview_attachment_one)
        else -> stringResource(R.string.overview_attachment_many, count)
    }) {
        OverviewRows(attachments.files) { file, _ ->
            OverviewRow(R.drawable.ic_receipt_file_text, file.displayName(), onClick = { onOpen(file) })
        }
        if (attachments.failed) Row(Modifier.fillMaxWidth().heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(stringResource(R.string.overview_attachments_failed), Modifier.weight(1f), style = CoderTheme.type.bodySmall,
                color = CoderTheme.colors.contentSecondary)
            TextButton(onClick = onRetry, enabled = !attachments.loading) { Text(stringResource(R.string.chat_retry)) }
        }
    }
}

@Composable
private fun <T> ColumnScope.OverviewRows(items: List<T>, arrange: (List<T>) -> List<T> = { it },
    row: @Composable (item: T, previous: T?) -> Unit) {
    var expanded by rememberSaveable { mutableStateOf(false) }
    val divider = CoderTheme.colors.borderDefault
    val rows = arrange(if (expanded) items else items.take(collapsedRows))
    rows.forEachIndexed { index, item ->
        if (index > 0) HorizontalDivider(color = divider)
        row(item, rows.getOrNull(index - 1))
    }
    if (items.size > collapsedRows) {
        HorizontalDivider(color = divider)
        Box(Modifier.fillMaxWidth().clickable(role = Role.Button) { expanded = !expanded }.heightIn(min = 48.dp),
            contentAlignment = Alignment.CenterStart) {
            Text(if (expanded) stringResource(R.string.overview_show_fewer)
                else stringResource(R.string.overview_show_more, items.size - collapsedRows),
                style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentLink)
        }
    }
}

@Composable
private fun OverviewRow(icon: Int, label: String, subtitle: String? = null, tint: Color = CoderTheme.colors.contentSecondary,
    detail: (@Composable () -> Unit)? = null, onClick: (() -> Unit)? = null) {
    val lines = if (onClick == null) Int.MAX_VALUE else 2
    Row(Modifier.fillMaxWidth().then(if (onClick == null) Modifier else Modifier.clickable(role = Role.Button, onClick = onClick))
        .heightIn(min = 48.dp).padding(vertical = 6.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(painterResource(icon), null, Modifier.size(20.dp), tint = tint)
        Column(Modifier.weight(1f)) {
            Text(label, style = CoderTheme.type.listTitle, maxLines = lines, overflow = TextOverflow.Ellipsis)
            if (subtitle != null) Text(subtitle, style = CoderTheme.type.caption, color = CoderTheme.colors.contentSecondary,
                maxLines = lines, overflow = TextOverflow.Ellipsis)
        }
        detail?.invoke()
    }
}
