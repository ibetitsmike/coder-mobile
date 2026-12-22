package com.coder.agents.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.chats.ChatSummary
import com.coder.agents.conversation.ConversationFeed
import com.coder.agents.conversation.ConversationView
import com.coder.agents.git.GitPanel
import com.coder.agents.conversation.PanelTab
import com.coder.agents.conversation.PanelTerminals
import com.coder.agents.conversation.PanelTerminalItem
import kotlinx.coroutines.flow.update
import com.coder.agents.ui.theme.CoderTheme

// The panel's Terminal tab (iOS ChatPanelView + TerminalPanelView). The pane
// shows the same content inline.
@Composable
internal fun terminalPanelContent(feed: ConversationFeed, view: ConversationView, chat: ChatSummary,
    panel: GitPanel, onExpired: () -> Unit): @Composable (Boolean) -> Unit {
    val terminals = feed.terminals
    fun navigate(tab: PanelTab) {
        feed.git.panel.update { it?.copy(tab = tab) ?: GitPanel(tab = tab) }
    }
    val close = { feed.git.panel.value = null }
    return { pane ->
        if (!pane) {
            AgentSheet(onDismissRequest = close) {
                PanelTabs(pane, panel.tab, terminal = true) { navigate(it) }
                Box(Modifier.fillMaxWidth().fillMaxHeight(0.86f).imePadding()) {
                    if (terminals != null) TerminalPanelView(terminals, view, pane, onExpired, Modifier.fillMaxSize())
                }
            }
        } else {
            Column(Modifier.fillMaxSize()) {
                PanelTabs(pane, panel.tab, terminal = true) { navigate(it) }
                if (terminals != null) TerminalPanelView(terminals, view, pane, onExpired, Modifier.weight(1f))
            }
        }
    }
}

// The terminal capsules, then the active terminal or why there is none.
@Composable
internal fun TerminalPanelView(terminals: PanelTerminals, view: ConversationView, pane: Boolean,
    onExpired: () -> Unit, modifier: Modifier) {
    val agent = view.workspace?.agents?.get(view.record?.agent)
    Column(modifier) {
        if (terminals.canCreateTerminal || terminals.tabs.isNotEmpty()) {
            TerminalTabsRow(terminals, pane)
            HorizontalDivider(color = CoderTheme.colors.borderDefault)
        }
        when {
            view.workspace != null && terminals.isRunning && agent != null -> {
                val item = terminals.tabs.firstOrNull { it.id == terminals.activeID }
                val host = item?.let { terminals.host(it) }
                if (host != null) {
                    key(item.id) {
                        TerminalScreenBody(host, agent.lifecycle, null, onExpired, Modifier.weight(1f))
                    }
                } else {
                    TerminalEmpty(terminals, Modifier.weight(1f))
                }
            }
            // The workspace is not ready to open a terminal (part of the
            // workspace state rules). Replaced by the start/failed states.
            else -> Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
                CircularProgressIndicator()
            }
        }
    }
}

// One capsule per terminal, plus "New terminal tab"; long press closes a tab.
@Composable
private fun TerminalTabsRow(terminals: PanelTerminals, pane: Boolean) {
    var number = 0
    val items = terminals.tabs.map { tab ->
        val label = tab.label ?: run {
            number++
            if (number == 1) stringResource(R.string.panel_terminal_name)
            else stringResource(R.string.panel_terminal_numbered, number)
        }
        PanelTerminalItem(tab, label)
    }
    var menu by remember { mutableStateOf<String?>(null) }
    val group = stringResource(R.string.panel_terminals)
    Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(horizontal = 16.dp)
        .semantics { paneTitle = group },
        horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        items.forEach { item ->
            key(item.tab.id) {
                PanelTabCapsule(item.label, active = item.tab.id == terminals.activeID, pane,
                    onSelect = { terminals.select(item.tab.id) },
                    onLongClick = { menu = item.tab.id },
                    closeLabel = stringResource(R.string.panel_close_tab, item.label),
                    onClose = { terminals.closeTerminal(item.tab.id) })
                DropdownMenu(expanded = menu == item.tab.id, onDismissRequest = { menu = null }) {
                    DropdownMenuItem(text = {
                        Text(stringResource(R.string.panel_close_tab, item.label), color = CoderTheme.colors.contentDestructive)
                    }, onClick = {
                        menu = null
                        terminals.closeTerminal(item.tab.id)
                    })
                }
            }
        }
        NewTabCapsule(terminals, pane)
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun PanelTabCapsule(label: String, active: Boolean, pane: Boolean, onSelect: () -> Unit,
    onLongClick: () -> Unit, closeLabel: String, onClose: () -> Unit) {
    val colors = CoderTheme.colors
    val shape = RoundedCornerShape(50)
    Box(Modifier.clip(shape).background(if (active) colors.surfaceInvert else colors.surfaceSecondary)
        .then(if (active) Modifier else Modifier.border(1.dp, colors.borderSecondary, shape))
        .combinedClickable(onClick = onSelect, onLongClick = onLongClick, onLongClickLabel = closeLabel)
        .semantics { customActions = listOf(CustomAccessibilityAction(closeLabel) { onClose(); true }) }
        .heightIn(min = if (pane) 48.dp else 36.dp).padding(horizontal = 14.dp),
        contentAlignment = Alignment.Center) {
        Text(label, style = CoderTheme.type.code, maxLines = 1, overflow = TextOverflow.Ellipsis,
            color = if (active) colors.contentInvert else colors.contentSecondary)
    }
}

@Composable
private fun NewTabCapsule(terminals: PanelTerminals, pane: Boolean) {
    val colors = CoderTheme.colors
    val shape = RoundedCornerShape(50)
    val label = stringResource(R.string.panel_new_terminal_tab)
    Surface(onClick = terminals::newTerminal, enabled = terminals.canCreateTerminal, shape = shape,
        color = colors.surfaceSecondary, contentColor = colors.contentPrimary,
        border = BorderStroke(1.dp, colors.borderSecondary),
        modifier = Modifier.heightIn(min = if (pane) 48.dp else 36.dp)
            .semantics { contentDescription = label }) {
        if (pane) {
            Row(Modifier.padding(horizontal = 14.dp), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(stringResource(R.string.panel_new_terminal), style = CoderTheme.type.code, maxLines = 1)
                Icon(painterResource(R.drawable.ic_plus), null, Modifier.size(16.dp))
            }
        } else {
            Box(Modifier.width(36.dp).fillMaxHeight(), contentAlignment = Alignment.Center) {
                Icon(painterResource(R.drawable.ic_plus), null, Modifier.size(16.dp))
            }
        }
    }
}

// The panel shows this when the workspace runs but every terminal is closed
// (iOS PanelEmptyState).
@Composable
private fun TerminalEmpty(terminals: PanelTerminals, modifier: Modifier) {
    val colors = CoderTheme.colors
    Column(modifier.fillMaxWidth().padding(vertical = 40.dp, horizontal = 24.dp),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Box(Modifier.size(44.dp).clip(RoundedCornerShape(10.dp)).background(colors.surfaceSecondary),
            contentAlignment = Alignment.Center) {
            Icon(painterResource(R.drawable.ic_tool_terminal), null, Modifier.size(20.dp), tint = colors.contentSecondary)
        }
        Text(stringResource(R.string.panel_terminal_empty), style = CoderTheme.type.listTitle,
            color = colors.contentPrimary, textAlign = TextAlign.Center)
        Button(onClick = terminals::newTerminal, enabled = terminals.canCreateTerminal,
            modifier = Modifier.heightIn(min = 48.dp), shape = RoundedCornerShape(8.dp),
            colors = ButtonDefaults.outlinedButtonColors(contentColor = colors.contentPrimary),
            border = ButtonDefaults.outlinedButtonBorder(enabled = terminals.canCreateTerminal)) {
            Text(stringResource(R.string.panel_new_terminal), style = CoderTheme.type.button)
        }
    }
}
