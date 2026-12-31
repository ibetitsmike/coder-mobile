package com.coder.agents.ui

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LifecycleStartEffect
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.coder.agents.R
import com.coder.agents.alerts.AgentAlerts
import com.coder.agents.alerts.InboxModel
import com.coder.agents.alerts.InboxItem
import com.coder.agents.auth.Session
import com.coder.agents.ui.theme.CoderTheme
import java.time.Instant
import kotlinx.coroutines.launch

internal class InboxEntry(val unread: Int, val button: @Composable () -> Unit)

@Composable
internal fun rememberInboxButton(session: Session, selection: ChatSelection, alerts: AgentAlerts?): InboxEntry {
    val model = remember(session) {
        InboxModel(session, onItems = { items, live -> alerts?.messages(items, live) })
    }
    val scope = rememberCoroutineScope()
    var revision by remember { mutableIntStateOf(0) }
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    LaunchedEffect(model, lifecycle, revision) { lifecycle.repeatOnStart { model.watch() } }
    val current = model.inbox
    val count = current?.unread ?: 0
    val busy = model.busy
    if (selection.inbox) {
        LifecycleStartEffect(alerts) {
            alerts?.inboxShown(true)
            onStopOrDispose { alerts?.inboxShown(false) }
        }
        val context = LocalContext.current
        val title = stringResource(R.string.inbox_title)
        val colors = CoderTheme.colors
        AgentSheet({ selection.inbox = false }, Modifier.semantics { paneTitle = title }) {
            Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(title, Modifier.weight(1f), style = CoderTheme.type.heading)
                if (count > 0) TextButton(enabled = !busy, onClick = { scope.launch { model.markAll() } }) { Text(stringResource(R.string.inbox_mark_all)) }
                IconButton(onClick = { context.openWebLink(session.account.origin.resolve("/settings/notifications")) }) {
                    Icon(painterResource(R.drawable.ic_settings), stringResource(R.string.inbox_settings))
                }
            }
            val message = model.error ?: R.string.inbox_watch_error.takeIf { model.disconnected }
            if (message != null) Row(Modifier.padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(stringResource(message), Modifier.weight(1f), style = CoderTheme.type.bodySmall)
                TextButton(enabled = !busy, onClick = { revision++ }) { Text(stringResource(R.string.chat_retry)) }
            }
            if (current == null && message == null || busy) LinearProgressIndicator(Modifier.fillMaxWidth())
            if (current != null) LazyColumn(Modifier.weight(1f, fill = false), contentPadding = PaddingValues(bottom = 16.dp)) {
                if (current.items.isEmpty()) item {
                    Text(stringResource(R.string.inbox_empty), Modifier.padding(24.dp), style = CoderTheme.type.body)
                }
                items(current.items, key = { it.id }) { item ->
                    HorizontalDivider(color = colors.borderDefault)
                    NotificationRow(item, busy) { scope.launch { model.mark(item.id) } }
                }
                if (current.more) item {
                    TextButton(modifier = Modifier.fillMaxWidth(), enabled = !busy, onClick = { scope.launch { model.more() } }) { Text(stringResource(R.string.inbox_more)) }
                }
            }
        }
    }
    return InboxEntry(count, button = {
        IconButton(onClick = { selection.inbox = true }) {
            val display = if (count > 99) "99+" else count.toString()
            BadgedBox(badge = { if (count > 0) Badge { Text(display) } }) {
                Icon(painterResource(R.drawable.ic_bell), if (count > 0) stringResource(R.string.inbox_unread, display)
                    else stringResource(R.string.settings_notifications))
            }
        }
    })
}

@Composable
private fun NotificationRow(item: InboxItem, busy: Boolean, mark: () -> Unit) {
    val context = LocalContext.current
    val colors = CoderTheme.colors
    Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 12.dp)) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            MessageMarkdown(item.content, style = CoderTheme.type.body)
            Text(relativeTime(item.created, Instant.now()), style = CoderTheme.type.label, color = colors.contentSecondary)
            if (item.actions.isNotEmpty()) FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                for (action in item.actions) OutlinedButton(enabled = !busy, onClick = {
                    if (item.unread) mark()
                    context.openWebLink(action.url)
                }) { Text(action.label) }
            }
        }
        if (item.unread) IconButton(enabled = !busy, onClick = mark) {
            Icon(painterResource(R.drawable.ic_action_mark_read), stringResource(R.string.action_mark_read), tint = colors.contentLink)
        }
    }
}
