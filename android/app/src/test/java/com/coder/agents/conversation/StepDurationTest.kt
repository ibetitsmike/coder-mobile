package com.coder.agents.conversation

import org.junit.Assert.assertEquals
import org.junit.Test

class StepDurationTest {
    @Test fun `live elapsed rounds seconds and pads the smaller field`() {
        for ((ms, expected) in listOf(-1L to "0s", 499L to "0s", 500L to "1s", 59_499L to "59s",
            59_500L to "1m 00s", 65_000L to "1m 05s", 3_599_500L to "1h 00m", 7_679_499L to "2h 07m",
            90_072_000L to "25h 01m")) {
            assertEquals("$ms", expected, liveElapsed(ms))
        }
    }

    @Test fun `completed duration keeps the two largest occupied units and carries after rounding`() {
        for ((ms, expected) in listOf(-1L to "0s", 499L to "0s", 500L to "1s", 59_500L to "1m",
            65_000L to "1m 5s", 3_599_499L to "59m 59s", 3_599_500L to "1h", 3_605_000L to "1h 5s",
            3_689_500L to "1h 1m", 3_690_000L to "1h 2m", 7_199_999L to "2h", 90_072_000L to "25h 1m")) {
            assertEquals("$ms", expected, workedDuration(ms))
        }
    }
}
