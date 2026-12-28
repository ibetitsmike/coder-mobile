package com.coder.agents.ui

import android.content.ClipData
import android.content.ClipboardManager
import android.widget.Toast
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.coder.agents.R
import com.coder.agents.automations.Automation
import com.coder.agents.automations.AutomationKind
import com.coder.agents.automations.AutomationRef
import com.coder.agents.automations.LinkedAutomations
import com.coder.agents.chats.ChatSummary
import com.coder.agents.chats.pullRequest
import com.coder.agents.conversation.AddedFile
import com.coder.agents.conversation.BoundAgent
import com.coder.agents.conversation.BoundWorkspace
import com.coder.agents.conversation.CollapsedSections
import com.coder.agents.conversation.ConversationFeed
import com.coder.agents.conversation.ConversationView
import com.coder.agents.conversation.OverviewCostState
import com.coder.agents.conversation.OverviewSection
import com.coder.agents.conversation.formatCostMicros
import com.coder.agents.conversation.loadedAttachments
import com.coder.agents.conversation.moving
import com.coder.agents.conversation.rasterImage
import com.coder.agents.git.GitView
import com.coder.agents.git.WorkingTree
import com.coder.agents.ui.theme.CoderTheme
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import okhttp3.HttpUrl

private const val collapsedRows = 3
private const val collapsedPictures = 6
private const val collapsedAutomations = 5

internal data class OverviewAutomationRow(
    val automation: Automation,
    val created: Boolean,
) {
    val icon: Int get() = if (automation.kind == AutomationKind.Schedule)
        R.drawable.ic_clock else R.drawable.ic_notice_bolt
    val kindLabel: Int get() = if (automation.kind == AutomationKind.Schedule)
        R.string.overview_automation_scheduled else R.string.automations_event
    val subtitles: List<Int> get() = buildList {
        if (created) add(R.string.overview_automation_created)
        if (!automation.enabled) add(R.string.automations_paused)
    }
}

internal fun overviewAutomationRow(automation: Automation, chat: ChatSummary) =
    OverviewAutomationRow(automation, automation.id == chat.automationId)

internal fun linkedAutomationsVisible(rows: List<Automation>?, failed: Boolean) =
    !rows.isNullOrEmpty() || (rows == null && failed)

internal class OverviewAttachments(
    val files: List<AddedFile>,
    private val owner: String?,
    val ownerName: String?,
    viewer: String,
    val complete: Boolean,
    val failed: Boolean = false,
    val loading: Boolean = false,
) {
    private val all = files.map { it.source(owner, viewer) }
    /** Who added each file, or null when all have one source. */
    val sources = all.takeIf { it.distinct().size > 1 }
    /** What the filter offers, null for all files. Empty when all files have one source. */
    val choices: List<FileSource?> = if (sources == null) emptyList() else listOf(null) + FileSource.entries.filter { it in sources }

    /** The chosen source, or null for all files once it has none left. */
    fun active(chosen: FileSource?) = chosen?.takeIf { it in choices }

    /** The indices in [files] that [source] added. */
    fun listed(source: FileSource?) = files.indices.filter { source == null || all[it] == source }

    fun byOwner(index: Int) = (files[index].createdBy ?: owner) == owner
}

@Composable
internal fun ChatOverviewTab(feed: ConversationFeed, view: ConversationView, chat: ChatSummary, working: WorkingTree,
    onOpenWorkspace: (String) -> Unit, onOpenGit: (GitView) -> Unit) {
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val history = view.history
    val oldest = if (history?.hasMore == true) history.messages.firstOrNull()?.id else null
    var attempt by remember { mutableIntStateOf(0) }
    var automationAttempt by remember { mutableIntStateOf(0) }
    val online by feed.session.online.collectAsState()
    val offered = feed.automationsOffered
    val chatKey = chat.id to chat.organizationId to chat.automationId
    LaunchedEffect(lifecycle, oldest, attempt) { lifecycle.repeatOnStart { feed.earlierAttachments.load(oldest) } }
    LaunchedEffect(lifecycle, chatKey, offered, online, automationAttempt) {
        lifecycle.repeatOnStart { feed.linkedAutomations.load(chat) }
    }
    val idleSince = chat.updatedAt.takeUnless { chat.status.working }
    LaunchedEffect(lifecycle, chat.costTreeId, idleSince) {
        lifecycle.repeatOnStart { feed.cost.load(chat.costTreeId, idleSince) }
    }
    val loaded = remember(history?.messages) { loadedAttachments(history?.messages.orEmpty()) }
    val earlier = feed.earlierAttachments
    val openChat = LocalOpenChat.current
    val openAutomation = LocalOpenAutomation.current
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    ChatOverviewView(
        remember(chat, working, history?.subagentStatus) { ChatOverview(chat, working, history?.subagentStatus.orEmpty()) },
        chat, view.workspace, view.workspace?.agents?.get(view.record?.agent),
        workspaceFailed = view.workspaceFailed && view.record?.workspaceId != null,
        cost = feed.cost.state(chat.costTreeId),
        attachments = OverviewAttachments(loaded + earlier.files.orEmpty(),
            chat.ownerId, view.record?.settings?.ownerLabel, feed.userId,
            complete = history != null && (oldest == null || earlier.files != null), earlier.failed, earlier.loading),
        onRetry = { attempt++ },
        automations = feed.linkedAutomations,
        onRetryAutomations = { automationAttempt++ },
        onOpenAutomation = { ref ->
            feed.git.panel.value = null
            openAutomation?.invoke(ref)
        },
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
        order = view.preferences.overviewOrder,
        collapsed = feed.collapsedSections,
        onOrder = { order ->
            scope.launch {
                if (!feed.saveOverviewOrder(order)) Toast.makeText(context, R.string.overview_order_failed, Toast.LENGTH_SHORT).show()
            }
        },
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
    // Null on a server that does not save it, where the sections cannot move.
    order: List<OverviewSection>?,
    collapsed: CollapsedSections,
    onOrder: (List<OverviewSection>) -> Unit,
    automations: LinkedAutomations? = null,
    onRetryAutomations: () -> Unit = {},
    onOpenAutomation: (AutomationRef) -> Unit = {},
) {
    var chosen by rememberSaveable { mutableStateOf<FileSource?>(null) }
    val source = attachments.active(chosen)
    // Files can be missing only because the earlier ones are still loading.
    LaunchedEffect(source, attachments.complete) { if (attachments.complete) chosen = source }
    Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 16.dp, vertical = 12.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Summary(chat, cost)
        if (workspace != null) SettingsGroup { BoundWorkspaceRow(workspace, agent, onOpenWorkspace) }
        else if (workspaceFailed) SettingsGroup {
            OverviewRow(R.drawable.ic_receipt_monitor, stringResource(R.string.overview_workspace),
                stringResource(R.string.overview_unavailable))
        }
        val shown = overview.sections(
            order, attachments = attachments.files.isNotEmpty() || attachments.failed,
            automations = linkedAutomationsVisible(automations?.rows, automations?.failed == true),
        )
        for (section in shown) key(section) {
            Column(Modifier.fillMaxWidth()) {
                val closed = section in collapsed
                SectionHeader(section, overview.title(section, attachments), closed, { collapsed.toggle(section) },
                    canMove = order != null && shown.size > 1,
                    up = order?.moving(section, -1, shown)?.let { { onOrder(it) } },
                    down = order?.moving(section, 1, shown)?.let { { onOrder(it) } }) {
                        if (section == OverviewSection.Attachments && !closed) SourceFilter(attachments, source) { chosen = it }
                    }
                if (!closed) SettingsGroup {
                    when (section) {
                        OverviewSection.Automations -> Automations(
                            automations?.rows?.map { overviewAutomationRow(it, chat) },
                            failed = automations?.failed == true, loading = automations?.loading == true,
                            onRetry = onRetryAutomations, onOpen = onOpenAutomation,
                        )
                        OverviewSection.Repositories -> Repositories(overview, onOpenGit)
                        OverviewSection.Branches -> Branches(overview, onOpenGit)
                        OverviewSection.Subagents -> Subagents(overview, onOpenChat)
                        OverviewSection.Attachments -> Attachments(attachments, source, onRetry)
                    }
                }
            }
        }
    }
}

private val OverviewSection.label get() = when (this) {
    OverviewSection.Automations -> R.string.automations_title
    OverviewSection.Repositories -> R.string.overview_repositories
    OverviewSection.Branches -> R.string.overview_branches
    OverviewSection.Subagents -> R.string.overview_subagents_name
    OverviewSection.Attachments -> R.string.overview_attachments
}

private val FileSource?.label get() = when (this) {
    null -> R.string.overview_source_all
    FileSource.You -> R.string.overview_source_you
    FileSource.Team -> R.string.overview_source_team
    FileSource.Agent -> R.string.overview_source_agent
}

@Composable
private fun SectionHeader(section: OverviewSection, title: String, collapsed: Boolean, onToggle: () -> Unit,
    canMove: Boolean, up: (() -> Unit)?, down: (() -> Unit)?,
    action: @Composable () -> Unit) {
    val colors = CoderTheme.colors
    val state = stringResource(if (collapsed) R.string.receipt_collapsed else R.string.receipt_expanded)
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Row(Modifier.weight(1f).clickable(role = Role.Button, onClick = onToggle).heightIn(min = 48.dp).padding(horizontal = 4.dp)
            .semantics {
                heading()
                stateDescription = state
            }, horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
            Chevron(!collapsed)
            Text(title, style = CoderTheme.type.label, color = colors.contentSecondary)
        }
        action()
        if (canMove) Box {
            var open by remember { mutableStateOf(false) }
            IconButton(onClick = { open = true }) {
                Icon(painterResource(R.drawable.ic_reorder), stringResource(R.string.overview_reorder, stringResource(section.label)),
                    Modifier.size(20.dp), tint = colors.contentSecondary)
            }
            DropdownMenu(expanded = open, onDismissRequest = { open = false }, containerColor = colors.surfaceRaised) {
                for ((label, icon, move) in listOf(Triple(R.string.action_move_up, R.drawable.ic_up, up),
                    Triple(R.string.action_move_down, R.drawable.ic_down, down))) {
                    DropdownMenuItem(text = { Text(stringResource(label), style = CoderTheme.type.body) }, enabled = move != null,
                        leadingIcon = { Icon(painterResource(icon), null, Modifier.size(20.dp)) }, onClick = {
                            open = false
                            move?.invoke()
                        })
                }
            }
        }
    }
}

@Composable
private fun SourceFilter(attachments: OverviewAttachments, current: FileSource?, onChoose: (FileSource?) -> Unit) {
    if (attachments.choices.isEmpty()) return
    val label = stringResource(current.label)
    val description = stringResource(R.string.overview_filter, label)
    var open by remember { mutableStateOf(false) }
    Box {
        Row(Modifier.heightIn(min = 48.dp).clip(RoundedCornerShape(8.dp))
            .clickable(role = Role.DropdownList) { open = true }
            .semantics { contentDescription = description }.padding(horizontal = 8.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Icon(painterResource(R.drawable.ic_filter), null, Modifier.size(16.dp),
                tint = CoderTheme.colors.contentSecondary)
            Text(label, Modifier.clearAndSetSemantics {}, style = CoderTheme.type.label,
                color = CoderTheme.colors.contentSecondary)
        }
        AgentMenu(open, onDismissRequest = { open = false }) {
            for (choice in attachments.choices) DropdownMenuItem(
                text = { Text(stringResource(choice.label), style = CoderTheme.type.body) },
                modifier = Modifier.semantics { selected = choice == current },
                trailingIcon = {
                    Row(verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        if (attachments.complete) Text(attachments.listed(choice).size.toString(),
                            style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentSecondary)
                        Box(Modifier.size(20.dp)) {
                            if (choice == current) Icon(painterResource(R.drawable.ic_check), null, Modifier.size(20.dp))
                        }
                    }
                },
                onClick = { open = false; onChoose(choice) })
        }
    }
}

@Composable
private fun ChatOverview.title(section: OverviewSection, attachments: OverviewAttachments): String = when (section) {
    OverviewSection.Automations -> stringResource(section.label)
    OverviewSection.Branches -> {
        val count = branches.size
        val counted = if (count == 1) stringResource(R.string.overview_branch_one) else stringResource(R.string.overview_branch_many, count)
        val title = if (repoCount > 1) stringResource(R.string.overview_branch_repos, counted, repoCount) else counted
        "$title · ${branchSummary(branches.map { it.state })}"
    }
    OverviewSection.Subagents -> when {
        idleSubagents && subagentCount == 1 -> stringResource(R.string.overview_subagent_idle)
        idleSubagents -> stringResource(R.string.overview_subagents_idle, subagentCount)
        else -> stringResource(R.string.overview_subagents, activeSubagents, subagentCount)
    }
    OverviewSection.Attachments -> when {
        !attachments.complete -> stringResource(section.label)
        attachments.files.size == 1 -> stringResource(R.string.overview_attachment_one)
        else -> stringResource(R.string.overview_attachment_many, attachments.files.size)
    }
    OverviewSection.Repositories -> stringResource(section.label)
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
internal fun boundStatus(workspace: BoundWorkspace, agent: BoundAgent?): OverviewStatus {
    var now by remember { mutableStateOf(Instant.now()) }
    LaunchedEffect(Unit) {
        while (true) {
            delay(60_000)
            now = Instant.now()
        }
    }
    // A new deadline can arrive between two ticks.
    return remember(workspace, agent, now) { overviewStatus(workspace, agent, Instant.now()) }
}

@Composable
internal fun OverviewStatus.text() = arg?.let { stringResource(label, it) } ?: stringResource(label)

@Composable
private fun BoundWorkspaceRow(workspace: BoundWorkspace, agent: BoundAgent?, onOpen: () -> Unit) {
    val status = boundStatus(workspace, agent)
    OverviewRow(if (status.warning) R.drawable.ic_error else R.drawable.ic_receipt_monitor, workspace.name,
        status.text(), onClick = onOpen)
}

@Composable
private fun ColumnScope.Repositories(overview: ChatOverview, onOpenGit: (GitView) -> Unit) {
    OverviewRows(overview.repositories) { repo, _ ->
        val added = repo.files.sumOf { it.additions }
        val deleted = repo.files.sumOf { it.deletions }
        val changed = added > 0 || deleted > 0
        OverviewRow(R.drawable.ic_folder, repo.name, if (overview.lastKnownRepositories)
            stringResource(R.string.overview_repository_last_known)
        else repo.branch.trim().ifEmpty { stringResource(R.string.overview_no_branch) },
            detail = if (overview.lastKnownRepositories) null else ({
                if (changed) LineCounts(added, deleted)
                else Text("+0 \u22120", style = CoderTheme.type.mono, color = CoderTheme.colors.contentSecondary)
            }),
            onClick = if (changed && !overview.lastKnownRepositories) ({ onOpenGit(GitView.Working(repo.root)) }) else null)
    }
}

@Composable
private fun ColumnScope.Branches(overview: ChatOverview, onOpenGit: (GitView) -> Unit) {
    val colors = CoderTheme.colors
    OverviewRows(overview.branches) { branch, previous ->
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
            onClick = if (branch.selectable) ({ onOpenGit(GitView.Remote(branch.diff.ref)) }) else null,
            actions = branch.diff.pullRequest?.let { pullRequestActions(it) }.orEmpty())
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
private fun ColumnScope.Subagents(overview: ChatOverview, onOpen: (String) -> Unit) {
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

@Composable
private fun OverviewAttachments.caption(index: Int): String? = when (sources?.get(index)) {
    null -> null
    FileSource.You -> stringResource(R.string.overview_added_by_you)
    FileSource.Agent -> stringResource(R.string.overview_created_by_agent)
    FileSource.Team -> if (ownerName != null && byOwner(index)) stringResource(R.string.overview_added_by, ownerName)
        else stringResource(R.string.overview_added_by_team)
}

@Composable
private fun ColumnScope.Automations(
    rows: List<OverviewAutomationRow>?,
    failed: Boolean,
    loading: Boolean,
    onRetry: () -> Unit,
    onOpen: (AutomationRef) -> Unit,
) {
    if (rows.isNullOrEmpty()) {
        if (failed) Row(Modifier.fillMaxWidth().heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(stringResource(R.string.overview_automations_failed), Modifier.weight(1f),
                style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentSecondary)
            TextButton(onClick = onRetry, enabled = !loading) { Text(stringResource(R.string.chat_retry)) }
        }
        return
    }
    var expanded by rememberSaveable { mutableStateOf(false) }
    val shown = if (expanded) rows else rows.take(collapsedAutomations)
    DividedRows(shown) { row, _ ->
        val created = if (row.created) stringResource(R.string.overview_automation_created) else null
        val paused = if (!row.automation.enabled) stringResource(R.string.automations_paused) else null
        val subtitle = listOfNotNull(created, paused).joinToString("\n").ifEmpty { null }
        OverviewRow(row.icon, row.automation.name, subtitle = subtitle,
            iconDescription = stringResource(row.kindLabel),
            onClick = { onOpen(AutomationRef(row.automation.organizationId, row.automation.id)) })
    }
    ShowMore(expanded, rows.size - collapsedAutomations, all = rows.size) { expanded = !expanded }
}

@Composable
private fun ColumnScope.Attachments(attachments: OverviewAttachments, source: FileSource?, onRetry: () -> Unit) {
    val files = rememberStoredFiles(attachments.files.map { it.file })
    val open = rememberFileOpener()
    var expanded by rememberSaveable { mutableStateOf(false) }
    val listed = if (files.isEmpty()) emptyList() else attachments.listed(source)
    val (pictures, others) = listed.partition { files[it].media.rasterImage }
    val shown = listed.map { files[it] }
    Gallery(if (expanded) pictures else pictures.take(collapsedPictures)) { index, size ->
        Picture(files[index], size, attachments.sources?.get(index), attachments.caption(index)) { open(shown, files[index]) }
    }
    DividedRows(if (expanded) others else others.take(collapsedRows)) { index, _ ->
        val file = files[index]
        OverviewRow({ FileTile(file, rememberPreview(file, thumbnail = true), 32.dp) }, file.displayName(),
            attachments.caption(index), onClick = { open(shown, files[index]) })
    }
    val hidden = maxOf(pictures.size - collapsedPictures, 0) + maxOf(others.size - collapsedRows, 0)
    ShowMore(expanded, hidden) { expanded = !expanded }
    if (attachments.failed) Row(Modifier.fillMaxWidth().heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(stringResource(R.string.overview_attachments_failed), Modifier.weight(1f), style = CoderTheme.type.bodySmall,
            color = CoderTheme.colors.contentSecondary)
        TextButton(onClick = onRetry, enabled = !attachments.loading) { Text(stringResource(R.string.chat_retry)) }
    }
}

@Composable
private fun Gallery(items: List<Int>, tile: @Composable (Int, Dp) -> Unit) {
    if (items.isEmpty()) return
    val gap = 6.dp
    BoxWithConstraints(Modifier.fillMaxWidth().padding(vertical = 8.dp)) {
        // Three on a phone, and no huge pictures in a wide panel.
        val columns = maxOf(3, (maxWidth / 128.dp).toInt())
        val size = (maxWidth - gap * (columns - 1)) / columns
        Column(verticalArrangement = Arrangement.spacedBy(gap)) {
            for (row in items.chunked(columns)) {
                Row(horizontalArrangement = Arrangement.spacedBy(gap)) {
                    for (index in row) tile(index, size)
                }
            }
        }
    }
}

@Composable
private fun Picture(file: ViewerFile, size: Dp, source: FileSource?, caption: String?, onClick: () -> Unit) {
    val description = stringResource(R.string.attach_view, file.displayName()) + (caption?.let { ", $it" } ?: "")
    val shape = RoundedCornerShape(8.dp)
    val label = source?.let { stringResource(it.label) }
    Box(
        Modifier.size(size).clip(shape)
            .clickable(role = Role.Button, onClick = onClick)
            .semantics { contentDescription = description }
    ) {
        FileTile(file, rememberPreview(file, thumbnail = true), size, shape)
        if (label != null) Text(
            label,
            Modifier.align(Alignment.BottomStart).padding(4.dp)
                .background(CoderTheme.colors.surfaceSecondary, RoundedCornerShape(4.dp))
                .padding(horizontal = 6.dp, vertical = 2.dp)
                .clearAndSetSemantics {},
            style = CoderTheme.type.caption.copy(fontSize = 11.sp),
            color = CoderTheme.colors.contentPrimary,
            maxLines = 1
        )
    }
}

@Composable
private fun <T> DividedRows(items: List<T>, row: @Composable (item: T, previous: T?) -> Unit) {
    items.forEachIndexed { index, item ->
        if (index > 0) HorizontalDivider(color = CoderTheme.colors.borderDefault)
        row(item, items.getOrNull(index - 1))
    }
}

@Composable
private fun ShowMore(expanded: Boolean, hidden: Int, all: Int? = null, onToggle: () -> Unit) {
    if (hidden <= 0) return
    HorizontalDivider(color = CoderTheme.colors.borderDefault)
    Box(
        Modifier.fillMaxWidth().clickable(role = Role.Button, onClick = onToggle).heightIn(min = 48.dp),
        contentAlignment = Alignment.CenterStart
    ) {
        Text(
            if (expanded) stringResource(R.string.overview_show_fewer)
            else all?.let { stringResource(R.string.overview_show_all, it) }
                ?: stringResource(R.string.overview_show_more, hidden),
            style = CoderTheme.type.bodySmall,
            color = CoderTheme.colors.contentLink
        )
    }
}

@Composable
private fun <T> ColumnScope.OverviewRows(items: List<T>, row: @Composable (item: T, previous: T?) -> Unit) {
    var expanded by rememberSaveable { mutableStateOf(false) }
    val rows = if (expanded) items else items.take(collapsedRows)
    DividedRows(rows, row)
    ShowMore(expanded, items.size - collapsedRows) { expanded = !expanded }
}

@Composable
private fun OverviewRow(icon: Int, label: String, subtitle: String? = null, tint: Color = CoderTheme.colors.contentSecondary,
    detail: (@Composable () -> Unit)? = null, onClick: (() -> Unit)? = null, actions: List<RowAction> = emptyList(),
    iconDescription: String? = null) =
    OverviewRow({ Icon(painterResource(icon), iconDescription, Modifier.size(20.dp), tint = tint) },
        label, subtitle, detail, onClick, actions)

private class RowAction(val label: String, val icon: Int, val run: () -> Unit)

/** OverviewPullRequestMenu.tsx. */
@Composable
private fun pullRequestActions(link: HttpUrl): List<RowAction> {
    val context = LocalContext.current
    val copy = stringResource(R.string.share_copy_link)
    return listOf(
        RowAction(stringResource(R.string.overview_open_pull_request), R.drawable.ic_external) { context.openWebLink(link) },
        RowAction(copy, R.drawable.ic_copy_message) {
            context.getSystemService(ClipboardManager::class.java).setPrimaryClip(ClipData.newPlainText(copy, link.toString()))
        })
}

// Hold the row for its actions.
@Composable
private fun OverviewRow(leading: @Composable () -> Unit, label: String, subtitle: String? = null,
    detail: (@Composable () -> Unit)? = null, onClick: (() -> Unit)? = null, actions: List<RowAction> = emptyList()) {
    val lines = if (onClick == null) Int.MAX_VALUE else 2
    var menu by remember { mutableStateOf(false) }
    val gestures = when {
        actions.isNotEmpty() -> Modifier.combinedClickable(role = Role.Button, onLongClick = { menu = true },
            onClick = onClick ?: { menu = true })
            .semantics { customActions = actions.map { CustomAccessibilityAction(it.label) { it.run(); true } } }
        onClick != null -> Modifier.clickable(role = Role.Button, onClick = onClick)
        else -> Modifier
    }
    Box {
        Row(Modifier.fillMaxWidth().then(gestures).heightIn(min = 48.dp).padding(vertical = 6.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
            leading()
            Column(Modifier.weight(1f)) {
                Text(label, style = CoderTheme.type.listTitle, maxLines = lines, overflow = TextOverflow.Ellipsis)
                if (subtitle != null) Text(subtitle, style = CoderTheme.type.caption, color = CoderTheme.colors.contentSecondary,
                    maxLines = lines, overflow = TextOverflow.Ellipsis)
            }
            detail?.invoke()
        }
        DropdownMenu(expanded = menu, onDismissRequest = { menu = false }, containerColor = CoderTheme.colors.surfaceRaised) {
            for (action in actions) DropdownMenuItem(text = { Text(action.label, style = CoderTheme.type.body) },
                leadingIcon = { Icon(painterResource(action.icon), null, Modifier.size(20.dp)) }, onClick = {
                    menu = false
                    action.run()
                })
        }
    }
}
