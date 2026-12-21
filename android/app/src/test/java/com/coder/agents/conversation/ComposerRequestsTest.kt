package com.coder.agents.conversation

import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Request
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test

class ComposerRequestsTest {
    private val host = "https://coder.example.com:8443"
    private val path = "/api/v2/chats/c"
    private val requests = ConversationRequests(host.toHttpUrl(), "c")

    private fun Request.check(method: String, path: String, json: String = "") {
        assertEquals(method, this.method)
        assertEquals(host + path, url.toString())
        assertBody(json)
    }

    @Test fun `ordinary sends trim multiline text and omit plan and lane but keep an empty MCP selection`() {
        requests.send(TurnInput("  test\n  text  "), emptyList()).check("POST", "$path/messages",
            """{"content":[{"type":"text","text":"test\n  text"}],"mcp_server_ids":[]}""")
        assertThrows(IllegalArgumentException::class.java) { requests.send(TurnInput(" \n"), emptyList()) }
    }

    @Test fun `after turn uses the queue lane and only implement clears the plan`() {
        requests.send(TurnInput("later", "m", "high"), listOf("b", "a"), afterTurn = true).check("POST", "$path/messages",
            """{"content":[{"type":"text","text":"later"}],"model_config_id":"m","reasoning_effort":"high",
                "mcp_server_ids":["b","a"],"busy_behavior":"queue"}""")
        requests.send(TurnInput("go"), emptyList(), clearPlan = true).check("POST", "$path/messages",
            """{"content":[{"type":"text","text":"go"}],"mcp_server_ids":[],"plan_mode":""}""")
        requests.plan(true).check("PATCH", path, """{"plan_mode":"plan"}""")
        requests.plan(false).check("PATCH", path, """{"plan_mode":""}""")
        requests.interrupt().check("POST", "$path/interrupt")
    }

    @Test fun `history edits patch one stored message with current MCP choices but never a queue lane or plan`() {
        val row = "$path/messages/45"
        requests.editMessage(45, TurnInput("changed"), emptyList()).check("PATCH", row,
            """{"content":[{"type":"text","text":"changed"}],"mcp_server_ids":[]}""")
        requests.editMessage(45, TurnInput("/clear", "m", "high"), listOf("b", "a")).check("PATCH", row,
            """{"content":[{"type":"text","text":"/clear"}],"model_config_id":"m","reasoning_effort":"high",
                "mcp_server_ids":["b","a"]}""")
        for (id in listOf(0L, -1L, firstPendingId, firstPendingId - 4_294_967_295L)) {
            assertThrows(IllegalArgumentException::class.java) { requests.editMessage(id, TurnInput("edit"), emptyList()) }
        }
    }

    @Test fun `queue edits change only specified fields and never target an optimistic ID`() {
        val row = "$path/queue/45"
        requests.queue(QueueChange.Delete(45)).check("DELETE", row)
        requests.queue(QueueChange.Promote(45)).check("POST", "$row/promote")
        requests.queue(QueueChange.Edit(45, true)).check("PATCH", row, """{"editing":true}""")
        requests.queue(QueueChange.Edit(45, false)).check("PATCH", row, """{"editing":false}""")
        requests.queue(QueueChange.Edit(45, false, TurnInput("new"))).check("PATCH", row,
            """{"editing":false,"content":[{"type":"text","text":"new"}]}""")
        requests.queue(QueueChange.Edit(45, false, TurnInput("new", "id", "low"))).check("PATCH", row,
            """{"editing":false,"content":[{"type":"text","text":"new"}],"model_config_id":"id","reasoning_effort":"low"}""")
        for (id in listOf(0L, -1L, firstPendingId, firstPendingId - 4_294_967_295L)) {
            assertThrows(IllegalArgumentException::class.java) { requests.queue(QueueChange.Delete(id)) }
        }
    }

    @Test fun `queue permission checks name owner and org not the chat id`() {
        requests.queuePermissions("owner", "org").check("POST", "/api/v2/authcheck",
            """{"checks":{"canUpdateChat":{"object":{"resource_type":"chat","owner_id":"owner","organization_id":"org"},"action":"update"}}}""")
        val base = "$host/api/v2/organizations/a%20b"
        assertEquals("$base/chats/models", host.toHttpUrl().models("a b").toString())
        assertEquals("$base/mcp-servers", host.toHttpUrl().mcpServers("a b").toString())
        assertThrows(IllegalArgumentException::class.java) { host.toHttpUrl().models("..") }
    }
}
