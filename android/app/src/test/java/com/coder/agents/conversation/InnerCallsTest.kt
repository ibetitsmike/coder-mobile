package com.coder.agents.conversation

import com.coder.agents.auth.HttpFailure
import java.io.IOException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class InnerCallsTest {
    private val contract = JSONObject(requireNotNull(javaClass.getResourceAsStream("/chat-nested-calls/cards.json"))
        .bufferedReader().use { it.readText() })
    private val chatId = contract.getString("chat_id")
    private val requests = ConversationRequests("https://coder.example.com".toHttpUrl(), chatId)
    private val servers = contract.objects("mcp_servers").map {
        McpServer(it.getString("id"), "Files", forced = false, defaultOn = false, oauth = false, connected = true, description = "",
            slug = it.getString("slug"))
    }

    private fun page(vararg calls: JSONObject, next: String? = null): String =
        JSONObject().put("cursor", if (next == null) 9 else 5).put("calls", JSONArray(calls.toList())).put("next_page", next).toString()

    private fun row(number: Int, bash: String = "call-bash", state: String = "completed", seq: Int = 2): JSONObject =
        JSONObject(contract.objects("cases").first().getJSONObject("call").toString()).apply {
            getJSONObject("key").put("request_id", "00000000-0000-4000-8000-%012d".format(number)).put("provider_call_id", bash)
            put("state", state).put("seq", seq)
        }

    private fun calls(vararg rows: JSONObject): List<InnerCall> = runBlocking { requests.readInnerCalls(2) { page(*rows) }.calls }

    private fun json(raw: String?) = raw?.let { JSONObject(it).toString(1) }

    @Test fun `every case of the shared file gives its card`() {
        for (case in contract.objects("cases")) {
            val name = case.getString("name")
            val bash = ToolResult(Payload(case.getJSONObject("bash").toString(), false), false, false, "")
            val card = calls(case.getJSONObject("call")).single().tool(bash, servers)
            val expected = case.getJSONObject("expected")
            assertEquals(name, expected.getString("name"), card.tool.name)
            assertEquals(name, expected.optJSONObject("args")?.toString(1), json(card.tool.args?.raw))
            assertEquals(name, expected.optJSONObject("result")?.toString(1), json(card.result?.value?.raw))
            assertEquals(name, expected.opt("server"), card.tool.mcpServerConfigId)
            assertEquals(name, expected.getBoolean("running"), card.running)
            assertEquals(name, expected.getBoolean("failed"), card.result?.failed == true)
            val kinds = mapOf("policy_paths" to InnerNoteKind.PolicyPaths, "policy_input" to InnerNoteKind.PolicyInput,
                "denied" to InnerNoteKind.Denied, "canceled" to InnerNoteKind.Canceled, "uncertain" to InnerNoteKind.Uncertain,
                "dropped" to InnerNoteKind.Dropped, "input_omitted" to InnerNoteKind.InputOmitted, "notice" to InnerNoteKind.Notice)
            assertEquals(name, expected.objects("notes").map { InnerNote(kinds.getValue(it.getString("kind")), it.opt("text") as? String) },
                card.notes)
        }
    }

    @Test fun `a policy's change never reaches the diff`() {
        for (name in listOf("edit_changed_by_policy", "write_changed_by_policy", "edit_running")) {
            val row = contract.objects("cases").single { it.getString("name") == name }
            val card = calls(row.getJSONObject("call")).single().tool(null, servers)
            val files = fileChanges(card.tool.name, card.tool.args.fields(), card.result?.value.fields(), failed = false)
            assertEquals(name, 1, files.size)
            assertTrue(name, files.single().lines.isEmpty())
        }
    }

    @Test fun `the read follows every page and keeps the newest copy`() = runBlocking {
        val urls = mutableListOf<HttpUrl>()
        val read = requests.readInnerCalls(2) { url ->
            urls += url
            when (url.queryParameter("page")) {
                null -> page(row(1, state = "started", seq = 1), row(2), next = "p2")
                "p2" -> page(row(1, seq = 3), next = "p3")
                else -> page(row(3))
            }
        }
        assertEquals(3, urls.size)
        assertEquals("2", urls[0].queryParameter("min_message_id"))
        assertEquals("3", urls[0].queryParameter("before_message_id"))
        assertEquals(listOf(3L, 2L, 2L), read.calls.map { it.seq })
        assertFalse(read.calls[0].running)
        assertEquals(5L, read.cursor)
    }

    @Test fun `paging ends and keeps what it read`() = runBlocking {
        var pages = 0
        val read = requests.readInnerCalls(2) { page(row(++pages), next = "p$pages") }
        assertEquals(50, pages)
        assertEquals(50, read.calls.size)
    }

    @Test fun `an error text in brackets is a text`() {
        val row = row(1, state = "failed").put("tool_id", "builtin:spawn_agent")
        fun result(message: String) = calls(row.put("result", JSONObject().put("status", "failed").put("error",
            JSONObject().put("message", message)))).single().tool(null, servers).result?.value.fields()
        assertEquals("[canceled]", result("[canceled]")!!.getString("error"))
        assertEquals("gone", result("""{"error":"gone"}""")!!.getString("error"))
    }

    @Test fun `a repeated call ID belongs to the message of its block`() {
        val call = """{"type":"tool-call","tool_call_id":"a","tool_name":"bash","args":{"command":"x","description":"x"}}"""
        val messages = ConversationState.seed(chatId, JSONObject().put("messages", JSONArray("""[
            {"id":2,"role":"assistant","content":[$call]},{"id":4,"role":"assistant","content":[$call]}]"""))).messages
        val transcript = Transcript(messages)
        assertEquals(listOf(2L, 4L), messages.map { transcript.messageId(it.content.blocks.single() as MessageBlock.Tool) })
    }

    private fun tools(count: Int, failed: IntRange = IntRange.EMPTY, running: Int? = null) = List(count) { index ->
        InnerTool(MessageBlock.Tool("$index", "edit_files", null, false),
            ToolResult(null, index in failed, false, "").takeIf { index != running }, running = index == running)
    }

    @Test fun `up to twenty calls are open and a larger group shows what needs attention`() {
        assertTrue(InnerGroup(tools(20), null, 100).open)
        val closed = InnerGroup(tools(60, failed = 0..24, running = 50), null, 100)
        assertFalse(closed.open)
        assertEquals(25, closed.failures)
        assertEquals((5..24).map { "$it" } + "50", closed.pinned.map { it.tool.id })
        val open = InnerGroup(tools(250, failed = 200..200), true, 100)
        assertEquals(100, open.first.size)
        assertEquals(listOf("200"), open.pinned.map { it.tool.id })
        assertEquals(149, open.hidden)
        assertFalse(InnerGroup(tools(3, failed = 0..2), null, 100).foldable)
    }

    private val chat = ConversationState.seed(chatId, JSONObject().put("messages", JSONArray("""[
        {"id":2,"role":"assistant","content":[
            {"type":"tool-call","tool_call_id":"a","tool_name":"bash","args":{"command":"x","description":"x"}},
            {"type":"tool-call","tool_call_id":"b","tool_name":"bash","args":{"command":"y","description":"y"}}]},
        {"id":3,"role":"tool","content":[{"type":"tool-result","tool_call_id":"a","tool_name":"bash","result":{"exit_code":0}}]}]""")))

    private class Server(history: ConversationState, scope: CoroutineScope) {
        var reads = 0
        var answer: suspend () -> List<InnerCall> = { emptyList() }
        var history = history
        val reader = InnerCallReader({ this.history }) { reads++; InnerSnapshot(answer(), 1) }
        val open: (String) -> Unit = { reader.open(scope, 2, it) }
        val entry get() = reader.state.value.messages[2]
    }

    private fun server(test: suspend (Server) -> Unit) = runBlocking { test(Server(chat, CoroutineScope(Dispatchers.Unconfined))) }

    @Test fun `bash calls of one message share a read until a later one ends`() = server { server ->
        server.open("a")
        server.open("a")
        assertEquals(1, server.reads)
        server.history = chat.frame("""[{"type":"message","message":{"id":4,"role":"tool","content":[
            {"type":"tool-result","tool_call_id":"b","tool_name":"bash","result":{"exit_code":0}}]}}]""")
        server.open("b")
        server.open("a")
        assertEquals(2, server.reads)
    }

    @Test fun `a call that was still open is read again when its card opens again`() = server { server ->
        server.answer = { calls(row(1, bash = "a", state = "started")) }
        server.open("a")
        server.answer = { calls(row(1, bash = "a")) }
        server.open("a")
        server.open("a")
        assertEquals(2, server.reads)
        assertFalse(server.entry!!.calls.single().running)
    }

    @Test fun `a bash call that ends during a read gets its own`() = server { server ->
        val gate = CompletableDeferred<List<InnerCall>>()
        server.answer = { gate.await() }
        server.open("a")
        server.open("b")
        assertEquals(1, server.reads)
        gate.complete(emptyList())
        assertEquals(2, server.reads)
        assertFalse(server.entry!!.loading)
    }

    @Test fun `a server without the journal is asked once for each visit`() = server { server ->
        server.answer = { throw HttpFailure(404, "") }
        server.open("a")
        server.open("b")
        assertEquals(1, server.reads)
        assertNull(server.entry)
        server.reader.nextVisit()
        server.open("a")
        assertEquals(2, server.reads)
    }

    @Test fun `try again also works under a command that was read before`() = server { server ->
        server.open("a")
        server.answer = { throw IOException() }
        server.open("b")
        assertTrue(server.entry!!.failed)
        server.answer = { emptyList() }
        server.open("a")
        assertEquals(3, server.reads)
        assertFalse(server.entry!!.failed)
    }

    @Test fun `another error can be tried again and a new visit keeps the cards until it has read`() = server { server ->
        server.answer = { throw IOException() }
        server.open("a")
        assertTrue(server.entry!!.failed)
        server.answer = { calls(row(1, bash = "a")) }
        server.open("a")
        assertFalse(server.entry!!.failed)
        server.reader.nextVisit()
        assertEquals(1, server.entry!!.calls.size)
        server.open("a")
        assertEquals(3, server.reads)
    }
}
