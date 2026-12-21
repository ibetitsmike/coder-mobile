package com.coder.agents.ui

import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class RetryTickTest {
    @Test fun `round up both the visible seconds and time to the next change`() {
        val now = Instant.EPOCH
        assertEquals(RetryTick(3, 1_000), retryTick(now, now.plusSeconds(3)))
        assertEquals(RetryTick(3, 2), retryTick(now, now.plusSeconds(2).plusNanos(1_000_001)))
        assertEquals(RetryTick(1, 1), retryTick(now, now.plusNanos(1)))
        assertNull(retryTick(now, now))
        assertNull(retryTick(now, now.minusNanos(1)))
    }
}
