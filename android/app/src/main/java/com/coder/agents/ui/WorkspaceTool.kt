package com.coder.agents.ui

import androidx.compose.foundation.layout.*
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.coder.agents.R
import com.coder.agents.auth.optionalRequest
import com.coder.agents.conversation.*
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.workspaces.BuildLogLine
import com.coder.agents.workspaces.LiveBuildLog
import com.coder.agents.workspaces.logStages
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.json.JSONObject

internal val LocalWorkspaceLogs = staticCompositionLocalOf<WorkspaceToolLogs?> { null }

@Composable
internal fun WorkspaceTool(name: String, label: String, output: JSONObject?, running: Boolean, failed: Boolean, view: ConversationView) {
    val logs = LocalWorkspaceLogs.current
    val context = LocalContext.current
    val created = remember(name, output, running) { createdWorkspace(name, output, running) }
    val open = LocalOpenWorkspace.current
    val scope = rememberCoroutineScope()
    var opening by remember { mutableStateOf(false) }
    val target = view.logTarget(name, output, running)
    val body: (@Composable () -> Unit)? = if (target == null || logs == null) null else ({
        Column(Modifier.padding(horizontal = 12.dp, vertical = 10.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            val id = target.buildId
            if (id != null) key(id) {
                BuildSection(logs, id, target.overflow, running)
                if (target.startup) key(target.agent?.id) { StartupSection(logs, target.agent, running) }
            } else if (view.record?.workspaceId != null) LogNotice(R.string.ws_tool_loading)
        }
    })
    ToolCard(label, null, running, failed, initiallyExpanded = running, proseHeader = true, leadingIcon = { ToolIcon(name, running) },
        actions = if (created == null || logs == null || open == null) null else ({
            IconButton(enabled = !opening, onClick = {
                opening = true
                scope.launch {
                    val id = logs.id(created)
                    opening = false
                    // The dashboard says why it cannot show a workspace.
                    if (id != null) open(id) else context.openWebLink(logs.requests.dashboard(created.owner, created.name))
                }
            }) {
                Icon(painterResource(R.drawable.ic_receipt_monitor), stringResource(R.string.ws_tool_view),
                    Modifier.size(16.dp), tint = CoderTheme.colors.contentSecondary)
            }
        }), content = body)
    if (failed && !running) {
        val reason = output.string("error").ifEmpty { output.string("reason") }
        if (reason.isNotBlank()) Text(reason, style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentDestructive)
    }
}

@Composable
private fun WorkspaceToolLogs.LogEffect(request: Any, block: suspend () -> Unit) {
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val current by rememberUpdatedState(block)
    LaunchedEffect(this, lifecycle, request) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) { current() }
    }
}

@Composable
internal fun BuildSection(logs: WorkspaceToolLogs, id: String, overflow: Overflow, running: Boolean,
    viewportLines: Int = 6, retry: (() -> Unit)? = null) {
    var warning by remember(overflow) { mutableStateOf(overflow) }
    if (overflow == Overflow.Lookup) logs.LogEffect(overflow) { warning = logs.overflow(id) }
    when (warning) {
        Overflow.Unknown -> LogNotice(R.string.ws_tool_unknown_overflow, warning = true)
        Overflow.Truncated -> LogNotice(R.string.ws_tool_overflow, warning = true)
        else -> Unit
    }
    // Preserve the last live frame while the same build switches to its complete REST snapshot.
    val stream = remember { LiveBuildLog() }
    var snapshot by remember(running) { mutableStateOf<List<BuildLogLine>?>(null) }
    var failed by remember(running) { mutableStateOf(false) }
    logs.LogEffect(running) {
        failed = false
        if (running) {
            stream.clear()
            failed = optionalRequest { logs.build(id).collect(stream::append) } == null
        } else {
            snapshot = optionalRequest { logs.completed.get(id) }
            failed = snapshot == null
        }
    }
    val stages = snapshot?.let { remember(it) { it.logStages() } } ?: stream.stages
    var slow by remember(stages.isEmpty()) { mutableStateOf(false) }
    if (stages.isEmpty()) LaunchedEffect(Unit) {
        delay(30_000)
        slow = true
    }
    if (failed && running) LogNotice(R.string.ws_tool_build_error, id, warning = true)
    when {
        failed && !running -> LogNotice(R.string.ws_tool_failed, warning = true)
        stages.isNotEmpty() -> ToolLog(stringResource(R.string.ws_tool_build_log), stages, viewportLines = viewportLines)
        slow -> LogNotice(R.string.ws_tool_slow, warning = true)
        snapshot != null -> LogNotice(R.string.ws_tool_empty)
        else -> LogNotice(R.string.ws_tool_loading)
    }
    if (failed && retry != null) {
        TextButton(onClick = retry) { Text(stringResource(R.string.chat_retry)) }
    }
}

@Composable
private fun StartupSection(logs: WorkspaceToolLogs, agent: BoundAgent?, running: Boolean) {
    var lines by remember { mutableStateOf(emptyList<BuildLogLine>()) }
    if (agent != null) {
        var failed by remember { mutableStateOf(false) }
        logs.LogEffect(agent.id) {
            lines = emptyList()
            failed = false
            failed = optionalRequest { logs.startup(agent.id).collect { lines = it } } == null
        }
        if (agent.logsOverflowed) LogNotice(R.string.ws_tool_agent_overflow, warning = true)
        if (failed) LogNotice(R.string.ws_tool_agent_error, agent.id, warning = true)
        if (lines.isNotEmpty()) StartupLog(agent.name, lines)
    }
    if (running && lines.isEmpty()) LogNotice(R.string.ws_tool_agent_wait)
}

@Composable
private fun LogNotice(message: Int, id: String? = null, warning: Boolean = false) {
    Text(if (id == null) stringResource(message) else stringResource(message, id),
        color = if (warning) CoderTheme.colors.contentWarning else CoderTheme.colors.contentSecondary,
        style = CoderTheme.type.bodySmall)
}
