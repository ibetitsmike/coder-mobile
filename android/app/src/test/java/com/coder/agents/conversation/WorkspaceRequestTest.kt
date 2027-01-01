package com.coder.agents.conversation

import com.coder.agents.alerts.pending
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Request
import okio.Buffer
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class WorkspaceRequestTest : ConversationServer() {
    override val chat = """{"id":"c","title":"Chat","status":"waiting","owner_id":"user","organization_id":"o"}"""
    private val workspace = """{"id":"w","name":"api","owner":"sam","shared":true,"template":"docker","status":"running"}"""
    private val request = """{"tool_call_id":"ask","workspace":$workspace}"""

    private fun history(name: String = "request_workspace", outcome: String = "waiting", more: String = "") = """{"snapshot_version":4,"messages":[
        {"id":1,"role":"user","content":[{"type":"text","text":"Use api"}]},
        {"id":2,"role":"assistant","content":[{"type":"tool-call","tool_call_id":"ask","tool_name":"$name",
            "args":{"description":"Ask","command":"coder tool request_workspace --name sam/api"}}]},
        {"id":3,"role":"tool","content":[{"type":"tool-result","tool_call_id":"ask","tool_name":"$name",
            "result":{"workspace":$workspace,"outcome":"$outcome","status":"x"}}]}$more]}"""

    private fun state(body: String) = ConversationState.seed("c", JSONObject(body))

    @Test fun `only a request without an answer waits for the user`() {
        assertEquals("ask", state(history()).askedForWorkspace())
        assertTrue(state(history()).pending()!!.workspace)
        assertNull(state(history(outcome = "attached")).askedForWorkspace())
        val answered = state(history(more = """,{"id":4,"role":"user","content":[{"type":"text","text":"No"}]}"""))
        assertNull(answered.askedForWorkspace())
        assertNull(answered.pending())
    }

    @Test fun `a request through bash is read from the journal`() = runBlocking {
        val bash = state(history("bash"))
        assertNull(bash.askedForWorkspace())
        val found = bash.withNestedCalls(ConversationRequests("https://coder.example.com/".toHttpUrl(), "c")) {
            """{"calls":[{"key":{"chat_id":"c","assistant_message_id":2,"provider_call_id":"ask",
                "request_id":"00000000-0000-4000-8000-000000000001"},"tool_id":"builtin:request_workspace","state":"completed","seq":1,"input":{},
                "result":{"status":"completed","content":[{"type":"json","json":{"workspace":$workspace,"outcome":"waiting"}}]}}]}"""
        }
        assertEquals("00000000-0000-4000-8000-000000000001", found.askedForWorkspace()?.takeLast(36))
    }

    @Test fun `approve and decline go to the endpoint of the request`() {
        val requests = ConversationRequests("https://coder.example.com/".toHttpUrl(), "c")
        for (approve in listOf(true, false)) {
            val sent = requests.answer(WorkspaceAnswer("ask", approve))
            assertEquals("POST /api/v2/chats/fork/c/workspace-request/answer", "${sent.method} ${sent.url.encodedPath}")
            val body = JSONObject(sent.text())
            assertEquals(listOf("ask", approve, 2), listOf(body.get("tool_call_id"), body.get("approve"), body.length()))
        }
    }

    @Test fun `the card comes with the request and goes with the answer`() = runBlocking {
        val sent = mutableListOf<Request>()
        val feed = feed(write = { sent += it; 204 to "" }) { url ->
            if (url.encodedPath.endsWith("/workspace-request")) 200 to request else 200 to history()
        }
        withTimeout(6000) {
            val job = launch { feed.run() }
            opened.receive()
            val asked = feed.view.first { it.workspaceRequest != null && it.canAnswerWorkspace }.workspaceRequest!!
            assertEquals(WorkspaceRequest("ask", "sam", "api", "docker", "running", shared = true), asked)
            assertTrue(!feed.trySubmit(WorkspaceAnswer("other", true), false))
            assertTrue(feed.trySubmit(WorkspaceAnswer("ask", true), false))
            feed.view.first { it.composer.pending == null }
            assertNull(feed.view.value.workspaceRequest)
            assertEquals(listOf("/api/v2/chats/fork/c/workspace-request/answer"), sent.map { it.url.encodedPath })
            job.cancelAndJoin()
        }
    }

    @Test fun `after a refused answer the request is read again`() = runBlocking {
        val reads = AtomicInteger()
        val feed = feed(write = { 409 to """{"message":"The chat does not wait for an answer to this request."}""" }) { url ->
            if (!url.encodedPath.endsWith("/workspace-request")) 200 to history()
            else if (reads.incrementAndGet() == 1) 200 to request else 204 to ""
        }
        withTimeout(6000) {
            val job = launch { feed.run() }
            opened.receive()
            feed.view.first { it.workspaceRequest != null && it.canAnswerWorkspace }
            feed.submit(WorkspaceAnswer("ask", true))
            val view = feed.view.first { it.composer.error != null && it.workspaceRequest == null }
            assertEquals("The chat does not wait for an answer to this request.", view.composer.error?.message)
            assertEquals(2, reads.get())
            job.cancelAndJoin()
        }
    }

    @Test fun `a chat without a request and a server without this feature show nothing`() = runBlocking {
        for ((body, reads) in listOf(history(outcome = "attached") to 0, history() to 1)) {
            val asked = AtomicInteger()
            val feed = feed { url ->
                if (url.encodedPath.endsWith("/workspace-request")) { asked.incrementAndGet(); 404 to "" } else 200 to body
            }
            withTimeout(6000) {
                val job = launch { feed.run() }
                opened.receive()
                feed.view.first { it.canAnswerWorkspace }
                while (asked.get() < reads) delay(10)
                delay(100)
                assertEquals(reads, asked.get())
                assertNull(feed.view.value.workspaceRequest)
                job.cancelAndJoin()
            }
        }
    }

    private fun Request.text() = Buffer().also { body!!.writeTo(it) }.readUtf8()
}
