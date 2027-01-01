package com.coder.agents.ui

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class LongTextTest {
    private val line = "0123456789\n"

    @Test fun `a text stops at the end of the line that reaches the limit`() {
        assertEquals(100, shownLength("a".repeat(100), 100))
        assertEquals(109, shownLength(line.repeat(20), 100))
        assertEquals(2_100, shownLength("a".repeat(5_000), 100))
        assertTrue(hidesText(line.repeat(20), 109))
        assertFalse(hidesText(line.repeat(10) + "\n\n", 109))
    }

    @Test fun `a text stops after 10,000 lines`() {
        for (end in listOf("\n", "\r", "\r\n")) assertEquals(9_999 * (1 + end.length) + end.length, shownLength("a$end".repeat(20_000), 100_000))
    }

    @Test fun `the place does not move when more text arrives`() {
        val text = "a".repeat(95) + "\n" + line.repeat(3)
        val shown = (0..text.length).map { text.take(shownLength(text.take(it), 100)) }
        assertEquals(shown, shown.sortedBy { it.length })
        assertEquals("a".repeat(95) + "\n" + line.trimEnd(), shown.last())
    }

    @Test fun `a pair of surrogates stays whole`() {
        assertEquals(2_099, shownLength("a" + "\uD83D\uDE00".repeat(2_000), 100))
        assertEquals(2_100, shownLength("\uD83D\uDE00".repeat(2_000), 100))
    }
}
