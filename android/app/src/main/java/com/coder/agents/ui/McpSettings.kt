package com.coder.agents.ui

import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.coder.agents.R
import com.coder.agents.auth.Session
import com.coder.agents.conversation.*
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.wire.Organization
import kotlinx.coroutines.launch

@Composable
internal fun McpSettings(session: Session, organization: Organization) {
    val origin = session.account.origin
    val context = LocalContext.current
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val scope = rememberCoroutineScope()
    var revision by remember { mutableIntStateOf(0) }
    val state = remember(session, organization.id) { McpConnections(session, organization.id) }
    var target by remember { mutableStateOf<McpServer?>(null) }
    var disconnectError by remember { mutableStateOf(false) }
    // The browser owns consent. Only the deployment can confirm its result on return.
    LaunchedEffect(lifecycle, state, revision) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) { state.load() }
    }
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    state.disconnected?.let { Text(stringResource(R.string.mcp_disconnected_name, it), style = type.bodySmall) }
    state.warning?.let { Text(it, color = colors.contentWarning, style = type.bodySmall) }
    val loaded = state.servers
    when {
        state.failed -> SettingsLoadError { revision++ }
        loaded == null -> CoderSpinner()
        loaded.isEmpty() -> Text(stringResource(R.string.mcp_none, organization.name), style = type.body)
        else -> {
            val (available, added) = loaded.partition { it.disconnected }
            for ((label, rows) in listOf(R.string.mcp_added to added.sortedByDescending { it.oauth },
                R.string.mcp_available to available)) {
                if (rows.isEmpty()) continue
                Text(stringResource(label), style = type.label, color = colors.contentSecondary)
                for (server in rows) Row(Modifier.fillMaxWidth().heightIn(min = 52.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    McpTile(server.iconUrl)
                    Column(Modifier.weight(1f)) {
                        Text(server.name, style = type.listTitle)
                        if (server.description.isNotBlank()) Text(server.description, style = type.listSupporting,
                            color = colors.contentSecondary, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    }
                    when {
                        server.disconnected -> Button(onClick = {
                            state.clearNotice()
                            context.openWebLink(origin.mcpConnect(organization.id, server.id))
                        }) { Text(stringResource(R.string.mcp_connect)) }
                        server.oauth -> OutlinedButton(onClick = { target = server; disconnectError = false }) {
                            Text(stringResource(R.string.mcp_disconnect))
                        }
                        else -> Text(stringResource(R.string.mcp_no_auth), style = type.caption, color = colors.contentSecondary)
                    }
                }
            }
        }
    }
    target?.let { server ->
        AlertDialog(onDismissRequest = { if (!state.disconnecting) target = null },
            title = { Text(stringResource(R.string.mcp_confirm, server.name)) },
            text = {
                Column {
                    Text(stringResource(R.string.mcp_confirm_body))
                    if (disconnectError) Text(stringResource(R.string.mcp_disconnect_error, server.name), color = colors.contentDestructive)
                }
            },
            confirmButton = {
                TextButton(enabled = !state.disconnecting, onClick = {
                    scope.launch { if (state.disconnect(server)) target = null else disconnectError = true }
                }) { Text(stringResource(R.string.mcp_disconnect), color = colors.contentDestructive) }
            },
            dismissButton = { TextButton(enabled = !state.disconnecting, onClick = { target = null }) { Text(stringResource(android.R.string.cancel)) } },
        )
    }
}
