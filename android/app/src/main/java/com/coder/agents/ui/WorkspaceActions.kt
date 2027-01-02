package com.coder.agents.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.retain.retain
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.disabled
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.coder.agents.R
import com.coder.agents.auth.HttpFailure
import com.coder.agents.auth.deploymentUnreachable
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.workspaces.*
import com.coder.agents.workspaces.BuildStatus
import java.time.Instant
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.flowOf

private val WorkspaceAction.label get() = when (this) {
    WorkspaceAction.Activate -> R.string.ws_activate
    WorkspaceAction.Start -> R.string.ws_start
    WorkspaceAction.Stop -> R.string.composer_stop
    WorkspaceAction.Restart -> R.string.ws_restart
    WorkspaceAction.Update -> R.string.ws_update
    WorkspaceAction.Cancel -> android.R.string.cancel
    WorkspaceAction.Retry -> R.string.chat_retry
}

private val WorkspaceAction.icon get() = when (this) {
    WorkspaceAction.Activate, WorkspaceAction.Start -> R.drawable.ic_start
    WorkspaceAction.Stop -> R.drawable.ic_stop
    WorkspaceAction.Cancel -> R.drawable.ic_queue_remove
    else -> R.drawable.ic_git_refresh
}

@Composable
internal fun WorkspaceActions(
    controller: WorkspaceController,
    detail: WorkspaceDetailFeed?,
    row: Workspace,
    now: Instant,
    icon: ImageBitmap?,
    onChat: (String) -> Unit,
    // Opens the workspace, or its parameters page on a version.
    dashboard: (String?) -> Unit,
    dismiss: () -> Unit,
    selection: WorkspaceSelection,
    asPage: Boolean = false,
    beside: Boolean = false,
    onAttach: ((Workspace) -> Unit)? = null,
    onDebug: ((String) -> Unit)? = null,
    /** Before the menu opens the terminal, which may need another page to leave. */
    onTerminal: () -> Unit = {},
) {
    val colors = CoderTheme.colors
    val title = stringResource(R.string.ws_actions)
    val builds = controller.builds
    val openWindow = LocalOpenWindow.current
    var log by rememberSaveable(row.id) { mutableStateOf(false) }
    var confirming by remember(row.build, row.activeVersion) { mutableStateOf<WorkspaceAction?>(null) }
    var access by remember(row.build) { mutableStateOf<WorkspaceAccess?>(null) }
    var error by remember(row.build) { mutableStateOf<Exception?>(null) }
    var sharing by remember(row.id) { mutableStateOf<SharingAccess?>(null) }
    var attempt by remember { mutableIntStateOf(0) }
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val online by remember(detail) { detail?.online ?: flowOf(true) }.collectAsState(initial = true)
    val offline = !online
    LaunchedEffect(lifecycle, attempt, row.build, online) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            error = null
            access = null
            try {
                val loaded = builds.access(row)
                access = loaded
                if (asPage) sharing = builds.sharing(row, loaded)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                error = e
            }
        }
    }
    val available = if (controller.feed.failure == null) access?.let(row::actions).orEmpty() else emptyList()
    fun submit(action: WorkspaceAction) {
        confirming = null
        if (action in available) controller.submit(row, action)
        if (!asPage) dismiss()
    }
    fun choose(action: WorkspaceAction) {
        when (action) {
            WorkspaceAction.Activate, WorkspaceAction.Start, WorkspaceAction.Retry -> submit(action)
            else -> confirming = action
        }
    }
    val actions = available.filterNot { controller.busy(row.id, it) }
    val terminalTitle = stringResource(R.string.ws_terminal)
    val terminalAgent = row.terminalAgent.takeIf { !offline && controller.hasTerminal && row.opensTerminal }
    val controls: @Composable () -> Unit = {
        if (offline) OfflineLine(controller.feed.confirmedAt)
        else error?.let { WorkspaceError(it) { attempt++ } }
        if (!offline && error == null && (access == null || controller.busy(row.id))) {
            Box(Modifier.fillMaxWidth().height(52.dp), contentAlignment = Alignment.Center) { CoderSpinner() }
        }
        if (asPage) {
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                terminalAgent?.let { agent ->
                    PageAction(R.drawable.ic_tool_terminal, terminalTitle, filled = true) {
                        controller.openTerminal(row, agent, terminalTitle)
                    }
                }
                actions.forEachIndexed { index, action ->
                    PageAction(action.icon, stringResource(action.label), filled = index == 0 && terminalAgent == null) { choose(action) }
                }
            }
        } else {
            for (action in actions) ActionRow(action.icon, action.label) { choose(action) }
            terminalAgent?.let { agent ->
                ActionRow(R.drawable.ic_tool_terminal, R.string.ws_open_terminal) {
                    dismiss()
                    onTerminal()
                    controller.openTerminal(row, agent, terminalTitle)
                }
            }
            if (row.ownerId == controller.userId) {
                ActionRow(if (row.favorite) R.drawable.ic_star_off else R.drawable.ic_star,
                    if (row.favorite) R.string.ws_unfavorite else R.string.ws_favorite) {
                    controller.submitFavorite(row)
                    dismiss()
                }
            }
            ActionRow(R.drawable.ic_build_log, R.string.ws_build_log) { log = true }
            if (openWindow != null) ActionRow(R.drawable.ic_window, R.string.window_open) {
                dismiss()
                openWindow(HomeSection.Workspaces, row.id)
            }
            if (row.selectable) ActionRow(R.drawable.ic_select, R.string.batch_select) {
                dismiss()
                controller.batch.begin(row)
            }
        }
    }
    val canDelete = row.canDelete && controller.feed.failure == null && !controller.busy(row.id)
    // New chat lists only the user's own workspaces.
    val attach = onAttach?.takeIf { row.ownerId == controller.userId }
    val links: @Composable () -> Unit = {
        if (asPage) {
            SettingsGroup {
                attach?.let {
                    DetailLink(stringResource(R.string.ws_attach), { it(row) }, icon = { DetailIcon(R.drawable.ic_agents) }) { Chevron(false) }
                    HorizontalDivider(color = colors.borderDefault)
                }
                DetailLink(stringResource(R.string.parameters_title), { controller.openParameters(row) },
                    icon = { DetailIcon(R.drawable.ic_settings) }) { Chevron(false) }
                HorizontalDivider(color = colors.borderDefault)
                DetailLink(stringResource(R.string.schedule_title), { selection.schedule = true },
                    icon = { DetailIcon(R.drawable.ic_clock) }) { Chevron(false) }
                HorizontalDivider(color = colors.borderDefault)
                sharing?.let { sharing ->
                    val manage = sharing == SharingAccess.Manage
                    DetailLink(stringResource(if (manage) R.string.ws_sharing_share else R.string.ws_sharing_view),
                        { selection.sharing = sharing },
                        icon = { DetailIcon(if (manage) R.drawable.ic_action_share else R.drawable.ic_shared) }) { Chevron(false) }
                    HorizontalDivider(color = colors.borderDefault)
                }
                DetailLink(stringResource(R.string.ws_open_dashboard), { dashboard(null) }, icon = { DetailIcon(R.drawable.ic_external) }) {}
            }
            if (canDelete) SettingsGroup {
                DetailLink(stringResource(R.string.ws_delete), { selection.deleting = true }, color = colors.contentDestructive,
                    icon = { DetailIcon(R.drawable.ic_trash, colors.contentDestructive) }) {}
            }
        } else {
            attach?.let {
                ActionRow(R.drawable.ic_agents, R.string.ws_attach) { dismiss(); it(row) }
            }
            row.chatId?.let { chat ->
                ActionRow(R.drawable.ic_agents, R.string.ws_chats) { dismiss(); onChat(chat) }
            }
            HorizontalDivider(color = colors.borderDefault)
            ActionRow(R.drawable.ic_external, R.string.ws_open_dashboard, R.string.ws_dashboard_detail) {
                dismiss()
                dashboard(null)
            }
            if (canDelete) {
                HorizontalDivider(color = colors.borderDefault)
                ActionRow(R.drawable.ic_trash, R.string.ws_delete, destructive = true) { selection.deleting = true }
            }
        }
    }
    val schedule: @Composable () -> Unit = {
        if (asPage) {
            ScheduleSection(controller.withPendingDeadline(row), now, canUpdate = access?.update == true) { hours ->
                controller.submitExtend(row, hours, detail)
            }
        }
    }
    if (asPage) {
        check(detail != null)
        WorkspaceDetail(controller, detail, offline, row, now, dismiss, onChat, controls,
            available, ::choose, dashboard, schedule, links, selection, onDebug, beside)
    } else if (log) {
        key(row.build.id) { BuildLog(builds, row, now) { log = false } }
    } else {
        AgentSheet(onDismissRequest = dismiss, modifier = Modifier.semantics { paneTitle = title }) {
            Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(bottom = 24.dp)) {
                WorkspaceRow(row.rowData(controller.userId, icon), now,
                    Modifier.padding(horizontal = 8.dp), header = true)
                HorizontalDivider(color = colors.borderDefault)
                controls()
                links()
            }
        }
    }
    confirming?.takeIf { it in available }?.let { action ->
        BuildConfirmation(builds, row, action, { confirming = null }) { submit(action) }
    }
    var askRestart by rememberSaveable(row.build.id) { mutableStateOf(false) }
    if (selection.schedule && asPage) {
        val model = retain(row.id) { ScheduleModel(builds, row) }
        LaunchedEffect(model.saved) {
            model.saved?.let {
                askRestart = it.needsRestart && row.build.status == BuildStatus.Running
                selection.schedule = false
            }
        }
        ScheduleSheet(model, row, canEdit = access?.update, onDismiss = { selection.schedule = false }) {
            controller.submitSchedule(model, row, detail)
        }
    }
    if (askRestart && WorkspaceAction.Restart in actions) ScheduleRestartDialog({ askRestart = false }) {
        askRestart = false
        submit(WorkspaceAction.Restart)
    }
    // The actions of a row can be open beside the page of another workspace.
    if (selection.deleting && (!asPage || selection.actions == null)) DeleteWorkspaceDialog(row, row.displayName(controller.userId), row.canOrphan(access), now, { selection.deleting = false }) { orphan ->
        selection.deleting = false
        controller.submitDelete(row, orphan)
        if (!asPage) dismiss()
    }
}

@Composable
internal fun PageAction(icon: Int, label: String, filled: Boolean, onClick: () -> Unit) {
    val content: @Composable RowScope.() -> Unit = {
        Icon(painterResource(icon), null, Modifier.size(18.dp))
        Spacer(Modifier.width(8.dp))
        Text(label, style = CoderTheme.type.button)
    }
    if (filled) Button(onClick, content = content) else OutlinedButton(onClick, content = content)
}

@Composable
internal fun ActionRow(
    icon: Int,
    label: Int,
    detail: Int? = null,
    destructive: Boolean = false,
    enabled: Boolean = true,
    onClick: () -> Unit,
) {
    val colors = CoderTheme.colors
    val tone = when {
        !enabled -> colors.contentSecondary
        destructive -> colors.contentDestructive
        else -> colors.contentSecondary
    }
    Row(Modifier.fillMaxWidth().heightIn(min = if (detail == null) 52.dp else 64.dp)
        .clickable(enabled = enabled, role = Role.Button, onClick = onClick)
        .semantics { if (!enabled) disabled() }
        .padding(horizontal = 24.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(16.dp)) {
        Icon(painterResource(icon), null, tint = tone)
        Column {
            Text(stringResource(label), color = if (enabled && !destructive) Color.Unspecified else tone,
                style = CoderTheme.type.listTitle)
            if (detail != null) Text(stringResource(detail), color = colors.contentSecondary, style = CoderTheme.type.listSupporting)
        }
    }
}

@Composable
private fun BuildConfirmation(
    builds: WorkspaceBuilds,
    row: Workspace,
    action: WorkspaceAction,
    dismiss: () -> Unit,
    submit: () -> Unit,
) {
    val (title, message) = when (action) {
        WorkspaceAction.Stop -> R.string.ws_stop_title to R.string.ws_stop_confirm
        WorkspaceAction.Restart -> R.string.ws_restart_title to R.string.ws_restart_confirm
        WorkspaceAction.Update -> R.string.ws_update_title to R.string.ws_update_confirm
        WorkspaceAction.Cancel -> R.string.ws_cancel_title to if (row.build.jobStatus == BuildStatus.Pending) R.string.ws_cancel_pending else R.string.ws_cancel_running
        else -> return
    }
    var notes by remember { mutableStateOf<String?>(null) }
    var error by remember { mutableStateOf<Exception?>(null) }
    var attempt by remember { mutableIntStateOf(0) }
    if (action == WorkspaceAction.Update) LaunchedEffect(row.activeVersion, attempt) {
        error = null
        try {
            notes = builds.releaseNotes(row)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            error = e
        }
    }
    AlertDialog(
        onDismissRequest = dismiss,
        title = { Text(stringResource(title), style = CoderTheme.type.heading) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(if (action == WorkspaceAction.Update) stringResource(message) else stringResource(message, row.name),
                    style = CoderTheme.type.body)
                if (action == WorkspaceAction.Update) {
                    error?.let { WorkspaceError(it) { attempt++ } }
                    if (error == null && notes == null) CoderSpinner()
                    notes?.takeIf { it.isNotBlank() }?.let { MessageMarkdown(it) }
                }
            }
        },
        confirmButton = {
            TextButton(onClick = submit, enabled = action != WorkspaceAction.Update || notes != null) {
                Text(stringResource(if (action == WorkspaceAction.Cancel) R.string.ws_confirm else action.label))
            }
        },
        dismissButton = { TextButton(onClick = dismiss) { Text(stringResource(android.R.string.cancel)) } },
    )
}

@Composable
internal fun BuildLog(builds: WorkspaceBuilds, row: Workspace, now: Instant, dismiss: () -> Unit) {
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val title = stringResource(R.string.ws_build_log)
    val build = row.build
    val lines = remember { mutableStateListOf<BuildLogLine>() }
    var history by rememberSaveable(row.id) { mutableStateOf(false) }
    var loaded by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<Exception?>(null) }
    var attempt by remember { mutableIntStateOf(0) }
    if (history) {
        BuildHistorySheet(builds, row, now) { history = false }
        return
    }
    LaunchedEffect(lifecycle, build.active, attempt) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            error = null
            try {
                do {
                    val page = builds.logs(build, lines.lastOrNull()?.id ?: 0)
                    lines.addAll(page)
                    loaded = true
                    if (build.active) delay(5_000)
                } while (build.active)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                error = e
            }
        }
    }
    AgentSheet(onDismissRequest = dismiss, modifier = Modifier.semantics { paneTitle = title }) {
        Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp).padding(bottom = 24.dp)) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text(title, Modifier.weight(1f), style = CoderTheme.type.heading)
                TextButton(onClick = { history = true }) { Text(stringResource(R.string.ws_history)) }
            }
            Text(row.name, style = CoderTheme.type.mono)
            error?.let { WorkspaceError(it) { attempt++ } }
            if (!loaded && error == null) CoderSpinner()
            if (loaded && lines.isEmpty() && error == null) Text(stringResource(R.string.ws_no_logs), style = CoderTheme.type.body)
            SelectionContainer {
                LazyColumn(contentPadding = PaddingValues(vertical = 12.dp)) {
                    items(lines.size) { index ->
                        val line = lines[index]
                        if (line.stage.isNotBlank() && lines.getOrNull(index - 1)?.stage != line.stage) {
                            Text(line.stage, Modifier.padding(vertical = 8.dp), style = CoderTheme.type.listTitle)
                        }
                        val colors = CoderTheme.colors
                        val color = when (line.level) {
                            "error" -> colors.contentDestructive
                            "warn" -> colors.contentWarning
                            else -> colors.contentPrimary
                        }
                        Text(line.output, style = CoderTheme.type.mono, color = color)
                    }
                }
            }
        }
    }
}

@Composable
internal fun WorkspaceError(error: Exception, host: String? = null, message: String? = null, retry: () -> Unit) {
    val shown = if (host != null && error.deploymentUnreachable) stringResource(R.string.unreachable, host)
        else message ?: (error as? HttpFailure)?.apiMessage ?: stringResource(R.string.chat_load_failed)
    Row(Modifier.padding(horizontal = 20.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(shown, Modifier.weight(1f), style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentDestructive, maxLines = 3)
        TextButton(onClick = retry) { Text(stringResource(R.string.chat_retry)) }
    }
}
