package com.coder.agents.ui

import com.coder.agents.automations.ActResult
import com.coder.agents.automations.Automation
import com.coder.agents.automations.AutomationKind
import com.coder.agents.automations.AutomationRef
import com.coder.agents.automations.FormField
import com.coder.agents.automations.SaveResult
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class AutomationSaveNavigationTest {
    private val automation = Automation(
        id = "auto",
        organizationId = "org",
        ownerId = "owner",
        ownerName = null,
        ownerAvatar = null,
        name = "Morning",
        prompt = "Summarize",
        kind = AutomationKind.Schedule,
    )

    private fun saved(
        missing: Set<FormField> = emptySet(),
        paused: Boolean = false,
    ) = SaveResult.Saved(automation, missing, paused)

    @Test fun `create opens its page while edit returns to its origin`() {
        val created = automationSaveNavigation(creating = true, openedFromPage = false, saved = saved())
        assertTrue(created.openPage)
        assertEquals(AutomationRef("org", "auto"), created.ref)
        assertNull(created.report)
        assertFalse(automationSaveNavigation(creating = false, openedFromPage = false, saved = saved()).openPage)
        assertTrue(automationSaveNavigation(creating = false, openedFromPage = true, saved = saved()).openPage)
    }

    @Test fun `partial save publishes the warning result`() {
        val missing = setOf(FormField.Name, FormField.Prompt)
        val navigation = automationSaveNavigation(
            creating = false, openedFromPage = false, saved = saved(missing, paused = true),
        )
        assertEquals(ActResult.SavedWithout(missing, paused = true), navigation.report)
    }
}
