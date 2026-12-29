package com.coder.agents.auth

import org.junit.Assert.assertEquals
import org.junit.Test

class StartGuardTest {
    @Test fun `two crashes in a row reach the holding threshold`() {
        assertEquals(1, failedStarts(0, 1_000, listOf(2_000)))
        assertEquals(2, failedStarts(1, 2_000, listOf(3_000)))
    }

    @Test fun `a crash after more than thirty seconds starts over`() {
        assertEquals(1, failedStarts(0, 1_000, listOf(31_000)))
        assertEquals(0, failedStarts(1, 1_000, listOf(31_001)))
    }

    @Test fun `a crash followed by a normal end still counts`() {
        assertEquals(2, failedStarts(1, 1_000, listOf(2_000)))
    }

    @Test fun `a start without a crash after a failed one gives zero`() {
        assertEquals(0, failedStarts(1, 2_000, emptyList()))
    }

    @Test fun `several crash ends count as one failed start`() {
        assertEquals(1, failedStarts(0, 1_000, listOf(2_000, 2_500)))
    }

    @Test fun `no recorded opening does not count as a failed start`() {
        assertEquals(0, failedStarts(1, 0, listOf(2_000)))
    }

    @Test fun `an end before the opening does not count`() {
        assertEquals(0, failedStarts(1, 2_000, listOf(1_000)))
    }
}
