package com.coder.agents.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.workspaces.AgentApp
import com.coder.agents.workspaces.AgentMetadata
import com.coder.agents.workspaces.AgentTone
import com.coder.agents.workspaces.Workspace
import com.coder.agents.workspaces.WorkspaceAgent
import com.coder.agents.workspaces.WorkspaceDetailFeed
import com.coder.agents.workspaces.agentAppUrl
import com.coder.agents.workspaces.offered
import com.coder.agents.workspaces.state
import com.coder.agents.workspaces.sshCommand
import java.time.Instant
import okhttp3.HttpUrl

// The detail page's own sections under the header (docs/08 section 4): the
// workspace facts, one block per agent with its live metadata and apps, and
// the workspace's chat. The feed supplies the live workspace and metadata.
@Composable
internal fun WorkspaceDetailSections(
    feed: WorkspaceDetailFeed,
    workspace: Workspace,
    userId: String,
    now: Instant,
    onChat: (String) -> Unit,
) {
    val colors = CoderTheme.colors
    Column(Modifier.fillMaxWidth()) {
        Column(Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 12.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text(stringResource(R.string.ws_details), Modifier.semantics { heading() }, style = CoderTheme.type.heading)
            DetailRow(stringResource(R.string.ws_detail_owner), workspace.ownerName)
            DetailRow(stringResource(R.string.ws_detail_template), workspace.template)
            DetailRow(stringResource(R.string.ws_detail_version),
                workspace.build.versionName ?: workspace.build.version ?: stringResource(R.string.ws_never))
            DetailRow(stringResource(R.string.ws_detail_last_used),
                workspace.lastUsed?.let { relativeTime(it, now) } ?: stringResource(R.string.ws_never))
            workspace.agents.firstOrNull()?.let { agent ->
                SshRow(sshCommand(workspace, agent, userId, feed.ssh?.prefix, feed.ssh?.suffix))
            }
        }
        HorizontalDivider(color = colors.borderDefault)
        for (agent in workspace.agents) {
            AgentSection(feed, workspace, agent, now)
            HorizontalDivider(color = colors.borderDefault)
        }
        workspace.chatId?.let { chat ->
            Column(Modifier.fillMaxWidth().padding(vertical = 4.dp)) {
                ActionRow(R.drawable.ic_agents, R.string.ws_chats) { onChat(chat) }
            }
            HorizontalDivider(color = colors.borderDefault)
        }
    }
}

@Composable
private fun DetailRow(label: String, value: String) {
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(16.dp)) {
        Text(label, Modifier.weight(1f), style = CoderTheme.type.body, color = CoderTheme.colors.contentSecondary)
        Text(value, style = CoderTheme.type.body, color = CoderTheme.colors.contentPrimary)
    }
}

@Composable
private fun SshRow(command: String) {
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(16.dp)) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(stringResource(R.string.ws_detail_ssh), style = CoderTheme.type.body,
                color = CoderTheme.colors.contentSecondary)
            Text(command, style = CoderTheme.type.mono, color = CoderTheme.colors.contentPrimary)
        }
        CopyButton(command, stringResource(R.string.ws_ssh_copy))
    }
}

@Composable
private fun AgentSection(feed: WorkspaceDetailFeed, workspace: Workspace, agent: WorkspaceAgent, now: Instant) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val state = agent.state()
    val items = feed.metadata[agent.id].orEmpty()
    Column(Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 12.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Text(agent.name, Modifier.semantics { heading() }, style = type.heading, color = colors.contentPrimary)
            if (items.isNotEmpty() && state.tone != AgentTone.Ready) {
                Text(stringResource(state.label), Modifier.weight(1f, fill = false).padding(start = 12.dp),
                    style = type.caption, color = state.tone.color())
            }
        }
        if (!agent.health.healthy) {
            Text(stringResource(R.string.ws_unhealthy), style = type.label, color = colors.contentDestructive)
            agent.health.reason?.takeIf { it.isNotBlank() }?.let {
                Text(it, style = type.bodySmall, color = colors.contentSecondary)
            }
        }
        if (items.isEmpty()) {
            Text(stringResource(state.label), style = type.body, color = state.tone.color())
        } else {
            for (item in items) MetadataRow(item)
        }
        val apps = agent.apps.filter(AgentApp::offered)
        if (apps.isNotEmpty()) {
            Text(stringResource(R.string.ws_apps), Modifier.semantics { heading() }, style = type.heading)
            for (app in apps) AppRow(app, workspace, agent)
        }
    }
}

@Composable
private fun AgentTone.color() = when (this) {
    AgentTone.Ready -> CoderTheme.colors.contentSuccess
    AgentTone.Live -> CoderTheme.colors.contentPrimary
    AgentTone.Off -> CoderTheme.colors.contentSecondary
    AgentTone.Warning -> CoderTheme.colors.contentWarning
}

// The web's AgentMetadata value colors: success while valid, destructive on a
// script error, secondary once stale, and dots while a first sample is due.
@Composable
private fun MetadataRow(item: AgentMetadata) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(16.dp)) {
        Text(item.label, Modifier.weight(1f), style = type.body, color = colors.contentSecondary)
        val (value, color) = when {
            item.loading -> "..." to colors.contentSecondary
            item.failed -> item.value to colors.contentDestructive
            item.stale -> item.value to colors.contentSecondary
            else -> item.value to colors.contentSuccess
        }
        Text(value, style = type.body, color = color)
    }
}

@Composable
private fun AppRow(app: AgentApp, workspace: Workspace, agent: WorkspaceAgent) {
    val context = LocalContext.current
    val origin = LocalImageOrigin.current
    val url = remember(app.id, workspace.id, agent.id) {
        origin?.let { agentAppUrl(app, workspace, agent, it) }
    }
    val colors = CoderTheme.colors
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp)
        .alpha(if (url == null) 0.6f else 1f)
        .then(if (url != null) Modifier.clickable { context.openWebLink(url) } else Modifier),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(16.dp)) {
        Icon(painterResource(R.drawable.ic_external), null, tint = colors.contentSecondary)
        Text(app.name ?: app.slug, style = CoderTheme.type.listTitle, color = colors.contentPrimary)
    }
}
