package com.coder.agents.feedback

import org.junit.Assert.assertEquals
import org.junit.Test

class FeedbackTest {
    private val facts = FeedbackFacts(
        version = "1.2.3 (4)",
        commit = "abc1234",
        android = "16 (API 36)",
        device = "Example Phone",
    )

    @Test fun `body has exactly the trimmed text separator and fact lines`() {
        assertEquals(
            "Hello there.\n\n--\nVersion: 1.2.3 (4)\nCommit: abc1234\nAndroid: 16 (API 36)\nDevice: Example Phone",
            feedbackBody("  Hello there.  ", facts),
        )
    }

    @Test fun `an empty commit has no line and nothing else is added`() {
        assertEquals(
            "Hello there.\n\n--\nVersion: 1.2.3 (4)\nAndroid: 16 (API 36)\nDevice: Example Phone",
            feedbackBody("Hello there.", facts.copy(commit = "")),
        )
    }

    @Test fun `manufacturer is not repeated when the model starts with it`() {
        assertEquals("Google Pixel", deviceName("Google", "Google Pixel"))
        assertEquals("Google Pixel", deviceName("google", "Google Pixel"))
        assertEquals("Samsung Galaxy", deviceName("Samsung", "Galaxy"))
    }
}
