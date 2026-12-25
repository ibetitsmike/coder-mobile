package com.coder.agents.conversation

import com.coder.agents.chats.ChatStatus
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class BashToolTest {
    private val command = """{"command":"set -e\npnpm test","description":" Run the site tests ","model_intent":"Run the site tests"}"""

    private fun bash(args: String = command, streamed: Boolean = false, live: Boolean = false) =
        MessageBlock.Tool("b", "bash", Payload(args, streamed), false, live = live)
    private fun result(value: String, text: Boolean = false) = ToolResult(Payload(value, text), false, false, "")
    private fun MessageBlock.Tool.done(result: String, signals: Map<String, String> = emptyMap()) =
        shell(result(result), running = false, signals)!!
    private fun MessageBlock.Tool.state(result: String, signals: Map<String, String> = emptyMap()) =
        ReceiptInput(listOf(ReceiptCall(this, result(result), false)), null, signals).summarize().lines.single()

    @Test fun `the description labels a call that runs, ended or failed`() {
        assertEquals("Run the site tests", bash().shell(null, running = true, emptyMap())!!.description)
        val done = bash().done("""{"output":"ok\n","exit_code":0,"wall_duration_ms":8100}""")
        assertEquals("Run the site tests", done.description)
        assertEquals("set -e\npnpm test", done.command)
        assertEquals("ok", done.output)
        assertEquals("8.1s", done.duration)
        val failed = bash().state("""{"output":"no","exit_code":2}""")
        assertEquals("Run the site tests", failed.shell?.description)
        assertEquals(ReceiptState.Failed, failed.state)
        assertEquals(2, failed.exitCode)
        assertEquals("", MessageBlock.Tool("e", "execute", Payload(command, false), false).shell(null, true, emptyMap())!!.description)
    }

    @Test fun `a call in the background has no output, not its fields`() {
        val shell = bash().done("""{"success":true,"exit_code":0,"backgrounded":true,"background_process_id":"p","note":"Tool access ended.","job":{"process_id":"p"}}""")
        assertTrue(shell.backgrounded)
        assertEquals("", shell.output)
        assertEquals("Tool access ended.", shell.note)
    }

    @Test fun `a command shows before its description arrives`() {
        val streaming = bash("""{"command":"pnpm te""", streamed = true, live = true)
        assertEquals("pnpm te" to "", streaming.shell(null, true, emptyMap())!!.let { it.command to it.description })
        assertEquals("Run", bash("""{"command":"pnpm test","description":"Run""", streamed = true).shell(null, true, emptyMap())!!.description)
        fun shown(args: String) = Transcript(emptyList(), ChatStatus.Running)
            .rows(MessageContent(listOf(bash(args, streamed = true, live = true)))).flatMap { it.blocks }.size
        assertEquals(listOf(0, 0, 0, 1, 1), listOf("{", """{"comm""", """{"command":"""", """{"command":"p""", """{"script":"p""").map(::shown))
    }

    @Test fun `a canceled call and one that a later signal stopped are killed`() {
        val canceled = bash().state("""{"success":false,"exit_code":-1,"canceled":true}""")
        assertEquals(ReceiptState.Killed to "kill", canceled.state to canceled.signal)
        val started = """{"exit_code":0,"backgrounded":true,"background_process_id":"p"}"""
        assertEquals("terminate", bash().done(started, mapOf("p" to "terminate")).signal)
        assertNull(bash().done(started, mapOf("other" to "kill")).signal)
    }

    @Test fun `the result of a server tool is the output`() {
        val tool = bash().done("""{"path":"/home/coder","note":"No agents yet."}""")
        assertEquals(JSONObject("""{"path":"/home/coder","note":"No agents yet."}""").toString(), JSONObject(tool.output).toString())
        assertTrue(tool.output.contains("\"/home/coder\""))
        assertEquals("" to null, tool.note to tool.exitCode)
        assertEquals("""s/a\/b/c/""", bash().done("""{"content":"s/a\\/b/c/\n"}""").output)
        assertEquals("plain", bash().shell(result(" plain ", text = true), false, emptyMap())!!.output)
        assertEquals("", bash().done("""{"output":"","exit_code":0}""").output)
        assertEquals("denied" to "", bash().done("""{"error":"denied"}""").let { it.error to it.output })
        val ready = """{"message":"Ready","session_id":"s"}"""
        assertEquals("" to "s", bash().done(ready).let { it.error to JSONObject(it.output).getString("session_id") })
        assertEquals("Ready" to "", bash().shell(result(ready).copy(failed = true), false, emptyMap())!!.let { it.error to it.output })
    }

    @Test fun `an image keeps the result of the command in its text`() {
        fun shell(text: String) = bash().shell(result("""{"mime_type":"image/png","text":"x"}""").copy(media = ToolMedia("image/png", null, text)), false, emptyMap())!!
        val shell = shell("""{"output":"chart.png","exit_code":0,"wall_duration_ms":120,"note":"Old agent."}""")
        assertEquals(listOf("chart.png", "120ms", "Old agent."), listOf(shell.output, shell.duration, shell.note))
        assertEquals("a chart", shell("a chart").output)
    }

    @Test fun `a client tool named bash keeps the generic card`() {
        val other = bash("""{"script":"ls"}""")
        val undescribed = bash("""{"command":"ls"}""")
        for (tool in listOf(other, undescribed, bash("""{"command":["ls"],"description":"List"}"""))) {
            assertNull(tool.shell(result("{}"), false, emptyMap()))
            assertEquals(ReceiptGroup.Other, tool.receiptGroup())
        }
        assertNull(other.shell(null, running = true, emptyMap()))
        assertEquals(1, Transcript(listOf(ChatMessage(1, "assistant", MessageContent(listOf(other))))).rows(MessageContent()).single().blocks.size)
    }

    @Test fun `the receipt counts bash calls as commands and a retry recovers`() {
        fun call(id: String, description: String, code: Int) = ReceiptCall(bash("""{"command":"pnpm  test","description":"$description"}""").copy(id = id),
            result("""{"exit_code":$code}"""), false)
        val receipt = ReceiptInput(listOf(call("a", "Run the tests", 1), call("b", "Run them again", 0)), null, emptyMap()).summarize()
        assertEquals(mapOf(ReceiptGroup.Command to 2), receipt.tally)
        assertEquals(listOf("b"), receipt.lines.map { it.call?.tool?.id })
    }

    @Test fun `voice mode waits for the whole description`() {
        assertEquals("Run the site tests", bash().spokenDescription())
        assertNull(bash("""{"command":"pnpm test","description":"Run""", streamed = true).spokenDescription())
        assertEquals("", bash("""{"command":"pnpm test"}""").spokenDescription())
    }
}
