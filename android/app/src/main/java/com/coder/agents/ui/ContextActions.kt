package com.coder.agents.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.coder.agents.R
import com.coder.agents.conversation.ChatCommand
import com.coder.agents.conversation.ContextAction
import com.coder.agents.conversation.ConversationFeed
import com.coder.agents.conversation.ConversationView
import com.coder.agents.conversation.accepts
import com.coder.agents.conversation.busy
import com.coder.agents.ui.theme.CoderTheme

// iOS ContextSheet: what the user can do about a full context without typing a command.
@Composable
internal fun ContextActions(view: ConversationView, onSettings: () -> Unit, onSubmit: (ContextAction) -> Unit) {
    val colors = CoderTheme.colors
    var asked by remember { mutableStateOf<ChatCommand?>(null) }
    @Composable
    fun command(command: ChatCommand, icon: Int, label: Int, color: Color = Color.Unspecified) {
        val enabled = view.accepts(ContextAction(command))
        val queued = command == ChatCommand.Clear && !view.busy && !view.history?.shownQueue.isNullOrEmpty()
        val reason = if (queued) R.string.context_wait_queue else R.string.context_wait_turn
        ActionLine(icon, label, reason.takeIf { !enabled }, color, if (enabled) ({ asked = command }) else null)
    }
    HorizontalDivider(Modifier.padding(top = 12.dp), color = colors.borderDefault)
    command(ChatCommand.Compact, R.drawable.ic_compact, R.string.context_compact)
    command(ChatCommand.Clear, R.drawable.ic_eraser, R.string.context_clear, colors.contentDestructive)
    ActionLine(R.drawable.ic_settings, R.string.context_settings, onClick = onSettings)
    asked?.let { command ->
        val clear = command == ChatCommand.Clear
        AlertDialog(
            onDismissRequest = { asked = null },
            title = { Text(stringResource(if (clear) R.string.context_clear_title else R.string.context_compact_title), style = CoderTheme.type.heading) },
            text = { Text(stringResource(if (clear) R.string.context_clear_message else R.string.context_compact_message), style = CoderTheme.type.body) },
            confirmButton = {
                TextButton(enabled = view.accepts(ContextAction(command)), onClick = {
                    asked = null
                    onSubmit(ContextAction(command))
                }) {
                    Text(stringResource(if (clear) R.string.context_clear else R.string.context_compact),
                        color = if (clear) colors.contentDestructive else Color.Unspecified)
                }
            },
            dismissButton = { TextButton(onClick = { asked = null }) { Text(stringResource(android.R.string.cancel)) } },
        )
    }
}

@Composable
private fun ActionLine(icon: Int, label: Int, reason: Int? = null, color: Color = Color.Unspecified, onClick: (() -> Unit)?) {
    val colors = CoderTheme.colors
    val shown = if (onClick == null) Color.Unspecified else color
    Row(Modifier.fillMaxWidth().then(if (onClick == null) Modifier.alpha(0.6f) else Modifier.clickable(role = Role.Button, onClick = onClick))
        .heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Icon(painterResource(icon), null, Modifier.size(18.dp), tint = if (shown == Color.Unspecified) colors.contentSecondary else shown)
        Column {
            Text(stringResource(label), style = CoderTheme.type.bodySmall, color = shown)
            if (reason != null) Text(stringResource(reason), style = CoderTheme.type.caption, color = colors.contentSecondary)
        }
    }
}

/** The settings page over the chat. */
@Composable
internal fun CompactionDialog(feed: ConversationFeed, onDismiss: () -> Unit) {
    val close = {
        feed.reloadContextSettings()
        onDismiss()
    }
    Dialog(onDismissRequest = close, properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        Surface(Modifier.fillMaxSize(), color = CoderTheme.colors.surfacePrimary) { CompactionSettings(feed.compaction, feed.writes, close) }
    }
}
