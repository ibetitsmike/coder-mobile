package com.coder.agents.ui

import org.junit.Assert.*
import org.junit.Test

class SwipeLimitsTest {
    private val limits = SwipeLimits(row = 400f, leading = 80f, trailing = 160f, leadingFull = true, trailingFull = true)

    @Test fun `only a side with a full swipe slides past its buttons`() {
        assertEquals(-400f, limits.clamp(-500f))
        assertEquals(-160f, limits.copy(trailingFull = false).clamp(-500f))
        assertEquals(0f, SwipeLimits(400f, 0f, 160f, false, true).clamp(20f))
    }

    @Test fun `a release opens or closes the buttons`() {
        assertEquals(0f, limits.rest(-70f, 0f, 100f))
        assertEquals(-160f, limits.rest(-90f, 0f, 100f))
        assertEquals(80f, limits.rest(50f, 0f, 100f))
        assertEquals(-160f, limits.rest(-10f, -200f, 100f))
        assertEquals(0f, limits.rest(-150f, 200f, 100f))
    }

    @Test fun `a full swipe needs most of the row and more than the buttons`() {
        assertFalse(limits.full(-200f))
        assertTrue(limits.full(-250f))
        assertTrue(limits.full(250f))
        assertFalse(limits.copy(trailingFull = false).full(-250f))
        assertFalse(limits.copy(row = 200f).full(-190f))
        assertFalse(limits.full(0f))
    }
}
