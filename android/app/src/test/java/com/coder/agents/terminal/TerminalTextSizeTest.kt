package com.coder.agents.terminal

import com.coder.agents.news.FakeSharedPreferences
import org.junit.Assert.assertEquals
import org.junit.Test

class TerminalTextSizeTest {
    @Test fun `the size follows the system until a pinch chooses one for every terminal`() {
        val prefs = FakeSharedPreferences()
        val size = TerminalTextSize(prefs)
        assertEquals(listOf(13f, 19.5f, 22f), listOf(1f, 1.5f, 2f).map(size::dp))
        // Two fingers that do not move choose nothing.
        size.choose(13.2f, 1f)
        assertEquals(22f, size.dp(2f))
        size.choose(15.4f, 1f)
        assertEquals(listOf(15f, 15f), listOf(1f, 2f).map(size::dp))
        assertEquals(15f, TerminalTextSize(prefs).dp(1f))
        size.choose(3f, 1f)
        assertEquals(8f, size.dp(1f))
        size.choose(99f, 1f)
        assertEquals(32f, size.dp(1f))
    }
}
