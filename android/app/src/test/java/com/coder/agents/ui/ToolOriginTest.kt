package com.coder.agents.ui

import com.coder.agents.conversation.McpServer
import com.coder.agents.conversation.McpServers
import com.coder.agents.conversation.MessageBlock
import com.coder.agents.conversation.ToolResult
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class ToolOriginTest {
    private val github = server("1", "GitHub")
    private val linear = server("2", "Linear")

    private fun server(id: String, name: String) =
        McpServer(id, name, forced = false, defaultOn = false, oauth = false, connected = false, description = "")

    private fun tool(name: String, server: String? = null, alias: String? = null) =
        MessageBlock.Tool("call", name, null, false, workspaceAlias = alias, mcpServerConfigId = server)

    private fun origin(tool: MessageBlock.Tool, intent: Boolean, vararg servers: McpServer, result: ToolResult? = null) =
        toolOrigin(tool, result, intent, McpServers(servers.toList(), loaded = true))

    private fun loading(tool: MessageBlock.Tool, intent: Boolean) = toolOrigin(tool, null, intent, McpServers())

    @Test fun `an intent is followed by the tool and its server`() {
        assertEquals(ToolOrigin("Delete branch", github), origin(tool("github__delete_branch", "1"), true, linear, github))
        assertEquals(ToolOrigin("Delete branch"), origin(tool("delete_branch"), true, github))
    }

    @Test fun `the result can name the server`() {
        val result = ToolResult(null, failed = false, streaming = false, reasoning = "", mcpServerConfigId = "1")
        assertEquals(ToolOrigin("Delete branch", github), origin(tool("github__delete_branch"), true, github, result = result))
    }

    @Test fun `the server is left out until the servers are loaded`() {
        assertEquals(ToolOrigin("Delete branch"), loading(tool("github__delete_branch", "1"), true))
        assertNull(loading(tool("execute", "1", alias = "execute"), false))
    }

    @Test fun `a server that is not in the list has no name`() {
        assertEquals(ToolOrigin("Delete branch", unlisted = true), origin(tool("github__delete_branch", "1"), true, linear))
        assertEquals(ToolOrigin(null, unlisted = true), origin(tool("execute", "1", alias = "execute"), false, linear))
    }

    @Test fun `an empty list that was loaded has no server`() {
        assertEquals(ToolOrigin("Delete branch", unlisted = true), origin(tool("github__delete_branch", "1"), true))
        assertEquals(ToolOrigin(null, unlisted = true), origin(tool("execute", "1", alias = "execute"), false))
    }

    @Test fun `a command on another server names only the server`() {
        assertEquals(ToolOrigin(null, github), origin(tool("execute", "1", alias = "execute"), false, github))
    }

    @Test fun `a call without an intent names only the server`() {
        assertEquals(ToolOrigin(null, github), origin(tool("github__delete_branch", "1"), false, linear, github))
        assertEquals(ToolOrigin(null, unlisted = true), origin(tool("github__delete_branch", "1"), false, linear))
        assertNull(loading(tool("github__delete_branch", "1"), false))
    }

    @Test fun `built-in tools say nothing`() {
        assertNull(origin(tool("list_templates"), false, github))
        assertNull(origin(tool("bash"), false, github))
    }

    @Test fun `only the last part of the name is the tool`() {
        assertEquals("List issues", origin(tool("my__server__list_issues", "2"), true, linear)?.tool)
    }
}
