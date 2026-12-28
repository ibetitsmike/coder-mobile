package com.coder.agents.ui

import com.coder.agents.wire.Organization
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class AutomationCreateTest {
    private val default = Organization("default", "Default", true)
    private val other = Organization("other", "Other", false)

    @Test fun `plus and empty create button require create permission`() {
        assertFalse(automationCreateAllowed(null))
        assertFalse(automationCreateAllowed(emptyList()))
        assertTrue(automationCreateAllowed(listOf(default)))
    }

    @Test fun `create organization follows selection then default permission`() {
        val organizations = listOf(default, other)
        assertNull(automationCreateOrganization("other", organizations, emptyList()))
        assertEquals(other, automationCreateOrganization("other", organizations, listOf(other)))
        assertEquals(default, automationCreateOrganization(null, organizations, organizations))
        assertEquals(default, automationCreateOrganization("other", organizations, listOf(default)))
        assertEquals(other, automationCreateOrganization("missing", organizations, listOf(other)))
    }
}
