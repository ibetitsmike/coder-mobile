package com.coder.agents.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.coder.agents.R
import com.coder.agents.conversation.ConversationFeed
import com.coder.agents.conversation.ConversationView
import com.coder.agents.conversation.PanelTab
import com.coder.agents.conversation.PanelTerminals
import com.coder.agents.conversation.boundAgent
import com.coder.agents.conversation.offersPorts
import com.coder.agents.conversation.optionalRequest
import com.coder.agents.conversation.portForwardHost
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.workspaces.AgentApp
import com.coder.agents.workspaces.ListeningPort
import com.coder.agents.workspaces.agentAppUrl
import com.coder.agents.workspaces.embeddable
import com.coder.agents.workspaces.offered
import com.coder.agents.workspaces.url
import kotlinx.coroutines.delay
import okhttp3.HttpUrl

private const val portsInterval = 5_000L
private const val browserSlug = "agent-browser"

internal fun ConversationFeed.showsTerminal(view: ConversationView) = terminals != null && view.record?.workspaceId != null

internal fun ConversationFeed.showsPreviews(view: ConversationView) = previews?.tabs?.isNotEmpty() == true

@Composable
internal fun PanelTabBar(feed: ConversationFeed, view: ConversationView, pane: Boolean, tab: PanelTab,
    onExpired: () -> Unit, onSelect: (PanelTab) -> Unit) {
    val tabs = @Composable { modifier: Modifier ->
        PanelTabs(pane, tab, feed.showsTerminal(view), feed.showsPreviews(view), modifier, onSelect)
    }
    val menu = @Composable {
        AddPanelMenu(view, feed.terminals, pane, feed.origin, { feed.portProtocol.value(it) }, feed::listeningPorts, onExpired)
    }
    // Without a terminal, an app or a port the menu would be empty.
    val offers = feed.terminals != null || view.offersPorts || view.boundAgent?.apps.orEmpty().any { !it.hidden }
    if (pane) Column(Modifier.padding(top = 12.dp)) {
        tabs(Modifier.fillMaxWidth().padding(horizontal = 16.dp))
        if (offers) {
            menu()
            HorizontalDivider(color = CoderTheme.colors.borderDefault)
        }
    } else Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = if (offers) 8.dp else 16.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
        tabs(Modifier.weight(1f))
        if (offers) menu()
    }
}

@Composable
internal fun PanelTabs(pane: Boolean, tab: PanelTab, terminal: Boolean, preview: Boolean,
    modifier: Modifier = Modifier, onSelect: (PanelTab) -> Unit) {
    val tabs = buildList {
        add(PanelTab.Summary)
        add(PanelTab.Git)
        if (terminal) add(PanelTab.Terminal)
        if (preview) add(PanelTab.Preview)
    }
    SingleChoiceSegmentedButtonRow(modifier) {
        tabs.forEachIndexed { index, value ->
            val label = when (value) {
                PanelTab.Summary -> if (pane) R.string.overview_title else R.string.overview_summary
                PanelTab.Git -> R.string.git_title
                PanelTab.Terminal -> R.string.panel_terminal
                PanelTab.Preview -> R.string.panel_preview
            }
            // Three labels need the width of the check mark.
            SegmentedButton(selected = tab == value, onClick = { onSelect(value) }, icon = {},
                shape = SegmentedButtonDefaults.itemShape(index, tabs.size), modifier = Modifier.heightIn(min = 48.dp),
                contentPadding = PaddingValues(horizontal = 6.dp)) {
                val style = CoderTheme.type.listTitle
                // Large text on a small phone shrinks to fit.
                Text(stringResource(label), style = style, maxLines = 1, overflow = TextOverflow.Ellipsis,
                    autoSize = TextAutoSize.StepBased(minFontSize = 11.sp, maxFontSize = style.fontSize))
            }
        }
    }
}

// Everything but a terminal opens in the browser.
@Composable
internal fun AddPanelMenu(view: ConversationView, terminals: PanelTerminals?, pane: Boolean, origin: HttpUrl,
    protocol: (workspaceId: String) -> String, listeningPorts: suspend (agentId: String) -> List<ListeningPort>,
    onExpired: () -> Unit, initiallyOpen: Boolean = false) {
    var open by remember { mutableStateOf(initiallyOpen) }
    val context = LocalContext.current
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val colors = CoderTheme.colors
    val agent = view.boundAgent
    val portsAgent = agent?.takeIf { view.offersPorts && it.connected }?.id
    var ports by remember(portsAgent) { mutableStateOf<List<ListeningPort>?>(null) }
    if (open && portsAgent != null) LaunchedEffect(portsAgent, lifecycle) {
        lifecycle.repeatOnStart(onExpired) {
            while (true) {
                optionalRequest { listeningPorts(portsAgent) }?.let { ports = it }
                delay(portsInterval)
            }
        }
    }
    val label = stringResource(R.string.panel_add_panel)
    Box {
        if (pane) Row(Modifier.clickable(role = Role.Button) { open = true }.heightIn(min = 48.dp).padding(horizontal = 16.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Icon(painterResource(R.drawable.ic_plus), null, Modifier.size(18.dp), tint = colors.contentPrimary)
            Text(label, style = CoderTheme.type.bodySmall)
        } else IconButton(onClick = { open = true }) {
            Icon(painterResource(R.drawable.ic_plus), label, Modifier.size(22.dp), tint = colors.contentPrimary)
        }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }, containerColor = colors.surfaceRaised) {
            val running = view.workspace?.status == "running"
            fun link(app: AgentApp): HttpUrl? {
                val workspace = view.workspace ?: return null
                return agentAppUrl(app, workspace.owner, workspace.name, agent?.name ?: return null, origin, view.proxyWildcard)
            }
            fun visit(url: HttpUrl?) {
                open = false
                context.openWebLink(url)
            }
            val apps = agent?.apps.orEmpty().filter { !it.hidden }
            val browser = apps.firstOrNull { it.slug == browserSlug && it.embeddable && it.offered }?.let(::link)
            if (browser != null) {
                PanelMenuItem(stringResource(R.string.panel_browser), R.drawable.ic_receipt_globe, running) { visit(browser) }
                HorizontalDivider(color = colors.borderDefault)
            }
            if (terminals != null) PanelMenuItem(stringResource(R.string.panel_new_terminal), R.drawable.ic_tool_terminal,
                terminals.canCreate) {
                open = false
                terminals.create()
            }
            val others = apps.filter { it.slug != browserSlug }
            if (others.isNotEmpty() && terminals != null) HorizontalDivider(color = colors.borderDefault)
            for (app in others) {
                val name = app.name ?: app.slug
                val command = app.command
                if (command != null) PanelMenuItem(name, R.drawable.ic_tool_terminal, terminals?.canCreate == true) {
                    open = false
                    terminals?.openApp(app.id, name, command)
                } else {
                    val url = link(app)
                    PanelMenuItem(name, if (url == null) R.drawable.ic_lock else R.drawable.ic_external, running && url != null) { visit(url) }
                }
            }
            if (view.offersPorts) {
                val found = ports
                HorizontalDivider(color = colors.borderDefault)
                Text(if (found.isNullOrEmpty()) stringResource(R.string.panel_ports) else stringResource(R.string.panel_ports_count, found.size),
                    Modifier.padding(horizontal = 12.dp, vertical = 8.dp), style = CoderTheme.type.label, color = colors.contentSecondary)
                if (found?.isEmpty() == true) Text(stringResource(R.string.panel_no_ports),
                    Modifier.padding(start = 12.dp, end = 12.dp, bottom = 8.dp), style = CoderTheme.type.bodySmall)
                for (port in found.orEmpty()) {
                    val url = view.record?.workspaceId?.let { view.portForwardHost?.url(port.port, protocol(it)) }
                    PanelMenuItem(stringResource(R.string.panel_port, port.port), R.drawable.ic_external, running && url != null,
                        port.processName) { visit(url) }
                }
            }
        }
    }
}

@Composable
private fun PanelMenuItem(label: String, icon: Int, enabled: Boolean, detail: String = "", onClick: () -> Unit) {
    DropdownMenuItem(enabled = enabled, onClick = onClick, leadingIcon = { Icon(painterResource(icon), null, Modifier.size(20.dp)) },
        text = {
            Column {
                Text(label, style = CoderTheme.type.bodySmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                if (detail.isNotEmpty()) Text(detail, style = CoderTheme.type.caption, color = CoderTheme.colors.contentSecondary,
                    maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        })
}
