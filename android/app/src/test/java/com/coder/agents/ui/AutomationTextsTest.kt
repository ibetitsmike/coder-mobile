package com.coder.agents.ui

import com.coder.agents.R
import com.coder.agents.automations.Automation
import com.coder.agents.automations.AutomationKind
import com.coder.agents.automations.decodeAutomations
import java.io.File
import java.time.Instant
import java.util.Locale
import org.json.JSONArray
import org.json.JSONObject
import org.w3c.dom.Element
import org.junit.Assert.*
import org.junit.Test
import javax.xml.parsers.DocumentBuilderFactory

class AutomationTextsTest {
    private val contract = JSONObject(requireNotNull(javaClass.getResourceAsStream("/contracts/automations.json"))
        .bufferedReader().use { it.readText() })
    private val strings = run {
        val found = DocumentBuilderFactory.newInstance().newDocumentBuilder()
            .parse(File("src/main/res/values/automations.xml")).getElementsByTagName("string")
        List(found.length) { (found.item(it) as Element).let { row ->
            row.getAttribute("name") to row.textContent
        } }
    }.toMap()
    private val now = Instant.parse(contract.getString("now"))
    private val pattern: (String) -> String = { skeleton ->
        when (skeleton) {
            "MMMd" -> "MMM d"
            "yMMMd" -> "y MMM d"
            "EEEEMMMd" -> "EEEE, MMM d"
            "yEEEEMMMd" -> "y EEEE, MMM d"
            "hm" -> "h:mm a"
            "Hm" -> "HH:mm"
            else -> error(skeleton)
        }
    }

    private fun automation(response: JSONObject) =
        decodeAutomations(JSONArray().put(response).toString()).single()

    private fun zone(automation: Automation): String =
        if (automation.kind == AutomationKind.Event) contract.getString("device_timezone")
        else automation.zone ?: contract.getString("device_timezone")

    @Test fun `fixture dates use the schedule zone and twelve hour clock`() {
        val cases = contract.getJSONArray("list")
        for (index in 0 until cases.length()) {
            val case = cases.getJSONObject(index)
            val expected = case.optJSONObject("expected") ?: continue
            val automation = automation(case.getJSONObject("response"))
            val at = automation.lastRun?.at
            if (at != null) {
                assertEquals("last run at $index", expected.getString("last_run_at"),
                    automationDateLabel(at, now, zone(automation), Locale.US, false, pattern))
            }
            val next = automation.nextRun
            if (next != null) {
                val detail = expected.getString("detail")
                val label = detail.removePrefix("Next run ").removePrefix("First run ")
                assertEquals("next run at $index", label,
                    automationDateLabel(next, now, zone(automation), Locale.US, false, pattern))
            }
        }
        val at = Instant.parse("2026-12-27T08:00:00Z")
        assertEquals("Dec 27, 09:00", automationDateLabel(at, now, "Europe/Berlin", Locale.US, true, pattern))
        assertEquals("2027 Jan 1, 08:00", automationDateLabel(
            Instant.parse("2027-01-01T08:00:00Z"), now, "UTC", Locale.US, true, pattern))
        assertNull(automationDateLabel(at, now, "Not/A_Zone", Locale.US, false, pattern))
    }

    @Test fun `reason resources cover every fixture reason and unknown reasons fall back`() {
        val reasons = contract.getJSONObject("reasons")
        for (key in reasons.keys()) assertNotNull(key, automationReasonResource(key))
        assertNull(automationReasonResource("brand_new_reason"))
        assertEquals("brand new reason", automationReasonFallback("brand_new_reason"))
    }

    @Test fun `fixture outcomes and icons match`() {
        val cases = contract.getJSONArray("list")
        for (index in 0 until cases.length()) {
            val case = cases.getJSONObject(index)
            val expected = case.optJSONObject("expected") ?: continue
            val automation = automation(case.getJSONObject("response"))
            val run = automation.lastRun
            val actual = automationOutcomeLabel(run, "Accepted", "Skipped", "Failed", "No runs yet")
            assertEquals("outcome at $index", expected.getString("last_run"), actual)
            val icon = when (expected.getString("last_run")) {
                "Accepted" -> R.drawable.ic_check
                "Failed" -> R.drawable.ic_cross
                "Skipped" -> R.drawable.ic_minus
                else -> null
            }
            assertEquals("icon at $index", icon, automationRunIcon(run?.runOutcome))
        }
    }

    @Test fun `next run labels include the weekday in the schedule zone`() {
        val at = Instant.parse("2026-12-28T08:00:00Z")
        assertEquals("Monday, Dec 28, 09:00", automationDateLabel(
            at, now, "Europe/Berlin", Locale.US, true, pattern, weekday = true))
    }

    @Test fun `action review strings have the requested wording`() {
        assertEquals("The prompt is sent at once.", strings.getValue("automations_run_unknown_target"))
        assertEquals("This version of the app does not know this kind of automation.",
            strings.getValue("automations_resume_unknown_kind"))
        assertEquals("You do not have permission", strings.getValue("automations_action_no_permission"))
        assertEquals("Another automation is being saved", strings.getValue("automations_action_saving"))
        assertEquals("Morning does not exist any more.",
            strings.getValue("automations_report_gone").format("Morning"))
        assertEquals("The connection was lost. Morning is not paused.",
            strings.getValue("automations_report_still_as_pause").format("Morning"))
        assertEquals("The connection was lost. Morning is still paused.",
            strings.getValue("automations_report_still_as_resume").format("Morning"))
        assertEquals("The connection was lost. Morning still exists.",
            strings.getValue("automations_report_still_as_delete").format("Morning"))
        assertEquals("Not saved: Name, Prompt.",
            strings.getValue("automations_report_not_saved").format("Name, Prompt"))
        assertEquals("This server can't change automations yet. You can delete this one and create it again.",
            strings.getValue("automations_form_cannot_edit").replace("\\'", "'"))
        assertEquals("Morning is paused now.",
            strings.getValue("automations_report_paused_now").format("Morning"))
    }
}
