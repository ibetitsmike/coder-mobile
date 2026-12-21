package com.coder.agents.conversation

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class AcpActivityTest {
    private fun transcript(vararg messages: String) = JSONArray(messages.joinToString(",", "[", "]"))
    private fun assistant(content: String) = JSONObject("""{"role":"assistant","content":$content}""").toString()
    private fun tool(content: String) = JSONObject("""{"role":"tool","content":$content}""").toString()

    @Test fun `calls keep their order without coalescing and the last result by id wins`() {
        val activity = acpActivity(transcript(
            assistant("""[{"type":"text","text":"Start"},{"type":"reasoning","text":"Think"},{"type":"text","text":"More"}]"""),
            tool("""[{"type":"tool-result","tool_call_id":"a","result":"{\"status\":\"completed\"}"}]"""),
            assistant("""[{"type":"tool-call","tool_call_id":"a","tool_name":"acp_spawn_agent","args":"{\"prompt\":\"hi\"}"},
                {"type":"tool-call","tool_call_id":"b","tool_name":""}]"""),
            tool("""[{"type":"tool-result","tool_call_id":"a","result":{"status":"failed","output":null}}]"""),
        ))
        assertEquals(listOf(
            MessageBlock.Text("Start", false, false),
            MessageBlock.Text("Think", true, false),
            MessageBlock.Text("More", false, false),
            MessageBlock.Tool("a", "acp_spawn_agent", Payload("{\"prompt\":\"hi\"}", true), false),
            MessageBlock.Tool("b", "Tool", null, false),
        ), activity.blocks)
        assertEquals(setOf("a", "b"), activity.results.keys)
        val a = activity.results.getValue("a")
        assertTrue(a.failed)
        assertFalse(a.streaming)
        assertEquals("", a.reasoning)
        assertFalse(a.value?.acceptsDelta ?: true)
        assertEquals("failed", a.value?.raw?.let { JSONObject(it).optString("status") })
        val b = activity.results.getValue("b")
        assertFalse(b.failed)
        assertTrue(b.streaming)
        assertNull(b.value)
        assertNull(activity.markdown)
    }

    @Test fun `nested result text joins with blank lines and other payloads fall back in pin order`() {
        fun call(result: String) = acpActivity(transcript(
            assistant("""[{"type":"tool-call","tool_call_id":"a","tool_name":"acp_wait_agent"}]"""),
            tool("""[{"type":"tool-result","tool_call_id":"a","result":$result}]"""),
        )).results.getValue("a")

        val nested = call("""{"status":"completed","content":[{"content":{"type":"text","text":"Alpha"}},
            {"content":{"type":"text","text":"Beta"}},{"content":{"type":"image"}},{"content":{"type":"text","text":5}},
            "junk",{"content":"not an object"}]}""")
        assertFalse(nested.failed)
        assertFalse(nested.streaming)
        assertEquals(Payload("Alpha\n\nBeta\n\n", false), nested.value)
        assertEquals(Payload("Out", true), call("""{"status":"completed","output":"Out"}""").value)
        val plain = call("\"plain\"")
        assertTrue(plain.streaming)
        assertFalse(plain.failed)
        assertEquals(Payload("plain", true), plain.value)
    }

    @Test fun `is_error and missing results decide failure and running status`() {
        val activity = acpActivity(transcript(
            assistant("""[{"type":"tool-call","tool_call_id":"a"},
                {"type":"tool-call","tool_call_id":"b","tool_name":"acp_message_agent","args":{"prompt":"x"}},
                {"type":"text","text":" "}]"""),
            tool("""[{"type":"tool-result","tool_call_id":"a","is_error":true}]"""),
        ))
        assertEquals(listOf(
            MessageBlock.Tool("a", "Tool", null, false),
            MessageBlock.Tool("b", "acp_message_agent", Payload("{\"prompt\":\"x\"}", false), false),
            MessageBlock.Text(" ", false, false),
        ), activity.blocks)
        val a = activity.results.getValue("a")
        assertTrue(a.failed)
        assertFalse(a.streaming)
        assertNull(a.value)
        val b = activity.results.getValue("b")
        assertFalse(b.failed)
        assertTrue(b.streaming)
    }

    @Test fun `malformed rows and parts are dropped entirely`() {
        for (messages in listOf(JSONArray(), null, transcript(
            "\"junk\"",
            "[1]",
            """{"role":"user","content":[{"type":"text","text":"no"}]}""",
            """{"role":"assistant","content":"not an array"}""",
            assistant("""["junk",{"type":"text","text":5},{"type":"text"},{"type":"unknown","text":"x"},
                {"type":"tool-call","tool_name":"t"},{"type":"tool-call","tool_call_id":"a","tool_name":null},
                {"type":"text","text":""}]"""),
        ))) assertEquals(MessageContent(), acpActivity(messages))
    }
}
