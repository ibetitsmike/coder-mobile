package com.coder.agents.ui

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.coder.agents.R
import com.coder.agents.alerts.Inbox
import com.coder.agents.alerts.InboxItem
import com.coder.agents.alerts.InboxRequests
import com.coder.agents.auth.Session
import com.coder.agents.auth.SessionExpired
import com.coder.agents.auth.coderHttp
import com.coder.agents.auth.readSocket
import com.coder.agents.ui.theme.CoderTheme
import java.io.IOException
import java.time.Instant
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

@Composable
internal fun rememberInboxButton(session: Session, onExpired: () -> Unit): @Composable () -> Unit {
    val api = remember(session) { InboxRequests(session.account.origin) }
    val mutex = remember(api) { Mutex() }
    val scope = rememberCoroutineScope()
    var inbox by remember(api) { mutableStateOf<Inbox?>(null) }
    var busy by remember(api) { mutableStateOf(false) }
    var error by remember(api) { mutableStateOf<Int?>(null) }
    var disconnected by remember(api) { mutableStateOf(false) }
    var revision by remember { mutableIntStateOf(0) }
    var open by rememberSaveable { mutableStateOf(false) }
    suspend fun change(failure: Int, block: suspend () -> Inbox) = mutex.withLock {
        busy = true
        error = null
        try {
            inbox = block()
        } catch (e: CancellationException) {
            throw e
        } catch (_: SessionExpired) {
            onExpired()
        } catch (_: Exception) {
            error = failure
        } finally {
            busy = false
        }
    }
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    LaunchedEffect(api, lifecycle, revision) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            disconnected = false
            suspend fun refresh() = change(R.string.inbox_error) { api.page(session.get(api.list())) }
            var connected = false
            try {
                session.readSocket(api.watch, coderHttp, onOpen = {
                    connected = true
                    refresh()
                }) { text ->
                    val update = runCatching { api.update(text) }.getOrNull() ?: return@readSocket
                    mutex.withLock { inbox = inbox?.receive(update) }
                }
            } catch (_: SessionExpired) {
                onExpired()
                return@repeatOnLifecycle
            } catch (_: IOException) {
                if (!connected) refresh()
            }
            disconnected = true
        }
    }
    val current = inbox
    val count = current?.unread ?: 0
    if (open) {
        val context = LocalContext.current
        val title = stringResource(R.string.inbox_title)
        val colors = CoderTheme.colors
        AgentSheet({ open = false }, Modifier.semantics { paneTitle = title }) {
            Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(title, Modifier.weight(1f), style = CoderTheme.type.heading)
                if (count > 0) TextButton(enabled = !busy, onClick = {
                    scope.launch {
                        change(R.string.inbox_all_error) {
                            session.request(api.markAll())
                            requireNotNull(inbox).markedAll()
                        }
                    }
                }) { Text(stringResource(R.string.inbox_mark_all)) }
                IconButton(onClick = { context.openWebLink(session.account.origin.resolve("/settings/notifications")) }) {
                    Icon(painterResource(R.drawable.ic_settings), stringResource(R.string.inbox_settings))
                }
            }
            val message = error ?: R.string.inbox_watch_error.takeIf { disconnected }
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
                    NotificationRow(item, busy) {
                        scope.launch {
                            change(R.string.inbox_mark_error) {
                                val update = api.update(session.request(api.mark(item.id)))
                                requireNotNull(inbox).marked(update)
                            }
                        }
                    }
                }
                if (current.more) item {
                    TextButton(modifier = Modifier.fillMaxWidth(), enabled = !busy, onClick = {
                        scope.launch {
                            change(R.string.inbox_more_error) {
                                val page = requireNotNull(inbox)
                                page.append(api.page(session.get(api.list(page.items.last().id))))
                            }
                        }
                    }) { Text(stringResource(R.string.inbox_more)) }
                }
            }
        }
    }
    return {
        IconButton(onClick = { open = true }) {
            val display = if (count > 99) "99+" else count.toString()
            BadgedBox(badge = { if (count > 0) Badge { Text(display) } }) {
                Icon(painterResource(R.drawable.ic_bell), if (count > 0) stringResource(R.string.inbox_unread, display)
                    else stringResource(R.string.settings_notifications))
            }
        }
    }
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
