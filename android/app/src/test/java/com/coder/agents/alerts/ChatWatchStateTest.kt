package com.coder.agents.alerts

import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ChatWatchStateTest {
    private val firstEnd = Instant.ofEpochSecond(10)
    private val lastEnd = Instant.ofEpochSecond(20)

    @Test fun `two windows stay live until the last one closes`() {
        val state = ChatWatchState()
        assertTrue(state.start())
        assertFalse(state.start())
        assertNull(state.end(firstEnd))
        assertTrue(state.watching)
        assertFalse(state.stale)
        assertEquals(lastEnd, state.end(lastEnd))
        assertFalse(state.watching)
        assertFalse(state.stale)
        assertTrue(state.expire())
        assertTrue(state.stale)
    }

    @Test fun `a restart during the delay cancels the stale transition`() {
        val state = ChatWatchState()
        assertTrue(state.start())
        assertEquals(firstEnd, state.end(firstEnd))
        assertTrue(state.start())
        assertFalse(state.expire())
        assertFalse(state.stale)
        assertEquals(lastEnd, state.end(lastEnd))
        assertTrue(state.expire())
    }

    @Test fun `a restart after stale makes the state live again`() {
        val state = ChatWatchState()
        assertTrue(state.start())
        assertEquals(firstEnd, state.end(firstEnd))
        assertTrue(state.expire())
        assertTrue(state.stale)
        assertTrue(state.start())
        assertFalse(state.stale)
        assertFalse(state.expire())
        assertTrue(state.watching)
    }

    @Test fun `no watch and an unmatched end never become stale`() {
        val state = ChatWatchState()
        assertFalse(state.expire())
        assertNull(state.end(firstEnd))
        assertFalse(state.stale)
    }
}
