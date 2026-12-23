package com.coder.agents.conversation

import com.coder.agents.chats.ChatStatus
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class AcpStreamTest {
    private fun text(value: String, type: String = "text") = JSONObject().put("type", type).put("text", value)
    private fun record(index: Number, part: JSONObject, role: String = "assistant") = JSONObject()
        .put("message_index", index).put("role", role).put("part", part).toString() + "\n"
    private val call = JSONObject("""{"type":"tool-call","tool_call_id":"nested","tool_name":"Shell"}""")
    private val result = JSONObject("""{"type":"tool-result","tool_call_id":"nested","result":{"status":"completed","output":"Passed"}}""")

    @Test fun `fragmented records and escaped newlines match one batch without merging across types`() {
        val input = record(0, text("Thinking", "reasoning")) + record(0, text(" carefully", "reasoning")) +
            record(0, text("A \"quoted\" line\n雪")) + record(0, text(" and more"))
        val all = AcpStream().append(input).activity()
        assertEquals(listOf(MessageBlock.Text("Thinking carefully", true, false),
            MessageBlock.Text("A \"quoted\" line\n雪 and more", false, false)), all.blocks)
        assertEquals(all, input.fold(AcpStream()) { stream, c -> stream.append(c.toString()) }.activity())
        val incomplete = AcpStream().append(input.dropLast(1))
        assertEquals("A \"quoted\" line\n雪", (incomplete.activity().blocks.last() as MessageBlock.Text).value)
        assertEquals(all, incomplete.append("\n").activity())
    }

    @Test fun `reserved result slot and replacements by type and id do not mutate old states`() {
        val initial = AcpStream().append(record(0, call) + record(2, text("Finished")))
        val before = initial.activity()
        val updated = JSONObject(call.toString()).put("tool_name", "Run tests")
        val done = initial.append(record(0, updated) + record(1, result, "tool"))
        val failed = done.append(record(1, JSONObject(result.toString()).put("is_error", true), "tool"))
        assertTrue(failed.activity().results.getValue("nested").failed)
        val after = done.activity()
        assertEquals(2, after.blocks.size)
        assertEquals("Run tests", (after.blocks.first() as MessageBlock.Tool).name)
        assertEquals("Finished", (after.blocks.last() as MessageBlock.Text).value)
        val pair = after.results.getValue("nested")
        assertFalse(pair.failed || pair.streaming)
        assertEquals("Passed", pair.value?.raw)
        assertEquals(before, initial.activity())
        assertTrue(before.results.getValue("nested").streaming)
    }

    @Test fun `malformed records and unsafe indices are dropped but large sparse positions keep their order`() {
        val invalid = "invalid\n" + record(-1, text("Bad")) + record(0.5, text("Bad")) +
            record(1, text("Bad"), "user") + record(0, text("Bad").put("text", 7)) +
            record(0, text("Bad")).replace("\"message_index\":0", "\"message_index\":\"0\"") +
            record(9_007_199_254_740_992L, text("Bad"))
        val valid = record(9_007_199_254_740_991L, text("Last")) + record(0, text("First"))
        val split = AcpStream().append(invalid + valid.dropLast(5))
        assertEquals(listOf("First", "Last"), split.append(valid.takeLast(5)).activity().blocks.map { (it as MessageBlock.Text).value })
    }

    @Test fun `a late result at an earlier index preserves the later result until its slot is replaced`() {
        val stale = JSONObject(result.toString()).put("result", """{"status":"failed","output":"Stale"}""")
        val started = AcpStream().append(record(0, call) + record(2, result, "tool"))
        val before = started.activity()
        val line = record(1, stale, "tool")
        val split = line.length / 2
        val late = started.append(line.take(split)).append(line.drop(split))
        val live = late.activity()
        assertEquals("Passed", live.results.getValue("nested").value?.raw)
        assertSame(before.blocks.single(), live.blocks.single())
        assertSame(before.results.getValue("nested"), live.results.getValue("nested"))

        val replacement = JSONObject(result.toString()).put("result",
            """{"status":"completed","content":[{"content":{"type":"text","text":"Ran 12 tests"}}]}""")
        val updated = late.append(record(2, replacement, "tool")).activity().results.getValue("nested")
        assertEquals("Ran 12 tests", updated.value?.raw)
        assertFalse(updated.failed || updated.streaming)
        assertEquals(before, started.activity())
        assertEquals(live, late.activity())
    }

    @Test fun `wait deltas are scoped to the outer tool and superseded by resets and final results`() {
        val wait = JSONObject("""{"type":"tool-call","tool_call_id":"w","tool_name":"acp_wait_agent"}""")
        val part = JSONObject("""{"type":"tool-result","tool_call_id":"w"}""")
        fun delta(raw: String) = JSONObject(part.toString()).put("result_delta", raw)
        val line = record(1, text("Ready"))
        val waiting = MessageContent().append(wait, true).append(delta(line.dropLast(2)), true)
        val empty = waiting.results.getValue("w")
        assertTrue(empty.streaming)
        assertNull(empty.value)
        assertEquals(MessageContent(), empty.acp?.activity())
        val complete = waiting.append(delta(line.takeLast(2)), true)
        assertEquals(listOf(MessageBlock.Text("Ready", false, false)), complete.results["w"]?.acp?.activity()?.blocks)
        val reset = waiting.append(JSONObject(part.toString()).put("result_reset", true), true)
        assertFalse("w" in reset.results)
        assertEquals(MessageContent(), reset.append(delta(line.takeLast(2)), true).results["w"]?.acp?.activity())
        val final = complete.append(JSONObject(part.toString()).put("result", JSONObject().put("output", "Done")), true)
            .results.getValue("w")
        assertNull(final.acp)
        assertFalse(final.streaming)
        assertEquals("Done", final.value.fields()?.getString("output"))
        val other = complete.append(delta("regular output").put("tool_call_id", "other").put("tool_name", "execute"), true)
        assertEquals("regular output", other.results["other"]?.value?.raw)
        assertNull(other.results["other"]?.acp)
    }

    @Test fun `a result streaming against a persisted wait remains pending until the final payload`() {
        val tool = MessageBlock.Tool("w", "acp_wait_agent", null, false)
        val wait = ChatMessage(1, "assistant", MessageContent(listOf(tool)))
        val transcript = Transcript(listOf(wait), status = ChatStatus.Running)
        val part = JSONObject("""{"type":"tool-result","tool_name":"acp_wait_agent","tool_call_id":"w"}""")
        val live = MessageContent().append(part.put("result_delta", record(0, text("Checking"))), true)
        assertTrue(transcript.hasPending(live))
        val completed = live.append(part.put("result", JSONObject().put("output", "Done")), true)
        assertFalse(transcript.hasPending(completed))
        val durable = Transcript(listOf(wait, ChatMessage(2, "tool", completed)), status = ChatStatus.Running)
        assertFalse(durable.hasPending(live))
    }
}
