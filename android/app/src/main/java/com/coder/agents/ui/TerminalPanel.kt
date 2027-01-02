package com.coder.agents.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.conversation.ConversationFeed
import com.coder.agents.conversation.ConversationView
import com.coder.agents.conversation.PanelTerminals
import com.coder.agents.conversation.StartAction
import com.coder.agents.conversation.boundAgent
import com.coder.agents.conversation.namedTerminals
import com.coder.agents.conversation.portForwardHost
import com.coder.agents.conversation.startAction
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.workspaces.BuildStatus

// The panel's Terminal tab (iOS TerminalPanelView).
@Composable
internal fun TerminalPanel(feed: ConversationFeed, view: ConversationView, pane: Boolean) {
    val terminals = feed.terminals ?: return
    val agent = view.boundAgent
    val items = namedTerminals(terminals.tabs) { number ->
        if (number == 1) stringResource(R.string.panel_terminal) else stringResource(R.string.panel_terminal_numbered, number)
    }
    Column(Modifier.fillMaxSize().imePadding()) {
        val place = LocalPanelPlace.current
        if (pane) PanelPages(stringResource(R.string.panel_terminals), R.drawable.ic_tool_terminal, stringResource(R.string.panel_terminal),
            items.map { PanelCapsule(it.tab.id, it.label) }, terminals.active?.id, terminals::select, { terminals.close(it) }) {
            if (place != null) FullSizeButton(place)
        } else if (items.isNotEmpty() || terminals.canCreate) {
            val canCreate = terminals.canCreate
            PanelCapsules(stringResource(R.string.panel_terminals), items.map { PanelCapsule(it.tab.id, it.label) },
                terminals.active?.id, terminals::select, { terminals.close(it) }) { NewTerminalButton(terminals, canCreate) }
            HorizontalDivider(color = CoderTheme.colors.borderDefault)
        }
        val tab = terminals.active
        when {
            view.workspace?.status != BuildStatus.Running || agent == null -> WorkspaceState(feed, view)
            tab == null -> PanelEmptyState(R.drawable.ic_tool_terminal, stringResource(R.string.panel_terminal_empty)) {
                PanelButton(R.string.panel_new_terminal, enabled = terminals.canCreate, onClick = terminals::create)
            }
            else -> key(tab.id) {
                terminals.host(tab)?.let { host ->
                    OneWindow(host.holder) {
                        TerminalScreenBody(host, agent.lifecycle, view.portForwardHost, Modifier.weight(1f)) {
                            terminals.restart(tab.id)
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun NewTerminalButton(terminals: PanelTerminals, enabled: Boolean) {
    val colors = CoderTheme.colors
    val label = stringResource(R.string.panel_new_terminal_tab)
    Surface(onClick = terminals::create, enabled = enabled, shape = CircleShape, color = colors.surfaceRaised,
        contentColor = colors.contentSecondary, border = BorderStroke(1.dp, colors.borderSecondary),
        modifier = Modifier.heightIn(min = 36.dp).semantics { contentDescription = label }) {
        Row(Modifier.padding(horizontal = 10.dp), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Icon(painterResource(R.drawable.ic_plus), null, Modifier.size(16.dp))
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
    val status = workspace.status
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
        status?.halted == true -> PanelEmptyState(R.drawable.ic_error, stringResource(R.string.terminal_state_failed, transition))
        status == BuildStatus.Deleted -> PanelEmptyState(R.drawable.ic_trash, stringResource(R.string.terminal_state_deleted))
        status == BuildStatus.Running -> PanelProgress(stringResource(R.string.terminal_state_no_agent))
        else -> PanelProgress(stringResource(R.string.terminal_state_transition, status?.wire.orEmpty()))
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
