package com.coder.agents.workspaces

import com.coder.agents.conversation.nilUuid
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.json.JSONException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test

class WorkspaceRequestsTest {
    private val host = "https://coder.example.com:8443"
    private val requests = WorkspaceRequests(host.toHttpUrl())

    @Test fun `pages keep the fixed limit and omit an empty query`() {
        assertEquals("$host/api/v2/workspaces?limit=25&offset=50", requests.page("", 50).toString())
        assertEquals("$host/api/v2/workspaces?q=owner%3Ame&limit=25&offset=0", requests.page("owner:me", 0).toString())
        assertEquals("$host/api/v2/workspaces?q=name%3Aa%26b%20c%2Bd%3F&limit=25&offset=75",
            requests.page("name:a&b c+d?", 75).toString())
        assertThrows(IllegalArgumentException::class.java) { requests.page("owner:me", -1) }
    }

    @Test fun `workspace ids join with one comma and a comma never travels inside an id`() {
        assertEquals("$host/api/v2/chats/by-workspace?workspace_ids=w1%2Cw2",
            requests.chats(listOf("w1", "w2")).toString())
        for (ids in listOf(emptyList(), listOf(nilUuid), listOf("a,b"), listOf("a,b,c"),
            listOf("a/b"), listOf(""), listOf("."), listOf(".."), listOf("w1", "a\\b"))) {
            assertThrows(IllegalArgumentException::class.java) { requests.chats(ids) }
        }
    }

    @Test fun `chat lookup enforces the server limit even outside a workspace page`() {
        val ids = List(25) { "w$it" }
        assertEquals(ids.joinToString(","), requests.chats(ids).queryParameter("workspace_ids"))
        assertThrows(IllegalArgumentException::class.java) { requests.chats(ids + "extra") }
    }

    @Test fun `links ingest only requested workspaces with valid chat ids`() {
        val ids = listOf("w1", "w2", "w3", "w4", "w5", "w6")
        val body = """{"w1":"chat-1","w2":42,"w3":null,"w4":"$nilUuid","w5":"a,b","w6":"a/b","extra":"chat"}"""
        assertEquals(mapOf("w1" to "chat-1"), decodeWorkspaceChats(body, ids))
        assertEquals(emptyMap<String, String>(), decodeWorkspaceChats("{}", ids))
        assertThrows(JSONException::class.java) { decodeWorkspaceChats("[]", ids) }
        assertThrows(JSONException::class.java) { decodeWorkspaceChats("not json", ids) }
    }
}
