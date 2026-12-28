package com.coder.agents.ui

import com.coder.agents.automations.ActResult
import com.coder.agents.automations.Automation
import com.coder.agents.automations.AutomationEditor
import com.coder.agents.automations.AutomationFeed
import com.coder.agents.automations.AutomationForm
import com.coder.agents.automations.AutomationKind
import com.coder.agents.automations.Edited
import com.coder.agents.automations.AutomationRef
import com.coder.agents.automations.FormField
import com.coder.agents.automations.SaveResult
import kotlinx.coroutines.CoroutineScope
import okhttp3.HttpUrl.Companion.toHttpUrl
import kotlin.coroutines.EmptyCoroutineContext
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

    private fun editor(ref: AutomationRef? = AutomationRef("org", "auto")): AutomationEditor {
        val current = automation.copy(
            id = ref?.id ?: automation.id,
            organizationId = ref?.organization ?: automation.organizationId,
        )
        return AutomationEditor(
            feed = AutomationFeed("https://coder.example.com".toHttpUrl(), { "" }, { emptyList() }),
            send = { "" },
            scope = CoroutineScope(EmptyCoroutineContext),
            start = if (ref == null) AutomationForm.new(current.organizationId, "UTC") else AutomationForm.of(current),
            edited = ref?.let { Edited(it, current.kind, current.enabled, current.ownerId) },
        )
    }

    @Test fun `create opens its page while edit returns to its origin`() {
        val created = automationSaveNavigation(creating = true, openedFromPage = false, saved = saved())
        assertTrue(created.openPage)
        assertEquals(AutomationRef("org", "auto"), created.ref)
        assertNull(created.report)
        assertFalse(automationSaveNavigation(creating = false, openedFromPage = false, saved = saved()).openPage)
        assertTrue(automationSaveNavigation(creating = false, openedFromPage = true, saved = saved()).openPage)
    }

    @Test fun `form visibility follows the linked page and edited reference`() {
        val ref = AutomationRef("org", "auto")
        val other = AutomationRef("org", "other")
        val matching = editor(ref)
        val different = editor(other)
        val creating = editor(null)

        assertFalse(automationFormVisible(null, null, null))
        assertTrue(automationFormVisible(matching, null, null))
        assertTrue(automationFormVisible(different, null, ref))
        assertTrue(automationFormVisible(creating, null, ref))
        assertTrue(automationFormVisible(matching, "chat", ref))
        assertFalse(automationFormVisible(different, "chat", ref))
        assertFalse(automationFormVisible(creating, "chat", ref))
        assertFalse(automationFormVisible(matching, "chat", null))
        assertFalse(automationFormVisible(matching, "chat", other))
    }

    @Test fun `a covered save keeps the page and reports missing settings`() {
        val missing = setOf(FormField.Name, FormField.Prompt)
        val navigation = automationSaveNavigation(
            creating = true,
            openedFromPage = true,
            saved = saved(missing, paused = true),
            formVisible = false,
        )
        assertTrue(navigation.keepPage)
        assertFalse(navigation.openPage)
        assertEquals(ActResult.SavedWithout(missing, paused = true), navigation.report)
    }

    @Test fun `an edit save from a linked page returns to that page`() {
        val navigation = automationSaveNavigation(
            creating = false, openedFromPage = true, saved = saved(), formVisible = true,
        )
        assertFalse(navigation.keepPage)
        assertTrue(navigation.openPage)
        assertEquals(AutomationRef("org", "auto"), navigation.ref)
    }

    @Test fun `partial save publishes the warning result`() {
        val missing = setOf(FormField.Name, FormField.Prompt)
        val navigation = automationSaveNavigation(
            creating = false, openedFromPage = false, saved = saved(missing, paused = true),
        )
        assertEquals(ActResult.SavedWithout(missing, paused = true), navigation.report)
    }
}
