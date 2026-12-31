package com.coder.agents.conversation

import com.coder.agents.chats.sanitizePrompt
import com.coder.agents.wire.hiddenCharacterOffsets
import com.coder.agents.wire.countInvisibleCharacters
import com.coder.agents.wire.countServerInvisibleCharacters
import com.coder.agents.wire.shownText
import com.coder.agents.wire.withoutHidden
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Test

class InvisibleUnicodeTest {
    private data class Case(
        val name: String,
        val text: String,
        val hidden: List<Int>,
        val shown: String,
        val shared: String,
    )

    private val cases: List<Case> by lazy {
        val stream = requireNotNull(javaClass.getResourceAsStream("/hidden-characters/cases.json"))
        val root = JSONObject(stream.bufferedReader().use { it.readText() })
        root.getJSONArray("cases").toList().map { value ->
            val case = value as JSONObject
            Case(
                case.getString("name"), case.getString("text"),
                case.getJSONArray("hidden").toList().map { (it as Number).toInt() },
                case.getString("shown"), case.getString("shared"),
            )
        }
    }

    private fun JSONArray.toList(): List<Any?> = List(length()) { get(it) }

    @Test fun `shared cases agree on offsets count shown text and removal`() {
        for (case in cases) {
            assertEquals(case.name, case.hidden, hiddenCharacterOffsets(case.text).toList())
            assertEquals(case.name, case.hidden.size, countInvisibleCharacters(case.text))
            assertEquals(case.name, case.shown, shownText(case.text))
            assertEquals(case.name, case.shared, withoutHidden(case.text))
        }
    }

    @Test fun `permitted separators neighbors tabs emoji and astral text stay uncounted`() {
        assertEquals(0, countInvisibleCharacters("\u00ac\u00ae\u034e\u0350\u061b\u180d\u180f\u200a\u2010\u2029\u202f\u2065\u2070\ufff8\ufffc"))
        assertEquals(0, countInvisibleCharacters("\t\n\r "))
        assertEquals(0, countInvisibleCharacters("\ud83d\ude00"))
        assertEquals(0, countInvisibleCharacters("\ud800"))
        assertEquals(0, countInvisibleCharacters(""))
        assertEquals(0, countInvisibleCharacters("plain English text"))
    }

    @Test fun `server sanitizer keeps its original invisible character list`() {
        val text = "\ufeffa\n\ufeffb\ud83d\udc68\u200d\ud83d\udc69"
        assertEquals("a\nb\ud83d\udc68\ud83d\udc69", sanitizePrompt(text))
    }

    @Test fun `instruction and composer counts use their respective lists`() {
        val family = "\ud83d\udc68\u200d\ud83d\udc69\u200d\ud83d\udc67"
        val tag = "\udb40\udc78"
        assertEquals(2, countServerInvisibleCharacters(family))
        assertEquals(0, countServerInvisibleCharacters(tag))
        assertEquals(0, countServerInvisibleCharacters("ad\u200cmin"))
        assertEquals(0, countInvisibleCharacters(family))
        assertEquals(1, countInvisibleCharacters(tag))
        assertEquals(1, countInvisibleCharacters("ad\u200cmin"))
    }

    @Test fun `long ASCII text keeps the same instance`() {
        val text = "plain ASCII text\n".repeat(1000)
        assertSame(text, shownText(text))
        assertSame(text, withoutHidden(text))
    }
}
