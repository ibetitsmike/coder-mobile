package com.coder.agents.conversation

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class WorkSummaryTest {
    private fun row(id: Long, vararg parts: String, role: String = "assistant") =
        ChatMessage(id, role, JSONArray(parts.joinToString(prefix = "[", postfix = "]")).content())

    private val user = row(1, """{"type":"text","text":"Check"}""", role = "user")
    private val call = """{"type":"tool-call","tool_name":"read_file","tool_call_id":"a","created_at":"1970-01-01T00:00:05Z"}"""
    private val second = call.replace("\"a\"", "\"b\"").replace("05Z", "08Z")
    private val answer = """{"type":"text","text":"Done","created_at":"1970-01-01T00:06:00Z"}"""
    private val result = """{"type":"tool-result","tool_call_id":"a","created_at":"1970-01-01T00:00:17Z","result":{}}"""
    private val hidden = """{"type":"tool-result","tool_call_id":"p","provider_executed":true,"tool_name":"search","result":{}}"""

    @Test fun `grouped reads use the range of part times including reasoning and late results`() {
        val rows = Transcript(listOf(user,
            row(2, """{"type":"reasoning","text":"Check","created_at":"1970-01-01T00:00:02Z","completed_at":"1970-01-01T00:00:07Z"}"""),
            row(3, call), row(4, second), row(5, answer), row(6, result, role = "tool")), hasMore = true)
            .rows(MessageContent(), true)
        val work = rows.single { it.steps }
        assertEquals(2, work.stepCount)
        assertFalse(work.partial)
        assertEquals(2_000L, work.work.start)
        assertEquals(15_000L, work.work.duration)
        assertEquals("Done", (rows.last().blocks.single() as MessageBlock.Text).value)
    }

    @Test fun `only the leading orphan block may continue unloaded steps`() {
        val messages = listOf(row(1, call), user.copy(id = 2), row(3, second))
        val rows = Transcript(messages, hasMore = true).rows(MessageContent(), true).filter { it.steps }
        assertEquals(listOf(true, false), rows.map { it.partial })
        assertEquals(0L, rows.last().work.duration)
        assertFalse(Transcript(messages).rows(MessageContent(), true).first().partial)
    }

    @Test fun `loading an earlier prompt neither closes work nor expands unrelated partial history`() {
        val original = row(4, second)
        val initial = Transcript(listOf(original), hasMore = true).rows(MessageContent(), true).single()
        val expanded = initial.expansionKeys
        val rows = Transcript(listOf(row(1, call), user.copy(id = 2), row(3, call), original), hasMore = true)
            .rows(MessageContent(), true)
        assertFalse(rows.first().expansionKeys.any { it in expanded })
        assertTrue(rows.last().expansionKeys.any { it in expanded })
        val live = Transcript(listOf(user.copy(id = 2)), status = "running").rows(original.content, true).last()
        val persisted = Transcript(listOf(user.copy(id = 2), original), status = "running").rows(MessageContent(), true).last()
        assertTrue(live.expansionKeys.any { it in persisted.expansionKeys })
        assertTrue(live.expansionKeys.any { it in rows.last().expansionKeys })
    }

    @Test fun `hidden provider counts results not calls and never renders a card`() {
        val request = hidden.replace("tool-result", "tool-call")
        val transcript = Transcript(listOf(user, row(2, call, request), row(3, hidden, role = "tool"),
            row(4, second, request), row(5, answer)))
        val rows = transcript.rows(MessageContent(), true)
        val work = rows.single { it.steps }
        assertEquals(3, work.stepCount)
        assertEquals(2, work.blocks.size)
        assertEquals(3_000L, work.work.duration)
        assertEquals(4, transcript.rows(MessageContent(), false).sumOf { it.blocks.size })
    }

    @Test fun `streaming reasoning extends durable time and a hidden result counts once until persistence`() {
        val transcript = Transcript(listOf(user, row(2, call)), status = "running")
        val reasoning = JSONObject("""{"type":"reasoning","text":"Check","created_at":"1970-01-01T00:00:03Z"}""")
        val live = MessageContent().append(reasoning, true).append(JSONObject(hidden), true).append(JSONObject(hidden), true)
        val work = transcript.rows(live, true).last()
        assertEquals("work:1", work.key)
        assertEquals(3_000L, work.work.start)
        assertEquals(2, work.stepCount)
        assertEquals(1, transcript.rows(MessageContent(), true).last().stepCount)
    }

    @Test fun `bad clocks never hide work and reasoning completion can finish it`() {
        val bad = call.replace("1970-01-01T00:00:05Z", "later")
        val invalid = Transcript(listOf(user, row(2, bad))).rows(MessageContent(), true).last()
        assertNull(invalid.work.duration)
        assertEquals(1, invalid.stepCount)
        val thought = """{"type":"reasoning","text":"Almost","completed_at":"1970-01-01T00:00:09.500Z"}"""
        val work = Transcript(listOf(user, row(2, call, thought))).rows(MessageContent(), true).last()
        assertEquals(4_500L, work.work.duration)
    }
}
