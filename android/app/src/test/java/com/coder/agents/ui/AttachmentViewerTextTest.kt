package com.coder.agents.ui

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import com.coder.agents.conversation.textRanges
import com.coder.agents.conversation.textRanges
import org.junit.Assert.assertEquals
import org.junit.Test

class AttachmentViewerTextTest {
    @Test fun `line parts keep their text and colors in place`() {
        val source = AnnotatedString.Builder().apply {
            append("abc\ndef")
            addStyle(SpanStyle(color = Color.Red), 4, 7)
        }.toAnnotatedString()
        val parts = textRanges(source.text, limit = 4).map(source.text::substring)
        val cut = cutAnnotatedString(source, textRanges(source.text, limit = 4))
        assertEquals(parts, cut.map { it.text })
        assertEquals(source.text, cut.joinToString("\n"))
        val span = cut[1].spanStyles.single()
        assertEquals("def", cut[1].text.substring(span.start, span.end))
        assertEquals(Color.Red, span.item.color)
    }

    @Test fun `hard parts keep every character and clip styles at the split`() {
        val source = AnnotatedString.Builder().apply {
            append("abcdef")
            addStyle(SpanStyle(color = Color.Red), 2, 5)
        }.toAnnotatedString()
        val parts = textRanges(source.text, limit = 3).map(source.text::substring)
        val cut = cutAnnotatedString(source, textRanges(source.text, limit = 3))
        assertEquals(parts, cut.map { it.text })
        assertEquals(source.text, cut.joinToString(""))
        val colored = cut.flatMap { part ->
            part.spanStyles.map { part.text.substring(it.start, it.end) to it.item.color }
        }
        assertEquals(listOf("c" to Color.Red, "de" to Color.Red), colored)
    }

    @Test fun `parts beginning with line breaks keep their own colors`() {
        val source = AnnotatedString.Builder().apply {
            append("abc\n\n\n")
            addStyle(SpanStyle(color = Color.Red), 4, 5)
        }.toAnnotatedString()
        val cut = cutAnnotatedString(source, textRanges(source.text, limit = 4))
        assertEquals(listOf("abc", "\n\n"), cut.map { it.text })
        val span = cut[1].spanStyles.single()
        assertEquals(0, span.start)
        assertEquals(1, span.end)
    }
}
