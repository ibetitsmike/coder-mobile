package com.coder.agents.ui

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.retain.retain
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.coder.agents.R
import com.coder.agents.conversation.ConversationFeed
import com.coder.agents.conversation.ConversationView
import com.coder.agents.conversation.WorkspaceChange
import com.coder.agents.conversation.accepts
import com.coder.agents.conversation.boundAgent
import com.coder.agents.conversation.owned
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.workspaces.BuildStatus
import com.coder.agents.workspaces.showsPorts
import com.coder.agents.workspaces.sshCommand

// The web's WorkspacePill as a sheet, which the chat's header opens
// (DECISIONS P24). VS Code is left out: no Android app takes its links.
@Composable
internal fun ChatWorkspaceSheet(feed: ConversationFeed, view: ConversationView, id: String,
    onView: () -> Unit, onDismiss: () -> Unit) {
    val bound = view.workspace ?: return
    val colors = CoderTheme.colors
    val context = LocalContext.current
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val detail = retain(feed, id) { feed.workspaceDetail() }
    var attempt by remember { mutableIntStateOf(0) }
    LaunchedEffect(lifecycle, detail, attempt) { lifecycle.repeatOnStart { detail.run(id) } }
    var managingPorts by rememberSaveable { mutableStateOf(false) }
    var detaching by rememberSaveable { mutableStateOf(false) }
    val row = detail.workspace
    val agent = row?.agents?.firstOrNull { it.id == view.record?.agent }
    if (managingPorts && row != null && agent?.showsPorts(detail.appHost) == true) detail.forwardHost(row, agent)?.let { host ->
        PortsSheet(detail.openPorts(row, agent, host)) {
            detail.closePorts(agent.id)
            onDismiss()
        }
        return
    }
    val change = WorkspaceChange(id, null)
    if (detaching) {
        AlertDialog(
            onDismissRequest = onDismiss,
            title = { Text(stringResource(R.string.workspace_detach_title, bound.name), style = CoderTheme.type.heading) },
            text = { Text(stringResource(R.string.workspace_detach_message), style = CoderTheme.type.body) },
            confirmButton = {
                TextButton(enabled = view.accepts(change), onClick = {
                    onDismiss()
                    feed.submit(change)
                }) { Text(stringResource(R.string.workspace_detach), color = colors.contentDestructive) }
            },
            dismissButton = { TextButton(onClick = onDismiss) { Text(stringResource(android.R.string.cancel)) } },
        )
        return
    }
    AgentSheet(onDismissRequest = onDismiss, modifier = Modifier.semantics { paneTitle = bound.name }) {
        Column(Modifier.padding(horizontal = 20.dp).padding(bottom = 12.dp)) {
            Text(bound.name, Modifier.semantics { heading() }, style = CoderTheme.type.heading, maxLines = 1,
                overflow = TextOverflow.Ellipsis)
            Text(boundStatus(bound, view.boundAgent).text(), style = CoderTheme.type.bodySmall,
                color = colors.contentSecondary)
        }
        Column(Modifier.fillMaxWidth().weight(1f, fill = false).verticalScroll(rememberScrollState())
            .padding(horizontal = 16.dp).padding(bottom = 24.dp), verticalArrangement = Arrangement.spacedBy(20.dp)) {
            val running = agent != null && row.build.status == BuildStatus.Running
            detail.failure?.let { WorkspaceError(it) { attempt++ } }
            if (row == null && detail.failure == null) Box(Modifier.fillMaxWidth().height(48.dp), contentAlignment = Alignment.Center) {
                CoderSpinner()
            }
            if (running) AgentApps(detail, row, agent, onTerminal = feed.terminals?.let { terminals -> { app ->
                onDismiss()
                terminals.openApp(app.id, app.name ?: app.slug, app.command.orEmpty())
            } }, onPorts = { managingPorts = true })
            SettingsGroup {
                val terminals = feed.terminals
                if (terminals != null && running && "web_terminal" in agent.displayApps) {
                    DetailLink(stringResource(R.string.ws_terminal), {
                        onDismiss()
                        terminals.show()
                    }, icon = { DetailIcon(R.drawable.ic_tool_terminal) }) {}
                    HorizontalDivider(color = colors.borderDefault)
                }
                if (agent != null) {
                    val command = sshCommand(row, agent, feed.userId, detail.ssh?.prefix, detail.ssh?.suffix)
                    if (command != null) {
                        val label = stringResource(R.string.ws_ssh_copy)
                        DetailLink(label, {
                            onDismiss()
                            context.copyOrTell(label, command)
                        }, icon = { DetailIcon(R.drawable.ic_copy_message) }) {}
                        HorizontalDivider(color = colors.borderDefault)
                    }
                }
                DetailLink(stringResource(R.string.ws_tool_view), {
                    onDismiss()
                    onView()
                }, icon = { DetailIcon(R.drawable.ic_receipt_monitor) }) { Chevron(false) }
            }
            if (view.owned) SettingsGroup {
                val enabled = view.accepts(change)
                DetailLink(stringResource(R.string.workspace_detach), if (enabled) ({ detaching = true }) else null,
                    icon = { DetailIcon(R.drawable.ic_unlink, tint = colors.contentDestructive) },
                    color = if (enabled) colors.contentDestructive else Color.Unspecified) {}
            }
        }
    }
}
