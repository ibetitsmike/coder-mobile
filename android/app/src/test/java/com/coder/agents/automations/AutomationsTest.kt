package com.coder.agents.automations

import java.time.DayOfWeek
import java.time.Instant
import java.time.LocalTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.TextStyle
import java.util.Locale
import okhttp3.HttpUrl.Companion.toHttpUrl
import okio.Buffer
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class AutomationsTest {
    private val contract = JSONObject(requireNotNull(javaClass.getResourceAsStream("/contracts/automations.json"))
        .bufferedReader().use { it.readText() })
    private val origin = "https://coder.example.com".toHttpUrl()
    private val viewer = contract.getString("user_id")

    private fun instant(value: Any?): Instant? = (value as? String)?.let(Instant::parse)

    private fun assertJsonEquals(expected: Any?, actual: Any?) {
        when (expected) {
            is JSONObject -> {
                assertTrue(actual is JSONObject)
                val right = actual as JSONObject
                assertEquals(expected.keys().asSequence().toSet(), right.keys().asSequence().toSet())
                for (key in expected.keys()) assertJsonEquals(expected.get(key), right.get(key))
            }
            is JSONArray -> {
                assertTrue(actual is JSONArray)
                val right = actual as JSONArray
                assertEquals(expected.length(), right.length())
                for (index in 0 until expected.length()) assertJsonEquals(expected.get(index), right.get(index))
            }
            else -> assertEquals(expected, actual)
        }
    }

    private fun zone(automation: Automation): ZoneId = ZoneId.of(
        automation.zone ?: contract.getString("device_timezone"))

    private fun time(value: Instant?, pattern: String, zone: ZoneId): String? = value?.let {
        DateTimeFormatter.ofPattern(pattern, Locale.US).withZone(zone).format(it)
    }

    private fun scheduleText(value: ScheduleText?): String? = when (value) {
        null -> null
        is ScheduleText.Days -> {
            val days = when (value.days) {
                DayOfWeek.entries.toSet() -> "Every day"
                DayOfWeek.entries.toSet().filter { it != DayOfWeek.SATURDAY && it != DayOfWeek.SUNDAY }.toSet() -> "Weekdays"
                else -> value.days.sorted().joinToString(", ") { it.getDisplayName(TextStyle.SHORT, Locale.US) }
            }
            "$days at ${value.time.format(DateTimeFormatter.ofPattern("h:mm a", Locale.US))}"
        }
        is ScheduleText.EveryMinutes -> "Every ${value.count} minutes"
        is ScheduleText.EveryHour -> if (value.minute == 0) "Every hour"
            else "Every hour at :${value.minute.toString().padStart(2, '0')}"
        is ScheduleText.MonthDay -> "Day ${value.day} of the month at " +
            value.time.format(DateTimeFormatter.ofPattern("h:mm a", Locale.US))
    }

    private fun detail(automation: Automation): String? {
        val zone = zone(automation)
        return when (val detail = automation.detail()) {
            null -> if (automation.kind == AutomationKind.Event) automation.eventName else null
            is AutomationDetail.NextRun -> "Next run ${time(detail.at, "MMM d, h:mm a", zone)}"
            is AutomationDetail.FirstRun -> "First run ${time(detail.at, "MMM d, h:mm a", zone)}"
            AutomationDetail.NoUpcomingRun -> "No upcoming runs"
            AutomationDetail.Paused -> "Paused"
            AutomationDetail.Ended -> "Gets no more events"
        }
    }

    private fun lastRun(automation: Automation): String? {
        val run = automation.lastRun ?: return "No runs yet"
        return when (run.outcome) {
            "accepted" -> "Accepted"
            "skipped" -> "Skipped"
            "refused" -> "Failed"
            else -> run.outcome.replace('_', ' ')
        }
    }

    private fun reason(automation: Automation): String? {
        val reason = automation.lastRun?.reason ?: return null
        return contract.getJSONObject("reasons").optString(reason).ifEmpty { reason.replace('_', ' ') }
    }

    private fun assertModel(response: JSONObject, automation: Automation) {
        assertEquals(response.getString("id"), automation.id)
        assertEquals(response.getString("organization_id"), automation.organizationId)
        assertEquals(response.getString("owner_id"), automation.ownerId)
        val owner = response.optJSONObject("owner")
        val expectedOwner = (owner?.opt("name") as? String)?.ifEmpty { null }
            ?: (owner?.opt("username") as? String)?.ifEmpty { null }
        assertEquals(expectedOwner, automation.ownerName)
        assertEquals(owner?.opt("avatar_url") as? String, automation.ownerAvatar)
        assertEquals(response.opt("name") as? String ?: "", automation.name)
        assertEquals(response.opt("prompt") as? String ?: "", automation.prompt)
        assertEquals(when (response.opt("kind") as? String) {
            "schedule" -> AutomationKind.Schedule
            "mcp_event" -> AutomationKind.Event
            else -> AutomationKind.Unknown
        }, automation.kind)
        assertEquals(response.opt("enabled") as? Boolean ?: false, automation.enabled)
        assertEquals(response.opt("schedule_cron") as? String, automation.cron)
        assertEquals(response.opt("schedule_time_zone") as? String, automation.zone)
        assertEquals(response.optJSONObject("event")?.opt("event_name") as? String, automation.eventName)
        assertEquals(response.optJSONObject("event")?.opt("state") == "terminated", automation.eventEnded)
        assertEquals(instant(response.opt("schedule_next_run_at")), automation.nextRun)
        val expectedRuns = response.optJSONArray("next_run_times")?.let { rows ->
            List(rows.length()) { instant(rows.opt(it)) }.filterNotNull()
        }.orEmpty()
        assertEquals(expectedRuns, automation.nextRuns)
        assertEquals(instant(response.opt("created_at")), automation.createdAt)
        assertEquals(instant(response.opt("updated_at")), automation.updatedAt)
        when (response.opt("target_mode") as? String) {
            "new_chat" -> {
                val target = automation.target as AutomationTarget.NewChat
                assertEquals(response.opt("new_chat_model_config_id") as? String, target.model)
                assertEquals(response.opt("project_id") as? String, target.project)
            }
            "existing_chat" -> {
                val target = automation.target as AutomationTarget.ExistingChat
                val chat = response.optJSONObject("target_chat")
                assertEquals(response.opt("target_chat_id") as? String, target.id)
                assertEquals(chat?.opt("title") as? String ?: "", target.title)
                assertEquals(chat?.opt("archived") as? Boolean ?: false, target.archived)
                assertEquals(chat != null, target.readable)
            }
            else -> assertEquals(AutomationTarget.Unknown, automation.target)
        }
        val run = response.optJSONObject("last_run")
        if (run == null) assertNull(automation.lastRun) else {
            val actual = automation.lastRun!!
            assertEquals(instant(run.opt("at")), actual.at)
            assertEquals(run.opt("outcome") as? String ?: "", actual.outcome)
            assertEquals((run.opt("reason") as? String)?.ifEmpty { null }, actual.reason)
            assertEquals(run.opt("chat_id") as? String, actual.chatId)
            assertEquals(when (actual.outcome) {
                "accepted" -> RunOutcome.Accepted
                "skipped" -> RunOutcome.Skipped
                "refused" -> RunOutcome.Failed
                else -> RunOutcome.Other
            }, actual.runOutcome)
        }
    }

    @Test fun `every list fixture field decodes and renders`() {
        val cases = contract.getJSONArray("list")
        for (index in 0 until cases.length()) {
            val case = cases.getJSONObject(index)
            val response = case.getJSONObject("response")
            val expected = case.opt("expected") as? JSONObject
            val decoded = decodeAutomations(JSONArray().put(response).toString())
            if (expected == null) {
                assertTrue("invalid row at $index", decoded.isEmpty())
                continue
            }
            assertEquals(1, decoded.size)
            val automation = decoded.single()
            assertModel(response, automation)
            assertEquals(expected.getString("id"), automation.id)
            assertEquals(when (automation.kind) {
                AutomationKind.Schedule -> "schedule"
                AutomationKind.Event -> "mcp_event"
                AutomationKind.Unknown -> "unknown"
            }, expected.getString("kind"))
            val expectedSchedule = expected.optJSONObject("schedule")
            if (expectedSchedule == null) assertNull(scheduleText(scheduleText(automation.cron)))
            else {
                assertEquals(expectedSchedule.getString("text"), scheduleText(scheduleText(automation.cron)))
                assertEquals(expectedSchedule.getString("time_zone"), automation.zone)
            }
            assertEquals(expected.opt("detail") as? String, detail(automation))
            assertEquals(expected.getString("last_run"), lastRun(automation))
            assertEquals(expected.opt("reason") as? String, reason(automation))
            assertEquals(expected.opt("last_run_at") as? String,
                time(automation.lastRun?.at, "MMM d, h:mm a", zone(automation)))
            assertEquals(if (automation.ownerId == viewer) null else automation.ownerName,
                expected.opt("owner") as? String)
            val target = automation.target as? AutomationTarget.ExistingChat
            assertEquals(if (target?.readable == true) target.id else null, expected.opt("view_chat") as? String)
            assertEquals(expected.getBoolean("enabled"), automation.enabled)
        }
    }

    @Test fun `bad rows do not discard valid rows`() {
        val valid = contract.getJSONArray("list").getJSONObject(0).getJSONObject("response")
        val body = JSONArray().put(4).put(valid).put(JSONObject().put("id", "..")).toString()
        assertEquals(listOf(valid.getString("id")), decodeAutomations(body).map { it.id })
        assertThrows(JSONException::class.java) { decodeAutomations("{}") }
        assertThrows(JSONException::class.java) { decodeAutomations("not json") }
    }

    @Test fun `list requests use the contract query order and encoding`() {
        val api = AutomationRequests(origin, "org")
        val cases = contract.getJSONArray("list_requests")
        for (index in 0 until cases.length()) {
            val case = cases.getJSONObject(index)
            val filter = case.getJSONObject("filter")
            val request = api.list(AutomationFilter(
                search = filter.optString("search"),
                enabled = if (filter.has("enabled")) filter.getBoolean("enabled") else null,
                mine = filter.optBoolean("mine"),
            ))
            assertEquals("GET", request.method)
            assertEquals("/api/experimental/organizations/org/chats/automations", request.url.encodedPath)
            assertEquals(case.getString("query"), request.url.encodedQuery.orEmpty())
        }
        assertEquals("/api/experimental/organizations/org/chats/automations/chat%20id",
            api.get("chat id").url.encodedPath)
        assertThrows(IllegalArgumentException::class.java) { api.get("..") }
    }

    @Test fun `permissions contain one check set for each distinct pair`() {
        val base = decodeAutomations(JSONArray().put(contract.getJSONArray("list").getJSONObject(0)
            .getJSONObject("response")).toString()).single()
        val fixture = contract.getJSONObject("permissions")
        val automation = base.copy(ownerId = fixture.getString("owner_id"),
            organizationId = fixture.getString("organization_id"))
        val request = automationPermissions(origin, listOf(automation, automation.copy(id = "another")))
        assertEquals("POST", request.method)
        assertEquals("/api/v2/authcheck", request.url.encodedPath)
        val body = Buffer().also { request.body!!.writeTo(it) }.readUtf8()
        val actual = JSONObject(body).getJSONObject("checks")
        val expected = fixture.getJSONObject("checks")
        assertJsonEquals(expected, actual)
        val other = automation.copy(ownerId = "other-owner", organizationId = "other-org")
        val multiple = Buffer().also { automationPermissions(origin, listOf(automation, other)).body!!.writeTo(it) }.readUtf8()
        assertEquals(6, JSONObject(multiple).getJSONObject("checks").length())
    }

    @Test fun `permission answers become access by owner and organization`() {
        val base = decodeAutomations(JSONArray().put(contract.getJSONArray("list").getJSONObject(0)
            .getJSONObject("response")).toString()).single()
        val prefix = "${base.ownerId}:${base.organizationId}"
        val answer = JSONObject().put("$prefix:run", true).put("$prefix:update", false)
            .put("$prefix:delete", true).toString()
        assertEquals(mapOf(prefix to AutomationAccess(true, false, true)),
            decodeAutomationPermissions(answer, listOf(base)))
    }

    @Test fun `action fixture decisions match`() {
        val base = decodeAutomations(JSONArray().put(contract.getJSONArray("list").getJSONObject(0)
            .getJSONObject("response")).toString()).single()
        val cases = contract.getJSONArray("actions")
        for (index in 0 until cases.length()) {
            val case = cases.getJSONObject(index)
            val kind = when (case.getString("kind")) {
                "schedule" -> AutomationKind.Schedule
                "mcp_event" -> AutomationKind.Event
                else -> AutomationKind.Unknown
            }
            val automation = base.copy(kind = kind, enabled = case.getBoolean("enabled"),
                ownerId = if (case.getBoolean("mine")) viewer else "somebody-else")
            val allowed = case.optJSONObject("allowed")
            val access = allowed?.let { AutomationAccess(it.getBoolean("run"), it.getBoolean("update"), it.getBoolean("delete")) }
            val actual = actions(automation, access, viewer)
            val expectedRun = when (case.opt("run") as? String) {
                null -> null
                "not_owner" -> RunBlock.NotOwner
                "event" -> RunBlock.Event
                "paused" -> RunBlock.Paused
                else -> RunBlock.Unknown
            }
            assertEquals(case.getString("name"), expectedRun, actual.run)
            assertEquals(case.getBoolean("toggle"), actual.toggle)
            assertEquals(case.getBoolean("edit"), actual.edit)
            assertEquals(case.getBoolean("delete"), actual.delete)
        }
    }

    @Test fun `every schedule fixture has the structured form and English text`() {
        val cases = contract.getJSONArray("schedules")
        for (index in 0 until cases.length()) {
            val case = cases.getJSONObject(index)
            val cron = case.getString("cron")
            val actual = scheduleText(cron)
            if (case.isNull("text")) assertNull("schedule at $index", actual)
            else assertEquals(case.getString("text"), scheduleText(actual))
            val expectedForm = case.optJSONObject("form")
            val form = scheduleForm(cron)
            if (expectedForm == null) assertNull(form)
            else {
                assertNotNull(form)
                val days = expectedForm.getJSONArray("days").let { rows ->
                    (0 until rows.length()).map { DayOfWeek.valueOf(rows.getString(it).uppercase(Locale.ROOT)) }.toSet()
                }
                assertEquals(days, form!!.first)
                assertEquals(LocalTime.parse(expectedForm.getString("time")), form.second)
            }
        }
        assertNull(scheduleText(null))
    }

    @Test fun `permission answers ignore a nested checks object`() {
        val base = decodeAutomations(JSONArray().put(contract.getJSONArray("list").getJSONObject(0)
            .getJSONObject("response")).toString()).single()
        val prefix = "${base.ownerId}:${base.organizationId}"
        val nested = JSONObject().put("checks", JSONObject()
            .put("$prefix:run", true)
            .put("$prefix:update", true)
            .put("$prefix:delete", true)).toString()
        assertEquals(mapOf(prefix to AutomationAccess(false, false, false)),
            decodeAutomationPermissions(nested, listOf(base)))
    }

    @Test fun `detail covers schedule and event branches`() {
        val base = decodeAutomations(JSONArray().put(contract.getJSONArray("list").getJSONObject(0)
            .getJSONObject("response")).toString()).single()
        val at = Instant.parse("2026-12-28T08:00:00Z")
        val schedule = base.copy(kind = AutomationKind.Schedule, enabled = true, nextRun = null, lastRun = null)
        assertEquals(AutomationDetail.NoUpcomingRun, schedule.detail())
        assertEquals(AutomationDetail.Paused, schedule.copy(enabled = false).detail())
        assertEquals(AutomationDetail.FirstRun(at), schedule.copy(nextRun = at).detail())
        assertEquals(AutomationDetail.NextRun(at), schedule.copy(nextRun = at,
            lastRun = AutomationRun(at, "accepted")).detail())
        assertNull(schedule.copy(kind = AutomationKind.Unknown, enabled = false).detail())
        val event = schedule.copy(kind = AutomationKind.Event, eventName = "issue.created")
        assertNull(event.detail())
        assertEquals(AutomationDetail.Ended, event.copy(eventEnded = true).detail())
        assertEquals(AutomationDetail.Paused, event.copy(enabled = false, eventEnded = true).detail())
    }
}
