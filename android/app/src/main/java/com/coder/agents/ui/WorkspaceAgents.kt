package com.coder.agents.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.workspaces.*
import java.time.Instant

@Composable
internal fun DetailSection(title: String, trailing: (@Composable () -> Unit)? = null, outlined: Boolean = false,
    content: @Composable ColumnScope.() -> Unit) {
    Column(Modifier.fillMaxWidth()) {
        Row(Modifier.fillMaxWidth().heightIn(min = 32.dp).padding(horizontal = 4.dp), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(title, Modifier.weight(1f).semantics { heading() }, style = CoderTheme.type.label,
                color = CoderTheme.colors.contentSecondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
            trailing?.invoke()
        }
        if (outlined) Surface(Modifier.fillMaxWidth(), shape = RoundedCornerShape(16.dp), color = CoderTheme.colors.surfacePrimary,
            border = BorderStroke(1.dp, CoderTheme.colors.borderDefault)) {
            Column(Modifier.padding(12.dp), content = content)
        } else SettingsGroup(content)
    }
}

@Composable
internal fun DetailIcon(id: Int, tint: Color = CoderTheme.colors.contentSecondary) =
    Icon(painterResource(id), null, Modifier.size(20.dp), tint = tint)

@Composable
internal fun DetailLink(title: String, onClick: (() -> Unit)?, icon: @Composable () -> Unit, color: Color = Color.Unspecified,
    trailing: @Composable () -> Unit) {
    Row(Modifier.fillMaxWidth().then(if (onClick == null) Modifier.alpha(0.6f) else Modifier.clickable(role = Role.Button, onClick = onClick))
        .heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        icon()
        Text(title, Modifier.weight(1f), color = color, style = CoderTheme.type.listTitle, maxLines = 1, overflow = TextOverflow.Ellipsis)
        if (onClick != null) trailing()
    }
}

@Composable
internal fun AgentSections(feed: WorkspaceDetailFeed, workspace: Workspace, agent: WorkspaceAgent,
    onStartupLogs: () -> Unit, onTerminal: ((AgentApp) -> Unit)?, onPorts: () -> Unit,
    onFiles: (() -> Unit)? = null) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val state = agent.state()
    val tiles = feed.metadata[agent.id].orEmpty()
    DetailSection(stringResource(R.string.ws_agent_named, agent.name), trailing = {
        if (tiles.isNotEmpty() && state.tone != AgentTone.Ready) AgentStatus(state)
    }) {
        if (tiles.isEmpty()) Box(Modifier.heightIn(min = 48.dp), contentAlignment = Alignment.CenterStart) { AgentStatus(state) }
        else MetadataTiles(tiles)
        if (!agent.health.healthy) {
            HorizontalDivider(color = colors.borderDefault)
            Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).padding(vertical = 8.dp), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Icon(painterResource(R.drawable.ic_error), null, Modifier.size(20.dp), tint = colors.contentWarning)
                Column {
                    Text(stringResource(R.string.ws_unhealthy), style = type.listTitle)
                    agent.health.reason?.let { Text(it, style = type.bodySmall, color = colors.contentSecondary) }
                }
            }
        }
        HorizontalDivider(color = colors.borderDefault)
        DetailLink(stringResource(R.string.agent_logs_title), onStartupLogs,
            icon = { DetailIcon(R.drawable.ic_receipt_list) }) {
            StartupLogsBadge(agent)
            Chevron(false)
        }
    }
    AgentApps(feed, workspace, agent, onTerminal, onPorts, onFiles)
}

internal fun filesRowVisible(available: Boolean, agent: WorkspaceAgent): Boolean =
    available && agent.status == "connected" && agent.parentId == null

@Composable
internal fun AgentApps(feed: WorkspaceDetailFeed, workspace: Workspace, agent: WorkspaceAgent,
    onTerminal: ((AgentApp) -> Unit)?, onPorts: () -> Unit, onFiles: (() -> Unit)? = null) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val apps = agent.apps.filter(AgentApp::offered)
    val showsPorts = agent.showsPorts(feed.appHost)
    val listening = feed.ports[agent.id]
    val showFiles = filesRowVisible(onFiles != null, agent)
    if (apps.isNotEmpty() || showsPorts || showFiles) DetailSection(stringResource(R.string.ws_apps)) {
        val context = LocalContext.current
        apps.forEachIndexed { index, app ->
            if (index > 0) HorizontalDivider(color = colors.borderDefault)
            val url = agentAppUrl(app, workspace, agent, feed.origin, feed.region)
            val name = app.name ?: app.slug
            val terminal = onTerminal.takeIf { app.command != null && !app.external }
            DetailLink(name, onClick = when {
                url != null -> ({ context.openWebLink(url) })
                terminal != null -> ({ terminal(app) })
                else -> null
            }, icon = { IconTile(name, app.icon) }) {
                DetailIcon(if (url != null) R.drawable.ic_external else R.drawable.ic_tool_terminal)
            }
        }
        if (showsPorts) {
            listening.orEmpty().forEachIndexed { index, port ->
                if (index > 0 || apps.isNotEmpty()) HorizontalDivider(color = colors.borderDefault)
                val url = feed.portUrl(workspace, agent, port.port)
                DetailLink(stringResource(R.string.ws_port, port.port),
                    onClick = if (url == null) null else ({ context.openWebLink(url) }),
                    icon = { DetailIcon(R.drawable.ic_receipt_globe) }) {
                    Text(port.processName, Modifier.widthIn(max = 160.dp), style = type.code, color = colors.contentSecondary,
                        maxLines = 1, overflow = TextOverflow.Ellipsis)
                    DetailIcon(R.drawable.ic_external)
                }
            }
            if (apps.isNotEmpty() || !listening.isNullOrEmpty()) HorizontalDivider(color = colors.borderDefault)
            DetailLink(stringResource(R.string.ws_ports), onClick = onPorts,
                icon = { DetailIcon(R.drawable.ic_ports) }) {
                listening?.let {
                    Text(it.size.toString(), style = type.bodySmall, color = colors.contentSecondary)
                }
            }
        }
        if (showFiles) {
            if (apps.isNotEmpty() || showsPorts) HorizontalDivider(color = colors.borderDefault)
            DetailLink(stringResource(R.string.files_title), onClick = onFiles,
                icon = { DetailIcon(R.drawable.ic_folder) }) {
                Chevron(false)
            }
        }
    }
}

@Composable
private fun AgentStatus(state: AgentState) {
    val colors = CoderTheme.colors
    val color = when (state.tone) {
        AgentTone.Ready -> colors.contentSuccess
        AgentTone.Live -> colors.contentLink
        AgentTone.Off -> colors.contentSecondary
        AgentTone.Warning -> colors.contentWarning
    }
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Box(Modifier.size(8.dp).background(color, CircleShape))
        Text(stringResource(state.label), style = CoderTheme.type.bodySmall, color = colors.contentSecondary)
    }
}

@Composable
private fun MetadataTiles(items: List<AgentMetadata>) {
    Column(Modifier.fillMaxWidth().padding(vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
        for (pair in items.chunked(2)) Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
            for (item in pair) MetadataTile(item, Modifier.weight(1f))
            if (pair.size == 1) Spacer(Modifier.weight(1f))
        }
    }
}

@Composable
private fun MetadataTile(item: AgentMetadata, modifier: Modifier) {
    val colors = CoderTheme.colors
    Column(modifier.semantics(mergeDescendants = true) {}, verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(item.label, style = CoderTheme.type.label, color = colors.contentSecondary, maxLines = 2, overflow = TextOverflow.Ellipsis)
        Text(if (item.loading) "…" else item.value, style = CoderTheme.type.listTitle, maxLines = 2, overflow = TextOverflow.Ellipsis,
            color = when {
                item.failed -> colors.contentDestructive
                item.loading || item.stale -> colors.contentSecondary
                else -> colors.contentPrimary
            })
        item.meter?.let { fill ->
            Box(Modifier.fillMaxWidth().padding(top = 2.dp).height(6.dp).background(colors.surfaceQuaternary, CircleShape)) {
                Box(Modifier.fillMaxWidth(fill).fillMaxHeight().background(colors.contentLink, CircleShape))
            }
        }
    }
}

@Composable
internal fun WorkspaceFacts(workspace: Workspace, userId: String, ssh: SshConfig?, now: Instant) {
    val rule = @Composable { HorizontalDivider(color = CoderTheme.colors.borderDefault) }
    DetailSection(stringResource(R.string.ws_details)) {
        Fact(stringResource(R.string.ws_detail_owner), workspace.ownerName) { Avatar(workspace.ownerName, workspace.ownerAvatarUrl, 20.dp) }
        rule()
        Fact(R.string.ws_detail_template, workspace.template)
        workspace.build.versionName?.let { rule(); Fact(R.string.ws_detail_version, it) }
        rule()
        Fact(R.string.ws_detail_last_used, workspace.lastUsed?.let { relativeTime(it, now) } ?: stringResource(R.string.ws_never))
        for (agent in workspace.agents) {
            val command = sshCommand(workspace, agent, userId, ssh?.prefix, ssh?.suffix)
            rule()
            Row(Modifier.fillMaxWidth().heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(command, Modifier.weight(1f), style = CoderTheme.type.mono, maxLines = 2, overflow = TextOverflow.Ellipsis)
                CopyButton(command, stringResource(R.string.ws_ssh_copy))
            }
        }
    }
}

@Composable
internal fun Fact(label: Int, value: String) = Fact(stringResource(label), value)

@Composable
internal fun Fact(label: String, value: String, icon: (@Composable () -> Unit)? = null) {
    Row(Modifier.fillMaxWidth().heightIn(min = 44.dp).padding(vertical = 8.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(16.dp)) {
        Text(label, style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentSecondary)
        Row(Modifier.weight(1f), Arrangement.spacedBy(8.dp, Alignment.End), Alignment.CenterVertically) {
            icon?.invoke()
            Text(value, Modifier.weight(1f, fill = false), style = CoderTheme.type.bodySmall, textAlign = TextAlign.End, maxLines = 2,
                overflow = TextOverflow.Ellipsis)
        }
    }
}
