package com.coder.agents.auth

import org.junit.Assert.assertEquals
import org.junit.Test

class StartGuardTest {
    @Test fun `two crashes in a row reach the holding threshold`() {
        assertEquals(1, failedStarts(0, 1_000, true, 2_000))
        assertEquals(2, failedStarts(1, 2_000, true, 3_000))
    }

    @Test fun `a crash after more than thirty seconds starts over`() {
        assertEquals(1, failedStarts(0, 1_000, true, 31_000))
        assertEquals(0, failedStarts(1, 1_000, true, 31_001))
    }

    @Test fun `a normal end between crashes clears the count`() {
        assertEquals(0, failedStarts(1, 1_000, false, 2_000))
    }

    @Test fun `no recorded opening does not count as a failed start`() {
        assertEquals(0, failedStarts(1, 0, true, 2_000))
    }

    @Test fun `an end before the opening does not count`() {
        assertEquals(0, failedStarts(1, 2_000, true, 1_000))
    }
}
