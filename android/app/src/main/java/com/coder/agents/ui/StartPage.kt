package com.coder.agents.ui

import android.content.res.Configuration
import android.view.KeyEvent
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.chats.ChatStatus
import com.coder.agents.chats.ChatSummary
import com.coder.agents.chats.eligibleForAttention
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.workspaces.Workspace
import java.time.Instant

/** What a pane offers while nothing in the list beside it is open. */
@Composable
private fun StartPage(title: Int, text: Int, content: @Composable ColumnScope.() -> Unit) {
    Box(Modifier.fillMaxSize().verticalScroll(rememberScrollState()), contentAlignment = Alignment.Center) {
        Column(Modifier.widthIn(max = 640.dp).fillMaxWidth().padding(24.dp),
            verticalArrangement = Arrangement.spacedBy(24.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                Text(stringResource(title), Modifier.semantics { heading() }, style = CoderTheme.type.title, textAlign = TextAlign.Center)
                Text(stringResource(text), style = CoderTheme.type.body, color = CoderTheme.colors.contentSecondary, textAlign = TextAlign.Center)
            }
            content()
        }
    }
}

@Composable
private fun <T> StartCards(heading: Int, rows: List<T>, card: @Composable (T) -> Unit) {
    if (rows.isEmpty()) return
    Column(Modifier.fillMaxWidth()) {
        Text(stringResource(heading), Modifier.padding(start = 12.dp, bottom = 8.dp).semantics { heading() },
            style = CoderTheme.type.label, color = CoderTheme.colors.contentSecondary)
        rows.forEachIndexed { index, row ->
            Column(Modifier.listCard(index == 0, index == rows.lastIndex, 14.dp)) {
                if (index > 0) HorizontalDivider(color = CoderTheme.colors.borderDefault)
                card(row)
            }
        }
    }
}

/** [rows] is what the list has loaded. It is empty without a connection. */
@Composable
internal fun WorkspaceStartPage(rows: List<Workspace>, userId: String, now: Instant, icon: @Composable (Workspace) -> ImageBitmap?,
    onOpen: (Workspace) -> Unit, onFind: (() -> Unit)?) {
    StartPage(R.string.ws_choose, R.string.ws_choose_detail) {
        StartCards(R.string.ws_recent, recentlyUsed(rows)) { row ->
            WorkspaceRow(row.rowData(userId, icon(row)), now, Modifier.clickable { onOpen(row) })
        }
        if (onFind != null) OutlinedButton(onClick = onFind) {
            Icon(painterResource(R.drawable.ic_search), null, Modifier.size(18.dp))
            Spacer(Modifier.width(8.dp))
            Text(stringResource(R.string.ws_find), style = CoderTheme.type.button)
        }
    }
}

/** [rows] is what the list has loaded. It is empty without a connection. */
@Composable
internal fun ChatStartPage(rows: List<ChatSummary>, now: Instant, actions: ChatActionState, onChat: (String) -> Unit, onCreate: () -> Unit) {
    StartPage(R.string.new_chat, R.string.conversation_empty) {
        Button(onClick = onCreate) {
            Icon(painterResource(R.drawable.ic_plus), null, Modifier.size(18.dp))
            Spacer(Modifier.width(8.dp))
            Text(stringResource(R.string.new_chat), style = CoderTheme.type.button)
        }
        val start = startChats(rows, actions.source.userId)
        StartCards(if (start.waiting) R.string.chat_start_waiting else R.string.chat_start_recent, start.rows) { row ->
            ChatItem(row, now, onChat, actions, expansion = null, pane = true, selectedId = null, listRow = false)
        }
        if (LocalConfiguration.current.keyboard == Configuration.KEYBOARD_QWERTY) Column(Modifier.fillMaxWidth()) {
            for (shortcut in startShortcuts) ShortcutRow(shortcut)
        }
    }
}

private val startShortcuts = listOf(KeyShortcut.NewChat, KeyShortcut.Search, KeyShortcut.NextChat)

@Composable
private fun ShortcutRow(shortcut: KeyShortcut) {
    val colors = CoderTheme.colors
    Row(Modifier.fillMaxWidth().heightIn(min = 40.dp).padding(horizontal = 12.dp).semantics(mergeDescendants = true) {},
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Text(stringResource(shortcut.label), Modifier.weight(1f), style = CoderTheme.type.bodySmall, color = colors.contentSecondary)
        val shape = RoundedCornerShape(4.dp)
        Text(shortcut.keys, Modifier.clip(shape).background(colors.surfaceSecondary).border(1.dp, colors.borderDefault, shape)
            .padding(horizontal = 6.dp, vertical = 3.dp), style = CoderTheme.type.caption, color = colors.contentSecondary)
    }
}

private val KeyShortcut.keys: String get() = listOfNotNull(
    "Ctrl".takeIf { modifiers and KeyEvent.META_CTRL_ON != 0 },
    KeyEvent.keyCodeToString(key).removePrefix("KEYCODE_").lowercase().replaceFirstChar(Char::uppercase),
).joinToString(" ")

internal fun recentlyUsed(rows: List<Workspace>): List<Workspace> =
    rows.filter { it.templateLoaded }.sortedByDescending { it.lastUsed ?: Instant.EPOCH }.take(4)

internal data class StartChats(val waiting: Boolean, val rows: List<ChatSummary>)

/** The newest chats that wait for an answer of the user, else the newest ones. */
internal fun startChats(rows: List<ChatSummary>, userId: String): StartChats {
    val waiting = rows.filter { it.eligibleForAttention(userId) && (it.hasOpenQuestion || it.shownStatus == ChatStatus.RequiresAction) }
    return StartChats(waiting.isNotEmpty(), waiting.ifEmpty { rows }.sortedByDescending { it.updatedAt }.take(2))
}
