package com.coder.agents.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.conversation.Overflow
import com.coder.agents.ui.theme.CoderTheme
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.coder.agents.auth.SessionExpired
import com.coder.agents.workspaces.Workspace
import com.coder.agents.workspaces.WorkspaceController
import com.coder.agents.workspaces.WorkspaceDetailFeed
import java.time.Instant
import kotlinx.coroutines.CancellationException

@Composable
internal fun WorkspaceDetail(
    controller: WorkspaceController,
    detail: WorkspaceDetailFeed,
    row: Workspace,
    now: Instant,
    onExpired: () -> Unit,
    onBack: () -> Unit,
    onChat: (String) -> Unit,
    controls: @Composable () -> Unit,
    links: @Composable () -> Unit,
) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val feed = controller.feed
    val logs = LocalWorkspaceLogs.current
    var history by rememberSaveable(row.id) { mutableStateOf(false) }
    BackHandler(onBack = onBack)
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    var attempt by remember(row.id) { mutableIntStateOf(0) }
    LaunchedEffect(lifecycle, row.id, attempt) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            try {
                detail.run(row.id)
            } catch (e: CancellationException) {
                throw e
            } catch (_: SessionExpired) {
                onExpired()
            }
        }
    }
    Column(Modifier.fillMaxSize()) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = onBack) {
                Icon(painterResource(R.drawable.ic_back), stringResource(R.string.back))
            }
            Text(stringResource(R.string.workspaces_title), Modifier.weight(1f), style = type.listTitle)
            if (row.ownerId == controller.userId) IconButton(onClick = { controller.submitFavorite(row, detail) }) {
                Icon(painterResource(if (row.favorite) R.drawable.ic_star_filled else R.drawable.ic_star),
                    stringResource(if (row.favorite) R.string.ws_unfavorite else R.string.ws_favorite))
            }
            IconButton(onClick = feed::refresh, enabled = !feed.loading) {
                Icon(painterResource(R.drawable.ic_git_refresh), stringResource(R.string.git_refresh))
            }
        }
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(bottom = 20.dp)) {
            Column(Modifier.fillMaxWidth().padding(20.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(row.displayName(controller.userId), Modifier.semantics { heading() }, style = type.title)
                Text(row.template, style = type.body, color = colors.contentSecondary)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    WorkspaceStatusBadge(row.build.status)
                    if (!row.health.healthy) Text(stringResource(R.string.ws_unhealthy), style = type.label, color = colors.contentWarning)
                    if (row.dormant) Text(stringResource(R.string.ws_dormant), style = type.label, color = colors.contentWarning)
                    if (row.outdated) Text(stringResource(R.string.ws_filter_outdated), style = type.label, color = colors.contentLink)
                }
                row.build.error?.let { Text(it, style = type.bodySmall, color = colors.contentDestructive) }
                detail.failure?.let { WorkspaceError(it, retry = { attempt++ }) }
                controls()
            }
            Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp), verticalArrangement = Arrangement.spacedBy(20.dp)) {
                for (agent in row.agents) AgentSections(detail, row, agent)
                row.chatId?.let { chat ->
                    DetailSection(stringResource(R.string.ws_chats)) {
                        DetailLink(stringResource(R.string.ws_open_chat), onClick = { onChat(chat) },
                            icon = { DetailIcon(R.drawable.ic_agents) }) { Chevron(false) }
                    }
                }
                val build = row.build
                var retries by remember(build.id) { mutableIntStateOf(0) }
                DetailSection(stringResource(R.string.ws_build_log), outlined = true, trailing = {
                    TextButton(onClick = { history = true }) { Text(stringResource(R.string.ws_history), style = type.button) }
                }) {
                    if (logs != null) key(build.id, retries) {
                        BuildSection(logs, build.id, if (build.logsOverflowed) Overflow.Truncated else Overflow.None,
                            build.active, viewportLines = 16, retry = { retries++ })
                    }
                }
                WorkspaceFacts(row, controller.userId, detail.ssh, now)
                links()
            }
        }
    }
    if (history) BuildHistorySheet(controller.builds, row, now, onExpired) { history = false }
}
