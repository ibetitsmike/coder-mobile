package com.coder.agents.conversation

import java.time.Instant
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class ReceiptTest {
    private fun call(id: String, name: String = "execute", args: String = """{"command":"$id"}""",
        result: String? = "{}", error: Boolean = false, running: Boolean = false, summary: String = "") = ReceiptCall(
        MessageBlock.Tool(id, name, Payload(args, false), false, commandSummary = summary),
        result?.let { ToolResult(Payload(it, false), error, running, "") }, running)

    private fun summary(vararg calls: ReceiptCall, live: Boolean = false, signals: Map<String, String> = emptyMap()) =
        ReceiptInput(calls.toList(), live, null, signals).summarize()
    private val Receipt.ids get() = lines.map { it.call?.tool?.id }

    @Test fun `tool count and model steps are distinct and a live card stays open on completion`() {
        val calls = List(5) { call("read$it", "read_file", """{"path":"$it"}""") }
        val parts = MessageContent(calls.map { it.tool }, calls.associate { it.tool.id to it.result!! })
        val live = Transcript(emptyList(), "running").rows(parts, true).single()
        val transcript = Transcript(listOf(ChatMessage(7, "assistant", parts)))
        val row = transcript.rows(MessageContent(), true).single()
        assertTrue(live.working)
        assertFalse(row.working)
        assertEquals(live.key, row.key)
        assertTrue(live.expansionKeys.any { it in row.expansionKeys })
        assertEquals(1, row.modelSteps)
        val receipt = row.receiptInput(transcript.tools(emptyMap()), transcript.signals).summarize()
        assertEquals(5, receipt.lines.single().paths.size)
        assertEquals(mapOf(ReceiptGroup.Read to 5), receipt.tally)
    }

    @Test fun `recovered failures stay in tally but never displace a successful retry`() {
        val failed = call("first", result = """{"exit_code":1,"duration_ms":65000}""", summary = "go test")
        val ok = call("last", result = """{"exit_code":"0","wall_duration_ms":"39000"}""", summary = "go test")
        val edit = call("edit", "edit_files", """{"files":[{"path":"a","edits":[{"search":"old","replace":"new"}]}]}""")
        val write = call("write", "write_file", """{"path":"a","content":"one\ntwo\n"}""")
        val card = summary(failed, edit, write, ok)
        assertEquals(listOf("edit", "last"), card.ids)
        assertEquals(1, card.failures)
        assertEquals(listOf("a"), card.lines.first().paths)
        assertEquals(3, card.lines.first().added)
        assertEquals(1, card.lines.first().removed)
        assertEquals(39_000L, card.lines.last().durationMs)
        assertEquals(listOf("first", "last"), summary(ok, failed).ids)
        assertEquals(listOf("again", "first"), summary(failed, failed.copy(tool = failed.tool.copy(id = "again"))).ids)
    }

    @Test fun `unrecovered failure wins then longest foreground command with newest breaking ties`() {
        val background = call("server", result = """{"backgrounded":true,"wall_duration_ms":90000}""")
        val a = call("first", result = """{"duration_ms":7000}""")
        val b = call("second", result = """{"duration_ms":7000}""")
        val failure = call("failure", result = """{"exit_code":"2","duration_ms":3000}""", error = true)
        val card = summary(background, failure, a, b)
        assertEquals(listOf("failure", "second"), card.ids)
        assertEquals(2, card.lines.first().exitCode)
        assertNull(summary(background).lines.single().durationMs)
        assertEquals(listOf("first"), summary(background, call("first")).ids)
    }

    @Test fun `kill unknown timeout and command failure have different badges`() {
        val killed = call("poll", "process_output", """{"process_id":"p"}""", """{"exit_code":137}""")
        val canceled = call("cancel", result = """{"canceled":true,"error":"Canceled"}""", error = true)
        val timeout = call("timeout", result = """{"exit_code":-1,"error":"timeout"}""")
        val card = summary(killed, canceled, signals = mapOf("p" to "terminate"))
        assertEquals(0, card.failures)
        assertEquals(listOf("kill", "terminate"), card.lines.map { it.signal })
        assertTrue(card.lines.all { it.exitCode == null })
        assertEquals(ReceiptState.Unknown, summary(call("stopped", result = null)).lines.single().state)
        assertTrue(summary(timeout).lines.single().failed)
        assertNull(summary(timeout).lines.single().exitCode)
        assertFalse(summary(call("x", result = """{"exit_code":"bad"}""")).lines.single().failed)
        assertTrue(summary(call("wait", "wait_agent", result = """{"timed_out":true}""")).lines.single().failed)
        for (type in listOf("error", "limit_reached")) assertEquals(type == "error",
            summary(call("ask", "advisor", result = """{"type":"$type"}""")).lines.single().failed)
    }

    @Test fun `live selects oldest running tools then falls back to streaming thought with its own start`() {
        val live = summary(call("done"), call("1", running = true), call("2", running = true), call("3", running = true), live = true)
        assertEquals(listOf("1", "2"), live.ids)
        assertTrue(live.tally.isEmpty())
        val thought = JSONObject("""{"type":"reasoning","text":"**The gofumpt diff**\n\nMore","created_at":"1970-01-01T00:00:08Z"}""")
        val content = MessageContent().append(thought, true).append(thought.put("created_at", "1970-01-01T00:00:09Z"), true)
        val transcript = Transcript(emptyList(), "running")
        val row = transcript.rows(content, true).single()
        val line = row.receiptInput(transcript.tools(emptyMap()), emptyMap()).summarize().lines.single()
        assertEquals("the gofumpt diff", line.thinking?.heading)
        assertEquals(8000L, line.startedAt)
    }

    @Test fun `only server backed workspace aliases get builtin behavior and string arguments decode`() {
        val part = JSONObject().put("type", "tool-call").put("tool_name", "ws__coder_workspace_execute")
            .put("args", """{"command":"cd site && pnpm test"}""")
        fun tool(collapse: Boolean = true): MessageBlock.Tool {
            val transcript = Transcript(listOf(ChatMessage(1, "assistant", MessageContent().append(part, false))))
            return transcript.rows(MessageContent(), collapse).single().blocks.single() as MessageBlock.Tool
        }
        assertEquals(ReceiptGroup.Other, tool().receiptGroup())
        part.put("mcp_server_config_id", "m1")
        assertEquals(ReceiptGroup.Command, tool().receiptGroup())
        assertEquals(ReceiptGroup.Other, tool(false).receiptGroup())
        assertEquals("cd site && pnpm test", tool().args.fields().string("command"))
        assertEquals("", tool().commandSummary)
        part.put("tool_name", "__coder_workspace_execute")
        assertEquals(ReceiptGroup.Other, tool().receiptGroup())
    }

    @Test fun `agents searches computers and lookups merge without repeating a line`() {
        val agents = summary(call("a", "spawn_agent"), call("b", "acp_spawn_agent"), call("c", "spawn_explore_agent"),
            call("d", "list_agents"), call("wait", "wait_agent"))
        assertEquals(3, agents.lines.first().agents)
        assertEquals("wait", agents.ids.last())
        fun search(id: String, pages: Int) = call(id, "web_search").let { it.copy(tool = it.tool.copy(providerExecuted = true,
            pages = List(pages) { SourceLink("https://example.com/$it", "") })) }
        val searches = summary(search("a", 2), search("b", 4))
        assertEquals(6, searches.lines.single().pages)
        assertEquals(listOf("b"), searches.ids)
        assertEquals(2, summary(call("a", "computer"), call("b", "computer")).lines.single().actions)
        assertEquals(listOf("skill"), summary(call("a", "list_templates"), call("skill", "read_skill")).ids)
    }

    @Test fun `old messages malformed results and large blocks degrade without guessing`() {
        assertEquals(ReceiptShape.Header, summary().shape)
        assertEquals(ReceiptShape.Line, summary(call("mcp", "custom", "broken", "text")).shape)
        val edit = call("edit", "edit_files", """{"files":[{"path":"a"}]}""", """{"files":[{"path":"a","diff":"bad"}]}""")
        assertEquals(0, summary(edit).lines.single().added)
        val start = call("time", "custom").let { it.copy(tool = it.tool.copy(startedAt = Instant.EPOCH)) }
        assertNull(summary(start).lines.single().durationMs)
        assertEquals(3000L, summary(start.copy(result = start.result!!.copy(createdAt = Instant.ofEpochSecond(3)))).lines.single().durationMs)
        val card = summary(edit, *Array(500) { call(it.toString()) })
        assertEquals(listOf("edit", "499"), card.ids)
        assertEquals(500, card.tally[ReceiptGroup.Command])
        assertEquals(listOf(null, null, "59s", "1m 00s", "1m 01s", "59m 59s", "1h 00m"),
            listOf(-1L, 999, 59000, 60000, 61000, 3599000, 3600000).map(::receiptDuration))
    }
}
