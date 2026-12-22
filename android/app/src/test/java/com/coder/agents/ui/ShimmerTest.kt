package com.coder.agents.ui

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class ShimmerTest {
    @Test fun `the band starts and ends outside the label and crosses its middle`() {
        assertTrue(shimmerOffset(0) + 0.6f < 0.1f)
        assertEquals(0.5f, shimmerOffset(1_000) + 0.3f, 0.001f)
        assertTrue(shimmerOffset(1_999) > 0.9f)
        assertEquals(shimmerOffset(500), shimmerOffset(20_500), 0f)
    }
}
