package com.coder.agents.ui

import com.coder.agents.R
import com.coder.agents.automations.*
import java.time.DayOfWeek
import java.time.LocalTime
import org.junit.Assert.*
import org.junit.Test

class AutomationFormScreenTest {
    private fun automation() = Automation(
        id = "row",
        organizationId = "org",
        ownerId = "owner",
        ownerName = null,
        ownerAvatar = null,
        name = "Name",
        prompt = "Prompt",
        kind = AutomationKind.Schedule,
    )

    @Test fun `every form problem has its text`() {
        val expected = mapOf(
            FormProblem.NameMissing to R.string.automations_form_name_required,
            FormProblem.NameLong to R.string.automations_form_name_too_long,
            FormProblem.PromptMissing to R.string.automations_form_prompt_required,
            FormProblem.PromptLong to R.string.automations_form_prompt_too_long,
            FormProblem.ZeroCharacter to R.string.automations_form_zero_character,
            FormProblem.DaysMissing to R.string.automations_form_days_required,
            FormProblem.FiveFields to R.string.automations_form_five_fields,
            FormProblem.ZoneMissing to R.string.automations_form_zone_required,
            FormProblem.ModelMissing to R.string.automations_form_model_required,
            FormProblem.ChatMissing to R.string.automations_form_chat_required,
            FormProblem.OrganizationMissing to R.string.automations_form_organization_required,
        )
        assertEquals(FormProblem.entries.toSet(), expected.keys)
        for ((problem, resource) in expected) {
            assertEquals(problem.name, resource, automationFormProblemText(problem))
        }
    }

    @Test fun `every save result has the form report text`() {
        assertNull(automationFormResultText(null, creating = true, name = "Name"))
        assertNull(automationFormResultText(SaveResult.Saved(automation()), creating = false, name = "Name"))
        assertEquals(R.string.automations_form_create_failed,
            automationFormResultText(SaveResult.NotSaved(), creating = true, name = "Name")?.resource)
        assertEquals(R.string.automations_form_save_failed,
            automationFormResultText(SaveResult.NotSaved(), creating = false, name = "Name")?.resource)
        val server = automationFormResultText(SaveResult.NotSaved("Bad", "Detail"), creating = false, name = "Name")
        assertEquals(R.string.automations_report_server_message, server?.resource)
        assertEquals(listOf("Bad Detail"), server?.args)
        assertEquals(R.string.automations_form_not_yet,
            automationFormResultText(SaveResult.NotYet, creating = false, name = "Name")?.resource)
        assertEquals(R.string.automations_form_may_exist,
            automationFormResultText(SaveResult.MayExist, creating = true, name = "Name")?.resource)
        assertEquals(R.string.automations_form_lost,
            automationFormResultText(SaveResult.Lost, creating = false, name = "Name")?.resource)
        val gone = automationFormResultText(SaveResult.Gone, creating = false, name = "Old name")
        assertEquals(R.string.automations_report_gone, gone?.resource)
        assertEquals(listOf("Old name"), gone?.args)
        assertEquals(R.string.automations_unavailable,
            automationFormResultText(SaveResult.Unavailable, creating = false, name = "Name")?.resource)
        assertEquals(R.string.automations_form_cannot_edit,
            automationFormResultText(SaveResult.CannotEdit, creating = false, name = "Name")?.resource)
    }

    @Test fun `first problem follows the page order and event fields`() {
        val all = mapOf(
            FormField.Name to FormProblem.NameMissing,
            FormField.Prompt to FormProblem.PromptMissing,
            FormField.Organization to FormProblem.OrganizationMissing,
            FormField.Schedule to FormProblem.DaysMissing,
        )
        assertEquals(FormField.Name, firstAutomationFormProblem(all))
        assertEquals(FormField.Prompt, firstAutomationFormProblem(all - FormField.Name))
        assertEquals(FormField.Organization, firstAutomationFormProblem(all - FormField.Name - FormField.Prompt))
        assertEquals(FormField.Name, firstAutomationFormProblem(all, AutomationKind.Event))
        assertEquals(FormField.Prompt, firstAutomationFormProblem(all - FormField.Name, AutomationKind.Event))
        assertNull(firstAutomationFormProblem(emptyMap()))
    }

    @Test fun `schedule switches fill custom text and restore structured days`() {
        val days = ScheduleEntry(false, setOf(DayOfWeek.MONDAY, DayOfWeek.FRIDAY), LocalTime.of(9, 5), "")
        val custom = automationScheduleCustom(days)
        assertTrue(custom.custom)
        assertEquals(days.cron, custom.text)
        assertEquals(days.days, custom.days)
        assertEquals(days.time, custom.time)
        assertEquals(days, automationScheduleDays(custom))

        val other = ScheduleEntry(true, setOf(DayOfWeek.TUESDAY), LocalTime.of(8, 30), "*/10 * * * *")
        val restored = automationScheduleDays(other)
        assertFalse(restored.custom)
        assertEquals(other.days, restored.days)
        assertEquals(other.time, restored.time)
        assertEquals("", restored.text)
    }

    @Test fun `missing saved model project and chat labels do not invent names`() {
        val missingModel = automationFormChoiceText("old-model", null, emptyMap(), R.string.automations_form_choose_model)
        assertEquals(R.string.automations_not_available, missingModel.resource)
        val missingProject = automationFormChoiceText("old-project", null, emptyMap(), R.string.automations_none)
        assertEquals(R.string.automations_not_available, missingProject.resource)
        val missingChat = automationFormChoiceText("old-chat", "Saved chat", emptyMap(), R.string.automations_form_choose_chat)
        assertEquals(R.string.automations_form_choice_name, missingChat.resource)
        assertEquals(listOf("Saved chat"), missingChat.args)
        val unnamedChat = automationFormChoiceText("old-chat", null, emptyMap(), R.string.automations_form_choose_chat)
        assertEquals(R.string.automations_not_available, unnamedChat.resource)
        val empty = automationFormChoiceText(null, "Ignored", emptyMap(), R.string.automations_form_choose_model)
        assertEquals(R.string.automations_form_choose_model, empty.resource)
        val loaded = automationFormChoiceText("model", null, mapOf("model" to "Model label"), R.string.automations_form_choose_model)
        assertEquals(listOf("Model label"), loaded.args)
    }

    @Test fun `loading choice does not invent a value`() {
        val text = automationFormChoiceTextForState(
            "model", null, emptyMap(), R.string.automations_form_choose_model, loaded = false,
        )
        assertNull(text)
    }

    @Test fun `failed choice has no value`() {
        val text = automationFormChoiceTextForState(
            "model", null, emptyMap(), R.string.automations_form_choose_model,
            loaded = false, failed = true,
        )
        assertNull(text)
        val empty = automationFormChoiceTextForState(
            null, null, emptyMap(), R.string.automations_form_choose_model,
            loaded = false, failed = true,
        )
        assertNull(empty)
    }

    @Test fun `loaded choice uses its loaded name`() {
        val text = automationFormChoiceTextForState(
            "model", null, mapOf("model" to "Model label"),
            R.string.automations_form_choose_model, loaded = true,
        )
        assertEquals(R.string.automations_form_choice_name, text?.resource)
        assertEquals(listOf("Model label"), text?.args)
    }

    @Test fun `loaded choice without the id is not available`() {
        val text = automationFormChoiceTextForState(
            "old-model", null, emptyMap(), R.string.automations_form_choose_model, loaded = true,
        )
        assertEquals(R.string.automations_not_available, text?.resource)
    }

    @Test fun `saved and blank chat titles remain available`() {
        val saved = automationFormChoiceTextForState(
            "chat", "Saved chat", emptyMap(), R.string.automations_form_choose_chat, loaded = false,
        )
        assertEquals(R.string.automations_form_choice_name, saved?.resource)
        assertEquals(listOf("Saved chat"), saved?.args)
        val blank = automationFormChoiceTextForState(
            "chat", null, mapOf("chat" to ""), R.string.automations_form_choose_chat,
            loaded = true, untitled = R.string.automations_form_untitled_chat,
        )
        assertEquals(R.string.automations_form_untitled_chat, blank?.resource)
    }

    @Test fun `form report icons distinguish uncertain saves`() {
        assertEquals(R.drawable.ic_warning, automationFormReportIcon(SaveResult.NotYet))
        assertEquals(R.drawable.ic_warning, automationFormReportIcon(SaveResult.MayExist))
        assertEquals(R.drawable.ic_warning, automationFormReportIcon(SaveResult.Lost))
        assertEquals(R.drawable.ic_cross, automationFormReportIcon(SaveResult.NotSaved()))
        assertEquals(R.drawable.ic_cross, automationFormReportIcon(SaveResult.CannotEdit))
        assertEquals(R.drawable.ic_cross, automationFormReportIcon(SaveResult.Gone))
        assertEquals(R.drawable.ic_cross, automationFormReportIcon(SaveResult.Unavailable))
        assertEquals(R.drawable.ic_cross, automationFormReportIcon(SaveResult.Saved(automation())))
    }


    @Test fun `create confirmation needs uncertainty and valid fields`() {
        assertFalse(automationCreateConfirmation(false, emptyMap()))
        assertTrue(automationCreateConfirmation(true, emptyMap()))
        assertFalse(automationCreateConfirmation(
            true, mapOf(FormField.Name to FormProblem.NameMissing),
        ))
    }


}
