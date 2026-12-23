package com.coder.agents.ui

import android.content.ActivityNotFoundException
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts.StartActivityForResult
import androidx.browser.customtabs.CustomTabsIntent
import androidx.compose.runtime.*
import androidx.compose.ui.platform.LocalContext
import androidx.core.net.toUri
import com.coder.agents.R
import com.coder.agents.conversation.McpServers
import com.coder.agents.conversation.mcpConnect
import com.coder.agents.wire.validResourceId
import okhttp3.HttpUrl

internal data class McpPicker(val servers: List<McpRow>, val open: () -> Unit) {
    val active get() = servers.size
}

@Composable
internal fun rememberComposerDashboard(onReturn: () -> Unit): (HttpUrl) -> Unit {
    val context = LocalContext.current
    val dashboard = rememberLauncherForActivityResult(StartActivityForResult()) { onReturn() }
    return { url ->
        try {
            val tab = CustomTabsIntent.Builder().build()
            dashboard.launch(tab.intent.setData(url.toString().toUri()))
        } catch (_: ActivityNotFoundException) {
            Toast.makeText(context, R.string.browser_required, Toast.LENGTH_LONG).show()
        }
    }
}

@Composable
internal fun rememberMcpPicker(
    servers: McpServers?,
    ids: List<String>,
    connections: HttpUrl,
    organization: String?,
    toggle: ((String) -> Unit)?,
    open: (HttpUrl) -> Unit,
    showEmpty: Boolean = false,
): McpPicker? {
    if (servers == null || (!showEmpty && servers.enabled.isEmpty())) return null
    var expanded by remember { mutableStateOf(false) }
    val rows = remember(servers, ids) {
        servers.enabled.map { server ->
            val selected = server.forced || server.id in ids
            McpRow(server.id, server.name, server.forced, selected, server.disconnected, server.iconUrl)
        }
    }
    if (expanded) McpSheet(rows, servers.enabled.count { it.disconnected }, toggle, onManage = {
        expanded = false
        open(connections)
    }, onConnect = { id ->
        expanded = false
        open(if (organization != null && validResourceId(organization)) connections.mcpConnect(organization, id) else connections)
    }, onDismiss = { expanded = false })
    return remember(rows) { McpPicker(rows.filter { it.selected && !it.disconnected }) { expanded = true } }
}
