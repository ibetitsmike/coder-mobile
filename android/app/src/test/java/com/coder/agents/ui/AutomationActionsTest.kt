package com.coder.agents.ui

import com.coder.agents.R
import com.coder.agents.automations.Act
import com.coder.agents.automations.ActResult
import com.coder.agents.automations.Automation
import com.coder.agents.automations.AutomationAccess
import com.coder.agents.automations.AutomationKind
import com.coder.agents.automations.FormField
import com.coder.agents.automations.AutomationRun
import com.coder.agents.automations.RunBlock
import com.coder.agents.automations.actions
import java.time.Instant
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class AutomationActionsTest {
    private val viewer = "viewer"
    private val now = Instant.parse("2026-12-28T08:00:00Z")

    private fun automation(
        kind: AutomationKind = AutomationKind.Schedule,
        enabled: Boolean = true,
        ownerId: String = viewer,
    ) = Automation(
        id = "row",
        organizationId = "org",
        ownerId = ownerId,
        ownerName = "Owner",
        ownerAvatar = null,
        name = "Morning summary",
        prompt = "Summarize",
        kind = kind,
        enabled = enabled,
    )

    private fun assertText(expected: Int, actual: AutomationReportText, vararg args: Any) {
        assertEquals(expected, actual.resource)
        assertEquals(args.toList(), actual.args)
    }

    @Test fun `action rows match every permission fixture case`() {
        val contract = JSONObject(requireNotNull(javaClass.getResourceAsStream("/contracts/automations.json"))
            .bufferedReader().use { it.readText() })
        val cases = contract.getJSONArray("actions")
        for (index in 0 until cases.length()) {
            val case = cases.getJSONObject(index)
            val kind = when (case.getString("kind")) {
                "schedule" -> AutomationKind.Schedule
                "mcp_event" -> AutomationKind.Event
                else -> AutomationKind.Unknown
            }
            val row = automation(
                kind = kind,
                enabled = case.getBoolean("enabled"),
                ownerId = if (case.getBoolean("mine")) viewer else "somebody-else",
            )
            val allowed = case.optJSONObject("allowed")
            val access = allowed?.let {
                AutomationAccess(it.getBoolean("run"), it.getBoolean("update"), it.getBoolean("delete"))
            }
            val rows = automationActionRows(row, access, viewer, online = true, running = false, accessFailed = false)
            assertEquals("row count at $index", 3, rows.size)
            val expectedRun = when (case.opt("run") as? String) {
                null -> if (access == null) R.string.automations_permissions_checking else null
                "not_owner" -> R.string.automations_run_not_owner
                "event" -> R.string.automations_run_event
                "paused" -> R.string.automations_run_paused
                "unknown" -> R.string.automations_permissions_checking
                else -> error(case.getString("name"))
            }
            assertEquals("run reason at $index", expectedRun, rows[0].reason)
            assertEquals("run enabled at $index", expectedRun == null, rows[0].enabled)
            assertEquals("toggle at $index", case.getBoolean("toggle"), rows[1].enabled)
            assertEquals("delete at $index", case.getBoolean("delete"), rows[2].enabled)
            if (!case.getBoolean("toggle")) {
                assertEquals("toggle reason at $index", if (access == null) {
                    R.string.automations_permissions_checking
                } else R.string.automations_action_no_permission, rows[1].reason)
            }
            if (!case.getBoolean("delete")) {
                assertEquals("delete reason at $index", if (access == null) {
                    R.string.automations_permissions_checking
                } else R.string.automations_action_no_permission, rows[2].reason)
            }
        }
    }

    @Test fun `offline running and failed permission checks disable every row`() {
        val row = automation()
        val access = AutomationAccess(true, true, true)
        for (state in listOf(
            automationActionRows(row, access, viewer, online = false, running = false, accessFailed = false),
            automationActionRows(row, access, viewer, online = true, running = true, accessFailed = false),
        )) {
            assertTrue(state.all { !it.enabled })
        }
        assertTrue(automationActionRows(row, access, viewer, online = false, running = false, accessFailed = false)
            .all { it.reason == R.string.offline_action })
        assertTrue(automationActionRows(row, access, viewer, online = true, running = true, accessFailed = false)
            .all { it.reason == R.string.automations_action_running })
        val checking = automationActionRows(row, null, viewer, online = true, running = false, accessFailed = false)
        val failed = automationActionRows(row, null, viewer, online = true, running = false, accessFailed = true)
        assertTrue(checking.all { it.reason == R.string.automations_permissions_checking })
        assertTrue(failed.all { it.reason == R.string.automations_permissions_failed })
    }

    @Test fun `report text covers every result and action`() {
        val accepted = ActResult.Ran(AutomationRun(now, "accepted", chatId = "chat"))
        assertText(R.string.automations_report_run_accepted, automationReportText(accepted, "Morning"))
        val skipped = ActResult.Ran(AutomationRun(now, "skipped", reason = "chat_busy"))
        assertText(R.string.automations_report_run_skipped_reason,
            automationReportText(skipped, "Morning", reason = "The chat was busy"), "The chat was busy")
        val refused = ActResult.Ran(AutomationRun(now, "refused", reason = "model_unavailable"))
        assertText(R.string.automations_report_run_failed_reason,
            automationReportText(refused, "Morning", reason = "The model is not available"), "The model is not available")
        val other = ActResult.Ran(AutomationRun(now, "partly_done"))
        assertText(R.string.automations_report_run_other,
            automationReportText(other, "Morning", outcome = "partly done"), "partly done")
        val seen = ActResult.SeenRun(AutomationRun(now, "accepted", chatId = "chat"))
        assertText(R.string.automations_report_seen_run,
            automationReportText(seen, "Morning", outcome = "Accepted", time = "Dec 28, 09:00"),
            "Accepted", "Dec 28, 09:00")
        assertText(R.string.automations_report_seen_run_without_time,
            automationReportText(seen, "Morning", outcome = "Accepted"), "Accepted")
        assertText(R.string.automations_report_may_have_run, automationReportText(ActResult.MayHaveRun, "Morning"))

        for (act in Act.entries) {
            val notDone = ActResult.NotDone(act)
            val fallback = when (act) {
                Act.Run -> R.string.automations_report_not_done_run
                Act.Pause -> R.string.automations_report_not_done_pause
                Act.Resume -> R.string.automations_report_not_done_resume
                Act.Delete -> R.string.automations_report_not_done_delete
            }
            assertText(fallback, automationReportText(notDone, "Morning"), "Morning")
            val lost = ActResult.Lost(act)
            val lostResource = when (act) {
                Act.Run -> R.string.automations_report_unknown
                Act.Pause -> R.string.automations_report_lost_pause
                Act.Resume -> R.string.automations_report_lost_resume
                Act.Delete -> R.string.automations_report_lost_delete
            }
            val lostArgs = if (act == Act.Run) emptyList() else listOf("Morning")
            assertText(lostResource, automationReportText(lost, "Morning"), *lostArgs.toTypedArray())
            val did = ActResult.Did(act)
            val didResource = if (act == Act.Delete) {
                R.string.automations_report_did_delete
            } else {
                R.string.automations_report_unknown
            }
            val didArgs = if (act == Act.Delete) listOf("Morning") else emptyList()
            assertText(didResource, automationReportText(did, "Morning"), *didArgs.toTypedArray())
        }
        for (act in listOf(Act.Pause, Act.Resume, Act.Delete)) {
            val still = ActResult.StillAs(act)
            val resource = when (act) {
                Act.Pause -> R.string.automations_report_still_as_pause
                Act.Resume -> R.string.automations_report_still_as_resume
                Act.Delete -> R.string.automations_report_still_as_delete
                Act.Run -> error("Run does not use StillAs")
            }
            assertText(resource, automationReportText(still, "Morning"), "Morning")
        }
        assertText(R.string.automations_report_server_message,
            automationReportText(ActResult.NotDone(Act.Delete, "Conflict", "Changed"), "Morning"),
            "Conflict Changed")
        assertText(R.string.automations_report_gone, automationReportText(ActResult.Gone, "Morning"), "Morning")
        assertText(R.string.automations_unavailable, automationReportText(ActResult.Unavailable, "Morning"))
    }

    @Test fun `report name is pure and prefixes only texts without a name`() {
        val run = AutomationRun(now, "accepted")
        val cases = listOf(
            ActResult.Ran(run) to true,
            ActResult.SeenRun(run) to true,
            ActResult.MayHaveRun to true,
            ActResult.NotDone(Act.Delete, "Conflict") to true,
            ActResult.NotDone(Act.Delete) to false,
            ActResult.StillAs(Act.Pause) to false,
            ActResult.Lost(Act.Run) to false,
            ActResult.Lost(Act.Pause) to false,
            ActResult.Did(Act.Run) to false,
            ActResult.Did(Act.Delete) to false,
            ActResult.Gone to false,
            ActResult.Unavailable to true,
        )
        for ((result, prefixed) in cases) {
            assertEquals(if (prefixed) "Morning" else null,
                automationReportText(result, "Morning", showName = true).prefix)
            assertNull(automationReportText(result, "Morning").prefix)
        }
    }

    @Test fun `report tone and icon distinguish every outcome without color alone`() {
        val results = listOf(
            ActResult.Ran(AutomationRun(now, "accepted")),
            ActResult.Ran(AutomationRun(now, "skipped")),
            ActResult.Ran(AutomationRun(now, "refused")),
            ActResult.Ran(AutomationRun(now, "other")),
            ActResult.SeenRun(AutomationRun(now, "accepted")),
            ActResult.MayHaveRun,
            ActResult.NotDone(Act.Run),
            ActResult.Lost(Act.Pause),
            ActResult.Did(Act.Delete),
            ActResult.Gone,
            ActResult.Unavailable,
        )
        results.forEach { assertNotNull(automationReportIcon(it)) }
        assertEquals(AutomationReportTone.Secondary, automationReportTone(results[0]))
        assertEquals(AutomationReportTone.Warning, automationReportTone(results[1]))
        assertEquals(AutomationReportTone.Destructive, automationReportTone(results[2]))
        assertEquals(AutomationReportTone.Destructive, automationReportTone(results[6]))
        assertEquals(AutomationReportTone.Secondary, automationReportTone(results[8]))
        assertEquals(R.drawable.ic_check, automationReportIcon(results[0]))
        assertEquals(R.drawable.ic_minus, automationReportIcon(results[1]))
        assertEquals(R.drawable.ic_cross, automationReportIcon(results[2]))
    }

    @Test fun `run reason distinguishes an owner without permission from another owner`() {
        val access = AutomationAccess(false, true, true)
        val own = automation()
        val other = automation(ownerId = "somebody-else")
        assertEquals(RunBlock.NotOwner, actions(own, access, viewer).run)
        assertEquals(R.string.automations_action_no_permission,
            automationActionState(Act.Run, own, access, viewer, online = true, running = false,
                accessFailed = false).reason)
        assertEquals(R.string.automations_run_not_owner,
            automationActionState(Act.Run, other, access, viewer, online = true, running = false,
                accessFailed = false).reason)
    }

    @Test fun `unknown kinds pause when enabled and explain a grey resume`() {
        val access = AutomationAccess(true, true, true)
        val paused = automation(kind = AutomationKind.Unknown, enabled = false)
        val enabled = automation(kind = AutomationKind.Unknown, enabled = true)
        assertFalse(actions(paused, access, viewer).toggle)
        assertTrue(actions(enabled, access, viewer).toggle)
        val pausedResume = automationActionRows(paused, access, viewer, online = true, running = false,
            accessFailed = false)[1]
        assertEquals(Act.Resume, pausedResume.act)
        assertFalse(pausedResume.enabled)
        assertEquals(R.string.automations_resume_unknown_kind, pausedResume.reason)
        val enabledPause = automationActionRows(enabled, access, viewer, online = true, running = false,
            accessFailed = false)[1]
        assertEquals(Act.Pause, enabledPause.act)
        assertTrue(enabledPause.enabled)
        assertNull(enabledPause.reason)
    }

    @Test fun `still as reports use the warning tone and icon`() {
        val result = ActResult.StillAs(Act.Pause)
        assertEquals(AutomationReportTone.Warning, automationReportTone(result))
        assertEquals(R.drawable.ic_warning, automationReportIcon(result))
    }

    @Test fun `edit reasons cover every blocked state`() {
        val own = automation()
        val other = automation(ownerId = "somebody-else")
        val full = AutomationAccess(true, true, true)
        assertEquals(AutomationEditState(true, null),
            automationEditState(own, full, viewer, online = true, running = false, accessFailed = false))
        assertEquals(AutomationEditState(false, R.string.offline_action),
            automationEditState(own, full, viewer, online = false, running = false, accessFailed = false))
        assertEquals(AutomationEditState(false, R.string.automations_action_running),
            automationEditState(own, full, viewer, online = true, running = true, accessFailed = false))
        assertEquals(AutomationEditState(false, R.string.automations_action_saving),
            automationEditState(own, full, viewer, online = true, running = false, accessFailed = false,
                formSaving = true))
        assertEquals(AutomationEditState(false, R.string.automations_permissions_checking),
            automationEditState(own, null, viewer, online = true, running = false, accessFailed = false))
        assertEquals(AutomationEditState(false, R.string.automations_permissions_failed),
            automationEditState(own, null, viewer, online = true, running = false, accessFailed = true))
        assertEquals(AutomationEditState(false, R.string.automations_edit_not_owner),
            automationEditState(other, full, viewer, online = true, running = false, accessFailed = false))
        assertEquals(AutomationEditState(false, R.string.automations_action_no_permission),
            automationEditState(own, AutomationAccess(true, false, true), viewer,
                online = true, running = false, accessFailed = false))
        assertEquals(AutomationEditState(false, R.string.automations_resume_unknown_kind),
            automationEditState(automation(kind = AutomationKind.Unknown), full, viewer,
                online = true, running = false, accessFailed = false))
    }

    @Test fun `edit decision covers an open unchanged changed and saving form`() {
        assertEquals(AutomationEditDecision.Open, automationEditDecision(false, false, false))
        assertEquals(AutomationEditDecision.Open, automationEditDecision(true, false, false))
        assertEquals(AutomationEditDecision.Discard, automationEditDecision(true, true, false))
        assertEquals(AutomationEditDecision.Saving, automationEditDecision(true, false, true))
        assertEquals(AutomationEditDecision.Saving, automationEditDecision(true, true, true))
    }

    @Test fun `saved without reports missing fields and a paused automation`() {
        val missing = ActResult.SavedWithout(setOf(FormField.Prompt, FormField.Name), paused = false)
        val labels = mapOf(FormField.Name to "Name", FormField.Prompt to "Prompt")
        assertText(R.string.automations_report_not_saved,
            automationReportText(missing, "Morning", fieldLabels = labels),
            "Name, Prompt")
        assertEquals(AutomationReportTone.Warning, automationReportTone(missing))
        assertEquals(R.drawable.ic_warning, automationReportIcon(missing))

        val paused = ActResult.SavedWithout(emptySet(), paused = true)
        assertText(R.string.automations_report_paused_now, automationReportText(paused, "Morning"),
            "Morning")

        val both = ActResult.SavedWithout(setOf(FormField.Name), paused = true)
        val bothText = automationReportText(both, "Morning", fieldLabels = labels)
        assertText(R.string.automations_report_not_saved, bothText, "Name")
        assertEquals("Morning", bothText.secondary?.args?.single())
    }

    @Test fun `saved without uses the form label for every field`() {
        val resources = mapOf(
            FormField.Name to R.string.automations_form_name,
            FormField.Prompt to R.string.automations_form_prompt,
            FormField.Organization to R.string.automations_form_organization,
            FormField.Schedule to R.string.automations_form_schedule,
            FormField.Zone to R.string.schedule_zone,
            FormField.Model to R.string.automations_model,
            FormField.Project to R.string.automations_project,
            FormField.Chat to R.string.automations_form_existing_chat,
        )
        assertEquals(FormField.entries.toSet(), resources.keys)
        resources.forEach { (field, resource) -> assertEquals(resource, automationFormFieldLabel(field)) }
        val labels = mapOf(
            FormField.Name to "Name",
            FormField.Prompt to "Prompt",
            FormField.Organization to "Organization",
            FormField.Schedule to "Schedule",
            FormField.Zone to "Timezone",
            FormField.Model to "Model",
            FormField.Project to "Project",
            FormField.Chat to "Existing chat",
        )
        val result = ActResult.SavedWithout(labels.keys, paused = false)
        val text = automationReportText(result, "Morning", fieldLabels = labels)
        assertText(R.string.automations_report_not_saved, text,
            "Name, Prompt, Organization, Schedule, Timezone, Model, Project, Existing chat")
    }
}
