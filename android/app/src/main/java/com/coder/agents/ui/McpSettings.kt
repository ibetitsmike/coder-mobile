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
import com.coder.agents.auth.SessionExpired
import com.coder.agents.chats.optional
import com.coder.agents.conversation.*
import com.coder.agents.ui.theme.CoderTheme
import kotlinx.coroutines.launch
import org.json.JSONObject

@Composable
internal fun McpSettings(session: Session, organization: Organization, onExpired: () -> Unit) {
    val origin = session.account.origin
    val context = LocalContext.current
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val scope = rememberCoroutineScope()
    var revision by remember { mutableIntStateOf(0) }
    var servers by remember { mutableStateOf<List<McpServer>?>(null) }
    var failed by remember { mutableStateOf(false) }
    var target by remember { mutableStateOf<McpServer?>(null) }
    var disconnecting by remember { mutableStateOf(false) }
    var disconnectError by remember { mutableStateOf(false) }
    var disconnected by remember { mutableStateOf<String?>(null) }
    var warning by remember { mutableStateOf<String?>(null) }
    // The browser owns consent. Only the deployment can confirm its result on return.
    LaunchedEffect(lifecycle, session, organization.id, revision) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            failed = false
            try {
                servers = optionalRequest { McpServers.decode(session.get(origin.mcpServers(organization.id)), null).enabled }
                failed = servers == null
            } catch (_: SessionExpired) { onExpired() }
        }
    }
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    disconnected?.let { Text(stringResource(R.string.mcp_disconnected_name, it), style = type.bodySmall) }
    warning?.let { Text(it, color = colors.contentWarning, style = type.bodySmall) }
    val loaded = servers
    when {
        failed -> SettingsLoadError { revision++ }
        loaded == null -> CoderSpinner()
        loaded.isEmpty() -> Text(stringResource(R.string.mcp_none, organization.name), style = type.body)
        else -> {
            val (available, added) = loaded.partition { it.disconnected }
            for ((label, rows) in listOf(R.string.mcp_added to added.sortedByDescending { it.oauth },
                R.string.mcp_available to available)) {
                if (rows.isEmpty()) continue
                Text(stringResource(label), style = type.label, color = colors.contentSecondary)
                for (server in rows) Row(Modifier.fillMaxWidth().heightIn(min = 52.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Column(Modifier.weight(1f)) {
                        Text(server.name, style = type.listTitle)
                        if (server.description.isNotBlank()) Text(server.description, style = type.listSupporting,
                            color = colors.contentSecondary, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    }
                    when {
                        server.disconnected -> Button(onClick = {
                            disconnected = null
                            warning = null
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
        AlertDialog(onDismissRequest = { if (!disconnecting) target = null },
            title = { Text(stringResource(R.string.mcp_confirm, server.name)) },
            text = {
                Column {
                    Text(stringResource(R.string.mcp_confirm_body))
                    if (disconnectError) Text(stringResource(R.string.mcp_disconnect_error, server.name), color = colors.contentDestructive)
                }
            },
            confirmButton = {
                TextButton(enabled = !disconnecting, onClick = {
                    disconnecting = true
                    scope.launch {
                        try {
                            val result = optionalRequest { JSONObject(session.request(origin.mcpDisconnect(server.id))) }
                            if (result == null) disconnectError = true else {
                                target = null
                                disconnected = server.name
                                warning = result.optional("token_revocation_error")?.takeIf { it.isNotBlank() }
                                servers = null
                                revision++
                            }
                        } catch (_: SessionExpired) { onExpired() }
                        finally { disconnecting = false }
                    }
                }) { Text(stringResource(R.string.mcp_disconnect), color = colors.contentDestructive) }
            },
            dismissButton = { TextButton(enabled = !disconnecting, onClick = { target = null }) { Text(stringResource(android.R.string.cancel)) } },
        )
    }
}
