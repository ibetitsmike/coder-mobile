package com.coder.agents.conversation

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.auth.Session
import com.coder.agents.auth.optionalRequest
import com.coder.agents.wire.optional
import com.coder.agents.wire.validResourceId
import okhttp3.HttpUrl
import okhttp3.Request
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

internal val HttpUrl.mcpConnections get() = resolve("/agents/settings/mcp-connections")!!
internal fun mcpKey(organization: String) = "agents.selected-mcp-server-ids.$organization"

internal data class McpServer(
    val id: String,
    val name: String,
    val forced: Boolean,
    val defaultOn: Boolean,
    val oauth: Boolean,
    val connected: Boolean,
    val description: String,
    // Its tools are named slug__tool.
    val slug: String? = null,
    val iconUrl: String? = null,
) {
    val disconnected get() = oauth && !connected
}

internal fun HttpUrl.mcpConnect(organization: String, server: String): HttpUrl {
    require(validResourceId(organization) && validResourceId(server))
    return mcpServers(organization).newBuilder().addPathSegment(server).addPathSegments("oauth2/connect").build()
}

internal fun HttpUrl.mcpDisconnect(server: String): Request {
    require(validResourceId(server))
    val url = resolve("/api/v2/mcp/servers")!!.newBuilder().addPathSegment(server).addPathSegments("oauth2/disconnect").build()
    return Request.Builder().url(url).delete().build()
}

internal fun List<McpServer>.owning(tool: String): McpServer? =
    filter { !it.slug.isNullOrEmpty() && tool.startsWith("${it.slug}__") }.maxByOrNull { it.slug!!.length }

/** The server that ran a call. A preview has its own symbol. */
internal fun List<McpServer>.running(tool: MessageBlock.Tool, result: ToolResult?): McpServer? {
    val id = tool.mcpServerConfigId ?: result?.mcpServerConfigId
    return if (id == null || tool.name == "open_preview") null else find { it.id == id }
}

internal data class McpServers(
    val enabled: List<McpServer> = emptyList(),
    val defaults: List<String> = emptyList(),
    val loaded: Boolean = false,
) {
    fun toggle(id: String, selected: List<String>): List<String>? {
        if (enabled.none { it.id == id && !it.forced && !it.disconnected }) return null
        return if (id in selected) selected.filterNot { it == id } else selected + id
    }

    companion object {
        fun decode(body: String, saved: String?): McpServers {
            val rows = JSONArray(body)
            val enabled = buildList {
                for (i in 0 until rows.length()) {
                    val row = rows.getJSONObject(i)
                    if (!row.optBoolean("enabled")) continue
                    val id = row.getString("id")
                    if (!validResourceId(id)) continue
                    val availability = row.optional("availability")
                    add(McpServer(id, row.optional("display_name") ?: id,
                        availability == "force_on", availability == "default_on",
                        row.optional("auth_type") == "oauth2", row.optBoolean("auth_connected"),
                        row.optional("description").orEmpty(),
                        row.optional("slug"), row.optional("icon_url")))
                }
            }.distinctBy { it.id }
            val stored = try {
                saved?.let { JSONArray(it) }
            } catch (_: JSONException) {
                null
            }
            val defaults = if (stored == null) enabled.filter { it.defaultOn || it.forced }.map { it.id } else {
                val allowed = enabled.mapTo(mutableSetOf()) { it.id }
                buildList {
                    for (i in 0 until stored.length()) {
                        val id = stored.opt(i) as? String ?: continue
                        if (id in allowed) add(id)
                    }
                    for (server in enabled) if (server.forced && server.id !in this) add(server.id)
                }
            }
            return McpServers(enabled, defaults, loaded = true)
        }
    }
}

internal val ConversationView.mcpIds get() = composer.pickedMcp ?: record?.settings?.mcp ?: composer.mcp.defaults

// The MCP servers of one organization in Settings.
internal class McpConnections(private val session: Session, private val organization: String) {
    var servers by mutableStateOf<List<McpServer>?>(null)
        private set
    var failed by mutableStateOf(false)
        private set
    var disconnecting by mutableStateOf(false)
        private set
    // The name of the server disconnected last, and what the deployment warned about it.
    var disconnected by mutableStateOf<String?>(null)
        private set
    var warning by mutableStateOf<String?>(null)
        private set

    suspend fun load() {
        failed = false
        val previous = servers
        val loaded = optionalRequest { McpServers.decode(session.get(session.account.origin.mcpServers(organization)), null).enabled }
        // A disconnection that ended in the meantime is newer.
        if (previous != servers) return
        servers = loaded
        failed = loaded == null
    }

    fun clearNotice() {
        disconnected = null
        warning = null
    }

    suspend fun disconnect(server: McpServer): Boolean {
        disconnecting = true
        try {
            val result = optionalRequest { JSONObject(session.request(session.account.origin.mcpDisconnect(server.id))) } ?: return false
            disconnected = server.name
            warning = result.optional("token_revocation_error")?.takeIf { it.isNotBlank() }
            servers = servers?.map { if (it.id == server.id) it.copy(connected = false) else it }
            return true
        } finally {
            disconnecting = false
        }
    }
}
