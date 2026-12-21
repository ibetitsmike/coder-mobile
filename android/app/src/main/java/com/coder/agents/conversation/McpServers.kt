package com.coder.agents.conversation

import com.coder.agents.chats.optional
import okhttp3.HttpUrl
import okhttp3.Request
import org.json.JSONArray
import org.json.JSONException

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

internal data class McpServers(val enabled: List<McpServer> = emptyList(), val defaults: List<String> = emptyList()) {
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
                        row.optional("description").orEmpty()))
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
            return McpServers(enabled, defaults)
        }
    }
}

internal val ConversationView.mcpIds get() = composer.pickedMcp ?: record?.settings?.mcp ?: composer.mcp.defaults
