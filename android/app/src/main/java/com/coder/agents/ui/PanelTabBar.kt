package com.coder.agents.ui

import android.content.Context
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.conversation.BoundAgent
import com.coder.agents.conversation.BoundWorkspace
import com.coder.agents.conversation.ConversationFeed
import com.coder.agents.auth.SessionExpired
import com.coder.agents.conversation.ConversationView
import com.coder.agents.conversation.PanelTab
import com.coder.agents.conversation.PortForwardHost
import com.coder.agents.conversation.panelAppUrl
import com.coder.agents.conversation.portsAgentID
import com.coder.agents.workspaces.AgentApp
import com.coder.agents.workspaces.ListeningPort
import com.coder.agents.workspaces.embeddable
import com.coder.agents.workspaces.url
import com.coder.agents.ui.theme.CoderTheme
import okhttp3.HttpUrl

// The chat panel's tab row with "Add panel" (iOS ChatPanelView.tabBar).
// Android has no expand and close buttons and no Desktop and Debug tabs
// (docs/10 screen 14: version 1).
@Composable
internal fun PanelTabBar(feed: ConversationFeed, view: ConversationView, pane: Boolean, tab: PanelTab,
    terminal: Boolean, onExpired: () -> Unit, onTab: (PanelTab) -> Unit) {
    if (!pane) {
        Column {
            PanelTabs(pane, tab, terminal, onSelect = onTab)
            Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp).padding(top = 8.dp)) {
                AddPanelMenu(feed, view, pane, onExpired)
            }
            HorizontalDivider(color = CoderTheme.colors.borderDefault)
        }
    } else {
        Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp).padding(top = 12.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Box(Modifier.weight(1f)) { PanelTabs(pane, tab, terminal, Modifier, onSelect = onTab) }
            AddPanelMenu(feed, view, pane, onExpired)
        }
    }
}

// "Add panel" (AP/components/RightPanel/RightPanelAddTabControl.tsx): the
// browser, a new terminal, the agent's apps and the agent's ports, all
// opening outside the app.
@Composable
// The design harness opens the menu for its screen samples.
internal fun AddPanelMenu(feed: ConversationFeed, view: ConversationView, pane: Boolean, onExpired: () -> Unit,
    menuOpen: Boolean = false) {
    var open by remember { mutableStateOf(menuOpen) }
    val context = LocalContext.current
    val colors = CoderTheme.colors
    val label = stringResource(R.string.panel_add_panel)
    // The ports section polls while the menu shows it and the screen is
    // started (ChatPanelView + usePortsData.ts).
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    LaunchedEffect(open, lifecycle) {
        if (!open) return@LaunchedEffect
        try {
            lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) { feed.pollPorts() }
        } catch (_: SessionExpired) {
            onExpired()
        }
    }
    Box {
        if (pane) {
            Surface(onClick = { open = true }, shape = CircleShape, color = colors.surfaceSecondary,
                contentColor = colors.contentSecondary, modifier = Modifier.size(44.dp)
                    .semantics { contentDescription = label }) {
                Box(Modifier.padding(11.dp)) {
                    Icon(painterResource(R.drawable.ic_plus), null, Modifier.size(22.dp))
                }
            }
        } else {
            Row(Modifier.heightIn(min = 48.dp).clickable { open = true },
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Icon(painterResource(R.drawable.ic_plus), null, Modifier.size(18.dp), tint = colors.contentSecondary)
                Text(label, style = CoderTheme.type.bodySmall, color = colors.contentSecondary)
            }
        }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            panelMenuEntries(feed, view, context) { open = false }
        }
    }
}

private val browserSlug = "agent-browser"
private val browserHealths = setOf("healthy", "disabled")

@Composable
private fun panelMenuEntries(feed: ConversationFeed, view: ConversationView, context: Context, close: () -> Unit) {
    val colors = CoderTheme.colors
    val workspace = view.workspace
    val agent = workspace?.agents?.get(view.record?.agent)
    val isRunning = workspace?.status == "running"
    val wildcard = view.proxyWildcard
    val terminals = feed.terminals
    // "Browser": the agent's agent-browser app when embeddable and healthy
    // (ChatPanelModel.browserURL).
    val browser = agent?.apps?.firstOrNull { it.slug == browserSlug }
    val browserUrl = if (workspace != null && agent != null && browser != null && browser.embeddable &&
        browser.health in browserHealths) panelAppUrl(browser, workspace, agent, feed.origin, wildcard) else null
    if (browserUrl != null) {
        MenuRow(stringResource(R.string.panel_browser), R.drawable.ic_receipt_globe, enabled = isRunning) {
            close()
            context.openWebLink(browserUrl)
        }
        HorizontalDivider(color = colors.borderDefault)
    }
    if (terminals != null) {
        MenuRow(stringResource(R.string.panel_new_terminal), R.drawable.ic_tool_terminal,
            enabled = terminals.canCreateTerminal) {
            close()
            terminals.newTerminal()
        }
    }
    // Non-hidden apps other than agent-browser (ChatPanelModel.apps).
    val apps = agent?.apps.orEmpty().filter { !it.hidden && it.slug != browserSlug }
    if (workspace != null && agent != null && apps.isNotEmpty()) {
        HorizontalDivider(color = colors.borderDefault)
        apps.forEach { app ->
            val label = app.name ?: app.slug
            if (app.command != null) {
                MenuRow(label, R.drawable.ic_tool_terminal, enabled = isRunning) {
                    close()
                    terminals?.openCommandApp(app.id, app.command, label)
                }
            } else {
                val url = panelAppUrl(app, workspace, agent, feed.origin, wildcard)
                MenuRow(label, if (url == null) R.drawable.ic_lock else R.drawable.ic_external,
                    enabled = url != null && isRunning) {
                    close()
                    context.openWebLink(url)
                }
            }
        }
    }
    // The agent's listening ports, before and after the first poll
    // (ChatPanelView ports section).
    if (workspace != null && agent != null && view.portsAgentID != null) {
        val ports = view.ports
        HorizontalDivider(color = colors.borderDefault)
        if (ports == null) {
            Text(stringResource(R.string.panel_ports), Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
                style = CoderTheme.type.label, color = colors.contentSecondary)
        } else {
            Text(stringResource(R.string.panel_ports_count, ports.size),
                Modifier.padding(horizontal = 16.dp, vertical = 8.dp), style = CoderTheme.type.label,
                color = colors.contentSecondary)
            if (ports.isEmpty()) {
                Text(stringResource(R.string.panel_no_ports), Modifier.padding(horizontal = 16.dp),
                    style = CoderTheme.type.bodySmall, color = colors.contentSecondary)
            }
            ports.forEach { port ->
                val url = panelPortUrl(feed, view, workspace, agent, port)
                MenuRow(stringResource(R.string.panel_port, port.port), R.drawable.ic_external,
                    enabled = url != null && isRunning, supporting = port.processName.takeIf { it.isNotEmpty() }) {
                    close()
                    context.openWebLink(url)
                }
            }
        }
    }
}

// The forwarded port's URL under the workspace's saved protocol.
private fun panelPortUrl(feed: ConversationFeed, view: ConversationView, workspace: BoundWorkspace,
    agent: BoundAgent, port: ListeningPort): HttpUrl? {
    val wildcard = view.proxyWildcard ?: return null
    val id = view.record?.workspaceId ?: return null
    return PortForwardHost(wildcard, agent.name, workspace.name, workspace.owner)
        .url(port.port, feed.portsPreference.value(id))
}

@Composable
private fun MenuRow(label: String, icon: Int, enabled: Boolean, supporting: String? = null, onClick: () -> Unit) {
    DropdownMenuItem(text = {
        Column {
            Text(label, style = CoderTheme.type.bodySmall, color = if (enabled) CoderTheme.colors.contentPrimary
                else CoderTheme.colors.contentSecondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (supporting != null) Text(supporting, style = CoderTheme.type.caption,
                color = CoderTheme.colors.contentSecondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }, leadingIcon = {
        Icon(painterResource(icon), null, Modifier.size(18.dp))
    }, enabled = enabled, onClick = onClick)
}
