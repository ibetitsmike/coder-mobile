package com.coder.agents.conversation

import com.coder.agents.chats.ChatStatus
import java.time.Instant
import java.time.ZoneId
import java.util.Locale
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class TurnTimeTest {
    // What Android answers for en-US.
    private val patterns = mapOf("hm" to "h:mm a", "Hm" to "HH:mm", "EEE" to "EEE", "MMMd" to "MMM d", "yMMMd" to "MMM d, y")
    private fun at(minute: Int) = Instant.parse("2026-01-01T09:%02d:00Z".format(minute))
    private fun message(id: Long, role: String = "assistant", text: String = "Text") = ChatMessage(id, role,
        MessageContent(listOf(MessageBlock.Text(text, false, false))), createdAt = at(id.toInt()))
    private fun rows(vararg messages: ChatMessage, status: ChatStatus = ChatStatus.Waiting) =
        Transcript(messages.toList(), status = status).rows(MessageContent())

    @Test fun `the shared cases give the web's labels`() {
        val data = JSONObject(javaClass.getResourceAsStream("/turn-time/cases.json")!!.reader().readText())
        val zone = ZoneId.of(data.getString("timeZone"))
        val locale = Locale.forLanguageTag(data.getString("locale"))
        val cases = data.getJSONArray("cases")
        for (i in 0 until cases.length()) {
            val case = cases.getJSONObject(i)
            assertEquals(case.getString("name"), case.getString("label"), turnTimeLabel(Instant.parse(case.getString("completedAt")),
                Instant.parse(case.getString("now")), zone, locale, clock24 = false, patterns::getValue))
        }
        assertEquals("09:05", turnTimeLabel(at(5), at(6), ZoneId.of("UTC"), locale, clock24 = true, patterns::getValue))
    }

    @Test fun `only the newest finished turn shows its time, and each prompt knows when its turn ended`() {
        val history = arrayOf(message(1, "user"), message(2), message(3), message(4, "user"), message(5))
        val done = rows(*history)
        assertEquals(listOf(null, null, null, null, at(5)), done.map { it.pills?.finished })
        assertEquals(listOf(at(3), null, null, at(5), null), done.map { it.finished })
        val working = rows(*history, status = ChatStatus.Running)
        assertEquals(listOf(null, null, at(3), null, null), working.map { it.pills?.finished })
        assertEquals("A turn that still works has no end", listOf(at(3), null, null, null, null), working.map { it.finished })
    }

    @Test fun `a turn that ends in steps shows its time under them`() {
        val tool = message(2).copy(content = MessageContent(listOf(MessageBlock.Tool("t", "list_templates", null, false))))
        val row = rows(message(1, "user"), tool).last()
        assertEquals(at(2), row.pills?.finished)
        assertEquals(listOf(at(2)), listOf(row).threadItems { true }.filterIsInstance<ThreadItem.Step>().map { it.pills?.finished })
        assertNull(rows(message(1, "user")).single().finished)
    }
}
