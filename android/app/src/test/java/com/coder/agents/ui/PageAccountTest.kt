package com.coder.agents.ui

import com.coder.agents.conversation.UsageSeverity
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PageAccountTest {
    @Test fun `near limit covers empty normal warning and exceeded usage`() {
        assertFalse(nearLimit(emptyList()))
        assertFalse(nearLimit(listOf(UsageSeverity.Normal)))
        assertTrue(nearLimit(listOf(UsageSeverity.Warning)))
        assertTrue(nearLimit(listOf(UsageSeverity.Exceeded)))
    }
}
