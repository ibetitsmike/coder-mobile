package com.coder.agents.ui

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import com.coder.agents.ui.theme.CoderDarkPalette
import com.coder.agents.ui.theme.CoderLightPalette
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class ShikiTokensTest {
    private fun token(text: String, color: String?, bits: Int = 0) = JSONArray().put(text).put(color ?: JSONObject.NULL).put(bits)
    private fun line(vararg tokens: JSONArray) = JSONArray(tokens.toList())
    private fun json(vararg lines: JSONArray) = JSONObject().put("lines", JSONArray(lines.toList())).toString()

    private fun lightTokens(source: String, json: String) = shikiTokens(source, json, CoderLightPalette)
    private fun shiki(source: String, vararg lines: JSONArray) = lightTokens(source, json(*lines))

    @Test fun `colors and style bits become exact span ranges`() {
        val source = "val a = 1\nfun b() {}"
        val text = shiki(source, line(token("val", "#0550AE", 2), token(" a = 1", null)),
            line(token("fun", "#0550AE", 3), token(" b() {}", null)))!!
        assertEquals(source, text.text)
        assertEquals(2, text.spanStyles.size)
        val first = text.spanStyles.first()
        assertEquals(0, first.start)
        assertEquals(3, first.end)
        assertEquals(Color(5, 80, 174), first.item.color)
        assertEquals(FontWeight.Bold, first.item.fontWeight)
        val second = text.spanStyles.last()
        assertEquals(10, second.start)
        assertEquals(13, second.end)
        assertEquals(FontWeight.Bold, second.item.fontWeight)
        assertEquals(FontStyle.Italic, second.item.fontStyle)
    }

    @Test fun `decoration bits combine and plain tokens stay unstyled`() {
        val source = "x y z w"
        val text = shiki(source, line(token("x", null, 4), token(" y", null, 8), token(" z", null, 12),
            token(" w", null)))!!
        assertEquals(source, text.text)
        assertEquals(listOf(0, 1, 3), text.spanStyles.map { it.start })
        assertEquals(TextDecoration.Underline, text.spanStyles[0].item.textDecoration)
        assertEquals(TextDecoration.LineThrough, text.spanStyles[1].item.textDecoration)
        assertEquals(TextDecoration.combine(listOf(TextDecoration.Underline, TextDecoration.LineThrough)),
            text.spanStyles[2].item.textDecoration)
    }

    @Test fun `hex forms keep theme alpha and short forms expand`() {
        val source = "a b c d"
        val text = shikiTokens(source, json(line(token("a", "#F0F3F6"), token(" b", "#F00", 0),
            token(" c", "#F0F3F680"), token(" d", null, 1))), CoderDarkPalette)!!
        assertEquals(Color(240, 243, 246), text.spanStyles[0].item.color)
        assertEquals(Color(255, 0, 0), text.spanStyles[1].item.color)
        assertEquals(Color(240, 243, 246, 128), text.spanStyles[2].item.color)
        assertEquals(Color.Unspecified, text.spanStyles[3].item.color)
        assertEquals(FontStyle.Italic, text.spanStyles[3].item.fontStyle)
    }

    @Test fun `source is preserved across CRLF astral and trailing newlines`() {
        val source = "first\r\nsecond 😀 done\n"
        val text = shiki(source, line(token("first", "#0550AE")),
            line(token("second ", null), token("😀", "#FF0000"), token(" done", null)),
            line())!!
        assertEquals(source, text.text)
        val emoji = text.spanStyles.last()
        assertEquals("😀", text.text.substring(emoji.start, emoji.end))
    }

    @Test fun `missing optional style fields produce plain text`() {
        val token = JSONArray().put("plain")
        assertEquals("plain", shiki("plain", line(token))!!.text)
    }

    @Test fun `malformed mismatching or over budget output returns null`() {
        assertNull(lightTokens("code", "not json"))
        assertNull(lightTokens("code", "{\"lines\": \"no\"}"))
        assertNull(lightTokens("code", "{\"tokens\": []}"))
        assertNull(lightTokens("code", "{\"lines\": [[]]}"))
        assertNull(lightTokens("code", "{\"lines\": [[\"code\"]]}"))
        assertNull(lightTokens("code", json(line(JSONArray().put(1).put(JSONObject.NULL).put(0)))))
        assertNull(lightTokens("code", json(line(token("code", "#12345")))))
        assertNull(lightTokens("code", json(line(token("code", "#1234567")))))
        assertNull(lightTokens("code", json(line(token("code", "red")))))
        assertNull(lightTokens("code", json(line(JSONArray().put("code").put(JSONObject.NULL).put("bold")))))
        assertNull(lightTokens("one\ntwo", json(line(token("one", null), token("\ntwo", null)))))
        assertNull(lightTokens("one\ntwo\n", json(line(token("one", null), token("\ntwo", null)))))
        val over = Array(2049) { line(token("a", null)) }
        assertNull(lightTokens(List(2049) { "a" }.joinToString("\n"), json(*over)))
        val exact = Array(2048) { line(token("a", null)) }
        val atBudget = lightTokens(List(2048) { "a" }.joinToString("\n"), json(*exact))!!
        assertEquals(List(2048) { "a" }.joinToString("\n"), atBudget.text)
    }
}
