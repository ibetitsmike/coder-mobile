package com.coder.agents.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.minimumInteractiveComponentSize
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.conversation.ConversationFeed
import com.coder.agents.conversation.ConversationView
import com.coder.agents.conversation.PanelTerminalItem
import com.coder.agents.conversation.PanelTerminals
import com.coder.agents.conversation.StartAction
import com.coder.agents.conversation.boundAgent
import com.coder.agents.conversation.namedTerminals
import com.coder.agents.conversation.portForwardHost
import com.coder.agents.conversation.startAction
import com.coder.agents.conversation.stoppedStatuses
import com.coder.agents.ui.theme.CoderTheme

// The panel's Terminal tab (iOS TerminalPanelView).
@Composable
internal fun TerminalPanel(feed: ConversationFeed, view: ConversationView, pane: Boolean, onExpired: () -> Unit) {
    val terminals = feed.terminals ?: return
    val agent = view.boundAgent
    val items = namedTerminals(terminals.tabs) { number ->
        if (number == 1) stringResource(R.string.panel_terminal) else stringResource(R.string.panel_terminal_numbered, number)
    }
    Column(Modifier.fillMaxSize().imePadding()) {
        if (items.isNotEmpty() || terminals.canCreate) {
            TerminalTabs(terminals, items, terminals.active?.id, terminals.canCreate, pane)
            HorizontalDivider(color = CoderTheme.colors.borderDefault)
        }
        val tab = terminals.active
        when {
            view.workspace?.status != "running" || agent == null -> WorkspaceState(feed, view)
            tab == null -> PanelEmptyState(R.drawable.ic_tool_terminal, stringResource(R.string.panel_terminal_empty)) {
                PanelButton(R.string.panel_new_terminal, enabled = terminals.canCreate, onClick = terminals::create)
            }
            else -> key(tab.id) {
                terminals.host(tab)?.let { host ->
                    TerminalScreenBody(host, agent.lifecycle, view.portForwardHost, onExpired, Modifier.weight(1f)) {
                        terminals.restart(tab.id)
                    }
                }
            }
        }
    }
}

@Composable
private fun TerminalTabs(terminals: PanelTerminals, items: List<PanelTerminalItem>, active: String?, canCreate: Boolean, pane: Boolean) {
    val colors = CoderTheme.colors
    val group = stringResource(R.string.panel_terminals)
    Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(horizontal = 16.dp, vertical = 4.dp)
        .semantics { contentDescription = group; collectionInfo = CollectionInfo(1, items.size) },
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        for (item in items) key(item.tab.id) {
            TerminalCapsule(item.label, item.tab.id == active, { terminals.select(item.tab.id) }, { terminals.close(item.tab.id) })
        }
        val label = stringResource(R.string.panel_new_terminal_tab)
        Surface(onClick = terminals::create, enabled = canCreate, shape = CircleShape, color = colors.surfaceRaised,
            contentColor = colors.contentSecondary, border = BorderStroke(1.dp, colors.borderSecondary),
            modifier = Modifier.heightIn(min = 36.dp).semantics { contentDescription = label }) {
            Row(Modifier.padding(horizontal = 10.dp), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Icon(painterResource(R.drawable.ic_plus), null, Modifier.size(16.dp))
                if (pane) Text(stringResource(R.string.panel_new_terminal), style = CoderTheme.type.bodySmall)
            }
        }
    }
}

@Composable
internal fun TerminalCapsule(label: String, active: Boolean, onSelect: () -> Unit, onClose: () -> Unit) {
    val colors = CoderTheme.colors
    val close = stringResource(R.string.panel_close_tab, label)
    var menu by remember { mutableStateOf(false) }
    Box {
        Surface(shape = CircleShape, color = if (active) colors.surfaceInvert else colors.surfaceSecondary,
            contentColor = if (active) colors.contentInvert else colors.contentSecondary,
            border = if (active) null else BorderStroke(1.dp, colors.borderSecondary),
            modifier = Modifier.minimumInteractiveComponentSize()) {
            Box(Modifier.combinedClickable(role = Role.Tab, onLongClick = { menu = true }, onClick = onSelect)
                .semantics { selected = active; customActions = listOf(CustomAccessibilityAction(close) { onClose(); true }) }
                .heightIn(min = 36.dp).widthIn(max = 220.dp).padding(horizontal = 14.dp), contentAlignment = Alignment.Center) {
                Text(label, style = CoderTheme.type.code, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
        DropdownMenu(expanded = menu, onDismissRequest = { menu = false }, containerColor = colors.surfaceRaised) {
            DropdownMenuItem(text = { Text(close, style = CoderTheme.type.bodySmall, color = colors.contentDestructive) },
                leadingIcon = { Icon(painterResource(R.drawable.ic_queue_remove), null, Modifier.size(20.dp), tint = colors.contentDestructive) },
                onClick = {
                    menu = false
                    onClose()
                })
        }
    }
}

// Why no terminal can open (DesktopWorkspaceState.tsx).
@Composable
private fun WorkspaceState(feed: ConversationFeed, view: ConversationView) {
    val workspace = view.workspace
    if (workspace == null) {
        if (view.workspaceFailed) Box(Modifier.padding(horizontal = 16.dp)) { SettingsLoadError(feed::retryWorkspace) } else PanelProgress(null)
        return
    }
    val action = workspace.startAction()
    val status = workspace.status.orEmpty()
    val transition = workspace.transition.orEmpty()
    when {
        action != null -> {
            val update = action == StartAction.Update
            val error = view.startError
            PanelEmptyState(R.drawable.ic_stop,
                stringResource(if (update) R.string.terminal_state_update else R.string.terminal_state_stopped),
                error?.let {
                    if (it.parameters) stringResource(R.string.terminal_start_parameters)
                    else it.message ?: stringResource(R.string.terminal_start_failed)
                }) {
                PanelButton(if (update) R.string.terminal_update else R.string.terminal_start, !view.starting, view.starting, feed::startWorkspace)
            }
        }
        status in stoppedStatuses -> PanelEmptyState(R.drawable.ic_error, stringResource(R.string.terminal_state_failed, transition))
        status == "deleted" -> PanelEmptyState(R.drawable.ic_trash, stringResource(R.string.terminal_state_deleted))
        status == "running" -> PanelProgress(stringResource(R.string.terminal_state_no_agent))
        else -> PanelProgress(stringResource(R.string.terminal_state_transition, status))
    }
}

@Composable
private fun PanelProgress(text: String?) {
    Column(Modifier.fillMaxWidth().padding(vertical = 40.dp, horizontal = 24.dp), horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(10.dp)) {
        CoderSpinner(24.dp)
        if (text != null) Text(text, style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentSecondary, textAlign = TextAlign.Center)
    }
}

@Composable
private fun PanelButton(label: Int, enabled: Boolean, busy: Boolean = false, onClick: () -> Unit) {
    OutlinedButton(onClick = onClick, enabled = enabled, modifier = Modifier.heightIn(min = 48.dp)) {
        if (busy) Box(Modifier.padding(end = 8.dp)) { CoderSpinner(16.dp) }
        Text(stringResource(label), style = CoderTheme.type.button)
    }
}

@Composable
private fun PanelEmptyState(icon: Int, title: String, message: String? = null, action: @Composable () -> Unit = {}) {
    val colors = CoderTheme.colors
    Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(vertical = 40.dp, horizontal = 24.dp),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Box(Modifier.size(44.dp).background(colors.surfaceSecondary, RoundedCornerShape(10.dp)), contentAlignment = Alignment.Center) {
            Icon(painterResource(icon), null, Modifier.size(20.dp), tint = colors.contentSecondary)
        }
        Text(title, style = CoderTheme.type.listTitle, textAlign = TextAlign.Center)
        if (message != null) Text(message, style = CoderTheme.type.bodySmall, color = colors.contentSecondary, textAlign = TextAlign.Center)
        action()
    }
}
