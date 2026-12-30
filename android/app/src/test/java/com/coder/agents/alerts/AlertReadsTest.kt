package com.coder.agents.alerts

import com.coder.agents.auth.Account
import com.coder.agents.auth.Tokens
import com.coder.agents.chats.pageLimit
import java.io.IOException
import kotlinx.coroutines.runBlocking
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class AlertReadsTest {
    private val origin = "https://coder.example.com".toHttpUrl()
    private val account = Account(origin, "client", origin, origin, "user", "tester", Tokens("auth", "refresh"))

    private fun reads(respond: (HttpUrl) -> String): Pair<AlertReads, MutableList<String>> {
        val requested = mutableListOf<String>()
        return AlertReads(account) { url ->
            requested.add(url.toString())
            respond(url)
        } to requested
    }

    private fun chat(id: String, status: String = "running", owner: String = "user", extra: String = "") =
        """{"id":"$id","title":"$id","status":"$status","owner_id":"$owner","updated_at":"2026-01-02T03:04:05Z"$extra}"""

    private fun workspace(id: String, owner: String) = """{"id":"$id","owner_id":"$owner","owner_name":"demo","name":"dev",
        "template_id":"template","template_name":"linux","latest_build":{"workspace_id":"$id","id":"b","status":"failed"}}"""

    @Test fun `chats reads just one full owned page and includes finished turns`() = runBlocking {
        val filler = (2 until pageLimit).joinToString(",") { chat("chat$it", owner = "other") }
        val (reads, requested) = reads { "[${chat("waiting", "waiting")},${chat("paused", "paused")},$filler]" }
        assertEquals(listOf("waiting", "paused"), reads.chats().map { it.id })
        val url = requested.single().toHttpUrl()
        assertEquals("/api/v2/chats", url.encodedPath)
        assertEquals("50", url.queryParameter("limit"))
        assertEquals("0", url.queryParameter("offset"))
        assertEquals("archived:false source:created_by_me", url.queryParameter("q"))
    }

    @Test fun `chats filters subagents shared archived and invalid rows`() = runBlocking {
        val child = chat("child", extra = ",\"parent_chat_id\":\"root\"")
        val archived = chat("old", extra = ",\"archived\":true")
        val (reads, _) = reads {
            "[${chat("root")},$child,${chat("shared", owner = "other")},$archived,${chat("../bad")}]"
        }
        assertEquals(listOf("root"), reads.chats().map { it.id })
    }

    @Test fun `chats propagates read failures`() {
        val (failing, _) = reads { throw IOException("offline") }
        assertThrows(IOException::class.java) { runBlocking { failing.chats() } }
        val (broken, _) = reads { "not json" }
        assertThrows(JSONException::class.java) { runBlocking { broken.chats() } }
    }

    @Test fun `builds reads the first owner page and keeps owned rows`() = runBlocking {
        val (reads, requested) = reads {
            "{\"workspaces\":[${workspace("ws", "user")},${workspace("shared", "someone")}],\"count\":2}"
        }
        assertEquals(listOf("ws"), reads.builds().map { it.id })
        val url = requested.single().toHttpUrl()
        assertEquals("/api/v2/workspaces", url.encodedPath)
        assertEquals("owner:me", url.queryParameter("q"))
        assertEquals("25", url.queryParameter("limit"))
        assertEquals("0", url.queryParameter("offset"))
    }

    @Test fun `builds propagates read failures`() {
        val (failing, requested) = reads { throw IOException("offline") }
        assertThrows(IOException::class.java) { runBlocking { failing.builds() } }
        assertEquals(1, requested.size)
    }

    @Test fun `messages reads only the agent message template`() = runBlocking {
        val (reads, requested) = reads {
            """{"notifications":[{"id":"message","title":"Title","content":"Body",
                "template_id":"$agentMessageTemplate","created_at":"2026-01-02T03:04:05Z","read_at":null,"actions":[]}],
                "unread_count":1}"""
        }
        val items = reads.messages()
        assertEquals(listOf("message"), items.map { it.id })
        assertEquals("Title", items.single().title)
        val url = requested.single().toHttpUrl()
        assertEquals("/api/v2/notifications/inbox", url.encodedPath)
        assertEquals(agentMessageTemplate, url.queryParameter("templates"))
        assertEquals(setOf("templates"), url.queryParameterNames)
    }

    private val questionPage = """{"turn_start_id":1,"messages":[
        {"id":4,"role":"tool","content":[{"type":"tool-result","tool_call_id":"q","result":{}}]},
        {"id":3,"role":"assistant","content":[{"type":"tool-call","tool_name":"ask_user_question","tool_call_id":"q",
        "args":{"questions":[{"question":"Proceed?","options":[{"label":"Yes"},{"label":"No"},{"label":"Other"}]}]}}]}]}"""

    private fun asyncQuestionPage(old: Boolean = false): String {
        val questions = JSONArray().put(JSONObject().put("question", "Proceed?")
            .put("options", JSONArray().put(JSONObject().put("label", "Yes"))))
        val result = JSONObject().put("questions", questions).put("async", true)
        val messages = JSONArray()
            .put(JSONObject().put("id", 2).put("role", "tool").put("content", JSONArray().put(
                JSONObject().put("type", "tool-result").put("tool_call_id", "q").put("result", result))))
            .put(JSONObject().put("id", 1).put("role", "assistant").put("content", JSONArray().put(
                JSONObject().put("type", "tool-call").put("tool_name", "ask_user_question")
                    .put("tool_call_id", "q").put("args", JSONObject().put("questions", questions)))))
        if (old) messages.put(JSONObject().put("id", 3).put("role", "user")
            .put("content", JSONArray().put(JSONObject().put("type", "text").put("text", "Later"))))
        return JSONObject().put("messages", messages).toString()
    }

    private val planPage = """{"messages":[
        {"id":4,"role":"tool","content":[{"type":"tool-result","tool_call_id":"p","result":{}}]},
        {"id":3,"role":"assistant","content":[{"type":"tool-call","tool_name":"propose_plan","tool_call_id":"p","args":{}}]}]}"""

    @Test fun `pending resolves the pending ask from one bounded page`() = runBlocking {
        val (reads, requested) = reads { questionPage }
        val pending = reads.pending("chat")!!
        val question = pending.question!!
        assertEquals("q", question.id)
        assertEquals(listOf("Proceed?"), question.questions.map { it.question })
        assertEquals(listOf("Yes", "No"), question.choices)
        assertFalse(pending.plan)
        val url = requested.single().toHttpUrl()
        assertEquals("/api/v2/chats/chat/messages", url.encodedPath)
        assertEquals("50", url.queryParameter("limit"))
        assertNull(url.queryParameter("before_id"))
        assertNull(url.queryParameter("after_id"))
    }

    @Test fun `pending resolves an open plan`() = runBlocking {
        val (reads, _) = reads { planPage }
        val pending = reads.pending("chat")!!
        assertNull(pending.question)
        assertTrue(pending.plan)
    }

    @Test fun `pending keeps an old async question unless it was announced`() = runBlocking {
        val (oldReads, _) = reads { asyncQuestionPage(old = true) }
        assertEquals("q", oldReads.pending("chat")?.question?.id)
        assertNull(oldReads.pending("chat") { it == "q" })
        assertTrue(oldReads.waits("chat"))

        val (freshReads, _) = reads { asyncQuestionPage() }
        assertEquals("q", freshReads.pending("chat")?.question?.id)
        assertTrue(freshReads.waits("chat"))
    }

    @Test fun `pending returns null without a pending tool and propagates failures`() {
        val (reads, _) = reads { "{\"messages\":[]}" }
        assertNull(runBlocking { reads.pending("chat") })
        val (failing, _) = reads { throw IOException("offline") }
        assertThrows(IOException::class.java) { runBlocking { failing.pending("chat") } }
    }

    private fun nestedPage() = """{"messages":[
        {"id":1,"role":"user","content":[{"type":"text","text":"Set up"}]},
        {"id":2,"role":"assistant","content":[{"type":"tool-call","tool_call_id":"call-bash",
            "tool_name":"bash","args":{"command":"coder tool ask_user_question"}}]},
        {"id":3,"role":"tool","content":[{"type":"tool-result","tool_call_id":"call-bash",
            "tool_name":"bash","result":{}}]}]}"""

    private fun nestedJournal() = """{"calls":[{
        "key":{"chat_id":"chat","assistant_message_id":2,"provider_call_id":"call-bash",
            "request_id":"00000000-0000-4000-8000-000000000001"},
        "tool_id":"builtin:ask_user_question","state":"completed","seq":1,
        "input":{"questions":[{"question":"Nested question?","options":[{"label":"Yes"}]}]},
        "user_result":{"questions":[{"question":"Nested question?","options":[{"label":"Yes"}]}],"async":true},
        "result":{"status":"completed"}}]}"""

    @Test fun `pending resolves a question inside bash`() = runBlocking {
        val (reads, requested) = reads { url ->
            if (url.encodedPath.endsWith("/nested-calls")) nestedJournal() else nestedPage()
        }
        val pending = reads.pending("chat")!!
        assertEquals("00000000-0000-4000-8000-000000000001", pending.question?.id)
        assertEquals("Nested question?", pending.question?.questions?.single()?.question)
        assertTrue(pending.question?.async == true)
        assertEquals(2, requested.size)
        assertEquals("/api/v2/chats/fork/chat/nested-calls", requested[1].toHttpUrl().encodedPath)
    }
}
