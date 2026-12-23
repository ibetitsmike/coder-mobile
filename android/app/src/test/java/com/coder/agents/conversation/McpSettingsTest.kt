package com.coder.agents.conversation

import com.coder.agents.answer
import com.coder.agents.auth.SessionExpired
import com.coder.agents.testSession
import kotlinx.coroutines.runBlocking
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

    private var readStatus = 200
    private var writeStatus = 200
    private var beforeRead: suspend () -> Unit = {}
    private val connections = McpConnections(testSession { request ->
        if (request.method == "GET") runBlocking { beforeRead() }
        val body = if (request.method == "DELETE") """{"token_revocation_error":"Still active at the provider"}"""
            else """[{"id":"files","display_name":"Files","enabled":true,"auth_type":"oauth2","auth_connected":true}]"""
        answer(request, if (request.url.encodedPath == "/token") 400 else if (request.method == "GET") readStatus else writeStatus, body)
    }, "org")

    @Test fun `a disconnected server moves at once with its warning and without another load`() = runBlocking {
        connections.load()
        readStatus = 500
        assertTrue(connections.disconnect(connections.servers!!.single()))
        assertTrue(connections.servers!!.single().disconnected)
        assertEquals("Files", connections.disconnected)
        assertEquals("Still active at the provider", connections.warning)
        assertFalse(connections.failed)
        connections.clearNotice()
        assertNull(connections.warning)
        connections.load()
        assertTrue(connections.failed)
    }

    @Test fun `a load that began before a disconnection does not undo it`() = runBlocking {
        connections.load()
        for (status in listOf(200, 500)) {
            readStatus = status
            beforeRead = { beforeRead = {}; assertTrue(connections.disconnect(connections.servers!!.single())) }
            connections.load()
            assertTrue(connections.servers!!.single().disconnected)
            assertFalse(connections.failed)
            readStatus = 200
            connections.load()
            assertFalse(connections.servers!!.single().disconnected)
        }
    }

    @Test fun `a refused disconnection and an expired session keep the server connected`() {
        runBlocking { connections.load() }
        val server = connections.servers!!.single()
        writeStatus = 500
        assertFalse(runBlocking { connections.disconnect(server) })
        writeStatus = 401
        assertThrows(SessionExpired::class.java) { runBlocking { connections.disconnect(server) } }
        assertEquals(listOf(server), connections.servers)
        assertNull(connections.disconnected)
        assertFalse(connections.disconnecting)
    }
}
