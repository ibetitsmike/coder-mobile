package com.coder.agents.conversation

import okhttp3.HttpUrl.Companion.toHttpUrl
import org.junit.Assert.*
import org.junit.Test

class McpSettingsTest {
    @Test fun `only enabled oauth connectors can request browser consent or disconnection`() {
        val servers = McpServers.decode("""[
            {"id":"available","enabled":true,"auth_type":"oauth2"},
            {"id":"added","enabled":true,"auth_type":"oauth2","auth_connected":true,"description":"Files"},
            {"id":"service","enabled":true,"auth_type":"none"},
            {"id":"disabled","enabled":false,"auth_type":"oauth2"},
            {"id":"..","enabled":true,"auth_type":"oauth2"}
        ]""", null).enabled
        assertEquals(3, servers.size)
        assertEquals("available", servers.single { it.disconnected }.id)
        assertEquals("Files", servers.single { it.oauth && it.connected }.description)
        assertEquals("service", servers.single { !it.oauth }.id)
    }

    @Test fun `connect is organization scoped but disconnect addresses the server directly`() {
        val origin = "https://coder.example.com:8443/".toHttpUrl()
        assertEquals("${origin}api/v2/organizations/team%20one/mcp-servers/abc/oauth2/connect",
            origin.mcpConnect("team one", "abc").toString())
        val disconnect = origin.mcpDisconnect("abc")
        assertEquals("DELETE", disconnect.method)
        assertEquals("${origin}api/v2/mcp/servers/abc/oauth2/disconnect", disconnect.url.toString())
        assertEquals(0L, disconnect.body!!.contentLength())
        assertThrows(IllegalArgumentException::class.java) { origin.mcpConnect("org", "..") }
        assertThrows(IllegalArgumentException::class.java) { origin.mcpDisconnect("a/b") }
    }
}
