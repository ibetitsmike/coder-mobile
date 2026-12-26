package com.coder.agents.workspaces

import java.io.IOException
import java.time.DayOfWeek
import java.time.Instant
import java.time.LocalTime
import kotlinx.coroutines.runBlocking
import okhttp3.HttpUrl.Companion.toHttpUrl
import okio.Buffer
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ScheduleFormTest {
    private val contract = JSONObject(javaClass.getResourceAsStream("/contracts/workspace-schedule.json")!!.reader().readText())
    private fun cases(key: String) = contract.getJSONArray(key).let { rows -> List(rows.length()) { rows.getJSONObject(it) } }
    private fun JSONArray.days() = List(length()) { DayOfWeek.valueOf(getString(it).uppercase()) }.toSet()

    private val stopAt = Instant.parse("2026-12-26T20:00:00Z")
    private val limit = Instant.parse("2026-12-27T20:00:00Z")
    private var row = Workspace("w", "dev", "u", "user", "t", "Linux",
        WorkspaceBuild("b", BuildStatus.Running, "start", "v", BuildStatus.Succeeded, deadline = stopAt, maxDeadline = limit),
        autostartSchedule = "CRON_TZ=UTC 30 9 * * 1-5", ttl = 5_400_000)
    private var template = """{"allow_user_autostart":true,"allow_user_autostop":true,"default_ttl_ms":28800000,"activity_bump_ms":3600000,
        "autostart_requirement":{"days_of_week":["monday","friday","saturday"]}}"""
    private val puts = mutableListOf<String>()
    private var failing: String? = null
    private val builds = WorkspaceBuilds("https://coder.example.com".toHttpUrl()) { request ->
        val path = request.url.encodedPath
        if (path == "/api/v2/templates/t") template else {
            assertEquals("PUT", request.method)
            if (path.substringAfterLast('/') == failing) throw IOException()
            puts += path.removePrefix("/api/v2/workspaces/w/") + " " + Buffer().also { request.body!!.writeTo(it) }.readUtf8()
            ""
        }
    }

    private fun model() = ScheduleModel(builds, row, "Europe/Berlin").also { runBlocking { it.load() } }
    private fun ScheduleModel.save() = runBlocking { save { row = it(row) } }

    @Test
    fun autostartFollowsTheContract() {
        for (case in cases("autostart")) {
            val name = case.getString("name")
            val form = parseAutostart(case.opt("schedule") as? String)
            val expected = case.optJSONObject("form")
            assertEquals(name, expected != null, form.on)
            if (expected != null) {
                assertEquals(name, expected.getJSONArray("days").days(), form.days)
                assertEquals(name, (expected.opt("time") as? String)?.let(LocalTime::parse), form.time)
                assertEquals(name, expected.getString("timezone"), form.zone)
            }
            if (case.isNull("request")) assertEquals(name, ScheduleProblem.Time, form.problem)
            else assertEquals(name, case.getString("request"), form.schedule)
        }
    }

    @Test
    fun autostopFollowsTheContract() {
        for (case in cases("autostop")) {
            val form = AutostopForm.of((case.opt("ttl_ms") as? Number)?.toLong())
            assertEquals(case.getString("name"), !case.isNull("hours"), form.on)
            assertEquals(case.optString("hours").takeIf { form.on }.orEmpty(), form.hours)
            assertEquals((case.opt("request") as? Number)?.toLong(), form.ttl)
        }
        for (case in cases("hours")) assertEquals(case.getString("typed"), when (case.opt("problem")) {
            "hours" -> ScheduleProblem.Hours
            "too_many_hours" -> ScheduleProblem.TooManyHours
            else -> null
        }, AutostopForm(true, case.getString("typed")).problem)
        assertEquals("a comma works too", 5_400_000L, AutostopForm(true, "1,5").ttl)
        assertEquals(ScheduleProblem.TooManyHours, AutostopForm(true, "1e99").problem)
    }

    @Test
    fun savesOnlyWhatChanged() {
        val model = model()
        assertFalse(model.canSave)
        model.autostart = model.autostart.copy(time = LocalTime.of(7, 5))
        model.save()
        assertEquals(listOf("""autostart {"schedule":"CRON_TZ=UTC 05 07 * * 1-5"}"""), puts)
        assertEquals("CRON_TZ=UTC 05 07 * * 1-5", row.autostartSchedule)
        assertFalse(model.saved!!.needsRestart)
        assertFalse(model.canSave)
    }

    @Test
    fun newHoursNeedARestart() {
        val model = model()
        model.autostop = AutostopForm(true, "2")
        model.save()
        assertEquals(listOf("""ttl {"ttl_ms":7200000}"""), puts)
        assertTrue(model.saved!!.needsRestart)
        assertEquals(stopAt, row.build.deadline)
    }

    @Test
    fun turningOffClearsBoth() {
        val model = model()
        model.setAutostart(false)
        model.setAutostop(false)
        model.save()
        assertEquals(listOf("""autostart {"schedule":""}""", """ttl {"ttl_ms":null}"""), puts)
        assertFalse(model.saved!!.needsRestart)
        assertNull(row.autostartSchedule)
        assertNull(row.ttl)
        assertEquals(limit, row.build.deadline)
    }

    @Test
    fun aRetrySendsOnlyTheFailedPart() {
        val model = model()
        model.setAutostart(false)
        model.autostop = AutostopForm(true, "2")
        failing = "ttl"
        model.save()
        assertNull(model.saved)
        assertTrue(model.saveError is IOException)
        failing = null
        model.save()
        assertEquals(listOf("""autostart {"schedule":""}""", """ttl {"ttl_ms":7200000}"""), puts)
        assertNull(model.saveError)
    }

    @Test
    fun switchingOnFillsTheDefaults() {
        row = row.copy(autostartSchedule = null, ttl = null)
        val model = model()
        model.setAutostart(true)
        model.setAutostop(true)
        // The template blocks Tuesday to Thursday.
        assertEquals(AutostartForm(true, setOf(DayOfWeek.MONDAY, DayOfWeek.FRIDAY), LocalTime.of(9, 30), "Europe/Berlin"), model.autostart)
        assertEquals(AutostopForm(true, "8"), model.autostop)
    }

    @Test
    fun anUntouchedPartNeverBlocksSaving() {
        row = row.copy(autostartSchedule = "CRON_TZ=UTC 0 9,17 * * 1")
        val model = model()
        assertNull(model.startProblem)
        model.autostop = AutostopForm(true, "2")
        assertTrue(model.canSave)
        model.autostart = model.autostart.copy(days = setOf(DayOfWeek.MONDAY, DayOfWeek.FRIDAY))
        assertEquals(ScheduleProblem.Time, model.startProblem)
        assertFalse(model.canSave)
    }

    @Test
    fun aTemplateWithoutARequirementAllowsEveryDay() {
        assertEquals(DayOfWeek.entries.toSet(), decodeTemplateSchedule("""{"allow_user_autostart":true}""").days)
    }

    @Test
    fun offersOnlyZonesTheServerKnows() {
        assertEquals(listOf("EST", "Europe/Berlin", "Japan", "UTC"),
            scheduleZones(setOf("ACT", "PST", "SystemV/PST8", "UTC", "Japan", "EST", "Europe/Berlin")))
    }
}
