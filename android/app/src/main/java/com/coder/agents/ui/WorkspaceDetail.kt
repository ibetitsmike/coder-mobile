package com.coder.agents.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.runtime.retain.retain
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.conversation.Overflow
import com.coder.agents.ui.theme.CoderTheme
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.coder.agents.workspaces.SharingAccess
import com.coder.agents.workspaces.TimelineStage
import com.coder.agents.workspaces.Workspace
import com.coder.agents.workspaces.WorkspaceAction
import com.coder.agents.workspaces.WorkspaceNoticeData
import com.coder.agents.workspaces.Autostop
import com.coder.agents.workspaces.WorkspaceController
import com.coder.agents.workspaces.WorkspaceDetailFeed
import com.coder.agents.workspaces.WorkspaceSchedule
import com.coder.agents.workspaces.WorkspaceSharingModel
import com.coder.agents.workspaces.autostop
import com.coder.agents.workspaces.deadlineMessage
import com.coder.agents.workspaces.logText
import com.coder.agents.workspaces.showsPorts
import com.coder.agents.workspaces.expectedTimings
import com.coder.agents.workspaces.timeLeft
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import kotlinx.coroutines.CancellationException

@Composable
internal fun WorkspaceDetail(
    controller: WorkspaceController,
    detail: WorkspaceDetailFeed,
    offline: Boolean,
    row: Workspace,
    now: Instant,
    onBack: () -> Unit,
    onChat: (String) -> Unit,
    controls: @Composable () -> Unit,
    available: List<WorkspaceAction>,
    onNotice: (WorkspaceAction) -> Unit,
    dashboard: (String?) -> Unit,
    schedule: @Composable () -> Unit,
    links: @Composable () -> Unit,
    selection: WorkspaceSelection,
    onDebug: ((String) -> Unit)?,
) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val feed = controller.feed
    val logs = LocalWorkspaceLogs.current
    var history by rememberSaveable(row.id) { mutableStateOf(false) }
    var stage by retain(row.build.id) { mutableStateOf<TimelineStage?>(null) }
    BackHandler(onBack = onBack)
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    var noticeData by remember(row.id, detail) { mutableStateOf(WorkspaceNoticeData()) }
    // A build can change the parameters that resolve-autostart checks.
    LaunchedEffect(lifecycle, detail, row.id, row.build.id, row.activeVersion, row.outdated, row.requiresUpdate,
        row.autostartSchedule, row.dormant) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            try {
                noticeData = detail.notices(row, noticeData)
            } catch (e: CancellationException) {
                throw e
            }
        }
    }
    var attempt by remember(row.id) { mutableIntStateOf(0) }
    LaunchedEffect(lifecycle, row.id, attempt) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            try {
                detail.run(row.id)
            } catch (e: CancellationException) {
                throw e
            }
        }
    }
    val wide = with(LocalDensity.current) { LocalWindowInfo.current.containerSize.width.toDp() >= railThreshold }
    val logsAgent = row.agents.firstOrNull { it.id == selection.logs }
    if (logsAgent != null) {
        val model = remember(logsAgent.id, detail) { detail.startupLogs(logsAgent.id) }
        if (wide) AgentLogsSheet(logsAgent, model, onBack = { selection.logs = null })
        else {
            AgentLogsScreen(logsAgent, model, onBack = { selection.logs = null })
            return
        }
    }
    controller.form?.takeIf { it.row.id == row.id }?.let { form ->
        WorkspaceParametersPage(controller, form, row, wide, dashboard)
        if (!wide) return
    }
    Column(Modifier.fillMaxSize()) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = onBack) {
                Icon(painterResource(R.drawable.ic_back), stringResource(R.string.back))
            }
            Text(stringResource(R.string.workspaces_title), Modifier.weight(1f), style = type.listTitle,
                maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (row.ownerId == controller.userId) IconButton(onClick = { controller.submitFavorite(row, detail) }, enabled = !offline) {
                Icon(painterResource(if (row.favorite) R.drawable.ic_star_filled else R.drawable.ic_star),
                    stringResource(if (row.favorite) R.string.ws_unfavorite else R.string.ws_favorite))
            }
            IconButton(onClick = feed::refresh, enabled = !feed.loading) {
                Icon(painterResource(R.drawable.ic_git_refresh), stringResource(R.string.git_refresh))
            }
        }
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(bottom = 20.dp)) {
            Column(Modifier.fillMaxWidth().padding(20.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(row.displayName(controller.userId), Modifier.semantics { heading() }, style = type.title)
                Text(row.template, style = type.body, color = colors.contentSecondary)
                FlowRow(itemVerticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    WorkspaceStatusBadge(row.build.status, stale = offline)
                    if (!row.health.healthy) Text(stringResource(R.string.ws_unhealthy), style = type.label, color = colors.contentWarning)
                    if (row.dormant) Text(stringResource(R.string.ws_dormant), style = type.label, color = colors.contentWarning)
                    if (row.outdated) Text(stringResource(R.string.ws_filter_outdated), style = type.label, color = colors.contentLink)
                }
                WorkspaceNoticesView(row, noticeData, available, controller.busy(row.id), now, onNotice)
                row.build.error?.let {
                    Text(it, style = type.bodySmall, color = colors.contentDestructive)
                    if (onDebug != null) PageAction(R.drawable.ic_agents, stringResource(R.string.ws_debug), filled = false) { onDebug(row.build.id) }
                }
                detail.failure?.takeUnless { offline }?.let { WorkspaceError(it, retry = { attempt++ }) }
                controls()
            }
            Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp), verticalArrangement = Arrangement.spacedBy(20.dp)) {
                schedule()
                for (agent in row.agents) AgentSections(detail, row, agent,
                    onStartupLogs = { selection.logs = agent.id },
                    onTerminal = if (!controller.hasTerminal) null else { app ->
                        controller.openTerminal(row, agent, app.name ?: app.slug, app.command)
                    }, onPorts = { selection.ports = agent.id },
                    onFiles = if (controller.hasFiles) ({ controller.openFiles(row, agent) }) else null)
                BuildTimelineSection(controller.builds, row.build, row.agents.expectedTimings(latest = true)) { stage = it }
                row.chatId?.let { chat ->
                    DetailSection(stringResource(R.string.ws_chats)) {
                        DetailLink(stringResource(R.string.ws_open_chat), onClick = { onChat(chat) },
                            icon = { DetailIcon(R.drawable.ic_agents) }) { Chevron(false) }
                    }
                }
                val build = row.build
                var retries by remember(build.id) { mutableIntStateOf(0) }
                DetailSection(stringResource(R.string.ws_build_log), outlined = true, trailing = {
                    ShareLogButton(build.logFile(row.name)) { controller.builds.logs(build).logText() }
                    TextButton(onClick = { history = true }) { Text(stringResource(R.string.ws_history), style = type.button) }
                }) {
                    if (logs != null) key(build.id, retries) {
                        BuildSection(logs, build.id, if (build.logsOverflowed) Overflow.Truncated else Overflow.None,
                            build.active, viewportLines = 16, retry = { retries++ })
                    }
                }
                WorkspaceFacts(row, controller.userId, detail.ssh, now)
                links()
            }
        }
    }
    val portsFor = row.agents.firstOrNull { it.id == selection.ports && it.showsPorts(detail.appHost) }
    val portsHost = portsFor?.let { detail.forwardHost(row, it) }
    if (portsFor != null && portsHost != null) {
        PortsSheet(detail.openPorts(row, portsFor, portsHost)) {
            selection.ports = null
            detail.closePorts(portsFor.id)
        }
    }
    val sharing = selection.sharing
    val organization = row.organizationId
    if (sharing != null && organization != null) {
        val model = retain(row.id) { WorkspaceSharingModel(controller.builds, row.id, organization, sharing == SharingAccess.Manage) }
        WorkspaceSharingSheet(model) { selection.sharing = null }
    }
    stage?.let { TimelineStageSheet(it) { stage = null } }
    if (history) BuildHistorySheet(controller.builds, row, now) { history = false }
}

// Shown only while the workspace is on and has a deadline
// (WorkspaceScheduleControls.tsx:292-308).
@Composable
internal fun ScheduleSection(row: Workspace, now: Instant, canUpdate: Boolean, onExtend: (Long) -> Unit) {
    val deadline = WorkspaceSchedule.deadline(row) ?: return
    val colors = CoderTheme.colors
    val stop = autostop(row, deadline, now)
    val left = timeLeft(now, deadline)
    SettingsGroup {
        FlowRow(Modifier.fillMaxWidth().padding(vertical = 8.dp), itemVerticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Row(Modifier.weight(1f).widthIn(min = 160.dp).heightIn(min = 48.dp).semantics(mergeDescendants = true) {},
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                DetailIcon(R.drawable.ic_clock)
                Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(stringResource(R.string.ws_schedule_stops_at, DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT)
                        .format(deadline.atZone(ZoneId.systemDefault()))), style = CoderTheme.type.listTitle)
                    Text(when (stop) {
                        Autostop.RequiredSoon -> stringResource(R.string.ws_schedule_required_soon)
                        Autostop.ShuttingDown -> stringResource(R.string.ws_schedule_shutting_down)
                        Autostop.StopSoon, Autostop.Stop -> stringResource(left.span.stopIn, left.count)
                    }, style = CoderTheme.type.caption, color =
                        if (stop == Autostop.RequiredSoon || stop == Autostop.StopSoon) colors.contentDestructive else colors.contentSecondary)
                }
            }
            if (canUpdate) Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedButton(onClick = { onExtend(-1) }, Modifier.width(48.dp), contentPadding = PaddingValues(0.dp),
                    enabled = WorkspaceSchedule.canSubtractHour(deadline, now)) {
                    Icon(painterResource(R.drawable.ic_minus), stringResource(R.string.ws_schedule_subtract_hour), Modifier.size(20.dp))
                }
                OutlinedButton(onClick = { onExtend(1) }, enabled = WorkspaceSchedule.canAddHour(deadline, row)) {
                    Text(stringResource(R.string.ws_schedule_add_hour), style = CoderTheme.type.button)
                }
            }
        }
        // Hide the reason without a server deadline change or known time, or while
        // the workspace is shutting down. A required stop keeps its reason after the stop time.
        if (stop != Autostop.ShuttingDown) row.build.deadlineChange?.let { change ->
            deadlineMessage(change, row.template, stop == Autostop.RequiredSoon, now, noticeFormat(LocalContext.current))
        }?.let {
            Text(it, Modifier.padding(start = 32.dp, bottom = 12.dp), style = CoderTheme.type.caption, color = colors.contentSecondary)
        }
    }
}
