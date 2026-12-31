package com.coder.agents.ui

import com.coder.agents.conversation.UsageSeverity
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PageAccountTest {
    @Test fun `near limit covers empty normal warning and exceeded sections`() {
        assertFalse(nearLimit(emptyList()))
        assertFalse(nearLimit(listOf(section(UsageSeverity.Normal))))
        assertTrue(nearLimit(listOf(section(UsageSeverity.Warning))))
        assertTrue(nearLimit(listOf(section(UsageSeverity.Exceeded))))
    }

    private fun section(severity: UsageSeverity) = UsageSection(
        title = "Usage",
        icon = 0,
        percent = null,
        severity = severity,
        detail = "",
    )
}
